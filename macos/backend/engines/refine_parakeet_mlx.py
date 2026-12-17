from __future__ import annotations

from pathlib import Path
from typing import Any

import numpy as np


class RefineParakeetMLX:
    """Apple Silicon MLX Parakeet TDT 0.6B v2 refiner for ultra-fast English transcription."""

    def __init__(self, model_path_or_repo: str | Path) -> None:
        self.model_ref = str(model_path_or_repo)
        self._model: Any = None

    def _ensure_loaded(self) -> Any:
        if self._model is None:
            from parakeet_mlx import from_pretrained

            self._model = from_pretrained(self.model_ref)
        return self._model

    def warm_up(self) -> None:
        self._ensure_loaded()

    def transcribe(self, audio_16k_f32: np.ndarray) -> str:
        if audio_16k_f32.dtype != np.float32:
            audio_16k_f32 = audio_16k_f32.astype(np.float32, copy=False)
        if audio_16k_f32.size < 1600:
            return ""

        model = self._ensure_loaded()

        # parakeet-mlx supports direct array/logmel decoding or file-based transcribe depending on version.
        # Try direct MLX array path first; fall back to temporary wav if the installed API expects a path.
        try:
            import mlx.core as mx
            from parakeet_mlx.audio import get_logmel

            mel = get_logmel(mx.array(audio_16k_f32), model.preprocessor_config)
            results = model.generate(mel)
            if results:
                first = results[0]
                text = getattr(first, "text", str(first))
                return text.strip()
            return ""
        except Exception:
            import tempfile
            import wave

            with tempfile.NamedTemporaryFile(suffix=".wav", delete=True) as tmp:
                pcm16 = np.clip(audio_16k_f32, -1.0, 1.0)
                pcm16 = (pcm16 * 32767.0).astype(np.int16)
                with wave.open(tmp.name, "wb") as wf:
                    wf.setnchannels(1)
                    wf.setsampwidth(2)
                    wf.setframerate(16000)
                    wf.writeframes(pcm16.tobytes())
                res = model.transcribe(tmp.name)
                text = getattr(res, "text", str(res))
                return text.strip()
