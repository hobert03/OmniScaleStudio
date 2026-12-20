#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

export PATH="/opt/homebrew/bin:/usr/local/bin:/Library/Frameworks/Python.framework/Versions/3.9/bin:$PATH"

# Self-heal broken .venv symlink when app bundle is transferred to another Mac
if [ -d ".venv" ] && [ ! -x ".venv/bin/python3" ]; then
  PY39="$(command -v python3.9 || command -v python3 || true)"
  if [ -n "$PY39" ]; then
    ln -sf "$PY39" .venv/bin/python3.9
    ln -sf python3.9 .venv/bin/python3
    ln -sf python3.9 .venv/bin/python
  fi
fi

if [ ! -d ".venv" ]; then
  echo "未找到 .venv，正在使用 Python 3.9 建立虛擬環境..."
  PYTHON_BIN="$(command -v python3.9 || command -v python3)"
  "$PYTHON_BIN" -m venv .venv
  .venv/bin/python -m pip install --upgrade pip
  .venv/bin/pip install -r requirements-macos-py39.txt
fi

exec .venv/bin/python -X utf8 main.py
