"""New light Apple-like main window: History / Terms / Engines pages."""
from __future__ import annotations


from PySide6.QtCore import QRectF, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QFont, QFontMetrics, QPainter, QPainterPath, QPen
from PySide6.QtWidgets import (
    QApplication, QFrame, QHBoxLayout, QLabel, QLineEdit,
    QDialog, QMessageBox, QScrollArea, QSizePolicy, QStackedWidget, QVBoxLayout,
    QWidget,
)

from theme import (
    ACCENT, ACCENT_DARK, CARD_FILL, CARD_SELECTED, DIM, FAINT, GREEN, TEXT, WINDOW_FILL, font, qss_rgba, GLOBAL_QSS,
)
from widgets import (
    DragArea, GlassWindow, NavButton, PillButton, WinControlButton, add_shadow, hline, label,
)

# theme doesn't export DANGER; keep semantic red local
DANGER = QColor("#c7382e")


def clear_layout(layout) -> None:
    while layout.count():
        item = layout.takeAt(0)
        w = item.widget()
        if w is not None:
            w.setParent(None)
            w.deleteLater()
        else:
            child = item.layout()
            if child is not None:
                clear_layout(child)


def fmt_duration(seconds: float) -> str:
    seconds = max(0, int(round(float(seconds or 0))))
    return f"{seconds // 60:02d}:{seconds % 60:02d}"


def iso_time(created: str) -> str:
    return str(created).replace(" ", "T", 1)


class ChatGlyph(QWidget):
    def __init__(self, size: int = 38, parent=None):
        super().__init__(parent)
        self.setFixedSize(size, size)

    def paintEvent(self, event):
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        w = self.width()
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(ACCENT)
        p.drawRoundedRect(QRectF(0, 0, w, w), w * 0.24, w * 0.24)
        p.setPen(QPen(QColor(255, 255, 255, 240), max(1.8, w * 0.06)))
        for i, frac in enumerate((0.31, 0.5, 0.69)):
            half = w * (0.26 if i < 2 else 0.16)
            p.drawLine(int(w * 0.26), int(w * frac), int(w * 0.26 + 2 * half), int(w * frac))
        # little speech-bubble tail
        path = QPainterPath()
        path.moveTo(w * 0.25, w * 0.76)
        path.lineTo(w * 0.19, w * 0.9)
        path.lineTo(w * 0.38, w * 0.77)
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(ACCENT)
        p.drawPath(path)
        p.end()


class DocGlyph(QWidget):
    def __init__(self, size: int = 58, parent=None):
        super().__init__(parent)
        self.setFixedSize(size, size)

    def paintEvent(self, event):
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        w, h = self.width(), self.height()
        pen = QPen(QColor(142, 142, 147, 185), max(2.0, w * 0.045))
        p.setPen(pen)
        p.setBrush(QColor(255, 255, 255, 45))
        path = QPainterPath()
        path.addRoundedRect(QRectF(w * 0.16, h * 0.08, w * 0.68, h * 0.84), 7, 7)
        p.drawPath(path)
        p.setPen(QPen(QColor(142, 142, 147, 190), max(1.5, w * 0.035)))
        for frac in (0.32, 0.47, 0.62, 0.77):
            p.drawLine(int(w * 0.29), int(h * frac), int(w * 0.70), int(h * frac))
        p.end()


