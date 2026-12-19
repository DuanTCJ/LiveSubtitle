"""Quick control panel (macOS popover style) and logs window."""
from __future__ import annotations

import os

from PySide6.QtCore import Qt, QTimer
from PySide6.QtGui import QFont, QFontMetrics
from PySide6.QtWidgets import (
    QApplication, QFrame, QHBoxLayout, QLabel, QPlainTextEdit, QPushButton,
    QSizePolicy, QTabWidget, QVBoxLayout, QWidget,
)

from theme import DIM, FAINT, PANEL_FILL, font, GLOBAL_QSS
from widgets import DragArea, GlassWindow, PillButton, SegmentedControl, SlimSlider, ToggleSwitch, label
from mainwindow import clear_layout, fmt_duration


class QuickPanel(GlassWindow):
    def __init__(self, ctrl, mainwin):
        super().__init__(popup=True, width=540, height=964, radius=32, fill=PANEL_FILL, shadow_margin=28, shadow_alpha=70)
        self.ctrl = ctrl
        self.mainwin = mainwin
        self.setStyleSheet(GLOBAL_QSS)
        self.setWindowTitle("实时字幕快捷控制")
        self._rebuilding_history = False
        lay = QVBoxLayout()
        lay.setContentsMargins(28, 22, 28, 22)
        lay.setSpacing(16)
        self.body.addLayout(lay)

        # ---------- header ----------
        top = DragArea(); top.setFixedHeight(72)
        th = QHBoxLayout(top); th.setContentsMargins(4, 0, 0, 0); th.setSpacing(10)
        self.dot = QLabel("●"); self.dot.setFont(font(19))
        self.dot.setStyleSheet("color: #34c759; background: transparent;")
        th.addWidget(self.dot)
        title_col = QVBoxLayout(); title_col.setSpacing(4); title_col.setContentsMargins(0, 0, 0, 0)
        ttl = label("实时字幕", 25, QFont.Weight.Bold); ttl.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)
        title_col.addWidget(ttl)
        self.status_pill = QLabel("本机离线已就绪")
        self.status_pill.setFont(font(12, QFont.Weight.DemiBold))
        self.status_pill.setStyleSheet("background-color: rgba(255,255,255,150); color: rgba(60,60,67,220); border: 1px solid rgba(255,255,255,190); border-radius: 12px; padding: 4px 12px;")
        self.status_pill.setSizePolicy(QSizePolicy.Policy.Maximum, QSizePolicy.Policy.Fixed)
        title_col.addWidget(self.status_pill, 0, Qt.AlignmentFlag.AlignLeft)
        th.addLayout(title_col)
        th.addStretch(1)
        self.start_btn = QPushButton("▶  开始")
        self.start_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        self.start_btn.setFixedSize(156, 56)
        self.start_btn.setFont(font(20, QFont.Weight.Bold))
        self.start_btn.clicked.connect(self.ctrl.toggle_recording)
        th.addWidget(self.start_btn)
        lay.addWidget(top)

        # ---------- engine / display / toggles card ----------
        c1 = QFrame(); c1.setObjectName("Card")
        l1 = QVBoxLayout(c1); l1.setContentsMargins(22, 18, 22, 18); l1.setSpacing(11)
        l1.addWidget(label("精校引擎", 13, QFont.Weight.DemiBold, color=DIM))
        self.engine_seg = SegmentedControl([("amd", "Vulkan 高精度"), ("cpu", "CPU 双通道")],
                                           value=self.ctrl.settings.get("engine", "amd"), font_px=15)
        self.engine_seg.changed.connect(self.ctrl.set_engine)
        l1.addWidget(self.engine_seg)
        l1.addSpacing(8)
        row = QHBoxLayout(); row.setSpacing(12)
        row.addWidget(label("显示模式", 15, QFont.Weight.DemiBold))
        row.addStretch(1)
        self.display_seg = SegmentedControl([("short", "短字幕条"), ("long", "长文面板")],
                                            value=self.ctrl.settings.get("display_mode", "short"), font_px=13)
        self.display_seg.setFixedWidth(236); self.display_seg.setFixedHeight(41)
        self.display_seg.changed.connect(self.ctrl.set_display_mode)
        row.addWidget(self.display_seg)
        l1.addLayout(row)
        self.switch_passthrough = self._switch_row(l1, "字幕鼠标穿透", "click_through")
        self.switch_textlog = self._switch_row(l1, "实时写入文本日志（带时间戳）", "write_text_log")
        lay.addWidget(c1)

        # ---------- appearance card ----------
        c2 = QFrame(); c2.setObjectName("Card")
        l2 = QVBoxLayout(c2); l2.setContentsMargins(22, 18, 22, 16); l2.setSpacing(8)
        ah = QHBoxLayout()
        ah.addWidget(label("字幕外观", 13, QFont.Weight.DemiBold, color=DIM))
        ah.addStretch(1)
        preview = PillButton("预览悬浮窗", "Pill", min_h=34)
        preview.clicked.connect(self.ctrl.preview_overlay)
        ah.addWidget(preview)
        l2.addLayout(ah)
        self.size_slider, self.size_value = self._slider_row(l2, "字号", "font_size", 12, 32, int(self.ctrl.settings.get("font_size", 17)), " pt")
        self.size_slider.valueChanged.connect(self._on_size)
        self.opacity_slider, self.opacity_value = self._slider_row(l2, "背景不透明度", "opacity", 20, 100, int(self.ctrl.settings.get("opacity", 72)), "%")
        self.opacity_slider.valueChanged.connect(self._on_opacity)
        lay.addWidget(c2)

        # ---------- recent history card ----------
        c3 = QFrame(); c3.setObjectName("Card")
        self.recent_card = c3
        self.history_layout = QVBoxLayout(c3); self.history_layout.setContentsMargins(22, 18, 22, 18); self.history_layout.setSpacing(10)
        self.history_layout.addWidget(label("最近历史", 13, QFont.Weight.DemiBold, color=DIM))
        self.history_rows_host = QWidget(); self.history_rows_host.setStyleSheet("background: transparent;")
        self.history_rows = QVBoxLayout(self.history_rows_host); self.history_rows.setContentsMargins(0, 0, 0, 0); self.history_rows.setSpacing(9)
        self.history_layout.addWidget(self.history_rows_host)
        lay.addWidget(c3)

        lay.addStretch(1)

        # ---------- bottom actions ----------
        bottom = QHBoxLayout(); bottom.setSpacing(10)
        manage = PillButton("⚙  管理与设置", "Pill", min_h=46)
        manage.clicked.connect(self.open_main)
        logs = PillButton("▤  日志", "Pill", min_h=46)
        logs.clicked.connect(lambda: self.ctrl.open_logs_dialog(self))
        quitb = PillButton("退出", "Pill", min_h=46)
        quitb.clicked.connect(self.ctrl.quit_app)
        bottom.addWidget(manage); bottom.addWidget(logs); bottom.addStretch(1); bottom.addWidget(quitb)
        lay.addLayout(bottom)

        self.ctrl.state_changed.connect(self._refresh_state)
        self.ctrl.settings_changed.connect(self._sync_controls)
        self.ctrl.sessions_changed.connect(self.refresh_history)
        self._sync_controls()
        self._refresh_state()
        self.refresh_history()
        self._placed = False
        self._toast_widget = None

    def _switch_row(self, layout, text: str, key: str) -> ToggleSwitch:
        row = QHBoxLayout(); row.setContentsMargins(0, 3, 0, 3)
        lab = label(text, 15, QFont.Weight.DemiBold)
        row.addWidget(lab); row.addStretch(1)
        sw = ToggleSwitch(bool(self.ctrl.settings.get(key, False)))
        sw.toggled.connect(lambda val, k=key: self.ctrl.set_setting(k, val))
        row.addWidget(sw)
        layout.addLayout(row)
        return sw

    def _slider_row(self, layout, title: str, key: str, lo: int, hi: int, value: int, suffix: str):
        row = QHBoxLayout(); row.setContentsMargins(0, 3, 0, 0)
        row.addWidget(label(title, 15, QFont.Weight.DemiBold)); row.addStretch(1)
        val = label(f"{value}{suffix}", 13, color=DIM); row.addWidget(val)
        layout.addLayout(row)
        slider = SlimSlider(lo, hi, value)
        layout.addWidget(slider)
        return slider, val

    def _on_size(self, value: int):
        self.size_value.setText(f"{value} pt")
        self.ctrl.set_setting("font_size", int(value))

    def _on_opacity(self, value: int):
        self.opacity_value.setText(f"{value}%")
        self.ctrl.set_setting("opacity", int(value))

    def _sync_controls(self):
        s = self.ctrl.settings
        self.engine_seg.set_value_silent(s.get("engine", "amd"))
        self.display_seg.set_value_silent(s.get("display_mode", "short"))
        self.switch_passthrough.setChecked(bool(s.get("click_through", False)))
        self.switch_textlog.setChecked(bool(s.get("write_text_log", True)))
        for slider, value_label, key, suffix in (
            (self.size_slider, self.size_value, "font_size", " pt"),
            (self.opacity_slider, self.opacity_value, "opacity", "%"),
        ):
            slider.blockSignals(True)
            v = int(s.get(key, slider.value()))
            slider.setValue(v)
            value_label.setText(f"{v}{suffix}")
            slider.blockSignals(False)

    def _refresh_state(self):
        rec = self.ctrl.recording
        if rec:
            self.status_pill.setText("正在聆听…")
            self.dot.setStyleSheet("color: #ff453a; background: transparent;")
            self.start_btn.setText("■  停止")
            self.start_btn.setStyleSheet("QPushButton { background-color: #ff453a; color: white; border-radius: 28px; font-size: 19px; font-weight: 700; } QPushButton:hover { background-color: #ff5d53; }")
        elif self.ctrl.busy_saving:
            self.status_pill.setText("正在保存记录…")
            self.dot.setStyleSheet("color: #ff9f0a; background: transparent;")
            self.start_btn.setText("…")
            self.start_btn.setStyleSheet("QPushButton { background-color: rgba(120,120,128,150); color: white; border-radius: 28px; font-size: 19px; font-weight: 700; }")
            self.start_btn.setEnabled(False)
        else:
            self.status_pill.setText("本机离线已就绪")
            self.dot.setStyleSheet("color: #34c759; background: transparent;")
            self.start_btn.setText("▶  开始")
            self.start_btn.setStyleSheet("QPushButton { background-color: #0a84ff; color: white; border-radius: 28px; font-size: 20px; font-weight: 700; } QPushButton:hover { background-color: #1a91ff; }")
            self.start_btn.setEnabled(True)
        if self.isVisible():
            self._update_history_height()

    def refresh_history(self):
        sessions = self.ctrl.history.list_sessions()[:3]
        clear_layout(self.history_rows)
        if not sessions:
            tip = label("还没有录制记录", 14, color=FAINT)
            tip.setAlignment(Qt.AlignmentFlag.AlignCenter); tip.setMinimumHeight(52)
            self.history_rows.addWidget(tip)
        for sess in sessions:
            row = QHBoxLayout(); row.setSpacing(8)
            col = QVBoxLayout(); col.setSpacing(2)
            items = [i for i in sess.get("items", []) if str(i.get("text", "")).strip()]
            title = str(items[0].get("text", "（无文字）")).replace("\n", " ") if items else "（无文字）"
            t = label("", 15, QFont.Weight.Bold)
            t.setSizePolicy(QSizePolicy.Policy.Ignored, QSizePolicy.Policy.Fixed)
            t.setMinimumWidth(0)
            t.setText(QFontMetrics(t.font()).elidedText(title, Qt.TextElideMode.ElideRight, 244))
            col.addWidget(t)
            meta = f"{fmt_duration(sess.get('duration', 0))} · {len(items)} 句"
            col.addWidget(label(meta, 12, color=DIM))
            row.addLayout(col, 1)
            exp = PillButton("导出 Word", "Pill", min_h=36); exp.setFixedHeight(36)
            exp.clicked.connect(lambda checked=False, s=sess: self._export(s))
            row.addWidget(exp)
            holder = QWidget(); holder.setStyleSheet("background: transparent;"); holder.setLayout(row)
            holder.setMinimumHeight(48)
            self.history_rows.addWidget(holder)
        self._update_history_height()

    def _update_history_height(self):
        try:
            self.history_rows_host.adjustSize()
            self.recent_card.adjustSize()
        except Exception:
            pass

    def _export(self, session):
        try:
            path = self.ctrl.history.export_word(session)
            self.ctrl.toast.emit(f"已导出：{path.name}")
            self.ctrl.sessions_changed.emit()
        except Exception as exc:
            self.ctrl.toast.emit(f"导出失败：{exc}")

    def toast(self, text: str, error: bool = False):
        try:
            if self._toast_widget is not None:
                self._toast_widget.deleteLater()
            t = QLabel(text, self.surface)
            t.setFont(font(13, QFont.Weight.DemiBold))
            t.setStyleSheet(
                "background-color: rgba(44,44,48,232); color: white; border-radius: 16px; padding: 9px 20px;"
                if not error else
                "background-color: rgba(173,45,38,238); color: white; border-radius: 16px; padding: 9px 20px;"
            )
            t.adjustSize()
            t.move(max(16, (self.surface.width() - t.width()) // 2), self.surface.height() - t.height() - 22)
            t.show(); t.raise_()
            self._toast_widget = t
            QTimer.singleShot(2600, t.hide)
        except Exception:
            pass

    def open_main(self, page: str = "history"):
        if page == "terms": self.mainwin.set_page(1)
        elif page == "engines": self.mainwin.set_page(2)
        else: self.mainwin.set_page(0)
        self.mainwin.showNormal() if self.mainwin.isMinimized() else self.mainwin.show()
        self.mainwin.raise_(); self.mainwin.activateWindow()
        self.hide()

    def show_panel(self):
        self._sync_controls()
        self.refresh_history()
        self._refresh_state()
        screen = QApplication.primaryScreen().availableGeometry()
        self.adjustSize()
        h = max(self.sizeHint().height(), 964)
        w = 540
        self.resize(w, h)
        self.move(screen.center().x() - w // 2, max(screen.top() + 8, screen.bottom() - h - 8))
        self.show(); self.raise_(); self.activateWindow()

    def keyPressEvent(self, event):
        if event.key() == Qt.Key.Key_Escape:
            self.hide(); event.accept(); return
        super().keyPressEvent(event)

    def event(self, ev):
        from PySide6.QtCore import QEvent
        if ev.type() == QEvent.Type.WindowDeactivate and self.isVisible():
            # Like a macOS popover: clicking elsewhere dismisses it.
            QTimer.singleShot(160, self._maybe_hide_on_deactivate)
        return super().event(ev)

    def _maybe_hide_on_deactivate(self):
        if self.isVisible() and not self.isActiveWindow():
            self.hide()


class LogsDialog(GlassWindow):
    def __init__(self, ctrl, parent=None):
        super().__init__(popup=False, width=900, height=660, radius=28, fill=PANEL_FILL, shadow_margin=24, shadow_alpha=60)
        self.ctrl = ctrl
        self.setStyleSheet(GLOBAL_QSS)
        self.setWindowTitle("实时字幕 · 日志")
        lay = QVBoxLayout(); lay.setContentsMargins(26, 20, 26, 22); lay.setSpacing(12)
        self.body.addLayout(lay)
        head = QHBoxLayout()
        title = label("日志", 24, QFont.Weight.Bold); lay.addLayout(head)
        head.addWidget(title); head.addStretch(1)
        refresh_btn = PillButton("刷新", "Pill"); refresh_btn.clicked.connect(self.reload)
        folder_btn = PillButton("打开日志文件夹", "Pill"); folder_btn.clicked.connect(self._open_folder)
        close_btn = PillButton("关闭", "Pill"); close_btn.clicked.connect(self.close)
        head.addWidget(refresh_btn); head.addWidget(folder_btn); head.addWidget(close_btn)
        self.tabs = QTabWidget()
        self.tab_edits = []
        for name in ("程序日志", "Vulkan 适配层", "Whisper 服务", "识别耗时"):
            edit = QPlainTextEdit(); edit.setReadOnly(True); edit.setLineWrapMode(QPlainTextEdit.LineWrapMode.NoWrap)
            edit.setStyleSheet("font-family: Consolas, 'Cascadia Mono', monospace; font-size: 12px; background-color: rgba(255,255,255,130);")
            self.tabs.addTab(edit, name); self.tab_edits.append(edit)
        lay.addWidget(self.tabs, 1)
        self.reload()

    def _files(self):
        logs = self.ctrl.base / "logs"
        return [logs / "app.log", logs / "amd_bridge.log", logs / "amd_whisper_server.log", logs / "amd_metrics.jsonl"]

    def reload(self):
        for edit, path in zip(self.tab_edits, self._files()):
            try:
                if path.exists():
                    text = path.read_text(encoding="utf-8", errors="replace")
                    lines = text.splitlines()[-700:]
                    edit.setPlainText("\n".join(lines))
                    edit.moveCursor(edit.textCursor().MoveOperation.End)
                else:
                    edit.setPlainText("（此日志还不存在）")
            except Exception as exc:
                edit.setPlainText(f"无法读取 {path.name}: {exc}")

    def _open_folder(self):
        try:
            self.ctrl.base.joinpath("logs").mkdir(parents=True, exist_ok=True)
            os.startfile(str(self.ctrl.base / "logs"))
        except Exception as exc:
            self.ctrl.toast.emit(f"无法打开日志目录：{exc}")
