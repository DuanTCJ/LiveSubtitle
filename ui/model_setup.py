"""First-run model installer for the light UI (no AI/Python required by the user).

The lightweight release ships without the three large model groups. On first
launch this window downloads them with resume + retries + SHA-256 verification
from hf-mirror (falling back to huggingface.co), then the normal UI opens.
"""
from __future__ import annotations

import hashlib
import json
import os
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

from PySide6.QtCore import QEventLoop, QThread, QTimer, Qt, Signal
from PySide6.QtGui import QColor, QFont
from PySide6.QtWidgets import (
    QApplication, QFrame, QHBoxLayout, QProgressBar, QVBoxLayout,
)

from theme import ACCENT, DIM, FAINT, PANEL_FILL, TEXT, GLOBAL_QSS, qss_rgba
from widgets import DragArea, GlassWindow, PillButton, label


MODEL_SPECS = [
    {
        "key": "whisper",
        "label": "Whisper large-v3-turbo Q8_0",
        "desc": "Vulkan 句末精校",
        "repo": "ggerganov/whisper.cpp",
        "remote": "ggml-large-v3-turbo-q8_0.bin",
        "rel": "models/whisper-large-v3-turbo-ct2/model.bin",
        "size": 874188075,
        "sha256": "317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1",
    },
    {
        "key": "paraformer_encoder",
        "label": "Paraformer 流式识别",
        "desc": "即时字幕 · 编码器（int8）",
        "repo": "csukuangfj/sherpa-onnx-streaming-paraformer-bilingual-zh-en",
        "remote": "encoder.int8.onnx",
        "rel": "models/sherpa-onnx-streaming-paraformer-bilingual-zh-en/encoder.int8.onnx",
        "size": 165462184,
        "sha256": "81a70226a8934e6ed92aa1d4fc486b428b5398e2f2619ed4897b7294cab90e9a",
    },
    {
        "key": "paraformer_decoder",
        "label": "Paraformer 流式识别",
        "desc": "即时字幕 · 解码器（int8）",
        "repo": "csukuangfj/sherpa-onnx-streaming-paraformer-bilingual-zh-en",
        "remote": "decoder.int8.onnx",
        "rel": "models/sherpa-onnx-streaming-paraformer-bilingual-zh-en/decoder.int8.onnx",
        "size": 71664561,
        "sha256": "f3cca9f77bb9d93c8fcbfb63ae617b6b1ee96818df3aa3b151c40658fe38594f",
    },
    {
        "key": "paraformer_tokens",
        "label": "Paraformer 流式识别",
        "desc": "即时字幕 · 词表",
        "repo": "csukuangfj/sherpa-onnx-streaming-paraformer-bilingual-zh-en",
        "remote": "tokens.txt",
        "rel": "models/sherpa-onnx-streaming-paraformer-bilingual-zh-en/tokens.txt",
        "size": 75756,
        "sha256": "59aba8873a2ed1e122c25fee421e25f283b63290efbde85c1f01a853d83cb6e6",
    },
    {
        "key": "sensevoice_model",
        "label": "SenseVoice 精校",
        "desc": "CPU 退路 · int8 模型",
        "repo": "csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17",
        "remote": "model.int8.onnx",
        "rel": "models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/model.int8.onnx",
        "size": 239233841,
        "sha256": "c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51",
    },
    {
        "key": "sensevoice_tokens",
        "label": "SenseVoice 精校",
        "desc": "CPU 退路 · 词表",
        "repo": "csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17",
        "remote": "tokens.txt",
        "rel": "models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/tokens.txt",
        "size": 315894,
        "sha256": "f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc",
    },
]