class HistoryCard(QFrame):
    clicked = Signal(dict)

    def __init__(self, session: dict, selected: bool = False, parent=None):
        super().__init__(parent)
        self.session = session
        self.selected = selected
        self._hover = False
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
        self.setMinimumHeight(88)
        self.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
        self._apply_style()
        lay = QVBoxLayout(self)
        lay.setContentsMargins(19, 14, 19, 14)
        lay.setSpacing(7)
        items = [i for i in session.get("items", []) if str(i.get("text", "")).strip()]
        raw_title = str(items[0].get("text", "")).strip() if items else "（无文字内容）"
        raw_title = raw_title.replace("\n", " ")
        self.title_label = QLabel()
        self.title_label.setFont(font(16, QFont.Weight.Bold))
        self.title_label.setStyleSheet("background: transparent; color: #1c1c1e;")
        self.title_label.setSizePolicy(QSizePolicy.Policy.Ignored, QSizePolicy.Policy.Fixed)
        self.title_label.setMinimumWidth(0)
        self.title_label.setText(QFontMetrics(self.title_label.font()).elidedText(raw_title, Qt.TextElideMode.ElideRight, 312))
        lay.addWidget(self.title_label)
        meta = f"{iso_time(session.get('created', ''))} · {fmt_duration(session.get('duration', 0))} · {len(items)} 句"
        self.meta_label = QLabel(meta)
        self.meta_label.setFont(font(12))
        self.meta_label.setStyleSheet("background: transparent; color: rgba(108,108,112,235);")
        self.meta_label.setSizePolicy(QSizePolicy.Policy.Ignored, QSizePolicy.Policy.Fixed)
        lay.addWidget(self.meta_label)

    def _apply_style(self):
        if self.selected:
            bg = CARD_SELECTED
            border = QColor(126, 176, 248, 150)
        elif self._hover:
            bg = QColor(255, 255, 255, 220)
            border = QColor(255, 255, 255, 210)
        else:
            bg = CARD_FILL
            border = QColor(255, 255, 255, 165)
        self.setStyleSheet(
            f"HistoryCard {{ background-color: {qss_rgba(bg)}; border: 1px solid {qss_rgba(border)}; border-radius: 19px; }}"
        )

    def enterEvent(self, event):
        self._hover = True
        self._apply_style()

    def leaveEvent(self, event):
        self._hover = False
        self._apply_style()

    def mouseReleaseEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton:
            self.clicked.emit(self.session)


