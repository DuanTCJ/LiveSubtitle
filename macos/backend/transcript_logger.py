from __future__ import annotations

import threading
from datetime import datetime
from pathlib import Path
from typing import Optional, TextIO


def _fmt_mmss(seconds: float) -> str:
    sec = max(0, int(round(seconds)))
    m, s = divmod(sec, 60)
    return f"{m:02d}:{s:02d}"


class TranscriptLogger:
    """Real-time line-by-line transcript logger with wall-clock and relative timestamps on every utterance break."""

    def __init__(self, data_dir: Path, enabled: bool = True) -> None:
        self.logs_dir = Path(data_dir) / "logs"
        self.logs_dir.mkdir(parents=True, exist_ok=True)
        self.enabled = enabled

        self._lock = threading.Lock()
        self._file: Optional[TextIO] = None
        self._current_path: Optional[Path] = None
        self._written_indices: set[int] = set()
        self._segment_count = 0

    @property
    def current_path(self) -> Optional[Path]:
        return self._current_path

    def set_enabled(self, enabled: bool) -> None:
        with self._lock:
            self.enabled = bool(enabled)

    def start_session(self, engine: str) -> Optional[Path]:
        with self._lock:
            self._close_locked()
            self._written_indices.clear()
            self._segment_count = 0
            if not self.enabled:
                self._current_path = None
                return None

            now = datetime.now()
            filename = f"LiveSubtitle_{now.strftime('%Y%m%d_%H%M%S')}.txt"
            path = self.logs_dir / filename
            self._file = path.open("a", encoding="utf-8", buffering=1)
            self._current_path = path

            header = (
                f"=== LiveSubtitle 开始录制 {now.strftime('%Y-%m-%d %H:%M:%S')} "
                f"(引擎: {engine}) ===\n"
            )
            self._file.write(header)
            self._file.flush()
            return path

    def log_utterance(
        self,
        idx: int,
        rel_seconds: float,
        text: str,
        stage: str = "final",
    ) -> None:
        cleaned = text.strip()
        if not cleaned:
            return
        with self._lock:
            if not self.enabled or self._file is None:
                return
            # Avoid duplicate lines for the same utterance index unless upgrading final -> refined
            if idx in self._written_indices and stage != "refined":
                return
            ts_wall = datetime.now().strftime("%H:%M:%S")
            ts_rel = _fmt_mmss(rel_seconds)
            if idx in self._written_indices and stage == "refined":
                line = f"[{ts_wall}] [{ts_rel}] (精校) {cleaned}\n"
            else:
                line = f"[{ts_wall}] [{ts_rel}] {cleaned}\n"
                self._written_indices.add(idx)
                self._segment_count += 1
            self._file.write(line)
            self._file.flush()

    def log_translation(self, idx: int, translation: str) -> None:
        cleaned = translation.strip()
        if not cleaned:
            return
        with self._lock:
            if not self.enabled or self._file is None:
                return
            self._file.write(f"    ↳ {cleaned}\n")
            self._file.flush()

    def end_session(self, duration: float) -> Optional[Path]:
        with self._lock:
            path = self._current_path
            if self._file is not None:
                now = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
                footer = (
                    f"=== 结束录制 {now} | 时长 {_fmt_mmss(duration)} | "
                    f"共 {self._segment_count} 句 ===\n"
                )
                self._file.write(footer)
                self._file.flush()
            self._close_locked()
            return path

    def _close_locked(self) -> None:
        if self._file is not None:
            try:
                self._file.close()
            except Exception:
                pass
            self._file = None
