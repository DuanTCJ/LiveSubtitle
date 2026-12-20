from __future__ import annotations

from pathlib import Path
from typing import Optional

import numpy as np


class RefineMLXWhisper:
    """Apple Silicon MLX Whisper refiner (default: whisper-large-v3-turbo)."""

    def __init__(
        self,
        model_path_or_repo: str | Path,
        language: Optional[str] = None,
    ) -> None:
        self.model_ref = str(model_path_or_repo)
        self.language = language if language and language != "auto" else None
        self._warmed = False
        self._ensure_weights_alias()

    def _ensure_weights_alias(self) -> None:
        """mlx_whisper expects weights.safetensors, while newer mlx-community repos ship model.safetensors."""
        p = Path(self.model_ref)
        if not p.is_dir():
            return
        weights_sf = p / "weights.safetensors"
        model_sf = p / "model.safetensors"
        if not weights_sf.exists() and model_sf.exists():
            try:
                weights_sf.symlink_to(model_sf.name)
            except OSError:
                pass

    def set_language(self, language: Optional[str]) -> None:
        self.language = language if language and language != "auto" else None

    def warm_up(self) -> None:
        if self._warmed:
            return
        import mlx_whisper

        # Trigger weight load into unified memory once so subsequent utterances are fast.
        silent = np.zeros(16000 // 2, dtype=np.float32)
        mlx_whisper.transcribe(
            silent,
            path_or_hf_repo=self.model_ref,
            condition_on_previous_text=False,
            verbose=False,
        )
        self._warmed = True

    def transcribe(self, audio_16k_f32: np.ndarray) -> str:
        import mlx_whisper

        if audio_16k_f32.dtype != np.float32:
            audio_16k_f32 = audio_16k_f32.astype(np.float32, copy=False)
        if audio_16k_f32.size < 1600:
            return ""

        kwargs = {
            "path_or_hf_repo": self.model_ref,
            "condition_on_previous_text": False,
            "temperature": 0.0,
            "no_speech_threshold": 0.65,
            "compression_ratio_threshold": 2.4,
            "verbose": False,
        }
        if self.language:
            kwargs["language"] = self.language

        result = mlx_whisper.transcribe(audio_16k_f32, **kwargs)
        self._warmed = True
        text = (result.get("text") or "").strip() if isinstance(result, dict) else ""
        return text