class HistoryPage(QWidget):
    def __init__(self, ctrl, mainwin, parent=None):
        super().__init__(parent)
        self.ctrl = ctrl
        self.mainwin = mainwin
        self.selected_id: str | None = None
        self.cards: list[HistoryCard] = []
        lay = QVBoxLayout(self)
        lay.setContentsMargins(0, 0, 0, 0)
        lay.setSpacing(18)

        header = QHBoxLayout()
        self.title = label("录制历史 (0)", 27, QFont.Weight.Bold)
        self.title.setObjectName("PageTitle")
        header.addWidget(self.title)
        header.addStretch(1)
        self.refresh_btn = PillButton("刷新", "Pill", min_h=34)
        self.refresh_btn.clicked.connect(self.refresh)
        header.addWidget(self.refresh_btn)
        lay.addLayout(header)

        body = QHBoxLayout()
        body.setSpacing(22)
        lay.addLayout(body, 1)

        self.left_scroll = QScrollArea()
        self.left_scroll.setWidgetResizable(True)
        self.left_scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.left_scroll.setFixedWidth(372)
        self.left_host = QWidget()
        self.left_host.setStyleSheet("background: transparent;")
        self.left_layout = QVBoxLayout(self.left_host)
        self.left_layout.setContentsMargins(0, 0, 5, 0)
        self.left_layout.setSpacing(12)
        self.left_scroll.setWidget(self.left_host)
        body.addWidget(self.left_scroll)

        self.detail_card = QFrame()
        self.detail_card.setObjectName("Card")
        self.detail_layout = QVBoxLayout(self.detail_card)
        self.detail_layout.setContentsMargins(30, 26, 30, 26)
        self.detail_layout.setSpacing(14)
        body.addWidget(self.detail_card, 1)
        self._show_empty_detail()
        self.ctrl.sessions_changed.connect(self.refresh)

    def refresh(self) -> None:
        sessions = self.ctrl.history.list_sessions()
        self.title.setText(f"录制历史 ({len(sessions)})")
        clear_layout(self.left_layout)
        self.cards = []
        if not sessions:
            empty = label("还没有录制记录\n点击快捷面板的「开始」后，字幕会实时出现在这里。", 14, color=DIM)
            empty.setAlignment(Qt.AlignmentFlag.AlignCenter)
            empty.setMinimumHeight(160)
            empty.setWordWrap(True)
            self.left_layout.addWidget(empty)
        for session in sessions:
            card = HistoryCard(session, selected=(session.get("id") == self.selected_id))
            card.clicked.connect(self.select)
            self.left_layout.addWidget(card)
            self.cards.append(card)
        self.left_layout.addStretch(1)
        valid_ids = {s.get("id") for s in sessions}
        if self.selected_id not in valid_ids:
            self.selected_id = None
            self._show_empty_detail()
        else:
            self._show_detail(next((s for s in sessions if s.get("id") == self.selected_id), None))

    def _clear_detail(self) -> None:
        clear_layout(self.detail_layout)

    def _show_empty_detail(self) -> None:
        self._clear_detail()
        self.detail_layout.addStretch(2)
        glyph_row = QHBoxLayout()
        glyph_row.addStretch(1)
        glyph_row.addWidget(DocGlyph(58))
        glyph_row.addStretch(1)
        self.detail_layout.addLayout(glyph_row)
        tip = label("在左侧选择一条历史记录以查看全文或导出 Word", 15, color=FAINT)
        tip.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.detail_layout.addWidget(tip)
        self.detail_layout.addStretch(3)

    def select(self, session: dict) -> None:
        self.selected_id = session.get("id")
        for card in self.cards:
            card.selected = card.session.get("id") == self.selected_id
            card._apply_style()
        self._show_detail(session)

    def _show_detail(self, session: dict | None) -> None:
        if not session:
            self._show_empty_detail()
            return
        self._clear_detail()
        items = session.get("items", [])
        top = QHBoxLayout()
        tblock = QVBoxLayout()
        tblock.setSpacing(3)
        title_txt = f"{iso_time(session.get('created', ''))}"
        t1 = label(title_txt, 20, QFont.Weight.Bold)
        tblock.addWidget(t1)
        t2 = label(f"{fmt_duration(session.get('duration', 0))} · {len(items)} 句 · 本地 Vulkan 加速", 12, color=DIM)
        tblock.addWidget(t2)
        top.addLayout(tblock)
        top.addStretch(1)
        self.detail_layout.addLayout(top)
        self.detail_layout.addWidget(hline(QColor(60, 60, 67, 24)))

        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        host = QWidget()
        host.setStyleSheet("background: transparent;")
        text_lay = QVBoxLayout(host)
        text_lay.setContentsMargins(0, 4, 4, 4)
        text_lay.setSpacing(18)
        for item in items:
            text = str(item.get("text", "")).strip()
            if not text:
                continue
            block = QVBoxLayout()
            block.setSpacing(5)
            ts = label("●  " + f"{fmt_duration(item.get('t', 0))}", 11, color=ACCENT_DARK)
            block.addWidget(ts)
            body = label(text, 17, color=TEXT)
            body.setWordWrap(True)
            body.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
            body.setStyleSheet("background: transparent; color: #1c1c1e; line-height: 150%;")
            block.addWidget(body)
            zh = str(item.get("zh", "")).strip()
            if zh:
                zlab = label(zh, 14, color=DIM)
                zlab.setWordWrap(True)
                block.addWidget(zlab)
            text_lay.addLayout(block)
        text_lay.addStretch(1)
        scroll.setWidget(host)
        self.detail_layout.addWidget(scroll, 1)

        actions = QHBoxLayout()
        actions.setSpacing(10)
        exp = PillButton("导出 Word", "BluePill", min_h=34)
        exp.clicked.connect(lambda: self._export(session))
        actions.addWidget(exp)
        copyb = PillButton("复制全文", "Pill", min_h=34)
        copyb.clicked.connect(lambda: self._copy(session))
        actions.addWidget(copyb)
        actions.addStretch(1)
        deleteb = PillButton("删除", "DangerPill", min_h=34)
        deleteb.clicked.connect(lambda: self._delete(session))
        actions.addWidget(deleteb)
        self.detail_layout.addLayout(actions)

    def _export(self, session: dict) -> None:
        try:
            path = self.ctrl.history.export_word(session)
            self.mainwin.toast(f"已导出：{path.name}")
            self.ctrl.sessions_changed.emit()
        except Exception as exc:
            self.mainwin.toast(f"导出失败：{exc}", error=True)

    def _copy(self, session: dict) -> None:
        text = "\n".join(str(i.get("text", "")) for i in session.get("items", []) if i.get("text"))
        QApplication.clipboard().setText(text)
        self.mainwin.toast("全文已复制到剪贴板")

    def _delete(self, session: dict) -> None:
        box = QMessageBox(self, QMessageBox.Icon.Question, "删除历史记录",
                          f"确定删除这条录制记录吗？\n{iso_time(session.get('created', ''))}",
                          QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.No)
        box.setDefaultButton(QMessageBox.StandardButton.No)
        if box.exec() == QMessageBox.StandardButton.Yes:
            self.ctrl.history.delete(session)
            self.selected_id = None
            self.ctrl.sessions_changed.emit()
            self.mainwin.toast("记录已删除")


