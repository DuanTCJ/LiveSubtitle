"""Application controller shared by main window, quick panel and overlay."""
from __future__ import annotations

import os
import queue
import threading
import time
import traceback
from pathlib import Path

from PySide6.QtCore import QObject, QTimer, Signal
from PySide6.QtWidgets import QApplication

from backend import (
    AudioWorker, HistoryStore, RefineWorker, SessionRecorder, SettingsStore,
    get_streaming_recognizer, log_line,
)


class Controller(QObject):
    state_changed = Signal()
    settings_changed = Signal()
    sessions_changed = Signal()
    segments_changed = Signal()
    engine_status_changed = Signal()
    toast = Signal(str)

    def __init__(self, base: Path, app: QApplication, parent=None):
        super().__init__(parent)
        self.base = Path(base)
        self.app = app
        self.settings_store = SettingsStore(self.base)
        self.settings = self.settings_store.data
        self.history = HistoryStore(self.base)
        self.recorder = SessionRecorder(self.base)
        self.recording = False
        self.busy_saving = False
        self._stopping = False
        self._preview_until = 0.0
        self._previewing = False
        self.audio_worker: AudioWorker | None = None
        self.refine_worker: RefineWorker | None = None
        self.jobs_queue: queue.Queue | None = None
        self.overlay = None
        self.tray = None
        self.tray_hinted = False
        self._logs_dialogs = []
        self._save_scheduled = False
        self._prewarmed = False
        self._quitting = False

    # ------------------------------------------------------------------ state
    def set_overlay(self, overlay):
        self.overlay = overlay

    def prewarm(self):
        if not self._prewarmed:
            self._prewarmed = True
            threading.Thread(target=self._prewarm_worker, daemon=True, name="vulkan-prewarm").start()

    def _prewarm_worker(self):
        try:
            get_streaming_recognizer(self.base, 4)
            if self.settings.get("engine", "amd") != "amd":
                self.engine_status_changed.emit()
                return
            from amd_bridge import _BRIDGE, probe_runtime
            info = probe_runtime()
            if info.get("ok"):
                _BRIDGE.ensure_started()
                try:
                    elapsed = _BRIDGE.warmup()
                    log_line(f"Vulkan 预热完成: {info.get('device_name')} · GGML Q8_0 · 管线 {elapsed:.2f}s", "vulkan")
                except Exception as exc:
                    log_line(f"Vulkan 管线预热未完成（首次精校可能较慢）: {exc}", "error")
            else:
                log_line(f"Vulkan 预热未就绪: {info.get('message')}", "error")
            self.engine_status_changed.emit()
        except Exception as exc:
            log_line(f"Vulkan 预热失败: {exc}", "error")
            self.engine_status_changed.emit()

    def get_engine_status_text(self) -> dict:
        if self.settings.get("engine", "amd") != "amd":
            return {"ok": True, "text": "CPU 双通道已就绪",
                    "detail": "Paraformer 流式 + SenseVoice 句末精校，完全不依赖显卡。"}
        try:
            from amd_bridge import probe_runtime
            info = probe_runtime()
            if info.get("ok"):
                name = str(info.get("device_name", "Vulkan GPU")).split(" (", 1)[0]
                return {"ok": True, "text": f"Vulkan 可用：{name}",
                        "detail": "whisper.cpp v1.8.4 · Vulkan0 backend · GGML Whisper large-v3-turbo Q8_0。GPU 仅用于句末精校。"}
            return {"ok": False, "text": "Vulkan 不可用",
                    "detail": str(info.get("message", "未找到 Vulkan 运行环境")) + " 可在快捷面板切换到 CPU 双通道。"}
        except Exception as exc:
            return {"ok": False, "text": "Vulkan 不可用", "detail": str(exc)}

    def refresh_engine_status(self):
        self.engine_status_changed.emit()

    # --------------------------------------------------------------- settings
    def _save_settings(self):
        self.settings_store.save()
        self.settings_changed.emit()

    def set_setting(self, key: str, value):
        if self.settings.get(key) == value:
            return
        self.settings[key] = value
        self._save_settings()

    def set_engine(self, key: str):
        if key not in ("amd", "cpu") or key == self.settings.get("engine"):
            return
        self.settings["engine"] = key
        self._save_settings()
        self.engine_status_changed.emit()
        if key == "amd":
            self._prewarmed = False
            self.prewarm()

    def set_display_mode(self, mode: str):
        if mode not in ("short", "long"):
            return
        self.set_setting("display_mode", mode)

    def set_term(self, wrong: str, right: str):
        wrong, right = wrong.strip(), right.strip()
        if not wrong or not right:
            return
        replaces = dict(self.settings.get("replace", {}))
        replaces[wrong] = right
        self.settings["replace"] = replaces
        self._save_settings()

    def remove_term(self, wrong: str):
        replaces = dict(self.settings.get("replace", {}))
        if wrong in replaces:
            del replaces[wrong]
            self.settings["replace"] = replaces
            self._save_settings()

    def _apply_terms(self, text: str) -> str:
        mapping = self.settings.get("replace", {})
        if not isinstance(mapping, dict):
            return text
        for wrong, right in sorted(mapping.items(), key=lambda kv: len(str(kv[0])), reverse=True):
            if wrong and right:
                text = text.replace(str(wrong), str(right))
        return text

    # ------------------------------------------------------------- recording
    def _on_state_changed_overlay(self):
        o = self.overlay
        if o is None:
            return
        if self.recording:
            o.show(); o.raise_(); o.set_text(None)
        elif not (self._previewing and time.time() < self._preview_until):
            o.hide()

    def _on_settings_changed_overlay(self):
        o = self.overlay
        if o is None:
            return
        o.apply_settings()
        if self.recording:
            o.set_text(None)

    def overlay_short_text(self) -> str:
        segs = self.recorder.segments
        if not segs:
            return "正在聆听…"
        latest = max(segs)
        return str(segs.get(latest, "") or "正在聆听…")

    def overlay_long_text(self) -> str:
        segs = self.recorder.segments
        lines = [str(segs[k]).strip() for k in sorted(segs) if str(segs[k]).strip()]
        return "\n".join(lines[-14:]) if lines else "等待字幕…"

    def _refresh_overlay(self):
        o = self.overlay
        if o is not None and (self.recording or (self._previewing and time.time() < self._preview_until)):
            o.set_text(None)

    def preview_overlay(self):
        o = self.overlay
        if o is None:
            return
        self._previewing = True
        self._preview_until = time.time() + 2.6
        o.show(); o.raise_()
        if self.recording:
            o.set_text(None)
        else:
            mode = self.settings.get("display_mode", "short")
            sample = ("这是一段字幕预览。\n本地 Vulkan 高精度精校，浅灰色半透明圆角悬浮窗。\n\n"
                      if mode == "long" else "这是一段字幕预览 · 本地 Vulkan 高精度精校")
            o._text = sample
            o.reflow()
        QTimer.singleShot(2700, self._end_preview)

    def _end_preview(self):
        self._previewing = False
        if not self.recording and self.overlay is not None:
            self.overlay.hide()

    def _textlog_path(self) -> Path:
        logs = self.base / "logs"
        logs.mkdir(parents=True, exist_ok=True)
        return logs / f"subtitles_{time.strftime('%Y%m%d')}.txt"

    def _append_text_log(self, text: str, kind: str = "实时") -> None:
        if not self.settings.get("write_text_log", True):
            return
        try:
            with open(self._textlog_path(), "a", encoding="utf-8") as fp:
                fp.write(f"[{time.strftime('%H:%M:%S')}] [{kind}] {text}\n")
        except Exception as exc:
            log_line(f"写文本日志失败: {exc}", "error")

    def start_recording(self):
        if self.recording or self.busy_saving or self._stopping:
            return
        engine = self.settings.get("engine", "amd")
        self.recorder.start(engine)
        self.jobs_queue = queue.Queue()
        self.audio_worker = AudioWorker(self.base, max_seg=8.0, threads=4, jobs=self.jobs_queue)
        self.refine_worker = RefineWorker(self.base, engine, self.jobs_queue, threads=4)
        self.audio_worker.partial.connect(self._on_partial)
        self.audio_worker.final.connect(self._on_final)
        self.audio_worker.error.connect(self._on_audio_error)
        self.audio_worker.finished.connect(self._on_audio_finished)
        self.refine_worker.refined.connect(self._on_refined)
        self.refine_worker.warning.connect(self._on_refine_warning)
        self.refine_worker.finished.connect(self._on_refine_finished)
        self.recording = True
        self._stopping = False
        self._save_scheduled = False
        log_line(f"开始采集，引擎={engine}", "ui")
        if self.settings.get("write_text_log", True):
            try:
                with open(self._textlog_path(), "a", encoding="utf-8") as fp:
                    fp.write(f"\n===== {time.strftime('%Y-%m-%d %H:%M:%S')} 录制开始 =====\n")
            except Exception:
                pass
        self.refine_worker.start()
        self.audio_worker.start()
        self.state_changed.emit()
        self._on_state_changed_overlay()

    def stop_recording(self):
        if not self.recording or self._stopping:
            return
        self.recording = False
        self._stopping = True
        self.busy_saving = True
        log_line("停止采集，等待句末精校刷新…", "ui")
        self.state_changed.emit()
        self._on_state_changed_overlay()
        if self.audio_worker is not None and self.audio_worker.isRunning():
            self.audio_worker.stop()
        else:
            self._on_audio_finished()

    def toggle_recording(self):
        if self.recording:
            self.stop_recording()
        elif self.busy_saving:
            self.toast.emit("正在保存上一条记录…")
        else:
            self.start_recording()

    def _on_partial(self, idx: int, text: str):
        text = self._apply_terms(text)
        self.recorder.set_text(idx, text)
        self.segments_changed.emit()
        self._refresh_overlay()

    def _on_final(self, idx: int, text: str):
        text = self._apply_terms(text)
        self.recorder.set_text(idx, text)
        self._append_text_log(text, "实时")
        self.segments_changed.emit()
        self._refresh_overlay()

    def _on_refined(self, idx: int, text: str):
        text = self._apply_terms(text)
        self.recorder.set_text(idx, text)
        self._append_text_log(text, "精校")
        self.segments_changed.emit()
        self._refresh_overlay()

    def _on_refine_warning(self, msg: str):
        log_line(msg, "error")
        self.toast.emit(msg)

    def _on_audio_error(self, msg: str):
        log_line(f"音频采集错误: {msg}", "error")
        self.toast.emit(f"采集失败：{msg}")
        if self.recording:
            self.recording = False
            self._stopping = True
            self.busy_saving = True
            self.state_changed.emit()
            self._on_state_changed_overlay()

    def _on_audio_finished(self):
        log_line("收到音频线程结束信号", "audio")
        if self.audio_worker is not None:
            try:
                self.audio_worker.wait(200)
            except Exception:
                pass
        self.audio_worker = None
        if self.jobs_queue is not None:
            self.jobs_queue.put(None)
        log_line("已向精校线程发送结束标记", "refine")
        if self.recording:
            # Unexpected end of capture thread.
            self.recording = False
            self._stopping = True
            self.busy_saving = True
            self.state_changed.emit()
            self._on_state_changed_overlay()
        if self.refine_worker is None:
            QTimer.singleShot(140, self._finish_saving)

    def _on_refine_finished(self):
        log_line("收到精校线程结束信号", "refine")
        self.refine_worker = None
        QTimer.singleShot(160, self._finish_saving)

    def _finish_saving(self):
        if self._save_scheduled or not self.busy_saving:
            return
        log_line("开始保存记录", "history")
        self._save_scheduled = True
        try:
            items = self.recorder.ordered_items()
            if items:
                session = self.recorder.make_session()
                self.history.save_session(session)
                log_line(f"已保存历史 {session['id']}: {len(items)} 句, {session['duration']}s", "history")
                self.toast.emit(f"已保存 {len(items)} 句字幕")
            else:
                self.toast.emit("本段没有识别到语音")
            self.recorder.active = False
            self.jobs_queue = None
            self.audio_worker = None
            self.refine_worker = None
        except Exception as exc:
            log_line(f"保存历史失败: {exc}\n{traceback.format_exc()}", "error")
            self.toast.emit(f"保存历史失败：{exc}")
        finally:
            self.busy_saving = False
            self._stopping = False
            self._save_scheduled = False
            self.state_changed.emit()
            self.sessions_changed.emit()

    # ----------------------------------------------------------------- logs
    def open_logs_dialog(self, parent=None):
        for dlg in self._logs_dialogs:
            try:
                if dlg.isVisible():
                    dlg.reload(); dlg.raise_(); dlg.activateWindow(); return
            except Exception:
                pass
        from popover import LogsDialog
        dlg = LogsDialog(self, parent)
        self._logs_dialogs.append(dlg)
        dlg.show(); dlg.raise_(); dlg.activateWindow()

    def open_text_log(self):
        try:
            path = self._textlog_path()
            if not path.exists() or path.stat().st_size == 0:
                with open(path, "a", encoding="utf-8") as fp:
                    fp.write("实时字幕 · 文本日志\n（开始录音后，实时与精校字幕会写入本文件）\n")
            os.startfile(str(path))
        except Exception as exc:
            self.toast.emit(f"无法打开文本日志：{exc}")

    # ----------------------------------------------------------------- quit
    def quit_app(self):
        if self._quitting:
            return
        self._quitting = True
        log_line("用户退出程序", "ui")
        try:
            if self.recording:
                self.stop_recording()
            # Let queued worker-finished signals run so a recording in progress
            # is finalized and saved before the event loop ends.
            deadline = time.monotonic() + 30.0
            while (self.busy_saving or self._stopping) and time.monotonic() < deadline:
                QApplication.processEvents()
                time.sleep(0.01)
            if self.busy_saving:
                log_line("退出等待保存超时，仍有字幕未落盘", "error")
            aw = self.audio_worker
            if aw is not None and aw.isRunning():
                aw.stop(); aw.wait(2500)
            rw = self.refine_worker
            if rw is not None and rw.isRunning():
                if self.jobs_queue is not None:
                    self.jobs_queue.put(None)
                rw.wait(5000)
            if self.overlay is not None:
                self.overlay.close()
            if self.tray is not None:
                self.tray.hide()
            for dlg in self._logs_dialogs:
                try:
                    dlg.close()
                except Exception:
                    pass
            for w in QApplication.topLevelWidgets():
                try:
                    w._allow_close = True
                    w.close()
                except Exception:
                    pass
        except Exception as exc:
            log_line(f"退出清理失败: {exc}", "error")
        QApplication.quit()
