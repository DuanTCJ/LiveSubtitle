"""AMD Vulkan backend bridge for the community LiveSubtitle adaptation.

The original application imports its optional Whisper component from ``gpu_py``.
This module keeps a local whisper.cpp server alive and turns 16 kHz float32 audio
chunks into text. It never sends audio or text anywhere except the loopback
interface of that locally spawned process.
"""
from __future__ import annotations

import atexit
import ctypes
import hashlib
import http.client
import json
import os
import re
import socket
import struct
import subprocess
import sys
import threading
import time
import uuid
from ctypes import wintypes
from pathlib import Path

_VERSION = "1.0.1"
_SAMPLE_RATE = 16000
_WAV_HEADER = struct.Struct("<4sI4s4sIHHIIHH4sI")


def _base_dir() -> Path:
    override = os.environ.get("LIVESUBTITLE_AMD_BASE")
    if override:
        return Path(override)
    app = sys.modules.get("subtitle_app")
    base = getattr(app, "BASE", None)
    if base:
        return Path(base)
    return Path(__file__).resolve().parent.parent


def _model_path() -> Path:
    override = os.environ.get("LIVESUBTITLE_AMD_MODEL")
    if override:
        return Path(override)
    # Keep the original launcher's whitelist happy; model.bin is GGML Q8_0.
    return _base_dir() / "models" / "whisper-large-v3-turbo-ct2" / "model.bin"


def _runtime_dir() -> Path:
    override = os.environ.get("LIVESUBTITLE_AMD_RUNTIME")
    if override:
        return Path(override)
    return _base_dir() / "amd_runtime"


def _logs_dir() -> Path:
    path = _base_dir() / "logs"
    try:
        path.mkdir(parents=True, exist_ok=True)
    except OSError:
        pass
    return path


_LOG_LOCK = threading.Lock()


def _log(message: str) -> None:
    line = f"[vulkan] {message}"
    try:
        print(line, flush=True)
    except Exception:
        pass
    try:
        with _LOG_LOCK:
            with open(_logs_dir() / "amd_bridge.log", "a", encoding="utf-8") as fp:
                fp.write(time.strftime("%Y-%m-%d %H:%M:%S ") + line + "\n")
    except OSError:
        pass


def _sha256_file(path: Path) -> str | None:
    try:
        h = hashlib.sha256()
        with open(path, "rb") as fp:
            while True:
                block = fp.read(4 * 1024 * 1024)
                if not block:
                    break
                h.update(block)
        return h.hexdigest()
    except OSError:
        return None


# ---------------------------------------------------------------------------
# Windows Job Object: if the subtitle process dies (even forcibly), close the
# job and let Windows terminate the whisper server and release VRAM.
# ---------------------------------------------------------------------------
if os.name == "nt":
    class _BasicLimit(ctypes.Structure):
        _fields_ = [
            ("PerProcessUserTimeLimit", ctypes.c_longlong),
            ("PerJobUserTimeLimit", ctypes.c_longlong),
            ("LimitFlags", wintypes.DWORD),
            ("MinimumWorkingSetSize", ctypes.c_size_t),
            ("MaximumWorkingSetSize", ctypes.c_size_t),
            ("ActiveProcessLimit", wintypes.DWORD),
            ("Affinity", ctypes.c_size_t),
            ("PriorityClass", wintypes.DWORD),
            ("SchedulingClass", wintypes.DWORD),
        ]

    class _IoCounters(ctypes.Structure):
        _fields_ = [
            ("ReadOperationCount", ctypes.c_ulonglong),
            ("WriteOperationCount", ctypes.c_ulonglong),
            ("OtherOperationCount", ctypes.c_ulonglong),
            ("ReadTransferCount", ctypes.c_ulonglong),
            ("WriteTransferCount", ctypes.c_ulonglong),
            ("OtherTransferCount", ctypes.c_ulonglong),
        ]

    class _ExtendedLimit(ctypes.Structure):
        _fields_ = [
            ("BasicLimitInformation", _BasicLimit),
            ("IoInfo", _IoCounters),
            ("ProcessMemoryLimit", ctypes.c_size_t),
            ("JobMemoryLimit", ctypes.c_size_t),
            ("PeakProcessMemoryUsed", ctypes.c_size_t),
            ("PeakJobMemoryUsed", ctypes.c_size_t),
        ]

    class _KillOnCloseJob:
        def __init__(self) -> None:
            self.handle = None
            try:
                k32 = ctypes.WinDLL("kernel32", use_last_error=True)
                k32.CreateJobObjectW.restype = wintypes.HANDLE
                k32.CreateJobObjectW.argtypes = [ctypes.c_void_p, wintypes.LPCWSTR]
                k32.SetInformationJobObject.restype = wintypes.BOOL
                k32.SetInformationJobObject.argtypes = [
                    wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD,
                ]
                k32.AssignProcessToJobObject.restype = wintypes.BOOL
                k32.AssignProcessToJobObject.argtypes = [wintypes.HANDLE, wintypes.HANDLE]
                k32.CloseHandle.restype = wintypes.BOOL
                k32.CloseHandle.argtypes = [wintypes.HANDLE]
                self._k32 = k32
                handle = k32.CreateJobObjectW(None, None)
                if not handle:
                    return
                info = _ExtendedLimit()
                info.BasicLimitInformation.LimitFlags = 0x00002000  # KILL_ON_JOB_CLOSE
                if not k32.SetInformationJobObject(
                    handle, 9, ctypes.byref(info), ctypes.sizeof(info)
                ):
                    k32.CloseHandle(handle)
                    return
                self.handle = handle
            except Exception:
                self.handle = None

        def assign(self, process: subprocess.Popen) -> bool:
            if not self.handle:
                return False
            try:
                return bool(self._k32.AssignProcessToJobObject(self.handle, int(process._handle)))
            except Exception:
                return False

        def close(self) -> None:
            if self.handle:
                try:
                    self._k32.CloseHandle(self.handle)
                except Exception:
                    pass
                self.handle = None


