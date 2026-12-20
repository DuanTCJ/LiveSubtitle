from __future__ import annotations

import argparse
import json
import os
import threading
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Dict, Iterable, List, Optional


def resolve_data_dir(explicit: Optional[str] = None) -> Path:
    if explicit:
        base = Path(explicit).expanduser()
    elif os.environ.get("LIVESUBTITLE_DATA_DIR"):
        base = Path(os.environ["LIVESUBTITLE_DATA_DIR"]).expanduser()
    else:
        base = Path.home() / "Library" / "Application Support" / "LiveSubtitle"
    base.mkdir(parents=True, exist_ok=True)
    return base


@dataclass(frozen=True)
class ModelSpec:
    key: str
    display_name: str
    repo_id: str
    subdir: str
    required_files: tuple[str, ...]
    allow_patterns: Optional[tuple[str, ...]] = None
    approx_size_mb: int = 0
    role: str = ""


DEFAULT_MODEL_SPECS: Dict[str, ModelSpec] = {
    "mlx_whisper": ModelSpec(
        key="mlx_whisper",
        display_name="Whisper MLX (v3 Turbo 8bit 多语种)",
        repo_id="mlx-community/whisper-large-v3-turbo-8bit",
        subdir="whisper-large-v3-turbo-8bit",
        required_files=("config.json",),
        allow_patterns=None,
        approx_size_mb=865,
        role="refine",
    ),
}


ProgressCallback = Callable[[str, float, str, str], None]


def _dir_size_bytes(path: Path) -> int:
    if not path.exists():
        return 0
    total = 0
    for p in path.rglob("*"):
        if p.is_file() and not p.is_symlink():
            try:
                total += p.stat().st_size
            except OSError:
                pass
    return total


