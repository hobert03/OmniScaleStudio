#!/usr/bin/env bash
set -euo pipefail

# One-click helper for users cloning OmniScale Studio from GitHub:
# 1. Downloads the 6 pre-trained 2TO5.1 / 2TO7.1 separation weights from HuggingFace (ChanTrail/Separator)
# 2. Sets up the macOS ARM64 Python 3.9 virtual environment inside Engines/surround_upmixer/.venv

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SURROUND_DIR="${ROOT_DIR}/Engines/surround_upmixer"
MODELS_DIR="${SURROUND_DIR}/separator/models"
BASE_URL="https://huggingface.co/ChanTrail/Separator/resolve/main"

mkdir -p "${MODELS_DIR}"

MODELS=(
  "dbs_tiger_dnr.safetensors"
  "bandit_v2_multi.ckpt"
  "sfc_locoformer_medium_dnr.pth"
  "BS-Rofo-SW-Fixed.ckpt"
  "logic_bs_roformer.ckpt"
)

echo "⬇️  Downloading 2TO5.1 / 2TO7.1 separation weights into ${MODELS_DIR}..."
for f in "${MODELS[@]}"; do
  if [ -f "${MODELS_DIR}/${f}" ]; then
    echo "  ✓ Already exists: ${f}"
  else
    echo "  ↓ Downloading ${f}..."
    curl -L --fail --progress-bar "${BASE_URL}/${f}" -o "${MODELS_DIR}/${f}"
  fi
done
# logic_roformer.pt is byte-identical to logic_bs_roformer.ckpt (saves 667 MB!)
ln -sf "logic_bs_roformer.ckpt" "${MODELS_DIR}/logic_roformer.pt"

if [ ! -d "${SURROUND_DIR}/.venv" ]; then
  echo "🐍 Creating macOS ARM64 Python 3.9 .venv..."
  PY_BIN="$(command -v python3.9 || command -v python3)"
  "${PY_BIN}" -m venv "${SURROUND_DIR}/.venv"
  "${SURROUND_DIR}/.venv/bin/python" -m pip install --upgrade pip
  "${SURROUND_DIR}/.venv/bin/pip" install -r "${SURROUND_DIR}/requirements-macos-py39.txt"
fi

echo "✅ 2TO5.1 / 2TO7.1 runtime & models ready! Run ./Scripts/build_app_bundle.sh to build self-contained OmniScaleStudio.app."