def _decode_process_text(data: bytes | None) -> str:
    return (data or b"").decode("utf-8", errors="replace")


_DEVICE_RE = re.compile(r"ggml_vulkan:\s+(\d+)\s*=\s*(.+)$")


def discover_vulkan_devices(cli_path: Path | None = None) -> list[dict]:
    """Ask the bundled CLI for Vulkan devices (without loading any model)."""
    cli = cli_path or (_runtime_dir() / "whisper-cli.exe")
    if not cli.exists():
        return []
    flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    try:
        proc = subprocess.run(
            [str(cli), "--help"], cwd=str(cli.parent), stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=20, creationflags=flags,
        )
    except Exception as exc:
        _log(f"探测 Vulkan 设备失败: {exc}")
        return []
    text = _decode_process_text(proc.stdout) + "\n" + _decode_process_text(proc.stderr)
    devices = []
    for raw_line in text.replace("\r", "\n").split("\n"):
        match = _DEVICE_RE.search(raw_line.strip())
        if not match:
            continue
        number = int(match.group(1))
        desc = match.group(2).strip()
        devices.append({
            "index": number,
            "name": desc.split("|", 1)[0].strip(),
            "description": desc,
            "discrete": "uma: 0" in desc,
        })
    return devices


def choose_device(devices: list[dict]) -> dict | None:
    override = os.environ.get("LIVESUBTITLE_AMD_DEVICE", "").strip()
    if override:
        try:
            wanted = int(override)
        except ValueError:
            wanted = None
        if wanted is not None:
            for dev in devices:
                if dev["index"] == wanted:
                    return dev
        return None
    # Vulkan lists the discrete AMD GPU ahead of the iGPU on this machine, but
    # do not depend on ordering: prefer the non-UMA device whenever present.
    for dev in devices:
        if dev.get("discrete"):
            return dev
    return devices[0] if devices else None


def _probe_cached() -> dict:
    global _PROBE_CACHE
    with _PROBE_LOCK:
        if _PROBE_CACHE is not None:
            return _PROBE_CACHE
        rt = _runtime_dir()
        model = _model_path()
        missing = [str(p) for p in (rt / "whisper-server.exe", rt / "ggml-vulkan.dll", model) if not p.exists()]
        if missing:
            result = {"ok": False, "message": "Vulkan 组件或 Q8_0 模型缺失。"}
            _PROBE_CACHE = result
            return result
        try:
            if model.stat().st_size < 500 * 1024 * 1024:
                result = {"ok": False, "message": "本地 Whisper Q8_0 模型不完整。"}
                _PROBE_CACHE = result
                return result
        except OSError:
            result = {"ok": False, "message": "无法读取本地 Whisper Q8_0 模型。"}
            _PROBE_CACHE = result
            return result
        devices = discover_vulkan_devices(rt / "whisper-cli.exe")
        dev = choose_device(devices)
        if not devices:
            result = {"ok": False, "message": "未检测到可用的 Vulkan 显卡/驱动。"}
        elif dev is None:
            result = {"ok": False, "message": f"未找到指定的 Vulkan 设备：{os.environ.get('LIVESUBTITLE_AMD_DEVICE')}"}
        else:
            result = {
                "ok": True,
                "device_index": dev["index"],
                "device_name": dev["name"],
                "device_description": dev["description"],
                "devices": devices,
                "model": str(model),
                "runtime": str(rt),
                "message": f"Vulkan · {dev['name']} · GGML Q8_0 已就绪",
            }
        _PROBE_CACHE = result
        return result


