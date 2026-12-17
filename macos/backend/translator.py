from __future__ import annotations

from collections import OrderedDict
import queue
import threading
import time
from typing import Any, Callable, Dict, Optional, Tuple

from model_manager import ModelManager


def is_mostly_chinese(text: str) -> bool:
    """Return True if >50% of non-whitespace characters are CJK Unified Ideographs."""
    non_space = [ch for ch in text if not ch.isspace() and ch.isalnum()]
    if not non_space:
        return True
    cjk = sum(1 for ch in non_space if "\u4e00" <= ch <= "\u9fff")
    return (cjk / len(non_space)) > 0.5


class MLXTranslator:
    """Lazy-loaded local MLX translator (mlx-lm) with CJK skip, LRU cache, and glossary injection."""

    def __init__(
        self,
        model_manager: ModelManager,
        target: str = "zh",
        max_chars: int = 400,
        cache_capacity: int = 4000,
    ) -> None:
        self.model_manager = model_manager
        self.target = target
        self.max_chars = max_chars
        self.cache_capacity = cache_capacity
        self.glossary: Dict[str, str] = {}

        self._model: Any = None
        self._tokenizer: Any = None
        self._load_lock = threading.Lock()
        self._cache: OrderedDict[Tuple[str, str], str] = OrderedDict()
        self._cache_lock = threading.Lock()

        self._queue: queue.Queue[Optional[Tuple[int, str, Callable[[int, str], None]]]] = queue.Queue()
        self._stop = threading.Event()
        self._worker = threading.Thread(
            target=self._worker_loop,
            name="LiveSubtitle-Translator",
            daemon=True,
        )
        self._worker.start()

    def update_settings(
        self,
        target: Optional[str] = None,
        max_chars: Optional[int] = None,
        glossary: Optional[Dict[str, str]] = None,
    ) -> None:
        if target:
            self.target = target
        if max_chars is not None and max_chars > 0:
            self.max_chars = int(max_chars)
        if glossary is not None:
            new_g = {str(k).strip(): str(v).strip() for k, v in glossary.items() if str(k).strip()}
            if new_g != self.glossary:
                self.glossary = new_g
                with self._cache_lock:
                    self._cache.clear()

    def _ensure_loaded(self) -> bool:
        if self._model is not None and self._tokenizer is not None:
            return True
        with self._load_lock:
            if self._model is not None and self._tokenizer is not None:
                return True
            if not self.model_manager.is_ready("translate_mlx"):
                return False
            from mlx_lm import load

            model_dir = str(self.model_manager.model_path("translate_mlx"))
            self._model, self._tokenizer = load(model_dir)
            return True

    def _build_system_prompt(self) -> str:
        target_name = "简体中文" if self.target.lower().startswith("zh") else self.target
        prompt = (
            f"你是一名专业实时字幕翻译器。请将用户输入的口语字幕准确、自然、简洁地翻译成{target_name}。"
            "只输出译文本身，不要解释、不要加引号、不要添加多余前后缀。"
        )
        if self.glossary:
            pairs = "；".join(f"{k} -> {v}" for k, v in list(self.glossary.items())[:40])
            prompt += f" 专有名词请严格遵循术语表：{pairs}。"
        return prompt

    def translate(self, text: str) -> str:
        src = text.strip()
        if not src:
            return ""
        if self.target.lower().startswith("zh") and is_mostly_chinese(src):
            return ""
        if len(src) > self.max_chars:
            src = src[: self.max_chars]

        cache_key = (self.target, src)
        with self._cache_lock:
            cached = self._cache.get(cache_key)
            if cached is not None:
                self._cache.move_to_end(cache_key)
                return cached

        if not self._ensure_loaded():
            return ""

        from mlx_lm import generate

        messages = [
            {"role": "system", "content": self._build_system_prompt()},
            {"role": "user", "content": src},
        ]
        if hasattr(self._tokenizer, "apply_chat_template"):
            prompt = self._tokenizer.apply_chat_template(
                messages,
                tokenize=False,
                add_generation_prompt=True,
            )
        else:
            prompt = f"{self._build_system_prompt()}\n\n{src}\n译文："

        out = generate(
            self._model,
            self._tokenizer,
            prompt=prompt,
            max_tokens=256,
            verbose=False,
        )
        translated = out.strip().splitlines()[0].strip() if out.strip() else ""

        if translated:
            with self._cache_lock:
                self._cache[cache_key] = translated
                self._cache.move_to_end(cache_key)
                while len(self._cache) > self.cache_capacity:
                    self._cache.popitem(last=False)
        return translated

    def submit(
        self,
        idx: int,
        text: str,
        callback: Callable[[int, str], None],
    ) -> None:
        if not text.strip():
            return
        if self.target.lower().startswith("zh") and is_mostly_chinese(text):
            return
        self._queue.put((idx, text, callback))

    def _worker_loop(self) -> None:
        while not self._stop.is_set():
            try:
                item = self._queue.get(timeout=0.2)
            except queue.Empty:
                continue
            if item is None:
                self._queue.task_done()
                break
            idx, text, callback = item
            try:
                translated = self.translate(text)
                if translated:
                    callback(idx, translated)
            except Exception:
                pass
            finally:
                self._queue.task_done()

    def wait_idle(self, timeout: float = 3.0) -> None:
        deadline = time.monotonic() + timeout
        while self._queue.unfinished_tasks > 0 and time.monotonic() < deadline:
            time.sleep(0.05)

    def shutdown(self) -> None:
        self._stop.set()
        try:
            self._queue.put_nowait(None)
        except Exception:
            pass
        if self._worker.is_alive():
            self._worker.join(timeout=2.0)
