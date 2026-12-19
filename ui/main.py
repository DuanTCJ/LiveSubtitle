"""Entry point for LiveSubtitle Vulkan · new light Apple-like Windows UI."""
from __future__ import annotations

import ctypes
import os
import sys
import traceback
from pathlib import Path

from PySide6.QtCore import QAbstractNativeEventFilter, QTimer, Qt
from PySide6.QtGui import QAction, QColor, QFont, QIcon, QPainter, QPixmap
from PySide6.QtWidgets import QApplication, QMenu, QSystemTrayIcon

HERE = Path(__file__).resolve().parent


def _resolve_base() -> Path:
    env = os.environ.get("LIVESUBTITLE_AMD_BASE")
    if env:
        return Path(env)
    if getattr(sys, "frozen", False):
        return Path(sys.executable).resolve().parent
    # Source mode: reuse verified local development assets.
    candidates = [
        HERE.parent / "work" / "ui-dev",
        HERE.parent / "work" / "app-final-verify" / "实时字幕",
        HERE.parent / "dist" / "LiveSubtitle-Vulkan-Portable" / "实时字幕",
    ]
    for p in candidates:
        if (p / "models").exists() and (p / "amd_runtime").exists():
            return p
    return HERE.parent / "work" / "ui-dev"


BASE = _resolve_base()
os.environ["LIVESUBTITLE_AMD_BASE"] = str(BASE)
if getattr(sys, "frozen", False):
    RES = Path(getattr(sys, "_MEIPASS", str(Path(sys.executable).resolve().parent)))
    GPU_PATH = RES / "gpu_py"
    if not GPU_PATH.exists():
        GPU_PATH = BASE / "gpu_py"
else:
    GPU_PATH = BASE / "gpu_py"
if str(GPU_PATH) not in sys.path:
    sys.path.insert(0, str(GPU_PATH))
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

from backend import log_line  # noqa: E402
from controller import Controller  # noqa: E402
from mainwindow import MainWindow  # noqa: E402
from overlay import OverlayWindow  # noqa: E402
from popover import QuickPanel  # noqa: E402
from theme import GLOBAL_QSS, font  # noqa: E402


def _app_icon(base: Path) -> QIcon:
    for p in (base / "_internal" / "assets" / "livesubtitle.ico", base / "assets" / "livesubtitle.ico",
              base / "livesubtitle.ico"):
        if p.exists():
            ic = QIcon(str(p))
            if not ic.isNull():
                return ic
    pm = QPixmap(64, 64); pm.fill(Qt.GlobalColor.transparent)
    p = QPainter(pm); p.setRenderHint(QPainter.RenderHint.Antialiasing)
    p.setPen(Qt.PenStyle.NoPen); p.setBrush(QColor("#0a84ff")); p.drawRoundedRect(4, 4, 56, 56, 15, 15)
    p.setPen(QColor("white")); p.setFont(font(30, QFont.Weight.Bold)); p.drawText(pm.rect(), Qt.AlignmentFlag.AlignCenter, "字")
    p.end()
    return QIcon(pm)


class HotkeyManager(QAbstractNativeEventFilter):
    """Global hotkeys through Win32 RegisterHotKey + WM_HOTKEY native events.

    Unlike polling GetAsyncKeyState, this cannot miss a quick key chord.
    need_mods bits in bindings: 1=Ctrl, 2=Alt, 4=Shift.
    """

    WM_HOTKEY = 0x0312
    MOD_ALT = 0x0001
    MOD_CONTROL = 0x0002
    MOD_SHIFT = 0x0004
    MOD_NOREPEAT = 0x4000

    def __init__(self, receiver, bindings):
        super().__init__()
        self.receiver = receiver
        self.callbacks = {}
        self.user32 = ctypes.WinDLL("user32", use_last_error=True)
        self.user32.RegisterHotKey.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_uint, ctypes.c_uint]
        self.user32.RegisterHotKey.restype = ctypes.c_bool
        self.user32.UnregisterHotKey.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.hwnd = int(receiver.winId())
        for i, (vk, need, callback) in enumerate(bindings):
            mods = self.MOD_NOREPEAT
            if need & 1: mods |= self.MOD_CONTROL
            if need & 2: mods |= self.MOD_ALT
            if need & 4: mods |= self.MOD_SHIFT
            hid = 0x4C00 + i
            ok = self.user32.RegisterHotKey(self.hwnd, hid, mods, int(vk))
            if ok:
                self.callbacks[hid] = callback
            else:
                log_line(f"热键注册失败 hwnd={self.hwnd} id={hid} vk={vk} err={ctypes.get_last_error()}", "error")
        from PySide6.QtWidgets import QApplication as _QApp
        _QApp.instance().installNativeEventFilter(self)
        log_line(f"全局热键注册完成: {len(self.callbacks)}/{len(bindings)}", "ui")

    def nativeEventFilter(self, eventType, message):
        try:
            etype = bytes(eventType) if not isinstance(eventType, bytes) else eventType
            if etype in (b"windows_generic_MSG", b"windows_dispatcher_MSG"):
                from ctypes import wintypes
                msg = wintypes.MSG.from_address(int(message))
                if msg.message == self.WM_HOTKEY and int(msg.wParam) in self.callbacks:
                    cb = self.callbacks[int(msg.wParam)]
                    QTimer.singleShot(0, cb)
                    return True, 0
        except Exception:
            pass
        return False, 0