class ModelManager:
    def __init__(
        self,
        data_dir: Optional[Path] = None,
        hf_endpoint: str = "",
        repo_overrides: Optional[Dict[str, str]] = None,
    ) -> None:
        self.data_dir = resolve_data_dir(str(data_dir) if data_dir else None)
        self.models_dir = self.data_dir / "models"
        self.models_dir.mkdir(parents=True, exist_ok=True)
        self.hf_endpoint = hf_endpoint.strip() or os.environ.get("HF_ENDPOINT", "").strip()
        self._repo_overrides: Dict[str, str] = dict(repo_overrides or {})
        self._lock = threading.Lock()
        self._downloading: set[str] = set()

    def set_hf_endpoint(self, endpoint: str) -> None:
        self.hf_endpoint = endpoint.strip()
        if self.hf_endpoint:
            os.environ["HF_ENDPOINT"] = self.hf_endpoint

    def set_repo_override(self, key: str, repo_id: str) -> None:
        if repo_id and repo_id.strip():
            self._repo_overrides[key] = repo_id.strip()

    def get_spec(self, key: str) -> ModelSpec:
        base = DEFAULT_MODEL_SPECS[key]
        override = self._repo_overrides.get(key)
        if override and override != base.repo_id:
            subdir = override.split("/")[-1]
            return ModelSpec(
                key=base.key,
                display_name=base.display_name,
                repo_id=override,
                subdir=subdir,
                required_files=base.required_files,
                allow_patterns=base.allow_patterns,
                approx_size_mb=base.approx_size_mb,
                role=base.role,
            )
        return base

    def model_path(self, key: str) -> Path:
        spec = self.get_spec(key)
        return self.models_dir / spec.subdir

    def is_ready(self, key: str) -> bool:
        spec = self.get_spec(key)
        target = self.model_path(key)
        if not target.is_dir():
            return False
        def present(name: str) -> bool:
            path = target / name
            return path.is_file() and path.stat().st_size > 0

        try:
            if not all(present(name) for name in spec.required_files):
                return False
            if spec.allow_patterns is not None:
                return True
            if not isinstance(json.loads((target / "config.json").read_text()), dict):
                return False
            indices = list(target.glob("*.safetensors.index.json"))
            if indices:
                for index in indices:
                    shards = json.loads(index.read_text())["weight_map"].values()
                    if not shards or not all(present(name) for name in set(shards)):
                        return False
                return True
            return any(present(name) for name in (
                "model.safetensors", "weights.safetensors", "weights.npz", "model.npz"
            ))
        except (OSError, ValueError, TypeError, KeyError, AttributeError):
            return False

    def status_all(self) -> List[Dict[str, object]]:
        items: List[Dict[str, object]] = []
        for key in DEFAULT_MODEL_SPECS:
            spec = self.get_spec(key)
            path = self.model_path(key)
            ready = self.is_ready(key)
            downloading = key in self._downloading
            items.append(
                {
                    "key": key,
                    "name": spec.display_name,
                    "repo_id": spec.repo_id,
                    "role": spec.role,
                    "ready": ready,
                    "downloading": downloading,
                    "path": str(path),
                    "size_bytes": _dir_size_bytes(path) if path.exists() else 0,
                    "approx_size_mb": spec.approx_size_mb,
                }
            )
        # Older builds could install another Whisper quantization. Keep it
        # removable without offering it as a second active engine.
        configured = {item["path"] for item in items}
        for path in sorted(self.models_dir.glob("whisper-large-v3-turbo-[0-9]bit")):
            if str(path) in configured or path.is_symlink() or not path.is_dir():
                continue
            if not (path / "config.json").is_file() or not any(path.glob("*.safetensors")):
                continue
            items.append({
                "key": f"local:{path.name}", "name": f"Whisper Turbo {path.name.rsplit('-', 1)[-1]}（其他版本）",
                "repo_id": f"mlx-community/{path.name}", "role": "local",
                "ready": True, "downloading": False, "path": str(path),
                "size_bytes": _dir_size_bytes(path),
            })
        return items

    def download_model(
        self,
        key: str,
        progress_cb: Optional[ProgressCallback] = None,
    ) -> Path:
        spec = self.get_spec(key)
        target = self.model_path(key)
        target.mkdir(parents=True, exist_ok=True)

        if self.is_ready(key):
            if progress_cb:
                progress_cb(key, 100.0, "ready", "Model already present")
            return target

        with self._lock:
            if key in self._downloading:
                if progress_cb:
                    progress_cb(key, 0.0, "downloading", "Download already in progress")
                return target
            self._downloading.add(key)

        try:
            if self.hf_endpoint:
                os.environ["HF_ENDPOINT"] = self.hf_endpoint
            endpoint = self.hf_endpoint or None

            from huggingface_hub import hf_hub_download, snapshot_download

            if progress_cb:
                progress_cb(key, 2.0, "downloading", f"Downloading {spec.repo_id}...")

            if spec.allow_patterns:
                total_files = len(spec.allow_patterns)
                for idx, filename in enumerate(spec.allow_patterns, start=1):
                    hf_hub_download(
                        repo_id=spec.repo_id,
                        filename=filename,
                        local_dir=str(target),
                        endpoint=endpoint,
                    )
                    pct = round(idx * 100.0 / total_files, 1)
                    if progress_cb:
                        progress_cb(
                            key,
                            min(pct, 99.0),
                            "downloading",
                            f"Downloaded {filename} ({idx}/{total_files})",
                        )
            else:
                stop_poll = threading.Event()
                expected_bytes = max(1, spec.approx_size_mb * 1024 * 1024)

                def _poll_size() -> None:
                    while not stop_poll.wait(0.6):
                        cur = _dir_size_bytes(target)
                        mb = cur / (1024.0 * 1024.0)
                        pct = min(98.0, max(2.0, cur * 100.0 / expected_bytes))
                        if progress_cb:
                            progress_cb(key, round(pct, 1), "downloading", f"{mb:.0f} MB")

                poller = threading.Thread(target=_poll_size, daemon=True)
                poller.start()
                try:
                    snapshot_download(
                        repo_id=spec.repo_id,
                        local_dir=str(target),
                        endpoint=endpoint,
                    )
                finally:
                    stop_poll.set()
                    poller.join(timeout=1.0)

            if not self.is_ready(key):
                raise RuntimeError(f"{spec.display_name} 模型文件不完整，请重试下载")
            if progress_cb:
                progress_cb(key, 100.0, "ready", "Ready")
            return target
        except Exception as exc:
            if progress_cb:
                progress_cb(key, 0.0, "error", str(exc))
            raise
        finally:
            with self._lock:
                self._downloading.discard(key)

    def ensure_models(
        self,
        keys: Iterable[str],
        progress_cb: Optional[ProgressCallback] = None,
    ) -> Dict[str, Path]:
        results: Dict[str, Path] = {}
        for key in keys:
            if key not in DEFAULT_MODEL_SPECS:
                continue
            results[key] = self.download_model(key, progress_cb=progress_cb)
        return results


def _cli() -> None:
    parser = argparse.ArgumentParser(description="LiveSubtitle macOS model manager")
    parser.add_argument("--data-dir", type=str, default=None, help="Override data directory")
    parser.add_argument("--hf-endpoint", type=str, default="", help="Optional HuggingFace mirror endpoint")
    parser.add_argument("--list", action="store_true", help="List model status")
    parser.add_argument(
        "--ensure-mvp",
        action="store_true",
        help="Ensure MVP models (streaming_paraformer + mlx_whisper) are downloaded",
    )
    parser.add_argument(
        "--download",
        nargs="+",
        choices=list(DEFAULT_MODEL_SPECS.keys()),
        help="Download specific models",
    )
    args = parser.parse_args()

    mgr = ModelManager(data_dir=Path(args.data_dir) if args.data_dir else None, hf_endpoint=args.hf_endpoint)

    def _print_progress(name: str, pct: float, status: str, msg: str) -> None:
        print(f"[{name}] {status:11s} {pct:5.1f}% - {msg}", flush=True)

    if args.ensure_mvp:
        mgr.ensure_models(["mlx_whisper"], progress_cb=_print_progress)
    if args.download:
        mgr.ensure_models(args.download, progress_cb=_print_progress)
    if args.list or (not args.ensure_mvp and not args.download):
        for item in mgr.status_all():
            size_mb = item["size_bytes"] / (1024 * 1024)
            state = "READY" if item["ready"] else "MISSING"
            print(f"{item['key']:22s} {state:8s} {size_mb:7.1f} MB  {item['repo_id']}")


if __name__ == "__main__":
    _cli()
