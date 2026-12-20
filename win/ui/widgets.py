"""Custom Qt widgets that give the new Windows UI a light Apple-like finish."""
from __future__ import annotations

from typing import Iterable

from PySide6.QtCore import (
    Property, QEasingCurve, QPropertyAnimation, QRectF, Qt, Signal,
)
from PySide6.QtGui import QColor, QFont, QPainter, QPen
from PySide6.QtWidgets import (
    QAbstractButton, QButtonGroup, QFrame, QGraphicsDropShadowEffect,
    QHBoxLayout, QLabel, QPushButton, QSizePolicy, QSlider, QVBoxLayout, QWidget,
)

from theme import (
    ACCENT, CARD_FILL, font, qss_rgba,
)


def add_shadow(widget: QWidget, blur: int = 32, y: int = 5, alpha: int = 44) -> None:
    effect = QGraphicsDropShadowEffect(widget)
    effect.setBlurRadius(blur)
    effect.setOffset(0, y)
    effect.setColor(QColor(0, 0, 0, alpha))
    widget.setGraphicsEffect(effect)


class DragArea(QWidget):
    """Empty strip that lets the user drag a frameless window."""

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setCursor(Qt.CursorShape.OpenHandCursor)

    def mousePressEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton:
            handle = self.window().windowHandle()
            if handle is not None and hasattr(handle, "startSystemMove"):
                handle.startSystemMove()
                event.accept()
                return
        super().mousePressEvent(event)


class GlassWindow(QWidget):
    """Frameless top-level with a rounded translucent light surface."""

    def __init__(self, *, popup: bool = False, width: int = 1180, height: int = 780,
                 radius: int = 30, fill: QColor | None = None,
                 shadow_margin: int = 24, shadow_alpha: int = 46):
        super().__init__()
        flags = Qt.WindowType.FramelessWindowHint
        if popup:
            flags |= Qt.WindowType.Tool | Qt.WindowType.WindowStaysOnTopHint
        else:
            flags |= Qt.WindowType.Window
        self.setWindowFlags(flags)
        self.setAttribute(Qt.WidgetAttribute.WA_TranslucentBackground, True)
        self.setAttribute(Qt.WidgetAttribute.WA_NoSystemBackground, True)
        self._popup_mode = popup
        self._shadow_margin = shadow_margin
        self._radius = radius
        self._fill = fill or CARD_FILL
        self.setMinimumSize(width, height)
        self.resize(width, height)
        self.setStyleSheet("background: transparent;")
        outer = QVBoxLayout(self)
        outer.setContentsMargins(shadow_margin, shadow_margin, shadow_margin, shadow_margin)
        outer.setSpacing(0)
        self.surface = QFrame(self)
        self.surface.setObjectName("GlassSurface")
        self.surface.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
        self.surface.setStyleSheet(
            f"#GlassSurface {{ background-color: {qss_rgba(self._fill)}; "
            f"border: 1px solid rgba(255,255,255,175); border-radius: {radius}px; }}"
        )
        outer.addWidget(self.surface)
        if shadow_alpha > 0:
            add_shadow(self.surface, blur=42, y=8, alpha=shadow_alpha)
        self.body = QVBoxLayout(self.surface)
        self.body.setContentsMargins(0, 0, 0, 0)
        self.body.setSpacing(0)

    def set_fill(self, color: QColor) -> None:
        self._fill = color
        self.surface.setStyleSheet(
            f"#GlassSurface {{ background-color: {qss_rgba(color)}; "
            f"border: 1px solid rgba(255,255,255,175); border-radius: {self._radius}px; }}"
        )