class TermDialog(QDialog):
    def __init__(self, parent, wrong: str = "", right: str = ""):
        super().__init__(parent)
        self.setWindowFlags(Qt.WindowType.Dialog | Qt.WindowType.FramelessWindowHint)
        self.setAttribute(Qt.WidgetAttribute.WA_TranslucentBackground, True)
        self.setWindowModality(Qt.WindowModality.ApplicationModal)
        self.resize(470, 298)
        self.result_value: tuple[str, str] | None = None
        outer = QVBoxLayout(self)
        outer.setContentsMargins(28, 28, 28, 28)
        surface = QFrame()
        surface.setObjectName("GlassSurface")
        surface.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
        surface.setStyleSheet("#GlassSurface { background-color: rgba(243,243,247,247); border: 1px solid rgba(255,255,255,210); border-radius: 26px; }")
        add_shadow(surface, blur=40, y=7, alpha=70)
        outer.addWidget(surface)
        lay = QVBoxLayout(surface)
        lay.setContentsMargins(28, 24, 28, 24)
        lay.setSpacing(11)
        lay.addWidget(label("编辑术语", 21, QFont.Weight.Bold))
        lay.addWidget(label("识别字幕里出现左侧错词时，自动替换为右侧正确写法。", 12, color=DIM))
        lay.addWidget(label("错误写法", 12, QFont.Weight.DemiBold, color=DIM))
        self.wrong_edit = QLineEdit(wrong)
        self.wrong_edit.setPlaceholderText("例如：欧盆智能")
        lay.addWidget(self.wrong_edit)
        lay.addWidget(label("正确写法", 12, QFont.Weight.DemiBold, color=DIM))
        self.right_edit = QLineEdit(right)
        self.right_edit.setPlaceholderText("例如：OpenAI")
        lay.addWidget(self.right_edit)
        row = QHBoxLayout(); row.addStretch(1)
        cancel = PillButton("取消", "Pill")
        save = PillButton("保存", "BluePill")
        cancel.clicked.connect(self.reject)
        save.clicked.connect(self._accept)
        save.setDefault(True)
        row.addWidget(cancel); row.addWidget(save); lay.addLayout(row)
        self.wrong_edit.returnPressed.connect(self._accept)
        self.right_edit.returnPressed.connect(self._accept)
        if wrong:
            self.wrong_edit.setReadOnly(True)
            self.right_edit.setFocus()
        else:
            self.wrong_edit.setFocus()

    def _accept(self):
        w, r = self.wrong_edit.text().strip(), self.right_edit.text().strip()
        if not w or not r or w == r:
            self.wrong_edit.setFocus()
            return
        self.result_value = (w, r)
        self.accept()

    def reject(self):
        self.result_value = None
        super().reject()


class TermRow(QFrame):
    def __init__(self, wrong: str, right: str, parent=None):
        super().__init__(parent)
        self.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
        self.setStyleSheet("TermRow { background-color: rgba(250,250,252,170); border: 1px solid rgba(255,255,255,170); border-radius: 18px; }")
        self.setMinimumHeight(58)
        h = QHBoxLayout(self)
        h.setContentsMargins(20, 10, 14, 10); h.setSpacing(10)
        wl = label(wrong, 15, QFont.Weight.DemiBold, color=DANGER)
        wl.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        h.addWidget(wl)
        h.addWidget(label("→", 17, QFont.Weight.DemiBold, color=DIM))
        rl = label(right, 15, QFont.Weight.Bold, color=ACCENT_DARK)
        rl.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        h.addWidget(rl)
        h.addStretch(1)


