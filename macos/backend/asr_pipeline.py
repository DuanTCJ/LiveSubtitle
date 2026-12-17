from __future__ import annotations

import logging
import queue
import re
import threading
import time
import traceback
from dataclasses import dataclass, field
from typing import Any, Callable, Dict, List, Optional

import numpy as np

from engines import (
    RefineMLXWhisper,
    RefineParakeetMLX,
    RefineSenseVoice,
    StreamingParaformer,
)
from model_manager import ModelManager

logger = logging.getLogger("LiveSubtitle")


EventCallback = Callable[[Dict[str, Any]], None]


def dedupe_boundary(prev_text: str, new_text: str) -> str:
    """Remove 4/3/2/1-character overlapping boundary prefix from new_text against prev_text."""
    prev = prev_text.strip()
    curr = new_text.strip()
    if not prev or not curr:
        return curr
    for n in (4, 3, 2, 1):
        if len(prev) >= n and len(curr) > n and prev[-n:] == curr[:n]:
            return curr[n:].lstrip()
    return curr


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
            out = pattern.sub(dst, out)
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
    idx: int
    t: float
    audio: np.ndarray
    streaming_text: str
    preload_only: bool = False


class ASRPipeline:
    """Two-stage ASR pipeline: sherpa-onnx streaming preview + async MLX/CPU refinement."""

    SAMPLE_RATE = 16000

    def __init__(
        self,
        model_manager: ModelManager,
        emit: EventCallback,
        translator: Optional[Any] = None,
        config: Optional[Dict[str, Any]] = None,
        transcript_logger: Optional[Any] = None,
    ) -> None:
        self.model_manager = model_manager
        self.emit = emit
        self.translator = translator
        self.transcript_logger = transcript_logger
        self.config: Dict[str, Any] = config or {}

        self._lock = threading.Lock()
        self._recording = False
        self._engine_name = "mlx-whisper"
        self._refine_enabled = True
        self._translate_enabled = False
        self._refine_ready = False

        self._speech_th = 0.008
        self._silence_sec = 0.65
        self._max_seg_sec = 8.0
        self._replace_map: Dict[str, str] = {}
        self._sensevoice_lang = "auto"

        self._streamer: Optional[StreamingParaformer] = None
        self._refiner: Optional[Any] = None
        self._refiner_engine_loaded: Optional[str] = None

        self._rjobs: queue.Queue[Optional[_RefineJob]] = queue.Queue()
        self._refine_thread: Optional[threading.Thread] = None
        self._stop_worker = threading.Event()

        # Per-session runtime state
        self._session_start_mono = 0.0
        self._seg_idx = 0
        self._seg_start_t = 0.0
        self._in_speech = False
        self._silence_acc = 0.0
        self._seg_chunks: List[np.ndarray] = []
        self._seg_samples = 0
        self._last_partial_text = ""
        self._last_partial_emit = 0.0
        self._prev_committed_text = ""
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
        if asr.get("parakeet_repo"):
            self.model_manager.set_repo_override("parakeet_en", str(asr["parakeet_repo"]))
        if tr.get("model_repo"):
            self.model_manager.set_repo_override("translate_mlx", str(tr["model_repo"]))

        with self._lock:
            self._refine_enabled = bool(asr.get("refine", self._refine_enabled))
            if asr.get("engine"):
                self._engine_name = str(asr["engine"])
            self._speech_th = float(asr.get("speech_th", self._speech_th))
            self._silence_sec = float(asr.get("silence", self._silence_sec))
            self._max_seg_sec = float(asr.get("max_seg", self._max_seg_sec))
            self._sensevoice_lang = str(asr.get("sensevoice_lang", self._sensevoice_lang))
            replace = asr.get("replace")
            if isinstance(replace, dict):
                self._replace_map = {str(k): str(v) for k, v in replace.items()}
            self._translate_enabled = bool(tr.get("enabled", self._translate_enabled))

        if self.translator is not None:
            merged_glossary: Dict[str, str] = {}
            merged_glossary.update(self._replace_map)
            tr_glossary = tr.get("glossary")
            if isinstance(tr_glossary, dict):
                merged_glossary.update({str(k): str(v) for k, v in tr_glossary.items()})
            self.translator.update_settings(
                target=str(tr.get("target", "zh")),
                max_chars=int(tr.get("max_chars", 400)),
                glossary=merged_glossary,
            )

    def _ensure_streamer(self) -> Optional[StreamingParaformer]:
        if self._streamer is not None:
            return self._streamer
        if not self.model_manager.is_ready("streaming_paraformer"):
            return None
        self._streamer = StreamingParaformer(
            self.model_manager.model_path("streaming_paraformer"),
            sample_rate=self.SAMPLE_RATE,
        )
        return self._streamer

    def _load_refiner(self, engine: str) -> Optional[Any]:
        if self._refiner is not None and self._refiner_engine_loaded == engine:
            return self._refiner

        try:
            if engine == "mlx-whisper":
                if not self.model_manager.is_ready("mlx_whisper"):
                    raise FileNotFoundError("未下载多语种 MLX 模型，请到「管理… → 模型与引擎」下载")
                ref = RefineMLXWhisper(self.model_manager.model_path("mlx_whisper"))
                ref.warm_up()
            elif engine == "parakeet-en":
                if not self.model_manager.is_ready("parakeet_en"):
                    raise FileNotFoundError("未下载英语极速 (Parakeet) 模型，请先下载或切回「多语种 MLX」")
                ref = RefineParakeetMLX(self.model_manager.model_path("parakeet_en"))
                ref.warm_up()
            elif engine == "sensevoice-cpu":
                if not self.model_manager.is_ready("sensevoice_cpu"):
                    raise FileNotFoundError("未下载 CPU 省电 (SenseVoice) 模型，请先下载或切回「多语种 MLX」")
                ref = RefineSenseVoice(
                    self.model_manager.model_path("sensevoice_cpu"),
                    language=self._sensevoice_lang,
                )
            else:
                raise ValueError(f"Unknown refine engine: {engine}")

            self._refiner = ref
            self._refiner_engine_loaded = engine
            self._refine_ready = True
            return ref
        except Exception as exc:
            logger.error("Refiner load failed (%s): %s\n%s", engine, exc, traceback.format_exc())
            self.emit({"type": "error", "message": f"精校引擎 {engine} 加载失败: {exc}"})
            if engine != "sensevoice-cpu" and self.model_manager.is_ready("sensevoice_cpu"):
                try:
                    fallback = RefineSenseVoice(
                        self.model_manager.model_path("sensevoice_cpu"),
                        language=self._sensevoice_lang,
                    )
                    self._refiner = fallback
                    self._refiner_engine_loaded = "sensevoice-cpu"
                    self._engine_name = "sensevoice-cpu"
                    self._refine_ready = True
                    self.emit(
                        {
                            "type": "state",
                            "recording": self._recording,
                            "engine": self._engine_name,
                            "refine_ready": True,
                        }
                    )
                    return fallback
                except Exception as fb_exc:
                    logger.error("SenseVoice fallback failed: %s\n%s", fb_exc, traceback.format_exc())
                    self.emit({"type": "error", "message": f"SenseVoice 兜底加载失败: {fb_exc}"})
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
                if job.preload_only:
                    self._load_refiner(self._engine_name)
                    self.emit(
                        {
                            "type": "state",
                            "recording": self._recording,
                            "engine": self._engine_name,
                            "refine_ready": self._refine_ready,
                        }
                    )
                    continue

                refiner = self._load_refiner(self._engine_name)
                if refiner is None:
                    # No refiner available; log streaming text and translate if enabled.
                    if self.transcript_logger is not None and job.streaming_text:
                        self.transcript_logger.log_utterance(
                            job.idx, job.t, job.streaming_text, stage="final"
                        )
                    if self._translate_enabled and job.streaming_text:
                        self._submit_translation(job.idx, job.streaming_text)
                    continue

                t0 = time.perf_counter()
                raw_text = refiner.transcribe(job.audio)
                elapsed_ms = (time.perf_counter() - t0) * 1000.0
                if not raw_text:
                    if self.transcript_logger is not None and job.streaming_text:
                        self.transcript_logger.log_utterance(
                            job.idx, job.t, job.streaming_text, stage="final"
                        )
                    if self._translate_enabled and job.streaming_text:
                        self._submit_translation(job.idx, job.streaming_text)
                    continue

                cleaned = dedupe_boundary(self._prev_committed_text, raw_text)
                cleaned = apply_replacements(cleaned, self._replace_map).strip()
                if not cleaned:
                    continue

                self._prev_committed_text = cleaned
                with self._lock:
                    seg = self._segments.get(job.idx)
                    if seg is not None:
                        seg.text = cleaned
                    else:
                        self._segments[job.idx] = SegmentRecord(idx=job.idx, t=job.t, text=cleaned)

                if self.transcript_logger is not None:
                    self.transcript_logger.log_utterance(
                        job.idx, job.t, cleaned, stage="refined"
                    )

                self.emit(
                    {
                        "type": "refined",
                        "idx": job.idx,
                        "text": cleaned,
                        "elapsed_ms": round(elapsed_ms, 1),
                    }
                )

                if self._translate_enabled:
                    self._submit_translation(job.idx, cleaned)
            except Exception as exc:
                logger.error("Refine failed (%s): %s\n%s", self._engine_name, exc, traceback.format_exc())
                self.emit({"type": "error", "message": f"精校失败: {exc}"})
            finally:
                self._rjobs.task_done()

    def _submit_translation(self, idx: int, text: str) -> None:
        if self.translator is None or not text.strip():
            return

        def _on_translated(seg_idx: int, translation: str) -> None:
            if not translation:
                return
            with self._lock:
                seg = self._segments.get(seg_idx)
                if seg is not None:
                    seg.translation = translation
            if self.transcript_logger is not None:
                self.transcript_logger.log_translation(seg_idx, translation)
            self.emit({"type": "translated", "idx": seg_idx, "translation": translation})

        self.translator.submit(idx, text, _on_translated)

    def start(
        self,
        engine: Optional[str] = None,
        translate: Optional[bool] = None,
    ) -> None:
        with self._lock:
            if engine:
                self._engine_name = engine
            if translate is not None:
                self._translate_enabled = bool(translate)

            self._segments.clear()
            self._seg_idx = 0
            self._seg_start_t = 0.0
            self._in_speech = False
            self._silence_acc = 0.0
            self._seg_chunks.clear()
            self._seg_samples = 0
            self._last_partial_text = ""
            self._last_partial_emit = 0.0
            self._prev_committed_text = ""
            self._session_start_mono = time.monotonic()

        streamer = self._ensure_streamer()
        if streamer is not None:
            streamer.reset()
        else:
            self.emit(
                {
                    "type": "error",
                    "message": "流式预览模型未下载，请在模型管理中下载 streaming_paraformer（将仅依赖句末精校）。",
                }
            )

        self._start_refine_worker()
        self._recording = True

        if self.transcript_logger is not None:
            log_path = self.transcript_logger.start_session(self._engine_name)
            if log_path is not None:
                self.emit({"type": "log_file", "path": str(log_path)})

        # Preload refiner strictly on the single LiveSubtitle-Refiner worker thread
        # so MLX thread-local streams are created and used on the same thread.
        if self._refine_enabled:
            self._rjobs.put(
                _RefineJob(
                    idx=0,
                    t=0.0,
                    audio=np.zeros(0, dtype=np.float32),
                    streaming_text="",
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

    def set_translate_enabled(self, enabled: bool) -> None:
        with self._lock:
            self._translate_enabled = bool(enabled)

    def feed_pcm(self, pcm_bytes: bytes) -> None:
        if not self._recording or not pcm_bytes:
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
                self._last_partial_text = ""
            self._silence_acc = 0.0
        elif self._in_speech:
            self._silence_acc += chunk_dur

        if not self._in_speech:
            return

        self._seg_chunks.append(samples.copy())
        self._seg_samples += samples.size
        seg_dur = self._seg_samples / float(self.SAMPLE_RATE)

        stream_text = ""
        is_endpoint = False
        if self._streamer is not None:
            stream_text, is_endpoint = self._streamer.accept_waveform(samples)
            if stream_text:
                display_text = apply_replacements(stream_text, self._replace_map)
                now_mono = time.monotonic()
                if display_text != self._last_partial_text and (
                    now_mono - self._last_partial_emit >= 0.08
                ):
                    self._last_partial_text = display_text
                    self._last_partial_emit = now_mono
                    self.emit(
                        {
                            "type": "partial",
                            "idx": self._seg_idx,
                            "t": round(self._seg_start_t, 2),
                            "text": display_text,
                        }
                    )

        should_commit = (
            is_endpoint
            or (self._silence_acc >= self._silence_sec and seg_dur >= 0.25)
            or (seg_dur >= self._max_seg_sec)
        )

        if should_commit:
            self._commit_current_segment(stream_text)

    def _commit_current_segment(self, stream_text: str) -> None:
        if not self._in_speech:
            return

        audio = (
            np.concatenate(self._seg_chunks)
            if self._seg_chunks
            else np.zeros(0, dtype=np.float32)
        )
        idx = self._seg_idx
        t_start = round(self._seg_start_t, 2)

        if self._streamer is not None:
            flushed = self._streamer.flush()
            if flushed and len(flushed) >= len(stream_text):
                stream_text = flushed

        final_text = apply_replacements(stream_text.strip(), self._replace_map)

        # Reset segment state immediately so next utterance can start cleanly.
        self._in_speech = False
        self._silence_acc = 0.0
        self._seg_chunks = []
        self._seg_samples = 0
        self._last_partial_text = ""

        dur = audio.size / float(self.SAMPLE_RATE)
        if dur < 0.15 and not final_text:
            return

        with self._lock:
            self._segments[idx] = SegmentRecord(idx=idx, t=t_start, text=final_text)

        if final_text:
            self.emit({"type": "final", "idx": idx, "t": t_start, "text": final_text})

        if self._refine_enabled and dur >= 0.15:
            self._rjobs.put(
                _RefineJob(idx=idx, t=t_start, audio=audio, streaming_text=final_text)
            )
        else:
            if final_text:
                self._prev_committed_text = final_text
                if self.transcript_logger is not None:
                    self.transcript_logger.log_utterance(idx, t_start, final_text, stage="final")
                if self._translate_enabled:
                    self._submit_translation(idx, final_text)

    def stop(self, wait_refine: bool = True, timeout: float = 5.0) -> Dict[str, Any]:
        if not self._recording:
            return {"duration": 0.0, "engine": self._engine_name, "segments": []}

        if self._in_speech:
            self._commit_current_segment(self._last_partial_text)

        self._recording = False
        duration = max(0.0, time.monotonic() - self._session_start_mono)

        if wait_refine:
            deadline = time.monotonic() + timeout
            while self._rjobs.unfinished_tasks > 0 and time.monotonic() < deadline:
                time.sleep(0.05)

        if self.translator is not None and wait_refine:
            self.translator.wait_idle(timeout=min(timeout, 3.0))

        if self.transcript_logger is not None:
            self.transcript_logger.end_session(duration)

        with self._lock:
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
        if self.translator is not None:
            self.translator.shutdown()
