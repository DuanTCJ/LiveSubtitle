"""Audio capture, streaming Paraformer, Vulkan / CPU refinement and stores.

The recognition backends are the same locally verified components as the
previous AMD edition: sherpa-onnx streaming Paraformer for instant captions and
the gpu_py AMD bridge (whisper.cpp Vulkan + GGML Q8_0) for sentence refinement.
"""
from __future__ import annotations

import json
import os
import queue
import threading
import time
import traceback
from pathlib import Path

import numpy as np
from PySide6.QtCore import QThread, Signal

SR = 16000
_LOG_LOCK = threading.Lock()
_RECOGNIZER_CACHE: dict = {"key": None, "rec": None}
_RECOGNIZER_LOCK = threading.Lock()


def base_dir() -> Path:
    return Path(os.environ["LIVESUBTITLE_AMD_BASE"])


def log_line(message: str, tag: str = "ui") -> None:
    line = f"[{tag}] {message}"
    try:
        with _LOG_LOCK:
            logs = base_dir() / "logs"
            logs.mkdir(parents=True, exist_ok=True)
            with open(logs / "app.log", "a", encoding="utf-8") as fp:
                fp.write(time.strftime("%Y-%m-%d %H:%M:%S ") + line + "\n")
    except Exception:
        pass


def default_loopback(p) -> dict:
    """Pick the actual default Windows output's loopback endpoint deterministically."""
    loops = []
    for i in range(p.get_device_count()):
        try:
            d = p.get_device_info_by_index(i)
        except Exception:
            continue
        if d.get("isLoopbackDevice"):
            loops.append(d)
    if not loops:
        raise RuntimeError("找不到 WASAPI 回环设备。")
    override = os.environ.get("LIVESUBTITLE_AMD_AUDIO_DEVICE", "").strip().lower()
    if override:
        for d in loops:
            if override in str(d.get("name", "")).lower():
                return d
    default_name = str(p.get_default_output_device_info().get("name", "")).strip()
    for d in loops:
        name = str(d.get("name", ""))
        if name.endswith(" [Loopback]"):
            name = name[:-len(" [Loopback]")]
        if default_name and name == default_name:
            return d
    return loops[0]


DEFAULT_SETTINGS = {
    "engine": "amd",
    "display_mode": "short",
    "click_through": True,
    "write_text_log": True,
    "font_size": 17,
    "opacity": 72,
    "replace": {},
}