class TermsPage(QWidget):
    def __init__(self, ctrl, mainwin, parent=None):
        super().__init__(parent)
        self.ctrl = ctrl
        self.mainwin = mainwin
        lay = QVBoxLayout(self)
        lay.setContentsMargins(0, 0, 0, 0); lay.setSpacing(10)
        header = QHBoxLayout()
        self.title = label("术语词典 (0)", 27, QFont.Weight.Bold)
        self.title.setObjectName("PageTitle")
        header.addWidget(self.title); header.addStretch(1)
        add_btn = PillButton("＋ 添加术语", "BluePill", min_h=36)
        add_btn.clicked.connect(self._add)
        header.addWidget(add_btn)
        lay.addLayout(header)
        lay.addWidget(label("把经常听错的词加入词典，字幕显示前会按条自动替换。词典保存在本机。", 13, color=DIM))
        lay.addSpacing(6)
        self.scroll = QScrollArea(); self.scroll.setWidgetResizable(True)
        self.scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.host = QWidget(); self.host.setStyleSheet("background: transparent;")
        self.rows = QVBoxLayout(self.host); self.rows.setContentsMargins(0, 2, 5, 2); self.rows.setSpacing(11)
        self.scroll.setWidget(self.host)
        lay.addWidget(self.scroll, 1)
        self.ctrl.settings_changed.connect(self.refresh)

    def refresh(self):
        pairs = dict(self.ctrl.settings.get("replace", {}))
        self.title.setText(f"术语词典 ({len(pairs)})")
        clear_layout(self.rows)
        if not pairs:
            holder = QFrame(); holder.setObjectName("Card"); holder.setMinimumHeight(190)
            hl = QVBoxLayout(holder)
            tip = label("还没有术语\n点击右上角「添加术语」，让常用专名、人名和缩写识别得更稳定。", 14, color=DIM)
            tip.setAlignment(Qt.AlignmentFlag.AlignCenter); tip.setWordWrap(True)
            hl.addWidget(tip)
            self.rows.addWidget(holder)
        for wrong, right in sorted(pairs.items(), key=lambda kv: kv[0]):
            row = TermRow(wrong, right)
            btnedit = PillButton("编辑", "Pill", min_h=28); btnedit.setFixedHeight(30)
            btndel = PillButton("删除", "DangerPill", min_h=28); btndel.setFixedHeight(30)
            btnedit.clicked.connect(lambda checked=False, w=wrong: self._edit(w))
            btndel.clicked.connect(lambda checked=False, w=wrong: self._delete(w))
            row.layout().addWidget(btnedit); row.layout().addWidget(btndel)
            self.rows.addWidget(row)
        self.rows.addStretch(1)

    def _run_dialog(self, wrong="", right=""):
        dlg = TermDialog(self.window(), wrong, right)
        dlg.move(self.window().frameGeometry().center() - dlg.rect().center())
        if dlg.exec() == QDialog.DialogCode.Accepted:
            return dlg.result_value
        return None

    def _add(self):
        result = self._run_dialog()
        if result:
            w, r = result
            if w in self.ctrl.settings.get("replace", {}):
                self.mainwin.toast("这个错词已经存在，请直接编辑它。", error=True)
                return
            self.ctrl.set_term(w, r)
            self.mainwin.toast("术语已添加")

    def _edit(self, wrong):
        right = self.ctrl.settings.get("replace", {}).get(wrong, "")
        result = self._run_dialog(wrong, right)
        if result:
            self.ctrl.set_term(result[0], result[1])
            self.mainwin.toast("术语已更新")

    def _delete(self, wrong):
        box = QMessageBox(self, QMessageBox.Icon.Question, "删除术语", f"确定删除这条术语吗？\n{wrong}", QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.No)
        box.setDefaultButton(QMessageBox.StandardButton.No)
        if box.exec() == QMessageBox.StandardButton.Yes:
            self.ctrl.remove_term(wrong)
            self.mainwin.toast("术语已删除")


