from __future__ import annotations

import json
import uuid
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List, Optional


class HistoryStore:
    """Persist recorded subtitle sessions as JSON files under <data_dir>/history/."""

    def __init__(self, data_dir: Path) -> None:
        self.history_dir = Path(data_dir) / "history"
        self.history_dir.mkdir(parents=True, exist_ok=True)

    def _path_for(self, session_id: str) -> Path:
        safe = "".join(ch for ch in session_id if ch.isalnum() or ch in ("-", "_"))
        return self.history_dir / f"{safe}.json"

    def save_session(
        self,
        segments: List[Dict[str, Any]],
        duration: float,
        engine: str,
        title: Optional[str] = None,
    ) -> Optional[Dict[str, Any]]:
        valid = [s for s in segments if str(s.get("text", "")).strip()]
        if not valid:
            return None

        now = datetime.now()
        session_id = f"{now.strftime('%Y%m%d_%H%M%S')}_{uuid.uuid4().hex[:6]}"
        first_line = str(valid[0].get("text", "")).strip()
        auto_title = title or (first_line[:36] + ("…" if len(first_line) > 36 else ""))

        record: Dict[str, Any] = {
            "id": session_id,
            "created_at": now.isoformat(timespec="seconds"),
            "title": auto_title,
            "duration": round(float(duration), 2),
            "engine": engine,
            "segment_count": len(valid),
            "char_count": sum(len(str(s.get("text", ""))) for s in valid),
            "docx_path": "",
            "segments": valid,
        }

        path = self._path_for(session_id)
        path.write_text(json.dumps(record, ensure_ascii=False, indent=2), encoding="utf-8")
        return record

    def list_sessions(self) -> List[Dict[str, Any]]:
        items: List[Dict[str, Any]] = []
        for path in sorted(self.history_dir.glob("*.json"), reverse=True):
            try:
                data = json.loads(path.read_text(encoding="utf-8"))
                items.append(
                    {
                        "id": data.get("id", path.stem),
                        "created_at": data.get("created_at", ""),
                        "title": data.get("title", path.stem),
                        "duration": data.get("duration", 0.0),
                        "engine": data.get("engine", ""),
                        "segment_count": data.get("segment_count", len(data.get("segments", []))),
                        "char_count": data.get("char_count", 0),
                        "docx_path": data.get("docx_path", ""),
                    }
                )
            except Exception:
                continue
        return items

    def get_session(self, session_id: str) -> Optional[Dict[str, Any]]:
        path = self._path_for(session_id)
        if not path.exists():
            return None
        return json.loads(path.read_text(encoding="utf-8"))

    def update_docx_path(self, session_id: str, docx_path: str) -> None:
        record = self.get_session(session_id)
        if record is None:
            return
        record["docx_path"] = docx_path
        self._path_for(session_id).write_text(
            json.dumps(record, ensure_ascii=False, indent=2),
            encoding="utf-8",
        )

    def delete_session(self, session_id: str) -> bool:
        path = self._path_for(session_id)
        if path.exists():
            path.unlink()
            return True
        return False

    def delete_sessions(self, session_ids: List[str]) -> int:
        deleted = 0
        for session_id in session_ids:
            if self.delete_session(str(session_id)):
                deleted += 1
        return deleted

    def delete_all_sessions(self) -> int:
        deleted = 0
        for path in list(self.history_dir.glob("*.json")):
            try:
                path.unlink()
                deleted += 1
            except OSError:
                continue
        return deleted
