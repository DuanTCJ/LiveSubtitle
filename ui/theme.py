"""Apple-like light glass theme constants and helpers for the new desktop UI."""
from __future__ import annotations

from PySide6.QtGui import QColor, QFont

# Solid colours for painted widgets.
TEXT = QColor("#1c1c1e")
TEXT_2 = QColor("#3a3a3c")
DIM = QColor("#6c6c70")
FAINT = QColor("#8e8e93")
ACCENT = QColor("#0a84ff")
ACCENT_DARK = QColor("#0066d6")
ACCENT_SOFT = QColor(10, 132, 255, 34)
GREEN = QColor("#34c759")
RED = QColor("#ff3b30")
YELLOW = QColor("#ffcc00")
WHITE = QColor("#ffffff")
BORDER = QColor(255, 255, 255, 120)

# Semi-transparent fills. Main windows use per-pixel alpha so the desktop
# colour subtly shows through even when there is no native Acrylic backdrop.
WINDOW_FILL = QColor(234, 235, 240, 246)
SIDEBAR_FILL = QColor(222, 224, 230, 238)
PANEL_FILL = QColor(236, 237, 242, 244)
CARD_FILL = QColor(250, 250, 252, 234)
CARD_SOLID = QColor(252, 252, 253, 244)
CARD_SELECTED = QColor(201, 224, 255, 244)
CARD_HOVER = QColor(255, 255, 255, 245)
FIELD_FILL = QColor(120, 120, 128, 30)
TRACK = QColor(120, 120, 128, 48)
TRACK_ON = QColor(10, 132, 255, 225)

FONT_FAMILY = "Microsoft YaHei UI"
FONT_LATIN = "Segoe UI"


def qss_rgba(c: QColor) -> str:
    return f"rgba({c.red()},{c.green()},{c.blue()},{c.alpha()})"


def font(px: int, weight: int = QFont.Weight.Normal) -> QFont:
    f = QFont(FONT_FAMILY)
    try:
        f.setFamilies([FONT_FAMILY, FONT_LATIN, "Segoe UI", "Arial"])
    except Exception:
        pass
    f.setPixelSize(px)
    f.setWeight(QFont.Weight(weight))
    return f


