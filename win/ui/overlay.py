"""Floating subtitle overlay in the new light translucent style."""
from __future__ import annotations

import ctypes

from PySide6.QtCore import QRect, QRectF, Qt
from PySide6.QtGui import QColor, QFont, QFontMetrics, QPainter, QPen
from PySide6.QtWidgets import QApplication, QLabel, QWidget

from theme import font


class OverlayWindow(QWidget):
    """Always-on-top frameless subtitle bubble (short bar or long text panel)."""

    def __init__(self, ctrl):
        super().__init__(None, Qt.WindowType.FramelessWindowHint | Qt.WindowType.Tool |
                         Qt.WindowType.WindowStaysOnTopHint | Qt.WindowType.WindowDoesNotAcceptFocus)
        self.ctrl = ctrl
        self.setAttribute(Qt.WidgetAttribute.WA_TranslucentBackground, True)
        self.setAttribute(Qt.WidgetAttribute.WA_ShowWithoutActivating, True)
        self.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)
        self.setWindowTitle("实时字幕悬浮窗")
        self._margin = 28
        self._drag_pos = None
        self._text = "正在聆听…"
        self.label = QLabel(self)
        self.label.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)
        self.label.setWordWrap(True)
        self.label.setTextInteractionFlags(Qt.TextInteractionFlag.NoTextInteraction)
        self.label.setAlignment(Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignVCenter)
        self.label.setStyleSheet("background: transparent; color: #1c1c1e;")
        self._apply_font()
        self._apply_click_through()

    def _apply_font(self):
        size = int(self.ctrl.settings.get("font_size", 17))
        self.label.setFont(font(size, QFont.Weight.DemiBold))

    def _apply_click_through(self):
        try:
            hwnd = int(self.winId())
            user32 = ctypes.windll.user32
            GWL_EXSTYLE = -20
            WS_EX_LAYERED = 0x00080000
            WS_EX_TRANSPARENT = 0x00000020
            WS_EX_TOOLWINDOW = 0x00000080
            WS_EX_NOACTIVATE = 0x08000000
            style = user32.GetWindowLongW(hwnd, GWL_EXSTYLE)
            style |= WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE
            if self.ctrl.settings.get("click_through", False):
                style |= WS_EX_TRANSPARENT
            else:
                style &= ~WS_EX_TRANSPARENT
            user32.SetWindowLongW(hwnd, GWL_EXSTYLE, style)
            self.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents,
                              bool(self.ctrl.settings.get("click_through", False)))
        except Exception:
            pass

    def apply_settings(self):
        self._apply_font()
        self._apply_click_through()
        if self.isVisible():
            self.reflow()

    def _display_lines(self):
        mode = self.ctrl.settings.get("display_mode", "short")
        if mode == "long":
            return self.ctrl.overlay_long_text()
        return self.ctrl.overlay_short_text()

    def set_text(self, text: str | None = None, reflow: bool = True):
        if text is not None:
            self._text = text or "正在聆听…"
        else:
            self._text = self._display_lines() or "正在聆听…"
        if reflow and self.isVisible():
            self.reflow()

    def reflow(self):
        mode = self.ctrl.settings.get("display_mode", "short")
        screen = QApplication.primaryScreen().availableGeometry()
        size = int(self.ctrl.settings.get("font_size", 17))
        if mode == "long":
            panel_w = min(520, max(420, int(screen.width() * 0.30)))
            panel_h = int(screen.height() * 0.58)
            self.label.setAlignment(Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignTop)
            text = self._text or "等待字幕…"
        else:
            panel_w = min(920, max(560, int(screen.width() * 0.42)))
            fm = QFontMetrics(font(size, QFont.Weight.DemiBold))
            text = self._text or "正在聆听…"
            max_chars = 120
            if len(text) > max_chars:
                text = "…" + text[-max_chars:]
            self.label.setAlignment(Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignVCenter)
            rect = fm.boundingRect(QRect(0, 0, panel_w - 78, 10000), int(Qt.TextFlag.TextWordWrap), text)
            panel_h = max(80, min(210, rect.height() + 48))
        total_w = panel_w + self._margin * 2
        total_h = panel_h + self._margin * 2
        if mode == "long":
            self.label.setGeometry(self._margin + 24, self._margin + 14, panel_w - 48, panel_h - 28)
        else:
            self.label.setGeometry(self._margin + 46, self._margin + 14, panel_w - 70, panel_h - 28)
        self.label.setText(text)
        self.resize(total_w, total_h)
        if mode == "long":
            x = screen.right() - total_w - 22
            y = screen.top() + int((screen.height() - total_h) * 0.32)
        else:
            x = screen.center().x() - total_w // 2
            y = screen.bottom() - total_h - 62
        self.move(x, y)
        self._apply_click_through()
        self.update()

    def paintEvent(self, event):
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        inner = QRectF(self.rect()).adjusted(self._margin, self._margin, -self._margin, -self._margin)
        radius = 26.0 if self.ctrl.settings.get("display_mode", "short") == "short" else 30.0
        # Soft multi-pass drop shadow; all drawn with per-pixel alpha on the
        # translucent top-level so the desktop remains faintly visible.
        p.setPen(Qt.PenStyle.NoPen)
        for i in range(12, 0, -1):
            grow = i * 1.25
            p.setBrush(QColor(0, 0, 0, int(3 + (12 - i) * 0.45)))
            p.drawRoundedRect(inner.adjusted(-grow, -grow + 3, grow, grow + 5), radius + grow, radius + grow)
        opacity = max(20, min(100, int(self.ctrl.settings.get("opacity", 72))))
        base = QColor(244, 245, 249, int(255 * opacity / 100.0))
        p.setBrush(base)
        p.setPen(QPen(QColor(255, 255, 255, 180), 1.2))
        p.drawRoundedRect(inner, radius, radius)
        # Small accent / recording dot in short mode.
        if self.ctrl.settings.get("display_mode", "short") == "short":
            dot = QRectF(inner.left() + 24, inner.center().y() - 3.5, 7, 7)
            p.setPen(Qt.PenStyle.NoPen)
            p.setBrush(QColor("#ff453a") if self.ctrl.recording else QColor("#8e8e93"))
            p.drawEllipse(dot)
        p.end()

    def mousePressEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton and not self.ctrl.settings.get("click_through", False):
            self._drag_pos = event.globalPosition().toPoint() - self.pos()
            event.accept(); return
        super().mousePressEvent(event)

    def mouseMoveEvent(self, event):
        if self._drag_pos is not None and event.buttons() & Qt.MouseButton.LeftButton:
            self.move(event.globalPosition().toPoint() - self._drag_pos)
            event.accept(); return
        super().mouseMoveEvent(event)

    def mouseReleaseEvent(self, event):
        self._drag_pos = None
        super().mouseReleaseEvent(event)
