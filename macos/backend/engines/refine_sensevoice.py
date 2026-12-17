from __future__ import annotations

from pathlib import Path

import numpy as np
import sherpa_onnx


class RefineSenseVoice:
    """sherpa-onnx SenseVoice int8 CPU refiner (low-power fallback)."""

    def __init__(
        self,
        model_dir: Path,
        language: str = "auto",
        num_threads: int = 4,
    ) -> None:
        self.model_dir = Path(model_dir)
        model_file = self.model_dir / "model.int8.onnx"
        tokens_file = self.model_dir / "tokens.txt"
        for p in (model_file, tokens_file):
            if not p.exists():
                raise FileNotFoundError(f"Missing SenseVoice file: {p}")

        self.recognizer = sherpa_onnx.OfflineRecognizer.from_sense_voice(
            model=str(model_file),
            tokens=str(tokens_file),
            language=language or "auto",
            use_itn=True,
            num_threads=num_threads,
        )

    def warm_up(self) -> None:
        pass

    def transcribe(self, audio_16k_f32: np.ndarray) -> str:
        if audio_16k_f32.dtype != np.float32:
            audio_16k_f32 = audio_16k_f32.astype(np.float32, copy=False)
        if audio_16k_f32.size < 1600:
            return ""
        stream = self.recognizer.create_stream()
        stream.accept_waveform(16000, audio_16k_f32)
        self.recognizer.decode_stream(stream)
        return stream.result.text.strip()