class EngineChoice(QFrame):
    clicked = Signal(str)

    def __init__(self, key: str, title: str, subtitle: str, desc: str, active: bool, parent=None):
        super().__init__(parent)
        self.key = key
        self.active = active
        self._hover = False
        self.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setMinimumHeight(104)
        self._style()
        lay = QVBoxLayout(self); lay.setContentsMargins(22, 15, 18, 15); lay.setSpacing(4)
        top = QHBoxLayout(); top.setSpacing(8)
        dot = label("●", 13, color=(ACCENT if active else FAINT)); top.addWidget(dot)
        top.addWidget(label(title, 18, QFont.Weight.Bold))
        top.addStretch(1)
        if active:
            badge = QLabel("当前使用")
            badge.setFont(font(11, QFont.Weight.DemiBold))
            badge.setStyleSheet("background-color: rgba(60,60,67,42); color: rgba(60,60,67,215); border-radius: 10px; padding: 4px 9px;")
            top.addWidget(badge)
        lay.addLayout(top)
        lay.addWidget(label(subtitle, 12, color=DIM))
        lay.addWidget(label(desc, 12, color=FAINT))

    def _style(self):
        bg = QColor(224, 235, 250, 220) if self.active else (QColor(255,255,255,195) if self._hover else CARD_FILL)
        border = QColor(150, 190, 245, 150) if self.active else QColor(255,255,255,170)
        self.setStyleSheet(f"EngineChoice {{ background-color: {qss_rgba(bg)}; border: 1px solid {qss_rgba(border)}; border-radius: 19px; }}")

    def enterEvent(self, event):
        self._hover = True; self._style()

    def leaveEvent(self, event):
        self._hover = False; self._style()

    def mouseReleaseEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton:
            self.clicked.emit(self.key)


class EnginesPage(QWidget):
    def __init__(self, ctrl, mainwin, parent=None):
        super().__init__(parent)
        self.ctrl = ctrl
        self.mainwin = mainwin
        self._lay = QVBoxLayout(self)
        self._lay.setContentsMargins(0, 0, 0, 0); self._lay.setSpacing(16)
        self.ctrl.settings_changed.connect(self.refresh)
        self.ctrl.engine_status_changed.connect(self.refresh)

    def refresh(self):
        clear_layout(self._lay)
        header = QHBoxLayout()
        title = label("模型与引擎", 27, QFont.Weight.Bold); title.setObjectName("PageTitle")
        header.addWidget(title); header.addStretch(1)
        refresh_btn = PillButton("刷新状态", "Pill", min_h=34)
        refresh_btn.clicked.connect(self.ctrl.refresh_engine_status)
        header.addWidget(refresh_btn)
        self._lay.addLayout(header)
        self._lay.addWidget(label("模型首次安装后保存在本机，之后无需联网。切换引擎会在下次开始采集时生效。", 13, color=DIM))
        self._lay.addSpacing(4)
        cols = QHBoxLayout(); cols.setSpacing(22); self._lay.addLayout(cols, 1)
        current = self.ctrl.settings.get("engine", "amd")
        card = QFrame(); card.setObjectName("Card")
        cl = QVBoxLayout(card); cl.setContentsMargins(24, 22, 24, 22); cl.setSpacing(12)
        cl.addWidget(label("精校引擎", 16, QFont.Weight.Bold))
        cl.addWidget(label("下次开始采集生效", 12, color=FAINT))
        amd = EngineChoice("amd", "Vulkan 高精度", "本地 Vulkan 加速 · GPU 仅用于句末精校",
                           "whisper.cpp · Whisper large-v3-turbo · GGML Q8_0", current == "amd")
        cpu = EngineChoice("cpu", "CPU 双通道", "轻量零依赖，延迟约 0.5 秒",
                           "Paraformer 流式出字 + SenseVoice 句末精校", current == "cpu")
        amd.clicked.connect(self._pick); cpu.clicked.connect(self._pick)
        cl.addWidget(amd); cl.addWidget(cpu); cl.addStretch(1)
        cols.addWidget(card, 5)

        info = QFrame(); info.setObjectName("SolidCard")
        il = QVBoxLayout(info); il.setContentsMargins(24, 22, 24, 22); il.setSpacing(12)
        il.addWidget(label("模型与运行状态", 16, QFont.Weight.Bold))
        il.addWidget(label("模型保存在 models 目录，之后离线可用。", 12, color=FAINT))
        rows = [
            ("流式识别 · Paraformer", "226 MB"),
            ("精校 · SenseVoice", "228 MB"),
            ("Vulkan 精校 · Whisper-turbo Q8_0", "834 MB"),
        ]
        for name, val in rows:
            row = QHBoxLayout(); row.setSpacing(8)
            row.addWidget(label(name, 14, color=TEXT))
            row.addStretch(1)
            row.addWidget(label(val, 12, QFont.Weight.DemiBold, color=(GREEN if "MB" in val else FAINT)))
            il.addLayout(row)
        il.addWidget(hline(QColor(60, 60, 67, 24)))
        status = self.ctrl.get_engine_status_text()
        dot = label("●", 13, color=(GREEN if status["ok"] else QColor("#d27b22")))
        row = QHBoxLayout(); row.setSpacing(8); row.addWidget(dot)
        slabel = label(status["text"], 13, QFont.Weight.DemiBold, color=(QColor("#1f7a3d") if status["ok"] else DANGER))
        slabel.setWordWrap(True); row.addWidget(slabel, 1)
        il.addLayout(row)
        detail = label(status.get("detail", ""), 12, color=DIM); detail.setWordWrap(True); il.addWidget(detail)
        il.addStretch(1)
        cols.addWidget(info, 6)
        self._lay.addStretch(1)

    def _pick(self, key):
        if key == self.ctrl.settings.get("engine"):
            return
        self.ctrl.set_engine(key)
        self.mainwin.toast("引擎已切换，下次开始采集生效")