class ToggleSwitch(QWidget):
    toggled = Signal(bool)

    def __init__(self, checked: bool = False, parent=None):
        super().__init__(parent)
        self._checked = bool(checked)
        self._offset = 1.0 if checked else 0.0
        self.setFixedSize(54, 32)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setAttribute(Qt.WidgetAttribute.WA_Hover, True)
        self._anim = QPropertyAnimation(self, b"offset", self)
        self._anim.setDuration(150)
        self._anim.setEasingCurve(QEasingCurve.Type.OutCubic)

    def isChecked(self) -> bool:
        return self._checked

    def _get_offset(self) -> float:
        return self._offset

    def _set_offset(self, value: float) -> None:
        self._offset = float(value)
        self.update()

    offset = Property(float, _get_offset, _set_offset)

    def setChecked(self, checked: bool) -> None:
        checked = bool(checked)
        if checked == self._checked:
            return
        self._checked = checked
        self._anim.stop()
        self._anim.setStartValue(self._offset)
        self._anim.setEndValue(1.0 if checked else 0.0)
        self._anim.start()

    def mouseReleaseEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton and self.rect().contains(event.position().toPoint()):
            self._checked = not self._checked
            self._anim.stop()
            self._anim.setStartValue(self._offset)
            self._anim.setEndValue(1.0 if self._checked else 0.0)
            self._anim.start()
            self.toggled.emit(self._checked)
            event.accept()
            return
        super().mouseReleaseEvent(event)

    def keyPressEvent(self, event):
        if event.key() in (Qt.Key.Key_Space, Qt.Key.Key_Return, Qt.Key.Key_Enter):
            self.setChecked(not self._checked)
            self.toggled.emit(self._checked)
            event.accept()
            return
        super().keyPressEvent(event)

    def paintEvent(self, event):
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        w, h = self.width(), self.height()
        track = QRectF(1, 2, w - 2, h - 4)
        off = QColor(120, 120, 128, 63)
        on = QColor(ACCENT.red(), ACCENT.green(), ACCENT.blue(), 235)
        t = max(0.0, min(1.0, self._offset))
        color = QColor(
            int(off.red() + (on.red() - off.red()) * t),
            int(off.green() + (on.green() - off.green()) * t),
            int(off.blue() + (on.blue() - off.blue()) * t),
            int(off.alpha() + (on.alpha() - off.alpha()) * t),
        )
        p.setPen(QPen(QColor(0, 0, 0, 20), 0.7))
        p.setBrush(color)
        p.drawRoundedRect(track, track.height() / 2, track.height() / 2)
        diameter = h - 6
        x = 3 + t * (w - diameter - 6)
        # small shadow then white knob
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(QColor(0, 0, 0, 36))
        p.drawEllipse(QRectF(x, 4.5, diameter, diameter))
        p.setBrush(QColor("#ffffff"))
        p.setPen(QPen(QColor(0, 0, 0, 18), 0.6))
        p.drawEllipse(QRectF(x, 3, diameter, diameter))
        p.end()


class SegmentedControl(QFrame):
    changed = Signal(str)

    def __init__(self, options: Iterable[tuple[str, str]], value: str | None = None,
                 font_px: int = 15, parent=None):
        super().__init__(parent)
        self.setObjectName("SegmentedTrack")
        self.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
        self.setStyleSheet(
            "#SegmentedTrack { background-color: rgba(120,120,128,42); "
            "border-radius: 13px; border: 1px solid rgba(255,255,255,90); }"
        )
        lay = QHBoxLayout(self)
        lay.setContentsMargins(3, 3, 3, 3)
        lay.setSpacing(2)
        self.group = QButtonGroup(self)
        self.group.setExclusive(True)
        self.buttons: dict[str, QPushButton] = {}
        self.value = value or (list(options)[0][0] if options else "")
        for key, text in options:
            btn = QPushButton(text)
            btn.setCheckable(True)
            btn.setCursor(Qt.CursorShape.PointingHandCursor)
            btn.setFont(font(font_px, QFont.Weight.DemiBold))
            btn.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
            btn.setMinimumHeight(36)
            btn.setStyleSheet(
                "QPushButton { color: rgba(40,40,45,230); background: transparent; "
                "border-radius: 10px; padding: 5px 16px; }"
                "QPushButton:checked { color: white; background-color: rgba(104,104,112,225); }"
                "QPushButton:hover:!checked { background-color: rgba(255,255,255,75); }"
            )
            btn.setChecked(key == self.value)
            btn.clicked.connect(lambda checked=False, k=key: self._clicked(k))
            self.group.addButton(btn)
            self.buttons[key] = btn
            lay.addWidget(btn, 1)
        self.setFixedHeight(46)

    def _clicked(self, key: str) -> None:
        if key == self.value:
            return
        self.value = key
        self.changed.emit(key)

    def set_value_silent(self, key: str) -> None:
        if key not in self.buttons or key == self.value:
            return
        self.value = key
        for k, b in self.buttons.items():
            b.setChecked(k == key)