_PROBE_CACHE: dict | None = None
_PROBE_LOCK = threading.RLock()


def probe_runtime() -> dict:
    """Return cached availability information for the UI/legacy CUDA probe."""
    return _probe_cached()


def accelerator_available() -> bool:
    return bool(probe_runtime().get("ok"))


class Segment:
    __slots__ = ("start", "end", "text", "id")

    def __init__(self, start: float, end: float, text: str, index: int = 0) -> None:
        self.start = start
        self.end = end
        self.text = text
        self.id = index

    def __repr__(self) -> str:
        return f"Segment(start={self.start}, end={self.end}, text={self.text!r})"


class Info:
    def __init__(self, duration: float, language: str | None = None, **extra) -> None:
        self.duration = duration
        self.duration_after_vad = duration
        self.language = language
        self.language_probability = None
        self.all_language_probs = None
        self.__dict__.update(extra)


def _pcm_wav(audio, sample_rate: int = _SAMPLE_RATE) -> tuple[bytes, float]:
    import numpy as np

    arr = np.asarray(audio)
    if arr.ndim > 1:
        arr = arr.mean(axis=1)
    if arr.dtype.kind in "iu":
        arr = arr.astype(np.float32) / float(32768 if arr.dtype.itemsize <= 2 else 1)
    else:
        arr = arr.astype(np.float32, copy=False)
    arr = np.clip(arr, -1.0, 1.0)
    if sample_rate != _SAMPLE_RATE:
        # The host already converts to 16 kHz. Keep a safe exact-integer fallback.
        n_out = max(1, int(round(len(arr) * _SAMPLE_RATE / float(sample_rate))))
        xp = np.linspace(0.0, 1.0, num=len(arr), endpoint=False)
        x = np.linspace(0.0, 1.0, num=n_out, endpoint=False)
        arr = np.interp(x, xp, arr).astype(np.float32)
    pcm = np.rint(arr * 32767.0).astype("<i2").tobytes()
    duration = len(arr) / float(_SAMPLE_RATE)
    header = _WAV_HEADER.pack(
        b"RIFF", 36 + len(pcm), b"WAVE", b"fmt ", 16, 1, 1, _SAMPLE_RATE,
        _SAMPLE_RATE * 2, 2, 16, b"data", len(pcm),
    )
    return header + pcm, duration


def _multipart(fields: list[tuple[str, str]], wav_bytes: bytes):
    boundary = "----LiveSubtitleAMD" + uuid.uuid4().hex
    chunks: list[bytes] = []
    for name, value in fields:
        chunks.append(f"--{boundary}\r\n".encode("ascii"))
        chunks.append(f'Content-Disposition: form-data; name="{name}"\r\n\r\n'.encode("utf-8"))
        chunks.append(str(value).encode("utf-8") + b"\r\n")
    chunks.append(f"--{boundary}\r\n".encode("ascii"))
    chunks.append(b'Content-Disposition: form-data; name="file"; filename="chunk.wav"\r\n')
    chunks.append(b"Content-Type: audio/wav\r\n\r\n")
    chunks.append(wav_bytes + b"\r\n")
    chunks.append(f"--{boundary}--\r\n".encode("ascii"))
    return boundary, b"".join(chunks)


