from __future__ import annotations

from pathlib import Path
from typing import Tuple

import numpy as np
import sherpa_onnx


class StreamingParaformer:
    """sherpa-onnx OnlineRecognizer wrapper for low-latency bilingual zh/en streaming preview."""

    def __init__(
        self,
        model_dir: Path,
        sample_rate: int = 16000,
        num_threads: int = 4,
    ) -> None:
        self.model_dir = Path(model_dir)
        self.sample_rate = sample_rate
        encoder = self.model_dir / "encoder.int8.onnx"
        decoder = self.model_dir / "decoder.int8.onnx"
        tokens = self.model_dir / "tokens.txt"

        for p in (encoder, decoder, tokens):
            if not p.exists():
                raise FileNotFoundError(f"Missing streaming Paraformer file: {p}")

        self.recognizer = sherpa_onnx.OnlineRecognizer.from_paraformer(
            tokens=str(tokens),
            encoder=str(encoder),
            decoder=str(decoder),
            num_threads=num_threads,
            sample_rate=sample_rate,
            feature_dim=80,
            decoding_method="greedy_search",
            enable_endpoint_detection=True,
            rule1_min_trailing_silence=2.4,
            rule2_min_trailing_silence=1.6,
            rule3_min_utterance_length=20.0,
        )
        self.stream = self.recognizer.create_stream()

    def reset(self) -> None:
        self.recognizer.reset(self.stream)

    def accept_waveform(self, samples: np.ndarray) -> Tuple[str, bool]:
        if samples.dtype != np.float32:
            samples = samples.astype(np.float32, copy=False)
        self.stream.accept_waveform(self.sample_rate, samples)
        while self.recognizer.is_ready(self.stream):
            self.recognizer.decode_stream(self.stream)
        text = self.recognizer.get_result(self.stream).strip()
        is_endpoint = bool(self.recognizer.is_endpoint(self.stream))
        return text, is_endpoint

    def flush(self) -> str:
        tail = np.zeros(int(self.sample_rate * 0.4), dtype=np.float32)
        self.stream.accept_waveform(self.sample_rate, tail)
        while self.recognizer.is_ready(self.stream):
            self.recognizer.decode_stream(self.stream)
        text = self.recognizer.get_result(self.stream).strip()
        self.recognizer.reset(self.stream)
        return text