# The user-facing groups shown in the installer (and used by tests).
MODEL_GROUPS = [
    ("Whisper large-v3-turbo Q8_0", "Vulkan 句末精校", sum(s["size"] for s in MODEL_SPECS if s["key"] == "whisper")),
    ("Paraformer 流式识别", "边说边出即时字幕", sum(s["size"] for s in MODEL_SPECS if s["key"].startswith("paraformer"))),
    ("SenseVoice 精校", "CPU 双通道退路", sum(s["size"] for s in MODEL_SPECS if s["key"].startswith("sensevoice"))),
]

TOTAL_BYTES = sum(s["size"] for s in MODEL_SPECS)
MIRROR_DEFAULT = "https://hf-mirror.com"
HF_FALLBACK = "https://huggingface.co"


def human_bytes(n: float) -> str:
    n = float(n)
    if n >= 1024 ** 3:
        return f"{n / 1024 ** 3:.2f} GB"
    if n >= 1024 ** 2:
        return f"{n / 1024 ** 2:.1f} MB"
    if n >= 1024:
        return f"{n / 1024:.0f} KB"
    return f"{int(n)} B"


def model_mirrors() -> list[str]:
    custom = os.environ.get("LIVESUBTITLE_MODEL_MIRROR", "").strip().rstrip("/")
    out: list[str] = []
    for x in (custom, MIRROR_DEFAULT, HF_FALLBACK):
        if x and x not in out:
            out.append(x)
    return out


def missing_specs(base: Path, specs: list[dict] | None = None) -> list[dict]:
    specs = MODEL_SPECS if specs is None else specs
    out = []
    for spec in specs:
        p = Path(base) / spec["rel"]
        try:
            ok = p.exists() and p.stat().st_size == spec["size"]
        except OSError:
            ok = False
        if not ok:
            out.append(spec)
    return out


def models_ready(base: Path, specs: list[dict] | None = None) -> bool:
    return not missing_specs(base, specs)


class _Cancelled(Exception):
    pass


def file_sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fp:
        while True:
            b = fp.read(4 * 1024 * 1024)
            if not b:
                break
            h.update(b)
    return h.hexdigest()


