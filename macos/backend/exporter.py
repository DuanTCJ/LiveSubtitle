from __future__ import annotations

from pathlib import Path
from typing import Any, Dict

from docx import Document
from docx.oxml.ns import qn
from docx.shared import Pt, RGBColor


def _fmt_mmss(seconds: float) -> str:
    sec = max(0, int(round(seconds)))
    m, s = divmod(sec, 60)
    return f"{m:02d}:{s:02d}"


def _set_run_font(run: Any, font_name: str = "PingFang SC", size_pt: float = 10.5) -> None:
    run.font.name = font_name
    run.font.size = Pt(size_pt)
    rpr = run._element.get_or_add_rPr()
    rfonts = rpr.find(qn("w:rFonts"))
    if rfonts is None:
        from docx.oxml import OxmlElement

        rfonts = OxmlElement("w:rFonts")
        rpr.append(rfonts)
    rfonts.set(qn("w:eastAsia"), font_name)
    rfonts.set(qn("w:ascii"), font_name)
    rfonts.set(qn("w:hAnsi"), font_name)


def export_session_docx(session: Dict[str, Any], exports_dir: Path) -> Path:
    """Export a recorded session dictionary to a formatted .docx document."""
    exports_dir = Path(exports_dir)
    exports_dir.mkdir(parents=True, exist_ok=True)

    session_id = str(session.get("id", "session"))
    title = str(session.get("title", "实时字幕记录"))
    created_at = str(session.get("created_at", ""))
    duration = float(session.get("duration", 0.0))
    engine = str(session.get("engine", ""))
    segments = session.get("segments", [])
    char_count = sum(len(str(s.get("text", ""))) for s in segments)

    doc = Document()

    normal_style = doc.styles["Normal"]
    normal_style.font.name = "PingFang SC"
    normal_style.font.size = Pt(10.5)

    h = doc.add_heading(level=1)
    h_run = h.add_run(title)
    _set_run_font(h_run, "PingFang SC", 16)

    meta = doc.add_paragraph()
    meta_text = (
        f"时间：{created_at}    时长：{_fmt_mmss(duration)}    "
        f"句数：{len(segments)}    字数：{char_count}    引擎：{engine}"
    )
    m_run = meta.add_run(meta_text)
    _set_run_font(m_run, "PingFang SC", 9.5)
    m_run.font.color.rgb = RGBColor(0x66, 0x66, 0x66)

    doc.add_paragraph()

    for seg in segments:
        t_str = _fmt_mmss(float(seg.get("t", 0.0)))
        text = str(seg.get("text", "")).strip()
        translation = str(seg.get("translation", "")).strip()
        if not text:
            continue

        p = doc.add_paragraph()
        p.paragraph_format.space_after = Pt(4)

        ts_run = p.add_run(f"[{t_str}] ")
        _set_run_font(ts_run, "PingFang SC", 9.5)
        ts_run.bold = True
        ts_run.font.color.rgb = RGBColor(0x44, 0x66, 0x99)

        txt_run = p.add_run(text)
        _set_run_font(txt_run, "PingFang SC", 11)

        if translation:
            tr_p = doc.add_paragraph()
            tr_p.paragraph_format.left_indent = Pt(18)
            tr_p.paragraph_format.space_after = Pt(8)
            tr_run = tr_p.add_run(translation)
            _set_run_font(tr_run, "PingFang SC", 10.5)
            tr_run.font.color.rgb = RGBColor(0x33, 0x33, 0x33)

    out_path = exports_dir / f"LiveSubtitle_{session_id}.docx"
    doc.save(str(out_path))
    return out_path
