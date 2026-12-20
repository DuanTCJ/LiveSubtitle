#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$PATH"

PY312_BIN="${PY312_BIN:-}"
for candidate in \
  "$PY312_BIN" \
  "/opt/homebrew/bin/python3.12" \
  "/usr/local/bin/python3.12" \
  "/Library/Frameworks/Python.framework/Versions/3.12/bin/python3.12" \
  "$(command -v python3.12 2>/dev/null || true)"; do
  if [[ -n "$candidate" && -x "$candidate" ]]; then
    PY312_BIN="$candidate"
    break
  fi
done

if [[ -z "$PY312_BIN" ]]; then
  if command -v brew >/dev/null 2>&1; then
    echo "[setup_python] 未检测到系统 Python 3.12，正在通过 Homebrew 安装 python@3.12..."
    brew install python@3.12
    PY312_BIN="$(command -v python3.12 || echo /opt/homebrew/bin/python3.12)"
  else
    echo "Error: 未检测到系统 Python 3.12，请先运行: brew install python@3.12" >&2
    exit 1
  fi
fi

if [[ ! -x "$PY312_BIN" ]]; then
  echo "Error: Python 3.12 不可用: $PY312_BIN" >&2
  exit 1
fi

UV_BIN="${UV_BIN:-$(command -v uv || true)}"
PKGS=(
  "websockets>=13.0"
  "numpy>=1.26.0"
  "mlx>=0.20.0"
  "mlx-whisper>=0.4.0"
  "python-docx>=1.1.0"
  "huggingface-hub>=0.24.0"
)

echo "[setup_python] 正在将依赖安装到系统 Python 3.12 ($PY312_BIN)..."
if [[ -n "$UV_BIN" && -x "$UV_BIN" ]]; then
  "$UV_BIN" pip install --system --break-system-packages --python "$PY312_BIN" "${PKGS[@]}"
else
  "$PY312_BIN" -m pip install --break-system-packages "${PKGS[@]}"
fi

echo "[setup_python] 正在校验系统 Python 3.12 的 MLX GPU 与核心依赖..."
"$PY312_BIN" -c "
import platform, mlx.core as mx, mlx_whisper, websockets, docx
print(f'System Python {platform.python_version()} · {mx.default_device()}')
"
echo "[setup_python] 系统级依赖安装完成。"