class ModelSetupWorker(QThread):
    progress = Signal(object, object, str)  # files already done or file index, total, status
    succeeded = Signal()
    failed = Signal(str)

    def __init__(self, base: Path, specs: list[dict] | None = None, parent=None):
        super().__init__(parent)
        self.base = Path(base)
        self.specs = list(MODEL_SPECS if specs is None else specs)
        self._stop = threading.Event()
        self.total = sum(int(s["size"]) for s in self.specs)
        self.done = 0
        self._last_emit = 0.0

    def cancel(self):
        self._stop.set()

    def _emit(self, force: bool = False, status: str | None = None):
        now = time.monotonic()
        if force or now - self._last_emit >= 0.12:
            self._last_emit = now
            self.progress.emit(self.done, self.total, status or self._status)

    def _urls(self, spec):
        return [f"{base}/{spec['repo']}/resolve/main/{spec['remote']}" for base in model_mirrors()]

    def _download(self, spec: dict):
        dst = self.base / spec["rel"]
        dst.parent.mkdir(parents=True, exist_ok=True)
        if dst.exists():
            try:
                if dst.stat().st_size == spec["size"]:
                    self.done += spec["size"]
                    self._status = f"已存在：{spec['label']}"
                    self._emit(True)
                    return
            except OSError:
                pass
            try:
                dst.unlink()
            except OSError:
                pass
        part = dst.with_name(dst.name + ".part")
        try:
            if part.exists():
                partial = part.stat().st_size
                if partial > spec["size"]:
                    part.unlink()
                else:
                    self.done += partial
        except OSError:
            pass
        urls = self._urls(spec)
        attempts = 0
        max_attempts = max(12, len(urls) * 5)
        last_err = ""
        self._status = f"正在下载：{spec['label']}（{spec['desc']}）"
        while not self._stop.is_set():
            existing = part.stat().st_size if part.exists() else 0
            if existing > spec["size"]:
                self.done = max(0, self.done - existing)
                try:
                    part.unlink()
                except OSError:
                    pass
                existing = 0
            if existing == spec["size"]:
                break
            if attempts >= max_attempts:
                break
            url = urls[attempts % len(urls)]
            attempts += 1
            headers = {"User-Agent": "LiveSubtitle-Setup/1.0"}
            if existing:
                headers["Range"] = f"bytes={existing}-"
            try:
                req = urllib.request.Request(url, headers=headers)
                with urllib.request.urlopen(req, timeout=15) as resp:
                    status = getattr(resp, "status", resp.getcode())
                    if existing and status == 206:
                        mode = "ab"
                    else:
                        if existing:
                            self.done = max(0, self.done - existing)
                            existing = 0
                        mode = "wb"
                    # If Range was honoured, existing bytes are already counted
                    # in self.done from a previous run. Recompute local done:
                    # self.done tracks finished files + bytes read in this call.
                    self._status = f"正在下载：{spec['label']}（{spec['desc']}）"
                    with open(part, mode) as fp:
                        while not self._stop.is_set():
                            chunk = resp.read(1024 * 256)
                            if not chunk:
                                break
                            fp.write(chunk)
                            self.done += len(chunk)
                            self._emit()
                    if self._stop.is_set():
                        raise _Cancelled()
                # loop re-checks the .part size; success exits the loop
                if part.exists() and part.stat().st_size == spec["size"]:
                    break
            except _Cancelled:
                raise
            except urllib.error.HTTPError as exc:
                if exc.code == 416 and part.exists() and part.stat().st_size == spec["size"]:
                    break
                if exc.code == 416 and part.exists():
                    try:
                        part.unlink()
                    except OSError:
                        pass
                last_err = f"HTTP {exc.code}"
            except Exception as exc:
                last_err = str(exc)
            if self._stop.is_set():
                raise _Cancelled()
            if part.exists() and part.stat().st_size == spec["size"]:
                break
            time.sleep(min(2.0, 0.35 * attempts))
        if self._stop.is_set():
            raise _Cancelled()
        if not part.exists() or part.stat().st_size != spec["size"]:
            raise RuntimeError(f"{spec['label']} 下载未完成（{last_err or '网络连接失败'}）。已下载部分会保留，点击重试可断点续传。")
        self._status = f"正在校验：{spec['label']}"
        self._emit(True)
        actual = file_sha256(part)
        if actual.lower() != spec["sha256"].lower():
            try:
                part.unlink()
            except OSError:
                pass
            raise RuntimeError(f"{spec['label']} 文件校验失败，请点击重试重新下载。")
        os.replace(part, dst)
        try:
            from backend import log_line
            log_line(f"模型文件安装完成: {spec['label']} ({spec['desc']})", "setup")
        except Exception:
            pass
        self._last_emit = 0.0
        self._emit(True, f"已安装：{spec['label']}")

    def run(self):
        self._status = "准备下载模型…"
        try:
            try:
                from backend import log_line
                log_line("开始下载本地识别模型（首次安装）", "setup")
            except Exception:
                pass
            # Count complete files already present and emit initial progress.
            for spec in self.specs:
                p = self.base / spec["rel"]
                if p.exists() and p.stat().st_size == spec["size"]:
                    self.done += spec["size"]
            self._emit(True)
            for spec in self.specs:
                if self._stop.is_set():
                    raise _Cancelled()
                p = self.base / spec["rel"]
                if p.exists() and p.stat().st_size == spec["size"]:
                    continue
                self._download(spec)
                if self.done > self.total:
                    self.done = self.total
            self.base.joinpath("models").mkdir(parents=True, exist_ok=True)
            self.base.joinpath("models", ".installed.json").write_text(json.dumps({
                "installed_at": time.strftime("%Y-%m-%d %H:%M:%S"),
                "files": [{"rel": s["rel"], "size": s["size"], "sha256": s["sha256"]} for s in self.specs],
            }, ensure_ascii=False, indent=2), encoding="utf-8")
            self.succeeded.emit()
        except _Cancelled:
            try:
                from backend import log_line
                log_line("首次模型下载已取消，已保留断点文件", "setup")
            except Exception:
                pass
            return
        except Exception as exc:
            try:
                from backend import log_line
                log_line(f"首次模型下载失败: {exc}", "error")
            except Exception:
                pass
            self.failed.emit(str(exc))


