"""Off-screen style preview and UI screenshot helper (source development only).

It renders the Qt windows with QWidget.grab(), composites the translucent result
over a soft synthetic desktop background, and writes PNGs under tests/screenshots.
No user desktop content is captured.
"""
from __future__ import annotations

import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT / "ui") not in sys.path:
    sys.path.insert(0, str(ROOT / "ui"))

from main import BASE  # noqa: E402  (sets env and gpu path too)

# For previews, allow overriding base before the env is re-read by widgets.
from PySide6.QtCore import QEventLoop, QTimer, Qt  # noqa: E402
from PySide6.QtGui import QColor, QImage, QLinearGradient, QPainter  # noqa: E402
from PySide6.QtWidgets import QApplication, QWidget  # noqa: E402

from controller import Controller  # noqa: E402
from mainwindow import MainWindow  # noqa: E402
from model_setup import ModelSetupWindow  # noqa: E402
from overlay import OverlayWindow  # noqa: E402
from popover import QuickPanel  # noqa: E402
from theme import GLOBAL_QSS, font  # noqa: E402


def wait(ms: int):
    loop = QEventLoop()
    QTimer.singleShot(ms, loop.quit)
    loop.exec()


def demo_history(base: Path):
    h = base / "history"
    h.mkdir(parents=True, exist_ok=True)
    demos = [
        ("20261217_103152", "2026-12-17 10:31:52", 60.0, [
            (0.0, "大家好，欢迎使用实时字幕。今天我们来测试本地语音识别引擎。"),
            (9.2, "人工智能技术正在快速发展，希望这段字幕能够准确、稳定地显示在屏幕上。"),
            (27.4, "系统会先显示快速字幕，然后由独立显卡完成句末精校。"),
            (42.0, "所有识别都在本机完成，不需要联网，也不需要云端服务。"),
        ]),
        ("20261217_101506", "2026-12-17 10:15:06", 41.0, [
            (0.0, "Good afternoon everyone. Welcome to the live subtitle test."),
            (8.5, "Artificial intelligence is changing the way we work and learn."),
            (21.0, "We need accurate captions for every sentence."),
        ]),
        ("20261217_095412", "2026-12-17 09:54:12", 33.0, [
            (0.0, "今天我们测试 Whisper large-v3-turbo 在 Vulkan 显卡上的本地识别效果。"),
            (12.0, "本地模型是 GGML Q8_0 格式，约 834 MB，存放在程序目录里。"),
        ]),
        ("20261217_093821", "2026-12-17 09:38:21", 18.0, [
            (0.0, "这是一条更早的测试记录，用来查看历史列表的滚动效果。"),
        ]),
    ]
    for sid, created, duration, rows in demos:
        items = [{"t": t, "text": text, "zh": ""} for t, text in rows]
        p = h / f"{sid}.json"
        if not p.exists():
            p.write_text(json.dumps({"id": sid, "created": created, "duration": duration,
                                     "chars": sum(len(r[1]) for r in rows), "segments": len(rows),
                                     "engine": "amd-vulkan", "docx": "", "items": items},
                                    ensure_ascii=False, indent=1), encoding="utf-8")


def composite(widget: QWidget, out: Path, pad: int = 32, bg_kind: str = "soft"):
    pm = widget.grab()
    w, h = pm.width(), pm.height()
    img = QImage(w + pad * 2, h + pad * 2, QImage.Format.Format_ARGB32_Premultiplied)
    img.fill(QColor(0, 0, 0, 0))
    pr = QPainter(img)
    pr.setRenderHint(QPainter.RenderHint.Antialiasing)
    gr = QLinearGradient(0, 0, img.width(), img.height())
    if bg_kind == "soft":
        gr.setColorAt(0, QColor("#d6e4f2")); gr.setColorAt(0.45, QColor("#e9e4ee")); gr.setColorAt(1, QColor("#d9e0e3"))
    else:
        gr.setColorAt(0, QColor("#d8e9ff")); gr.setColorAt(1, QColor("#f1dce8"))
    pr.fillRect(0, 0, img.width(), img.height(), gr)
    # soft decorative colour blobs so translucency can be judged
    pr.setPen(Qt.PenStyle.NoPen)
    pr.setBrush(QColor(90, 140, 250, 50)); pr.drawEllipse(-140, 150, 520, 420)
    pr.setBrush(QColor(240, 130, 170, 42)); pr.drawEllipse(img.width() - 280, -100, 520, 480)
    pr.setBrush(QColor(80, 190, 180, 40)); pr.drawEllipse(img.width() - 160, img.height() - 220, 360, 320)
    pr.drawPixmap(pad, pad, pm)
    pr.end()
    out.parent.mkdir(parents=True, exist_ok=True)
    img.save(str(out))


