#!/usr/bin/env bash
# Idempotent install of the speech-to-speech server.
# Usage: ./scripts/install.sh
# Does NOT write the systemd unit or Hermes config — those need your
# dashboard URL and Local Live key (see INSTALL.md).
set -euo pipefail

VENV="$HOME/src/s2s-server"
PY="$VENV/bin/python"

# 1. uv
if ! command -v uv >/dev/null 2>&1; then
  echo ">> Installing uv"
  curl -LsSf https://astral.sh/uv/install.sh | sh
fi
export PATH="$HOME/.local/bin:$PATH"

# 2. venv
if [ ! -x "$PY" ]; then
  echo ">> Creating venv (Python 3.12)"
  uv venv "$VENV" --python 3.12
fi

# 3. speech-to-speech[kokoro] with CPU torch first
if ! "$PY" -c "import speech_to_speech" >/dev/null 2>&1; then
  echo ">> Installing speech-to-speech[kokoro] (CPU torch)"
  uv pip install --python "$PY" \
    --index-strategy unsafe-best-match \
    --index-url https://download.pytorch.org/whl/cpu \
    --extra-index-url https://pypi.org/simple \
    'speech-to-speech[kokoro]'
fi

# 4. spaCy English model (Kokoro G2P — not pulled automatically)
if ! "$PY" -c "import en_core_web_sm" >/dev/null 2>&1; then
  echo ">> Installing en_core_web_sm (Kokoro G2P)"
  uv pip install --python "$PY" \
    https://github.com/explosion/spacy-models/releases/download/en_core_web_sm-3.8.0/en_core_web_sm-3.8.0-py3-none-any.whl
fi

# 5. Verify
echo ">> Verifying"
"$PY" - <<'PY'
import torch, torchaudio, spacy
from kokoro import KPipeline
import nano_parakeet
print("ok  torch", torch.__version__, "cuda", torch.cuda.is_available())
print("ok  torchaudio", torchaudio.__version__)
print("ok  spacy", spacy.__version__)
print("ok  kokoro + nano-parakeet importable")
PY

echo ">> Done. Next: mint/fetch the Local Live key, then set up the systemd unit (INSTALL.md §4–5)."