class ModelSetupWindow(GlassWindow):
    def __init__(self, base: Path, specs: list[dict] | None = None):
        super().__init__(popup=False, width=720, height=568, radius=30, fill=PANEL_FILL,
                         shadow_margin=28, shadow_alpha=48)
        self.base = Path(base)
        self.specs = list(MODEL_SPECS if specs is None else specs)
        self.total = sum(int(s["size"]) for s in self.specs)
        self.ok = False
        self._loop: QEventLoop | None = None
        self._worker: ModelSetupWorker | None = None
        self.setStyleSheet(GLOBAL_QSS)
        self.setWindowTitle("实时字幕 · 首次安装模型")
        self._centered = False
        lay = QVBoxLayout(); lay.setContentsMargins(34, 28, 34, 28); lay.setSpacing(14)
        self.body.addLayout(lay)
        top = DragArea(); top.setFixedHeight(40)
        tl = QHBoxLayout(top); tl.setContentsMargins(0, 0, 0, 0)
        title = label("安装本地识别模型", 26, QFont.Weight.Bold)
        title.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)
        tl.addWidget(title); tl.addStretch(1)
        lay.addWidget(top)
        intro = label("只需下载一次。装好后双击 exe 直接使用，识别全程在本机完成；语音和字幕不会上传。", 13, color=DIM)
        intro.setWordWrap(True); lay.addWidget(intro)

        card = QFrame(); card.setObjectName("Card")
        cl = QVBoxLayout(card); cl.setContentsMargins(22, 16, 22, 16); cl.setSpacing(10)
        for i, (name, desc, size) in enumerate(MODEL_GROUPS):
            row = QHBoxLayout(); row.setSpacing(10)
            row.addWidget(label(name, 15, QFont.Weight.DemiBold))
            row.addWidget(label(desc, 12, color=FAINT))
            row.addStretch(1)
            row.addWidget(label(human_bytes(size), 12, QFont.Weight.DemiBold, color=DIM))
            cl.addLayout(row)
        lay.addWidget(card)

        row = QHBoxLayout(); row.setSpacing(10)
        self.status_lbl = label("准备下载…", 14, QFont.Weight.DemiBold)
        row.addWidget(self.status_lbl); row.addStretch(1)
        self.percent_lbl = label("0%", 15, QFont.Weight.Bold, color=ACCENT)
        row.addWidget(self.percent_lbl)
        lay.addLayout(row)
        self.bar = QProgressBar(); self.bar.setRange(0, 1000); self.bar.setTextVisible(False); self.bar.setFixedHeight(16)
        self.bar.setStyleSheet(
            "QProgressBar { background-color: rgba(120,120,128,42); border: none; border-radius: 8px; }"
            "QProgressBar::chunk { background-color: #0a84ff; border-radius: 8px; }"
        )
        lay.addWidget(self.bar)
        self.bytes_lbl = label("", 12, color=FAINT); lay.addWidget(self.bytes_lbl)
        self.error_lbl = label("", 12, color=QColor("#c7382e")); self.error_lbl.setWordWrap(True)
        self.error_lbl.hide(); lay.addWidget(self.error_lbl)
        lay.addStretch(1)
        foot = QHBoxLayout(); foot.setSpacing(10)
        self.source_lbl = label("下载源：hf-mirror（失败会自动切换 huggingface.co）", 11, color=FAINT)
        foot.addWidget(self.source_lbl); foot.addStretch(1)
        self.retry_btn = PillButton("重试下载", "BluePill", min_h=40)
        self.retry_btn.clicked.connect(self._retry); self.retry_btn.hide()
        self.exit_btn = PillButton("取消并退出", "Pill", min_h=42)
        self.exit_btn.clicked.connect(self.close)
        foot.addWidget(self.retry_btn); foot.addWidget(self.exit_btn)
        lay.addLayout(foot)
        self._render_progress(0, self.total, "准备下载模型…")

    def showEvent(self, event):
        if not self._centered:
            self._centered = True
            screen = QApplication.primaryScreen().availableGeometry()
            self.move(screen.center() - self.rect().center())
        super().showEvent(event)

    def _render_progress(self, done, total, status):
        self.status_lbl.setText(status)
        pct = min(100, int(done * 100 / total)) if total else 0
        self.percent_lbl.setText(f"{pct}%")
        self.bar.setValue(int(done * 1000 / total) if total else 0)
        self.bytes_lbl.setText(f"已下载 {human_bytes(done)} / 共 {human_bytes(total)} · 请保持网络连接，关闭窗口会保留已下载部分")

    def _start_worker(self):
        if self._worker is not None and self._worker.isRunning():
            return
        self.error_lbl.hide(); self.retry_btn.hide(); self.exit_btn.setText("取消并退出"); self.exit_btn.setEnabled(True)
        self.status_lbl.setStyleSheet(f"color: {qss_rgba(TEXT)}; background: transparent;")
        self._worker = ModelSetupWorker(self.base, self.specs, self)
        self._worker.progress.connect(self._render_progress)
        self._worker.failed.connect(self._on_failed)
        self._worker.succeeded.connect(self._on_succeeded)
        self._worker.start()

    def _on_failed(self, msg: str):
        self.status_lbl.setText("模型下载失败")
        self.status_lbl.setStyleSheet("color: #c7382e; background: transparent;")
        self.error_lbl.setText(str(msg) + "\n请检查网络后点击「重试下载」。已下载的文件会保留并断点续传。")
        self.error_lbl.show(); self.retry_btn.show(); self.exit_btn.setText("退出")
        self.source_lbl.setText("下载源：hf-mirror → huggingface.co（可用环境变量 LIVESUBTITLE_MODEL_MIRROR 改）")

    def _on_succeeded(self):
        self.status_lbl.setText("全部模型已安装并通过校验，正在打开实时字幕…")
        self.status_lbl.setStyleSheet("color: #1f7a3d; background: transparent;")
        self.error_lbl.hide(); self.retry_btn.hide(); self.exit_btn.setEnabled(False)
        self.bar.setValue(1000); self.percent_lbl.setText("100%")
        self.bytes_lbl.setText(f"已安装 {human_bytes(self.total)} · 以后完全离线使用")
        self.ok = True
        QTimer.singleShot(700, self._finish_success)

    def _finish_success(self):
        if self._loop is not None and self._loop.isRunning():
            self._loop.quit()

    def _retry(self):
        if self._worker is not None and self._worker.isRunning():
            self._worker.wait(2000)
        self._start_worker()

    def run(self) -> bool:
        self.show(); self.raise_(); self.activateWindow()
        self._loop = QEventLoop()
        self._start_worker()
        self._loop.exec()
        if self._worker is not None and self._worker.isRunning():
            self._worker.cancel(); self._worker.wait(16000)
        return self.ok

    def closeEvent(self, event):
        if self._worker is not None and self._worker.isRunning():
            self._worker.cancel(); self._worker.wait(16000)
        self.ok = False
        if self._loop is not None and self._loop.isRunning():
            self._loop.quit()
        event.accept()


def ensure_models_ui(base: Path, specs: list[dict] | None = None) -> bool:
    if models_ready(base, specs):
        return True
    win = ModelSetupWindow(base, specs)
    ok = bool(win.run())
    try:
        win.close()
    except Exception:
        pass
    return ok
