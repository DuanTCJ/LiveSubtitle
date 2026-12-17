#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BACKEND_DIR="$MACOS_DIR/backend"
VENV_DIR="$BACKEND_DIR/.venv"

UV_BIN="${UV_BIN:-$(command -v uv || echo /opt/homebrew/bin/uv)}"
if [[ ! -x "$UV_BIN" ]]; then
  echo "Error: uv not found. Install via: brew install uv" >&2
  exit 1
fi

echo "[setup_python] Creating Python 3.12 venv at $VENV_DIR..."
"$UV_BIN" venv --python 3.12 --allow-existing "$VENV_DIR"

echo "[setup_python] Installing core + MLX + sherpa-onnx dependencies..."
CORE_PKGS=(
  "websockets>=13.0"
  "numpy>=1.26.0"
  "pydantic>=2.7.0"
  "sherpa-onnx>=1.10.0"
  "mlx>=0.20.0"
  "mlx-whisper>=0.4.0"
  "mlx-lm>=0.20.0"
  "python-docx>=1.1.0"
  "huggingface-hub>=0.24.0"
)

if ! "$UV_BIN" pip install --python "$VENV_DIR/bin/python" "${CORE_PKGS[@]}" "parakeet-mlx>=0.2.0"; then
  echo "[setup_python] Full install with parakeet-mlx hit a conflict; installing core + mlx-whisper first..."
  "$UV_BIN" pip install --python "$VENV_DIR/bin/python" "${CORE_PKGS[@]}"
  echo "[setup_python] Attempting parakeet-mlx separately..."
  "$UV_BIN" pip install --python "$VENV_DIR/bin/python" "parakeet-mlx" || \
    echo "[setup_python] Warning: parakeet-mlx could not be installed; mlx-whisper and sensevoice-cpu remain available."
fi

echo "[setup_python] Verifying MLX GPU device and core imports..."
"$VENV_DIR/bin/python" -c "
import mlx.core as mx
import mlx_whisper
import sherpa_onnx
import websockets
import docx
print('MLX default device:', mx.default_device())
try:
    import parakeet_mlx
    print('parakeet_mlx: available')
except Exception as e:
    print('parakeet_mlx: unavailable ->', e)
try:
    import mlx_lm
    print('mlx_lm: available')
except Exception as e:
    print('mlx_lm: unavailable ->', e)
"
echo "[setup_python] Done."