class _VulkanBridge:
    def __init__(self) -> None:
        self._lock = threading.RLock()
        self._proc: subprocess.Popen | None = None
        self._job = None
        self._port: int | None = None
        self._device_name: str | None = None
        self._device_index: int | None = None
        self._log_path: Path | None = None
        self._log_fp = None
        self._started_at = 0.0

    @staticmethod
    def _free_port() -> int:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
            sock.bind(("127.0.0.1", 0))
            return int(sock.getsockname()[1])

    @staticmethod
    def _http_get_ok(port: int, timeout: float = 1.0) -> bool:
        conn = None
        try:
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=timeout)
            conn.request("GET", "/")
            response = conn.getresponse()
            response.read(256)
            return response.status == 200
        except Exception:
            return False
        finally:
            if conn is not None:
                try:
                    conn.close()
                except Exception:
                    pass

    def _stop_locked(self, reason: str = "shutdown") -> None:
        proc, self._proc = self._proc, None
        if proc is not None:
            _log(f"停止 whisper-server (pid={proc.pid}, reason={reason})")
            try:
                if proc.poll() is None:
                    proc.terminate()
                    try:
                        proc.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait(timeout=3)
            except Exception as exc:
                _log(f"停止 whisper-server 时出错: {exc}")
        job, self._job = self._job, None
        if job is not None:
            try:
                job.close()
            except Exception:
                pass
        fp, self._log_fp = self._log_fp, None
        if fp is not None:
            try:
                fp.close()
            except Exception:
                pass
        self._port = None

    def _start_locked(self) -> None:
        info = probe_runtime()
        if not info.get("ok"):
            raise RuntimeError(info.get("message", "Vulkan 后端不可用"))
        rt = _runtime_dir()
        server = rt / "whisper-server.exe"
        if not server.exists():
            raise RuntimeError("缺少 amd_runtime/whisper-server.exe")
        model = Path(info["model"])
        device_index = int(info["device_index"])
        port = self._free_port()
        logs = _logs_dir()
        logs.mkdir(parents=True, exist_ok=True)
        log_path = logs / "amd_whisper_server.log"
        # Keep the previous launch's log as .prev for crash diagnosis.
        try:
            if log_path.exists():
                log_path.replace(logs / "amd_whisper_server.prev.log")
        except OSError:
            pass
        # whisper.cpp uses narrow (ANSI) file APIs on Windows. The app folder
        # is often Chinese ("实时字幕"), so pass an ASCII *relative* model path
        # while the working directory is amd_runtime. This keeps the argument
        # encoding-safe without moving the 874 MB model.
        model_arg = os.path.relpath(str(model), str(rt))
        try:
            model_arg.encode("ascii")
        except UnicodeEncodeError:
            raise RuntimeError("Vulkan 模型路径包含不兼容的字符；模型文件名应保持英文。")
        log_fp = open(log_path, "wb")
        args = [
            str(server), "-m", model_arg, "-dev", str(device_index),
            "-l", "auto", "-bs", "5", "-bo", "5", "-t", "4", "-nt",
            "--host", "127.0.0.1", "--port", str(port),
        ]
        flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
        try:
            proc = subprocess.Popen(
                args, cwd=str(rt), stdin=subprocess.DEVNULL, stdout=log_fp,
                stderr=subprocess.STDOUT, creationflags=flags,
            )
        except Exception:
            log_fp.close()
            raise
        job = _KillOnCloseJob() if os.name == "nt" else None
        if job is not None:
            if not job.assign(proc):
                job.close()
                job = None
        self._proc = proc
        self._job = job
        self._log_fp = log_fp
        self._port = port
        self._log_path = log_path
        self._device_index = device_index
        deadline = time.monotonic() + float(os.environ.get("LIVESUBTITLE_AMD_START_TIMEOUT", "45"))
        ready = False
        while time.monotonic() < deadline:
            if proc.poll() is not None:
                break
            if self._http_get_ok(port):
                ready = True
                break
            time.sleep(0.15)
        log_text = ""
        try:
            log_text = log_path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            pass
        using = re.search(r"whisper_backend_init_gpu: using ([^\r\n]+)", log_text)
        if not ready:
            self._stop_locked("startup failed")
            tail = "\n".join(log_text.splitlines()[-8:])
            raise RuntimeError(f"whisper-server 启动失败或超时。日志末尾：{tail}")
        if not using or "Vulkan" not in using.group(1):
            self._stop_locked("no-vulkan")
            tail = "\n".join(log_text.splitlines()[-12:])
            raise RuntimeError(f"whisper-server 未能使用 Vulkan 后端。日志末尾：{tail}")
        self._device_name = info.get("device_name", "Vulkan GPU")
        self._started_at = time.monotonic()
        _log(
            f"Vulkan 已就绪: {self._device_name} (device={device_index}), "
            f"backend={using.group(1)}, port={port}, model={model.name}"
        )

    def ensure_started(self) -> int:
        with self._lock:
            if self._proc is not None and self._proc.poll() is None and self._port:
                return self._port
            if self._proc is not None and self._proc.poll() is not None:
                _log(f"检测到 whisper-server 已退出，code={self._proc.returncode}，准备重启")
                self._stop_locked("exited")
            self._start_locked()
            assert self._port is not None
            return self._port

    def request(self, wav_bytes: bytes, language: str | None, beam_size: int) -> dict:
        fields = [
            ("response_format", "json"),
            ("language", language or "auto"),
            ("beam_size", str(int(beam_size or 5))),
            ("temperature", "0.0"),
        ]
        boundary, body = _multipart(fields, wav_bytes)
        headers = {
            "Content-Type": f"multipart/form-data; boundary={boundary}",
            "Content-Length": str(len(body)),
            "Accept": "application/json",
            "Connection": "close",
        }
        timeout = float(os.environ.get("LIVESUBTITLE_AMD_TIMEOUT", "90"))
        last_exc: Exception | None = None
        for attempt in (1, 2):
            port = self.ensure_started()
            conn = None
            try:
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=timeout)
                conn.request("POST", "/inference", body=body, headers=headers)
                response = conn.getresponse()
                raw = response.read()
                if response.status != 200:
                    snippet = raw[:500].decode("utf-8", errors="replace")
                    raise RuntimeError(f"whisper-server HTTP {response.status}: {snippet}")
                try:
                    return json.loads(raw.decode("utf-8", errors="replace"))
                except json.JSONDecodeError as exc:
                    raise RuntimeError(f"whisper-server 返回了无法解析的响应: {exc}") from exc
            except (OSError, http.client.HTTPException) as exc:
                last_exc = exc
                if attempt == 1:
                    _log(f"推理连接失败，重建本地服务并重试一次: {exc}")
                    with self._lock:
                        self._stop_locked("connection error")
                    continue
                raise RuntimeError(f"无法连接 Vulkan whisper-server: {exc}") from exc
            finally:
                if conn is not None:
                    try:
                        conn.close()
                    except Exception:
                        pass
        raise RuntimeError(f"Vulkan whisper-server 请求失败: {last_exc}")

    def transcribe(self, audio, language: str | None = None, beam_size: int = 5) -> tuple[list[Segment], Info]:
        started = time.perf_counter()
        wav_bytes, duration = _pcm_wav(audio)
        result = self.request(wav_bytes, language, beam_size)
        elapsed = time.perf_counter() - started
        text = str(result.get("text", ""))
        segments = [Segment(0.0, duration, text, 0)]
        info = Info(duration=duration, language=language or "auto", audio_bytes=len(wav_bytes))
        self._write_metric(duration, elapsed, len(text))
        return segments, info

    def warmup(self, seconds: float = 1.0) -> float:
        """Run a short throw-away inference to compile GPU pipelines up front.

        Especially on a fresh NVIDIA driver, the first encoder invocation may
        compile shaders for 10-20 s. Doing it during UI prewarm keeps the first
        real sentence fast. The result is discarded and never written to history
        or metrics.
        """
        started = time.perf_counter()
        n = max(1, int(_SAMPLE_RATE * max(0.1, seconds)))
        pcm = bytes(n * 2)  # 16-bit mono silence
        wav = _WAV_HEADER.pack(
            b"RIFF", 36 + len(pcm), b"WAVE", b"fmt ", 16, 1, 1, _SAMPLE_RATE,
            _SAMPLE_RATE * 2, 2, 16, b"data", len(pcm),
        ) + pcm
        self.request(wav, None, 1)
        return time.perf_counter() - started

    @staticmethod
    def _write_metric(duration: float, elapsed: float, text_len: int) -> None:
        record = {
            "ts": time.strftime("%Y-%m-%dT%H:%M:%S"),
            "audio_s": round(duration, 3),
            "wall_ms": round(elapsed * 1000.0, 1),
            "rtf": round(elapsed / duration, 3) if duration > 0 else None,
            "text_chars": text_len,
            "status": "ok",
        }
        try:
            with _LOG_LOCK:
                with open(_logs_dir() / "amd_metrics.jsonl", "a", encoding="utf-8") as fp:
                    fp.write(json.dumps(record, ensure_ascii=False) + "\n")
        except OSError:
            pass

    @property
    def device_name(self) -> str | None:
        return self._device_name

    @property
    def device_index(self) -> int | None:
        return self._device_index

    def shutdown(self) -> None:
        with self._lock:
            self._stop_locked("shutdown")


_BRIDGE = _VulkanBridge()
atexit.register(_BRIDGE.shutdown)


def transcribe_with_amd(audio, language: str | None = None, beam_size: int = 5, **kwargs):
    segments, info = _BRIDGE.transcribe(audio, language=language, beam_size=beam_size)
    # faster-whisper returns a generator for segments; the host joins each .text.
    return iter(segments), info


def bridge_pid() -> int | None:
    proc = _BRIDGE._proc
    return proc.pid if proc is not None and proc.poll() is None else None