def main() -> int:
    try:
        ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID("LiveSubtitle.Vulkan.UI.V2")
    except Exception:
        pass
    app = QApplication(sys.argv)
    app.setQuitOnLastWindowClosed(False)
    app.setFont(font(14))
    app.setStyleSheet(GLOBAL_QSS)
    icon = _app_icon(BASE)
    app.setWindowIcon(icon)
    log_line("=" * 10 + " 新界面启动 " + "=" * 10, "ui")

    # Lightweight release: models are installed by the in-app first-run wizard.
    from model_setup import ensure_models_ui, models_ready
    if not models_ready(BASE):
        log_line("模型尚未安装，打开首次安装界面", "setup")
        if not ensure_models_ui(BASE):
            log_line("用户取消首次模型安装，程序退出", "setup")
            return 0
        log_line("本地模型安装完成，进入主界面", "setup")

    def excepthook(exc_type, exc, tb):
        msg = "".join(traceback.format_exception(exc_type, exc, tb))
        log_line("未捕获异常:\n" + msg, "error")
        if os.environ.get("LIVESUBTITLE_UI_DEBUG"):
            sys.__excepthook__(exc_type, exc, tb)
    sys.excepthook = excepthook

    ctrl = Controller(BASE, app)
    mainwin = MainWindow(ctrl)
    quick = QuickPanel(ctrl, mainwin)
    overlay = OverlayWindow(ctrl)
    ctrl.set_overlay(overlay)
    ctrl.state_changed.connect(ctrl._on_state_changed_overlay)
    ctrl.settings_changed.connect(ctrl._on_settings_changed_overlay)
    ctrl.segments_changed.connect(ctrl._refresh_overlay)

    def show_msg(msg: str):
        try:
            if mainwin.isVisible():
                mainwin.toast(msg)
            if quick.isVisible():
                quick.toast(msg)
        except Exception:
            pass
    ctrl.toast.connect(show_msg)

    def show_main():
        if mainwin.isMinimized():
            mainwin.showNormal()
        else:
            mainwin.show()
        mainwin.raise_()
        mainwin.activateWindow()

    # Tray icon & menu
    tray = QSystemTrayIcon(icon, app)
    tray.setToolTip("实时字幕 · Vulkan 版")
    menu = QMenu()
    act_quick = QAction("打开快捷控制面板", app); act_quick.triggered.connect(lambda: quick.show_panel())
    act_main = QAction("打开管理与设置", app); act_main.triggered.connect(show_main)
    act_toggle = QAction("开始 / 停止识别", app); act_toggle.triggered.connect(ctrl.toggle_recording)
    act_quit = QAction("退出", app); act_quit.triggered.connect(ctrl.quit_app)
    menu.addAction(act_quick); menu.addAction(act_main); menu.addSeparator(); menu.addAction(act_toggle); menu.addSeparator(); menu.addAction(act_quit)
    tray.setContextMenu(menu)

    def on_tray(reason):
        if reason in (QSystemTrayIcon.ActivationReason.Trigger, QSystemTrayIcon.ActivationReason.DoubleClick):
            if quick.isVisible():
                quick.hide()
            else:
                quick.show_panel()
    tray.activated.connect(on_tray)
    tray.show()
    ctrl.tray = tray

    # Hotkeys: ctrl+alt+shift + letter
    mods = 1 | 2 | 4
    def toggle_quick():
        if quick.isVisible(): quick.hide()
        else: quick.show_panel()

    def toggle_display():
        mode = "long" if ctrl.settings.get("display_mode", "short") == "short" else "short"
        ctrl.set_display_mode(mode)
        ctrl.toast.emit("显示模式：" + ("短字幕条" if mode == "short" else "长文面板"))

    def toggle_through():
        ctrl.set_setting("click_through", not bool(ctrl.settings.get("click_through", False)))
        ctrl.toast.emit("字幕鼠标穿透：" + ("开" if ctrl.settings.get("click_through") else "关"))

    def stop_and_hide():
        if ctrl.recording: ctrl.stop_recording()
        quick.hide(); mainwin.hide()

    bindings = [
        (ord("S"), mods, ctrl.toggle_recording),
        (ord("O"), mods, show_main),
        (ord("P"), mods, toggle_quick),
        (ord("L"), mods, toggle_display),
        (ord("M"), mods, toggle_through),
        (ord("Q"), mods, stop_and_hide),
        (ord("X"), mods, ctrl.quit_app),
    ]
    mainwin.hotkeys = HotkeyManager(mainwin, bindings)

    # Prewarm after the first paint; on source/dev runs without assets it fails gracefully.
    QTimer.singleShot(350, ctrl.prewarm)
    start_quick = "--main" not in sys.argv
    if start_quick:
        QTimer.singleShot(140, quick.show_panel)
    else:
        QTimer.singleShot(140, show_main)

    rc = app.exec()
    log_line("新界面退出", "ui")
    return rc


if __name__ == "__main__":
    raise SystemExit(main())