class SlimSlider(QSlider):
    def __init__(self, minimum: int, maximum: int, value: int, parent=None):
        super().__init__(Qt.Orientation.Horizontal, parent)
        self.setRange(minimum, maximum)
        self.setValue(value)
        self.setFixedHeight(34)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setStyleSheet(
            "QSlider::groove:horizontal { height: 6px; background: rgba(120,120,128,64); border-radius: 3px; }"
            "QSlider::sub-page:horizontal { height: 6px; background: #0a84ff; border-radius: 3px; }"
            "QSlider::add-page:horizontal { height: 6px; background: rgba(120,120,128,64); border-radius: 3px; }"
            "QSlider::handle:horizontal { width: 24px; height: 24px; margin: -9px 0; "
            "border-radius: 12px; background: #ffffff; border: 1px solid rgba(0,0,0,34); }"
        )


class PillButton(QPushButton):
    def __init__(self, text: str, role: str = "Pill", parent=None, min_h: int = 34):
        super().__init__(text, parent)
        self.setObjectName(role)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setMinimumHeight(min_h)
        self.setSizePolicy(QSizePolicy.Policy.Maximum, QSizePolicy.Policy.Fixed)
        if role == "BluePill":
            # Explicit local style also covers QWidget.grab()/offscreen renders.
            self.setStyleSheet(
                "QPushButton { background-color: #0a84ff; border: none; border-radius: 17px; "
                "color: white; font-size: 13px; font-weight: 600; padding: 6px 15px; }"
                "QPushButton:hover { background-color: #1a91ff; }"
            )


class NavButton(QPushButton):
    def __init__(self, icon_text: str, text: str, parent=None):
        super().__init__(f"{icon_text}   {text}", parent)
        self.setCheckable(True)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setFont(font(15, QFont.Weight.DemiBold))
        self.setFixedHeight(44)
        self.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
        self.setStyleSheet(
            "QPushButton { text-align: left; padding: 10px 17px; border-radius: 15px; "
            "background: transparent; color: #35353a; font-weight: 600; }"
            "QPushButton:hover:!checked { background-color: rgba(255,255,255,70); }"
            "QPushButton:checked { background-color: rgba(170,204,250,200); color: #111116; }"
        )


class WinControlButton(QAbstractButton):
    """Windows-style caption control: minimize / maximize / close."""

    def __init__(self, kind: str, parent=None):
        super().__init__(parent)
        self.kind = kind
        self._hover = False
        self.setFixedSize(42, 30)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setFocusPolicy(Qt.FocusPolicy.NoFocus)
        self.setToolTip({"min": "最小化", "max": "最大化 / 还原", "close": "关闭到托盘"}[kind])
        self.setAttribute(Qt.WidgetAttribute.WA_Hover, True)

    def enterEvent(self, event):
        self._hover = True
        self.update()

    def leaveEvent(self, event):
        self._hover = False
        self.update()

    def paintEvent(self, event):
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        w, h = self.width(), self.height()
        if self._hover:
            if self.kind == "close":
                p.fillRect(self.rect(), QColor("#e81123"))
            else:
                p.setPen(Qt.PenStyle.NoPen)
                p.setBrush(QColor(0, 0, 0, 22))
                p.drawRoundedRect(QRectF(2, 2, w - 4, h - 4), 6, 6)
        color = QColor("#ffffff") if (self._hover and self.kind == "close") else QColor(28, 28, 30, 220)
        p.setPen(QPen(color, 1.35))
        p.setBrush(Qt.BrushStyle.NoBrush)
        cx, cy = w / 2.0, h / 2.0
        if self.kind == "min":
            p.drawLine(int(round(cx - 6.0)), int(round(cy)), int(round(cx + 6.0)), int(round(cy)))
        elif self.kind == "max":
            p.drawRoundedRect(QRectF(cx - 5.3, cy - 5.0, 10.6, 10.0), 1.2, 1.2)
        else:
            p.drawLine(int(cx - 5.5), int(cy - 5.5), int(cx + 5.5), int(cy + 5.5))
            p.drawLine(int(cx + 5.5), int(cy - 5.5), int(cx - 5.5), int(cy + 5.5))
        p.end()


def hline(color: QColor) -> QFrame:
    f = QFrame()
    f.setFixedHeight(1)
    f.setStyleSheet(f"background-color: {qss_rgba(color)}; border: none;")
    return f


def label(text: str, px: int = 14, weight: int = QFont.Weight.Normal,
          color: QColor | None = None, object_name: str | None = None) -> QLabel:
    lab = QLabel(text)
    lab.setFont(font(px, weight))
    if color is not None:
        lab.setStyleSheet(f"color: {qss_rgba(color)}; background: transparent;")
    if object_name:
        lab.setObjectName(object_name)
    return lab