# QSS shared by all windows/dialogs. Kept light and airy.
GLOBAL_QSS = f"""
* {{
    color: {qss_rgba(TEXT)};
    font-family: "{FONT_FAMILY}", "{FONT_LATIN}", "Segoe UI";
    outline: 0;
}}
QToolTip {{
    background-color: rgba(44,44,48,235);
    color: white;
    border: 1px solid rgba(255,255,255,40);
    border-radius: 8px;
    padding: 6px 10px;
    font-size: 12px;
}}
QFrame#Card {{
    background-color: {qss_rgba(CARD_FILL)};
    border: 1px solid rgba(255,255,255,150);
    border-radius: 24px;
}}
QFrame#SolidCard {{
    background-color: {qss_rgba(CARD_SOLID)};
    border: 1px solid rgba(255,255,255,180);
    border-radius: 22px;
}}
QFrame#Sidebar {{
    background-color: {qss_rgba(SIDEBAR_FILL)};
    border: none;
    border-top-left-radius: 28px;
    border-bottom-left-radius: 28px;
}}
QLabel#PageTitle {{
    color: {qss_rgba(TEXT)};
    font-size: 27px;
    font-weight: 700;
}}
QLabel#SectionTitle {{
    color: {qss_rgba(DIM)};
    font-size: 13px;
    font-weight: 600;
}}
QLabel#Muted {{
    color: {qss_rgba(FAINT)};
    font-size: 12px;
}}
QLabel#SmallDim {{
    color: {qss_rgba(DIM)};
    font-size: 12px;
}}
QPushButton {{
    border: none;
    background: transparent;
    padding: 0px;
}}
QPushButton#Pill {{
    background-color: rgba(255,255,255,155);
    border: 1px solid rgba(255,255,255,190);
    border-radius: 18px;
    color: {qss_rgba(TEXT)};
    font-size: 14px;
    font-weight: 600;
    padding: 7px 16px;
}}
QPushButton#Pill:hover {{ background-color: rgba(255,255,255,220); }}
QPushButton#Pill:pressed {{ background-color: rgba(220,220,228,220); }}
QPushButton#Primary {{
    background-color: {qss_rgba(ACCENT)};
    border-radius: 26px;
    color: white;
    font-size: 19px;
    font-weight: 700;
    padding: 10px 24px;
}}
QPushButton#Primary:hover {{ background-color: #1a91ff; }}
QPushButton#Primary:pressed {{ background-color: {qss_rgba(ACCENT_DARK)}; }}
QPushButton#DangerPill {{
    background-color: rgba(255,59,48,28);
    border: 1px solid rgba(255,59,48,44);
    border-radius: 17px;
    color: #c72c23;
    font-size: 13px;
    font-weight: 600;
    padding: 6px 14px;
}}
QPushButton#DangerPill:hover {{ background-color: rgba(255,59,48,55); }}
QPushButton#BluePill {{
    background-color: #0a84ff;
    border-radius: 17px;
    color: white;
    font-size: 13px;
    font-weight: 600;
    padding: 6px 15px;
}}
QPushButton#BluePill:hover {{ background-color: #1a91ff; }}
QPushButton#Link {{
    color: {qss_rgba(ACCENT_DARK)};
    font-size: 13px;
    font-weight: 600;
    padding: 4px 6px;
}}
QPushButton#Link:hover {{ color: #0a6dcc; }}
QLineEdit, QTextEdit, QPlainTextEdit {{
    background-color: rgba(120,120,128,24);
    border: 1px solid rgba(255,255,255,150);
    border-radius: 13px;
    padding: 8px 12px;
    color: {qss_rgba(TEXT)};
    selection-background-color: rgba(10,132,255,115);
    font-size: 14px;
}}
QLineEdit:focus, QTextEdit:focus, QPlainTextEdit:focus {{
    border: 1px solid rgba(10,132,255,150);
    background-color: rgba(255,255,255,150);
}}
QScrollArea {{ background: transparent; border: none; }}
QScrollArea > QWidget > QWidget {{ background: transparent; }}
QScrollBar:vertical {{
    background: transparent; width: 7px; margin: 4px 0px 4px 0px;
}}
QScrollBar::handle:vertical {{
    background: rgba(60,60,67,65); border-radius: 3px; min-height: 30px;
}}
QScrollBar::handle:vertical:hover {{ background: rgba(60,60,67,110); }}
QScrollBar::add-line:vertical, QScrollBar::sub-line:vertical {{ height: 0px; }}
QScrollBar::add-page:vertical, QScrollBar::sub-page:vertical {{ background: transparent; }}
QScrollBar:horizontal {{ background: transparent; height: 7px; }}
QScrollBar::handle:horizontal {{ background: rgba(60,60,67,65); border-radius: 3px; min-width: 30px; }}
QScrollBar::add-line:horizontal, QScrollBar::sub-line:horizontal {{ width: 0px; }}
QTabBar::tab {{
    background: rgba(120,120,128,30); color: {qss_rgba(DIM)};
    border: none; border-radius: 10px; padding: 7px 16px; margin-right: 6px;
    font-weight: 600; font-size: 13px;
}}
QTabBar::tab:selected {{ background: rgba(255,255,255,210); color: {qss_rgba(TEXT)}; }}
QTabWidget::pane {{ border: none; background: transparent; }}
QComboBox {{
    background-color: rgba(255,255,255,170); border: 1px solid rgba(255,255,255,200);
    border-radius: 12px; padding: 7px 12px; font-size: 13px;
}}
QComboBox QAbstractItemView {{
    background-color: #f7f7fa; border: 1px solid rgba(60,60,67,40);
    selection-background-color: rgba(10,132,255,55); border-radius: 8px;
}}
QMessageBox {{ background-color: #f3f3f7; }}
"""