class MainWindow(GlassWindow):
    def __init__(self, ctrl):
        super().__init__(popup=False, width=1204, height=832, radius=32, fill=WINDOW_FILL, shadow_margin=26, shadow_alpha=46)
        self.ctrl = ctrl
        self._allow_close = False
        self.page_name = "history"
        self._toast_widget = None
        self.setStyleSheet(GLOBAL_QSS)
        self.setWindowTitle("实时字幕")

        row = QHBoxLayout()
        row.setContentsMargins(0, 0, 0, 0)
        row.setSpacing(0)
        self.body.addLayout(row)

        # ---------- Sidebar ----------
        side = QFrame(); side.setObjectName("Sidebar"); side.setFixedWidth(238)
        side.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
        sl = QVBoxLayout(side); sl.setContentsMargins(18, 26, 16, 20); sl.setSpacing(8)
        row.addWidget(side)

        head = DragArea(); head.setFixedHeight(52)
        hl = QHBoxLayout(head); hl.setContentsMargins(4, 0, 0, 0); hl.setSpacing(11)
        glyph = ChatGlyph(38); glyph.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)
        hl.addWidget(glyph)
        title = label("实时字幕", 19, QFont.Weight.Bold); title.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)
        hl.addWidget(title); hl.addStretch(1)
        sl.addWidget(head)
        sl.addSpacing(22)

        self.nav_group = QVBoxLayout(); self.nav_group.setSpacing(7)
        self.btn_history = NavButton("◷", "历史记录")
        self.btn_terms = NavButton("文", "术语词典")
        self.btn_engines = NavButton("⚙", "模型与引擎")
        for i, b in enumerate((self.btn_history, self.btn_terms, self.btn_engines)):
            b.clicked.connect(lambda checked=False, idx=i: self.set_page(idx))
            self.nav_group.addWidget(b)
        sl.addLayout(self.nav_group)
        sl.addStretch(1)
        self.side_status = label("●  Vulkan 高精度 已就绪", 12, QFont.Weight.DemiBold, color=QColor("#1f7a3d"))
        self.side_status.setContentsMargins(8, 0, 0, 0)
        sl.addWidget(self.side_status)
        sl.addSpacing(4)
        btn_log = PillButton("▤  打开文本日志", "Pill", min_h=38); btn_log.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
        btn_log.clicked.connect(self.ctrl.open_text_log)
        sl.addWidget(btn_log)
        btn_err = PillButton("◉  查看错误日志", "Pill", min_h=38); btn_err.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
        btn_err.clicked.connect(lambda: self.ctrl.open_logs_dialog(self))
        sl.addWidget(btn_err)

        # ---------- Content ----------
        self.stack = QStackedWidget(); self.stack.setStyleSheet("background: transparent;")
        self.stack.setContentsMargins(0, 0, 0, 0)
        wrap = QWidget(); wrap.setStyleSheet("background: transparent;")
        content_lay = QVBoxLayout(wrap)
        content_lay.setContentsMargins(38, 14, 30, 24); content_lay.setSpacing(0)
        caption_bar = DragArea(); caption_bar.setFixedHeight(30)
        caption_bar.setStyleSheet("background: transparent;")
        cb = QHBoxLayout(caption_bar); cb.setContentsMargins(0, 0, 0, 0); cb.setSpacing(1)
        cb.addStretch(1)
        self.btn_min = WinControlButton("min"); self.btn_max = WinControlButton("max"); self.btn_close = WinControlButton("close")
        self.btn_min.clicked.connect(self.showMinimized)
        self.btn_max.clicked.connect(self._toggle_max)
        self.btn_close.clicked.connect(self.hide_to_tray)
        for b in (self.btn_min, self.btn_max, self.btn_close): cb.addWidget(b)
        content_lay.addWidget(caption_bar)
        content_lay.addSpacing(3)
        content_lay.addWidget(self.stack, 1)
        row.addWidget(wrap, 1)

        self.history_page = HistoryPage(ctrl, self)
        self.terms_page = TermsPage(ctrl, self)
        self.engines_page = EnginesPage(ctrl, self)
        self.stack.addWidget(self.history_page); self.stack.addWidget(self.terms_page); self.stack.addWidget(self.engines_page)

        self.ctrl.settings_changed.connect(self._refresh_status)
        self.ctrl.engine_status_changed.connect(self._refresh_status)
        self._refresh_status()
        self.set_page(0)

        # Window position centered on the current screen.
        self._centered_once = False
    def showEvent(self, event):
        if not self._centered_once:
            self._centered_once = True
            screen = QApplication.primaryScreen().availableGeometry()
            self.move(screen.center() - self.rect().center())
        super().showEvent(event)
        self._refresh_status()

    def _toggle_max(self):
        if self.isMaximized():
            self.showNormal()
        else:
            self.showMaximized()

    def hide_to_tray(self):
        self.hide()
        if self.ctrl.tray is not None and getattr(self.ctrl, "tray_hinted", False) is False:
            self.ctrl.tray_hinted = True
            try:
                self.ctrl.tray.showMessage("实时字幕", "程序还在后台运行。点击托盘图标可打开快捷控制面板。", self.ctrl.tray.icon(), 3000)
            except Exception:
                pass

    def closeEvent(self, event):
        if self._allow_close:
            event.accept()
        else:
            event.ignore(); self.hide_to_tray()

    def set_page(self, idx: int):
        self.stack.setCurrentIndex(idx)
        for i, b in enumerate((self.btn_history, self.btn_terms, self.btn_engines)):
            b.setChecked(i == idx)
        self.page_name = ("history", "terms", "engines")[idx]
        if idx == 0:
            self.history_page.refresh()
        elif idx == 1:
            self.terms_page.refresh()
        else:
            self.ctrl.refresh_engine_status()

    def _refresh_status(self):
        status = self.ctrl.get_engine_status_text()
        name = "Vulkan 高精度" if self.ctrl.settings.get("engine") == "amd" else "CPU 双通道"
        ok = status["ok"] if self.ctrl.settings.get("engine") == "amd" else True
        self.side_status.setText(f"●  {name} {'已就绪' if ok else '不可用'}")
        self.side_status.setStyleSheet(f"color: {'#1f7a3d' if ok else '#c7382e'}; background: transparent; font-size: 12px; font-weight: 600;")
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
            t.move(max(20, (self.surface.width() - t.width()) // 2), self.surface.height() - t.height() - 26)
            t.show(); t.raise_()
            self._toast_widget = t
            QTimer.singleShot(2600, t.hide)
        except Exception:
            pass
