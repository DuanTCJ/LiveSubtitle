from __future__ import annotations

import logging
import queue
import re
import threading
import time
import traceback
from dataclasses import dataclass
from typing import Any, Callable, Dict, List, Optional

import numpy as np

from engines import RefineMLXWhisper
from model_manager import ModelManager

logger = logging.getLogger("LiveSubtitle")


EventCallback = Callable[[Dict[str, Any]], None]


def apply_replacements(text: str, replace_map: Dict[str, str]) -> str:
    """Apply user glossary/correction replacements (longest key first)."""
    if not text or not replace_map:
        return text
    out = text
    for src in sorted(replace_map.keys(), key=len, reverse=True):
        dst = replace_map[src]
        if not src:
            continue
        if all(ord(c) < 128 for c in src):
            pattern = re.compile(re.escape(src), re.IGNORECASE)
            out = pattern.sub(lambda _: dst, out)
        else:
            out = out.replace(src, dst)
    return out


@dataclass
class SegmentRecord:
    idx: int
    t: float
    text: str
    translation: str = ""


@dataclass
class _RefineJob:
    session_id: str
    idx: int
    t: float
    audio: np.ndarray
    preload_only: bool = False


class ASRPipeline:
    """Hybrid ASR pipeline: Apple SpeechAnalyzer (Swift ANE) + MLX Whisper 8-bit refinement."""

    SAMPLE_RATE = 16000

    def __init__(
        self,
        model_manager: ModelManager,
        emit: EventCallback,
        config: Optional[Dict[str, Any]] = None,
        transcript_logger: Optional[Any] = None,
    ) -> None:
        self.model_manager = model_manager
        self.emit = emit
        self.transcript_logger = transcript_logger
        self.config: Dict[str, Any] = config or {}

        self._lock = threading.Lock()
        self._recording = False
        self._engine_name = "mlx-whisper"
        self._translate_enabled = False
        self._refine_ready = False

        self._speech_th = 0.008
        self._silence_sec = 0.65
        self._max_seg_sec = 8.0
        self._replace_map: Dict[str, str] = {}
        self._language = "auto"

        self._refiner: Optional[RefineMLXWhisper] = None
        self._rjobs: queue.Queue[Optional[_RefineJob]] = queue.Queue()
        self._refine_thread: Optional[threading.Thread] = None
        self._stop_worker = threading.Event()

        # Per-session runtime state
        self._duration = 0.0
        self._session_start_mono = 0.0
        self._seg_idx = 0
        self._seg_start_t = 0.0
        self._in_speech = False
        self._silence_acc = 0.0
        self._seg_chunks: List[np.ndarray] = []
        self._seg_samples = 0
        self.session_id = ""
        self._accept_refinements = False
        self._segments: Dict[int, SegmentRecord] = {}

        self.apply_config(self.config)

    @property
    def is_recording(self) -> bool:
        return self._recording

    @property
    def engine_name(self) -> str:
        return self._engine_name

    @property
    def refine_ready(self) -> bool:
        return self._refine_ready

    def apply_config(self, cfg: Dict[str, Any]) -> None:
        self.config = cfg
        asr = cfg.get("asr", {}) if isinstance(cfg, dict) else {}
        tr = cfg.get("translate", {}) if isinstance(cfg, dict) else {}
        net = cfg.get("network", {}) if isinstance(cfg, dict) else {}
        log_cfg = cfg.get("logging", {}) if isinstance(cfg, dict) else {}

        if self.transcript_logger is not None and "enabled" in log_cfg:
            self.transcript_logger.set_enabled(bool(log_cfg.get("enabled", True)))

        if net.get("hf_endpoint") is not None:
            self.model_manager.set_hf_endpoint(str(net.get("hf_endpoint", "")))
        if asr.get("mlx_whisper_repo"):
            self.model_manager.set_repo_override("mlx_whisper", str(asr["mlx_whisper_repo"]))

        with self._lock:
            if asr.get("engine"):
                eng = str(asr["engine"])
                self._engine_name = "mlx-whisper" if eng == "mlx-whisper" else "apple-speech"
            self._refine_ready = (
                True if self._engine_name == "apple-speech" else (self._refiner is not None)
            )
            self._speech_th = float(asr.get("speech_th", self._speech_th))
            self._silence_sec = float(asr.get("silence", self._silence_sec))
            self._max_seg_sec = float(asr.get("max_seg", self._max_seg_sec))
            if asr.get("language"):
                self._language = str(asr["language"])
            if self._refiner is not None:
                self._refiner.set_language(self._language)
            replace = asr.get("replace")
            if isinstance(replace, dict):
                self._replace_map = {str(k): str(v) for k, v in replace.items()}
            self._translate_enabled = bool(tr.get("enabled", self._translate_enabled))

    def release_model(self, key: str) -> None:
        if self.session_id:
            return
        if key == "mlx_whisper":
            self._refiner = None
            self._refine_ready = False

    def _load_whisper(self) -> Optional[RefineMLXWhisper]:
        if self._refiner is not None:
            self._refiner.set_language(self._language)
            self._refine_ready = True
            return self._refiner

        try:
            if not self.model_manager.is_ready("mlx_whisper"):
                raise FileNotFoundError("未下载 Whisper 模型，请到「管理与设置 → 模型与引擎」下载")
            ref = RefineMLXWhisper(
                self.model_manager.model_path("mlx_whisper"),
                language=self._language,
            )
            ref.warm_up()
            self._refiner = ref
            self._refine_ready = True
            return ref
        except Exception as exc:
            logger.error("Whisper load failed: %s\n%s", exc, traceback.format_exc())
            self.emit({"type": "error", "message": f"Whisper 加载失败: {exc}"})
            self._refine_ready = False
            return None

    def _start_refine_worker(self) -> None:
        if self._refine_thread is not None and self._refine_thread.is_alive():
            return
        self._stop_worker.clear()
        self._refine_thread = threading.Thread(
            target=self._refine_loop,
            name="LiveSubtitle-Refiner",
            daemon=True,
        )
        self._refine_thread.start()

    def _refine_loop(self) -> None:
        while not self._stop_worker.is_set():
            try:
                job = self._rjobs.get(timeout=0.2)
            except queue.Empty:
                continue
            if job is None:
                self._rjobs.task_done()
                break

            try:
                if job.session_id != self.session_id or not self._accept_refinements:
                    continue
                if job.preload_only:
                    self._load_whisper()
                    self.emit(
                        {
                            "type": "state",
                            "recording": self._recording,
                            "engine": self._engine_name,
                            "refine_ready": self._refine_ready,
                        }
                    )
                    continue

                t0 = time.perf_counter()
                try:
                    refiner = self._load_whisper()
                    raw = refiner.transcribe(job.audio) if refiner else ""
                except Exception as exc:
                    logger.exception("Whisper transcribe failed")
                    self.emit({"type": "error", "message": f"Whisper 识别失败: {exc}"})
                    raw = ""

                cleaned = apply_replacements(raw or "", self._replace_map).strip()
                with self._lock:
                    if job.session_id != self.session_id or not self._accept_refinements:
                        continue
                    if not cleaned:
                        continue
                    seg = SegmentRecord(idx=job.idx, t=job.t, text=cleaned)
                    self._segments[job.idx] = seg
                    self.emit({
                        "type": "refined",
                        "idx": job.idx,
                        "t": job.t,
                        "text": cleaned,
                        "session_id": job.session_id,
                        "elapsed_ms": round((time.perf_counter() - t0) * 1000, 1),
                    })
                    self._publish_text(seg, refined=True)
            except Exception as exc:
                logger.exception("Failed to publish segment")
                self.emit({"type": "error", "message": f"字幕处理失败: {exc}"})
            finally:
                self._rjobs.task_done()

    def _publish_text(self, seg: SegmentRecord, refined: bool) -> None:
        if not seg.text:
            return
        if self._translate_enabled:
            self.emit({
                "type": "translate_apple",
                "idx": seg.idx,
                "text": seg.text,
                "session_id": self.session_id,
            })
        if self.transcript_logger is not None:
            self.transcript_logger.log_utterance(
                seg.idx, seg.t, seg.text, stage="refined" if refined else "final"
            )

    def start(
        self,
        session_id: str,
        engine: Optional[str] = None,
        translate: Optional[bool] = None,
    ) -> None:
        with self._lock:
            if self.session_id or not session_id:
                raise ValueError("录制会话尚未结束或编号无效")
            if engine:
                self._engine_name = "mlx-whisper" if engine == "mlx-whisper" else "apple-speech"
            if translate is not None:
                self._translate_enabled = bool(translate)

            self._segments.clear()
            self._seg_idx = 0
            self._seg_start_t = 0.0
            self._in_speech = False
            self._silence_acc = 0.0
            self._seg_chunks.clear()
            self._seg_samples = 0
            self.session_id = session_id
            self._accept_refinements = True
            self._duration = 0.0
            self._session_start_mono = time.monotonic()

        if self._engine_name == "apple-speech":
            self._recording = True
            self._refine_ready = True
            if self.transcript_logger is not None:
                log_path = self.transcript_logger.start_session(self._engine_name)
                if log_path is not None:
                    self.emit({"type": "log_file", "path": str(log_path)})
            self.emit(
                {
                    "type": "state",
                    "recording": True,
                    "engine": self._engine_name,
                    "refine_ready": True,
                }
            )
            return

        self._start_refine_worker()
        self._recording = True

        if self.transcript_logger is not None:
            log_path = self.transcript_logger.start_session(self._engine_name)
            if log_path is not None:
                self.emit({"type": "log_file", "path": str(log_path)})

        # Preload Whisper strictly on the single LiveSubtitle-Refiner worker thread
        self._rjobs.put(
            _RefineJob(
                session_id=self.session_id,
                idx=0,
                t=0.0,
                audio=np.zeros(0, dtype=np.float32),
                preload_only=True,
            )
        )

        self.emit(
            {
                "type": "state",
                "recording": True,
                "engine": self._engine_name,
                "refine_ready": self._refine_ready,
            }
        )

    def record_external_segment(self, session_id: str, idx: int, t: float, text: str) -> str:
        cleaned = apply_replacements(text.strip(), self._replace_map).strip()
        if not cleaned:
            return ""
        with self._lock:
            if session_id != self.session_id:
                return ""
            seg = SegmentRecord(idx=idx, t=round(float(t), 2), text=cleaned)
            self._segments[idx] = seg
            self._publish_text(seg, refined=True)
        return cleaned

    def record_external_translation(self, session_id: str, idx: int, translation: str) -> None:
        cleaned = translation.strip()
        if not cleaned:
            return
        with self._lock:
            if session_id != self.session_id or idx not in self._segments:
                return
            self._segments[idx].translation = cleaned
        if self.transcript_logger is not None:
            self.transcript_logger.log_translation(idx, cleaned)

    def feed_pcm(self, pcm_bytes: bytes) -> None:
        if not self._recording or self._engine_name != "mlx-whisper" or not pcm_bytes:
            return
        usable = len(pcm_bytes) - (len(pcm_bytes) % 4)
        if usable <= 0:
            return
        samples = np.frombuffer(pcm_bytes[:usable], dtype="<f4")
        self.feed_samples(samples)

    def feed_samples(self, samples: np.ndarray) -> None:
        if not self._recording or samples.size == 0:
            return
        if samples.dtype != np.float32:
            samples = samples.astype(np.float32, copy=False)

        chunk_dur = samples.size / float(self.SAMPLE_RATE)
        rms = float(np.sqrt(np.mean(samples * samples)))
        now_rel = max(0.0, time.monotonic() - self._session_start_mono)

        is_voice = rms >= self._speech_th

        if is_voice:
            if not self._in_speech:
                self._in_speech = True
                self._seg_start_t = now_rel
                self._seg_idx += 1
                self._seg_chunks = []
                self._seg_samples = 0
            self._silence_acc = 0.0
        elif self._in_speech:
            self._silence_acc += chunk_dur

        if not self._in_speech:
            return

        self._seg_chunks.append(samples.copy())
        self._seg_samples += samples.size
        seg_dur = self._seg_samples / float(self.SAMPLE_RATE)

        should_commit = (
            (self._silence_acc >= self._silence_sec and seg_dur >= 0.25)
            or (seg_dur >= self._max_seg_sec)
        )

        if should_commit:
            self._commit_current_segment()

    def _commit_current_segment(self) -> None:
        if not self._in_speech:
            return

        audio = (
            np.concatenate(self._seg_chunks)
            if self._seg_chunks
            else np.zeros(0, dtype=np.float32)
        )
        idx = self._seg_idx
        t_start = round(self._seg_start_t, 2)

        self._in_speech = False
        self._silence_acc = 0.0
        self._seg_chunks = []
        self._seg_samples = 0

        dur = audio.size / float(self.SAMPLE_RATE)
        if dur < 0.15:
            return

        with self._lock:
            self._segments[idx] = SegmentRecord(idx=idx, t=t_start, text="")

        self._rjobs.put(
            _RefineJob(session_id=self.session_id, idx=idx, t=t_start, audio=audio)
        )

    def drain(self) -> None:
        """Stop accepting audio and finish queued Whisper work before requesting Swift's ack."""
        if not self._recording:
            return
        if self._in_speech:
            self._commit_current_segment()

        self._recording = False
        self._duration = max(0.0, time.monotonic() - self._session_start_mono)
        deadline = time.monotonic() + 90
        while self._rjobs.unfinished_tasks and time.monotonic() < deadline:
            time.sleep(0.05)
        with self._lock:
            self._accept_refinements = False
        if self._rjobs.unfinished_tasks or time.monotonic() >= deadline:
            self.emit({"type": "error", "message": "模型处理超时，正在保存已完成的字幕。"})
        self.emit({"type": "drained", "session_id": self.session_id})

    def finish(self) -> Dict[str, Any]:
        if self._recording or not self.session_id:
            raise RuntimeError("会话尚未停止")
        duration = self._duration
        if self.transcript_logger is not None:
            self.transcript_logger.end_session(duration)
        with self._lock:
            self.session_id = ""
            ordered = [
                {
                    "idx": s.idx,
                    "t": s.t,
                    "text": s.text,
                    "translation": s.translation,
                }
                for _, s in sorted(self._segments.items())
                if s.text.strip()
            ]

        self.emit(
            {
                "type": "state",
                "recording": False,
                "engine": self._engine_name,
                "refine_ready": self._refine_ready,
            }
        )

        return {
            "duration": round(duration, 2),
            "engine": self._engine_name,
            "segments": ordered,
        }

    def shutdown(self) -> None:
        self._recording = False
        self._stop_worker.set()
        try:
            self._rjobs.put_nowait(None)
        except Exception:
            pass
        if self._refine_thread and self._refine_thread.is_alive():
            self._refine_thread.join(timeout=2.0)