def main():
    base = BASE
    if len(sys.argv) > 1:
        base = Path(sys.argv[1])
        os.environ["LIVESUBTITLE_AMD_BASE"] = str(base)
    demo_history(base)
    app = QApplication(sys.argv[:1])
    app.setQuitOnLastWindowClosed(False)
    app.setFont(font(14)); app.setStyleSheet(GLOBAL_QSS)
    ctrl = Controller(base, app)
    mainwin = MainWindow(ctrl)
    quick = QuickPanel(ctrl, mainwin)
    overlay = OverlayWindow(ctrl)
    ctrl.set_overlay(overlay)
    ctrl.state_changed.connect(ctrl._on_state_changed_overlay)
    ctrl.settings_changed.connect(ctrl._on_settings_changed_overlay)
    ctrl.segments_changed.connect(ctrl._refresh_overlay)
    out = ROOT / "tests" / "screenshots"
    out.mkdir(parents=True, exist_ok=True)

    # Ensure settings / terms look realistic for preview only (not saved).
    ctrl.settings["replace"] = {"欧盆智能": "OpenAI", "微服务": "Whisper", "艾克赛尔": "Excel"}
    ctrl.settings["engine"] = "amd"
    ctrl.settings["display_mode"] = "short"
    ctrl.settings["write_text_log"] = True
    ctrl.settings["click_through"] = True
    ctrl.settings["font_size"] = 17
    ctrl.settings["opacity"] = 72

    # Main pages
    mainwin.show(); app.processEvents(); wait(800)
    mainwin.history_page.refresh(); app.processEvents()
    composite(mainwin, out / "ui_v2_history.png", pad=30, bg_kind="soft")
    sessions = ctrl.history.list_sessions()
    if sessions:
        mainwin.history_page.select(sessions[0]); app.processEvents(); wait(120)
        composite(mainwin, out / "ui_v2_history_selected.png", pad=30, bg_kind="soft")
    mainwin.set_page(1); app.processEvents(); wait(100)
    composite(mainwin, out / "ui_v2_terms.png", pad=30, bg_kind="soft")
    mainwin.set_page(2); app.processEvents(); wait(100)
    composite(mainwin, out / "ui_v2_engines.png", pad=30, bg_kind="soft")
    mainwin.hide(); app.processEvents()

    # Quick control panel
    quick.show(); quick.raise_(); app.processEvents(); wait(300)
    quick._sync_controls(); quick.refresh_history(); app.processEvents(); wait(200)
    composite(quick, out / "ui_v2_quick.png", pad=42, bg_kind="soft")
    quick.hide(); app.processEvents()

    # Overlay preview style (normal short bar)
    ctrl.recorder.segments = {0: "欢迎使用实时字幕，本机离线识别已就绪。"}
    ctrl.settings["display_mode"] = "short"; ctrl.settings["opacity"] = 72
    overlay._text = ctrl.overlay_short_text(); overlay.show(); overlay.reflow(); app.processEvents(); wait(250)
    composite(overlay, out / "ui_v2_overlay_short.png", pad=40, bg_kind="soft")
    overlay.hide()
    setup = ModelSetupWindow(base)
    setup.show(); setup.raise_(); app.processEvents(); wait(180)
    composite(setup, out / "ui_setup_window_full.png", pad=30, bg_kind="soft")
    setup.close(); app.processEvents()
    print("preview screenshots written to", out)
    # avoid atexit trying to stop a server that was never started in this process
    app.quit()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
