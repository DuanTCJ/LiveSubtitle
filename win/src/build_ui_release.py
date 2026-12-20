"""Assemble the new Apple-light PySide6 UI release on E: drive.

Prerequisite: PyInstaller has built ui/main.py into build/pyinstaller-dist/实时字幕.
Run:
    E:\\LiveSubtitle-AMD\\.venv\\Scripts\\python.exe E:\\LiveSubtitle-AMD\\src\\build_ui_release.py
"""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import time
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PYI_APP = ROOT / "build" / "pyinstaller-dist" / "实时字幕"
SRC_GPU = ROOT / "src" / "gpu_py"
DOCS = ROOT / "src" / "release_docs"
RUNTIME = ROOT / "work" / "runtime" / "vulkan-1.8.4"
ICON = ROOT / "work" / "app-final-verify" / "实时字幕" / "_internal" / "assets" / "livesubtitle.ico"
DIST = ROOT / "dist"
STAGE = DIST / "LiveSubtitle-Vulkan-Portable"
APP = STAGE / "实时字幕"
ZIP_PATH = DIST / "LiveSubtitle-Vulkan-Portable.zip"
RUNTIME_ZIP_SHA = "e0d20a0f92e31b98adc0faf71172efc810b701e6391a9d858ca045bff26f77cd"
RUNTIME_FILES = ["whisper-server.exe", "whisper-cli.exe", "whisper.dll", "ggml.dll",
                 "ggml-base.dll", "ggml-cpu.dll", "ggml-vulkan.dll", "vulkan-1.dll"]


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fp:
        while True:
            b = fp.read(4 * 1024 * 1024)
            if not b:
                break
            h.update(b)
    return h.hexdigest()


def write_json(path: Path, obj):
    path.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def main() -> int:
    t0 = time.time()
    if not (PYI_APP / "实时字幕.exe").exists():
        raise RuntimeError("请先用 PyInstaller 构建新的 ui/main.py（build/pyinstaller-dist/实时字幕）。")
    if STAGE.exists():
        resolved = STAGE.resolve()
        if DIST.resolve() not in resolved.parents:
            raise RuntimeError("拒绝清理 dist 以外的目录")
        shutil.rmtree(STAGE)
    DIST.mkdir(parents=True, exist_ok=True)
    print("[1/6] 复制 PySide6 新界面程序…", flush=True)
    shutil.copytree(PYI_APP, APP)

    print("[2/6] 放入 Vulkan 桥接与运行时（模型改由首启安装器下载）…", flush=True)
    (APP / "gpu_py").mkdir(parents=True, exist_ok=True)
    shutil.copy2(SRC_GPU / "amd_bridge.py", APP / "gpu_py" / "amd_bridge.py")
    rt = APP / "amd_runtime"; rt.mkdir(parents=True, exist_ok=True)
    for f in RUNTIME_FILES:
        src = RUNTIME / f
        if not src.exists():
            raise RuntimeError(f"missing runtime file {src}")
        shutil.copy2(src, rt / f)
    (APP / "models").mkdir(exist_ok=True)
    (APP / "models" / "README.txt").write_text(
        "模型不随轻量包附带。首次双击实时字幕.exe时，程序内安装器会自动下载并校验：\n"
        "Whisper large-v3-turbo Q8_0、Paraformer 流式模型、SenseVoice 精校模型，共约 1.26 GB。\n"
        "下载一次后即可离线使用；请勿手动删除本目录下的模型文件。\n", encoding="utf-8")
    (APP / "assets").mkdir(exist_ok=True)
    if ICON.exists():
        shutil.copy2(ICON, APP / "assets" / "livesubtitle.ico")

    print("[3/6] 写入默认设置与文档…", flush=True)
    write_json(APP / "ui_config.json", {
        "engine": "amd", "display_mode": "short", "click_through": True,
        "write_text_log": True, "font_size": 17, "opacity": 72, "replace": {},
    })
    for p in sorted(DOCS.iterdir()):
        dst = APP / p.name
        if p.is_dir():
            if dst.exists(): shutil.rmtree(dst)
            shutil.copytree(p, dst)
        elif p.name != "使用说明.txt.new":
            shutil.copy2(p, dst)

    print("[4/6] 写构建信息与校验值…", flush=True)
    key_files = ["实时字幕.exe", "amd_runtime/whisper-server.exe", "amd_runtime/ggml-vulkan.dll",
                 "amd_runtime/vulkan-1.dll", "models/README.txt",
                 "gpu_py/amd_bridge.py", "ui_config.json"]
    sum_lines = [f"{sha256(APP / rel)}  {rel}" for rel in key_files if (APP / rel).exists()]
    (APP / "SHA256SUMS.txt").write_text("\n".join(sum_lines) + "\n", encoding="utf-8")
    info = {
        "name": "LiveSubtitle Vulkan · Apple-light UI",
        "version": "2.3.0",
        "built_at": time.strftime("%Y-%m-%d %H:%M:%S %z"),
        "platform": "Windows x64",
        "ui": {"framework": "PySide6 6.12.1 (Qt 6.12.1)", "style": "light grey translucent rounded cards, left navigation"},
        "backend": {
            "streaming": "sherpa-onnx 2.0.4 streaming Paraformer (CPU)",
            "refine_vulkan": "whisper.cpp v1.8.4 Vulkan + GGML Whisper large-v3-turbo Q8_0 (AMD / NVIDIA / any Vulkan GPU)",
            "refine_cpu": "sherpa-onnx SenseVoice int8",
            "audio": "pyaudiowpatch WASAPI loopback, deterministic default output selection",
        },
        "models": {"bundled": False, "installed_by": "in-app first-run model setup window",
                   "download_total_bytes": 1350940311, "download_mirror": "hf-mirror.com -> huggingface.co",
                   "verification": "per-file SHA-256", "manifest_source": "ui/model_setup.py"},
        "runtime": {"whisper_cpp": "v1.8.4", "prebuilt": "lemonade-sdk/whisper.cpp-rocm v1.8.4 windows-vulkan-x64",
                    "prebuilt_asset_sha256": RUNTIME_ZIP_SHA},
        "key_sha256": dict(reversed(line.split("  ", 1)) for line in sum_lines),
    }
    write_json(APP / "BUILD-INFO.json", info)

    print("[5/6] 压缩便携包…", flush=True)
    if ZIP_PATH.exists(): ZIP_PATH.unlink()
    with zipfile.ZipFile(ZIP_PATH, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=4, allowZip64=True) as zf:
        for base, dirs, files in os.walk(STAGE):
            dirs[:] = sorted(d for d in dirs if d not in ("__pycache__", "logs", "history", "exports"))
            for fname in sorted(files):
                p = Path(base) / fname
                zf.write(p, (Path(base).relative_to(STAGE) / fname).as_posix())
    zh = sha256(ZIP_PATH)
    (DIST / "LiveSubtitle-Vulkan-Portable.zip.sha256.txt").write_text(f"{zh}  {ZIP_PATH.name}\n", encoding="utf-8")
    print("[6/6] 完成", flush=True)
    print(json.dumps({"zip": str(ZIP_PATH), "zip_bytes": ZIP_PATH.stat().st_size, "zip_sha256": zh,
                      "stage": str(STAGE), "seconds": round(time.time() - t0, 1)}, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