class SettingsStore:
    def __init__(self, base: Path):
        self.path = base / "ui_config.json"
        self.data = dict(DEFAULT_SETTINGS)
        self.data["replace"] = {}
        self.load()

    def load(self) -> None:
        try:
            if self.path.exists():
                loaded = json.loads(self.path.read_text(encoding="utf-8-sig"))
                if isinstance(loaded, dict):
                    self.data.update(loaded)
                    if not isinstance(self.data.get("replace"), dict):
                        self.data["replace"] = {}
        except Exception as exc:
            log_line(f"读取ui_config失败: {exc}", "ui")

    def save(self) -> None:
        try:
            tmp = self.path.with_suffix(".json.tmp")
            tmp.write_text(json.dumps(self.data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
            os.replace(tmp, self.path)
        except Exception as exc:
            log_line(f"保存ui_config失败: {exc}", "ui")


class HistoryStore:
    def __init__(self, base: Path):
        self.base = base
        self.dir = base / "history"
        self.dir.mkdir(parents=True, exist_ok=True)

    def list_sessions(self) -> list[dict]:
        out = []
        for path in self.dir.glob("*.json"):
            try:
                data = json.loads(path.read_text(encoding="utf-8-sig"))
                if not isinstance(data, dict) or not isinstance(data.get("items"), list):
                    continue
                data["_path"] = str(path)
                data.setdefault("id", path.stem)
                data.setdefault("created", time.strftime("%Y-%m-%d %H:%M:%S"))
                if not data.get("duration"):
                    items = data["items"]
                    data["duration"] = max([float(i.get("t", 0)) for i in items] + [0.0]) if items else 0.0
                out.append(data)
            except Exception:
                continue
        out.sort(key=lambda d: str(d.get("created", "")), reverse=True)
        return out

    def save_session(self, session: dict) -> Path:
        sid = session.get("id") or time.strftime("%Y%m%d_%H%M%S")
        session["id"] = sid
        path = self.dir / f"{sid}.json"
        payload = {k: v for k, v in session.items() if not str(k).startswith("_")}
        path.write_text(json.dumps(payload, ensure_ascii=False, indent=1), encoding="utf-8")
        return path

    def delete(self, session: dict) -> None:
        path = Path(session.get("_path") or (self.dir / f"{session.get('id')}.json"))
        try:
            path.unlink(missing_ok=True)
        except Exception:
            pass

    def export_word(self, session: dict) -> Path:
        from docx import Document

        exports = self.base / "exports"
        exports.mkdir(parents=True, exist_ok=True)
        path = exports / f"实时字幕_{session.get('id', 'session')}.docx"
        doc = Document()
        doc.add_heading("实时字幕", level=1)
        doc.add_paragraph(f"录制时间：{session.get('created', '')}    时长：{session.get('duration', 0):.1f} 秒")
        for item in session.get("items", []):
            text = str(item.get("text", "")).strip()
            if not text:
                continue
            p = doc.add_paragraph()
            t = float(item.get("t", 0))
            run = p.add_run(f"[{int(t // 60):02d}:{int(t % 60):02d}]  ")
            run.bold = True
            p.add_run(text)
            zh = str(item.get("zh", "")).strip()
            if zh:
                doc.add_paragraph("         " + zh)
        doc.save(str(path))
        session["docx"] = str(path)
        try:
            self.save_session(session)
        except Exception:
            pass
        return path


def _resample(x: np.ndarray, sr: int) -> np.ndarray:
    if sr == SR or len(x) == 0:
        return x.astype(np.float32, copy=False)
    n = max(1, int(round(len(x) * SR / sr)))
    xi = np.linspace(0, len(x) - 1, n)
    return np.interp(xi, np.arange(len(x)), x).astype(np.float32)


def get_streaming_recognizer(base: Path, threads: int = 4):
    """Load the streaming Paraformer once and share it across capture starts."""
    key = (str(base), int(threads))
    with _RECOGNIZER_LOCK:
        if _RECOGNIZER_CACHE["key"] == key and _RECOGNIZER_CACHE["rec"] is not None:
            return _RECOGNIZER_CACHE["rec"]
        import sherpa_onnx
        d = Path(base) / "models" / "sherpa-onnx-streaming-paraformer-bilingual-zh-en"
        rec = sherpa_onnx.OnlineRecognizer.from_paraformer(
            tokens=str(d / "tokens.txt"),
            encoder=str(d / "encoder.int8.onnx"),
            decoder=str(d / "decoder.int8.onnx"),
            num_threads=int(threads),
            sample_rate=SR, feature_dim=80, decoding_method="greedy_search",
            enable_endpoint_detection=True,
            rule1_min_trailing_silence=2.4,
            rule2_min_trailing_silence=1.6,
            rule3_min_utterance_length=20,
        )
        _RECOGNIZER_CACHE["key"] = key
        _RECOGNIZER_CACHE["rec"] = rec
        log_line("流式 Paraformer 识别器预热完成", "asr")
        return rec


class AudioWorker(QThread):
    partial = Signal(int, str)
    final = Signal(int, str)
    ready = Signal(str)
    error = Signal(str)

    def __init__(self, base: Path, max_seg: float = 8.0, threads: int = 4,
                 jobs: queue.Queue | None = None, parent=None):
        super().__init__(parent)
        self.base = base
        self.max_seg = max_seg
        self.threads = threads
        self._stop_event = threading.Event()
        self.jobs: queue.Queue = jobs if jobs is not None else queue.Queue()
        self.device_name = ""

    def stop(self) -> None:
        self._stop_event.set()

    def _make_recognizer(self):
        return get_streaming_recognizer(self.base, self.threads)

    def _enqueue(self, idx: int, audio: np.ndarray, text: str) -> None:
        self.jobs.put((idx, audio.copy(), text))

    def run(self) -> None:
        import pyaudiowpatch as pyaudio

        p = None
        st = None
        try:
            rec = self._make_recognizer()
            p = pyaudio.PyAudio()
            dev = default_loopback(p)
            self.device_name = str(dev.get("name", "Loopback"))
            ch = max(1, int(dev.get("maxInputChannels", 2)))
            rate = int(dev.get("defaultSampleRate", 48000))
            st = p.open(format=pyaudio.paInt16, channels=ch, rate=rate, input=True,
                        input_device_index=int(dev["index"]), frames_per_buffer=1024)
            log_line(f"音频输入: {self.device_name} ({rate}Hz, {ch}ch)", "audio")
            self.ready.emit(self.device_name)
            stream = rec.create_stream()
            seg_audio: list[np.ndarray] = []
            seg_len = 0.0
            idx = 0
            last_text = ""

            while not self._stop_event.is_set():
                # WASAPI loopback can stop delivering packets when playback
                # pauses, and a blocking read would then ignore our stop flag.
                avail = st.get_read_available()
                if avail <= 0:
                    time.sleep(0.01)
                    continue
                raw = st.read(min(1024, int(avail)), exception_on_overflow=False)
                a = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0
                if ch > 1:
                    a = a.reshape(-1, ch).mean(axis=1)
                a16 = _resample(a, rate)
                seg_audio.append(a16)
                seg_len += len(a16) / SR
                stream.accept_waveform(SR, a16)
                while rec.is_ready(stream):
                    rec.decode_stream(stream)
                text = rec.get_result(stream).strip()
                if text and text != last_text:
                    last_text = text
                    self.partial.emit(idx, text)
                endpoint = bool(rec.is_endpoint(stream))
                too_long = seg_len >= self.max_seg
                if (endpoint or too_long) and seg_len > 0:
                    if last_text:
                        self.final.emit(idx, last_text)
                        audio = np.concatenate(seg_audio).astype(np.float32) if seg_audio else np.zeros(1, dtype=np.float32)
                        self._enqueue(idx, audio, last_text)
                        idx += 1
                    try:
                        rec.reset(stream)
                    except Exception:
                        stream = rec.create_stream()
                    seg_audio = []
                    seg_len = 0.0
                    last_text = ""
            # Drop a final short sentence that has not reached endpoint yet.
            if last_text:
                self.final.emit(idx, last_text)
                audio = np.concatenate(seg_audio).astype(np.float32) if seg_audio else np.zeros(1, dtype=np.float32)
                self._enqueue(idx, audio, last_text)
            log_line("音频采集循环已退出，开始释放设备", "audio")
        except Exception as exc:
            log_line(f"音频线程失败: {exc}\n{traceback.format_exc()}", "error")
            self.error.emit(str(exc))
        finally:
            try:
                if st is not None:
                    st.stop_stream()
                    log_line("输入流已停止", "audio")
                    st.close()
                    log_line("输入流已关闭", "audio")
            except Exception:
                pass
            try:
                if p is not None:
                    p.terminate()
                    log_line("PyAudio 已释放", "audio")
            except Exception:
                pass
            log_line("音频线程结束", "audio")


class RefineWorker(QThread):
    refined = Signal(int, str)
    warning = Signal(str)

    def __init__(self, base: Path, mode: str, jobs_queue: queue.Queue, threads: int = 4, parent=None):
        super().__init__(parent)
        self.base = base
        self.mode = mode
        self.jobs = jobs_queue
        self.threads = threads
        self._sense = None
        self._cpu_inited = False

    def _sensevoice(self):
        if self._sense is None:
            import sherpa_onnx
            d = self.base / "models" / "sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17"
            self._sense = sherpa_onnx.OfflineRecognizer.from_sense_voice(
                model=str(d / "model.int8.onnx"), tokens=str(d / "tokens.txt"),
                num_threads=int(self.threads), use_itn=True, language="auto",
            )
        return self._sense

    def _cpu_refine(self, audio: np.ndarray) -> str:
        rec = self._sensevoice()
        st = rec.create_stream()
        st.accept_waveform(SR, audio.astype(np.float32, copy=False))
        rec.decode_stream(st)
        return str(st.result.text).strip()

    def run(self) -> None:
        amd = None
        if self.mode == "amd":
            try:
                from amd_bridge import _BRIDGE
                amd = _BRIDGE
                _BRIDGE.ensure_started()
                log_line("Vulkan 精校线程就绪", "refine")
            except Exception as exc:
                log_line(f"Vulkan 精校不可用，回退 SenseVoice: {exc}", "error")
                self.warning.emit(f"Vulkan 不可用，已回退 CPU 精校：{exc}")
                amd = None
        while True:
            item = self.jobs.get()
            if item is None:
                break
            idx, audio, _text = item
            out = ""
            if amd is not None:
                try:
                    segs, _info = amd.transcribe(audio, language=None, beam_size=5)
                    out = "".join(s.text for s in segs).strip()
                except Exception as exc:
                    log_line(f"Vulkan 精校失败，本句回退 SenseVoice: {exc}", "error")
                    self.warning.emit(f"本句 Vulkan 精校失败，已用 CPU 精校：{exc}")
                    amd = None
            if not out and len(audio) >= 320:
                try:
                    out = self._cpu_refine(audio)
                except Exception as exc:
                    log_line(f"CPU 精校失败: {exc}", "error")
            if out:
                self.refined.emit(idx, out)


class SessionRecorder:
    """Keeps the current segment map and finalizes a saved history record."""

    def __init__(self, base: Path):
        self.base = base
        self.segments: dict[int, str] = {}
        self.segment_times: dict[int, float] = {}
        self.t0 = time.time()
        self.start_wall = time.strftime("%Y-%m-%d %H:%M:%S")
        self.active = False
        self.engine = "amd"

    def start(self, engine: str) -> None:
        self.segments = {}
        self.segment_times = {}
        self.t0 = time.time()
        self.start_wall = time.strftime("%Y-%m-%d %H:%M:%S")
        self.active = True
        self.engine = engine

    def set_text(self, idx: int, text: str) -> None:
        text = text.strip()
        if text:
            self.segments[int(idx)] = text
            self.segment_times.setdefault(int(idx), round(max(0.0, time.time() - self.t0), 2))

    def ordered_items(self) -> list[dict]:
        return [{"t": float(self.segment_times.get(k, 0.0)), "text": self.segments[k], "zh": ""}
                for k in sorted(self.segments) if self.segments[k]]

    def make_session(self) -> dict:
        items = self.ordered_items()
        duration = max(0.0, time.time() - self.t0)
        return {
            "id": time.strftime("%Y%m%d_%H%M%S"),
            "created": self.start_wall,
            "duration": round(duration, 1),
            "chars": sum(len(i["text"]) for i in items),
            "segments": len(items),
            "engine": "amd-vulkan" if self.engine == "amd" else "cpu",
            "docx": "",
            "items": items,
        }
