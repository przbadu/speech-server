# Installing the speech-to-speech server (Conduit Local Live voice)

Step-by-step, verifiable, with every pitfall that cost real time on the
reference machine (Ubuntu, CPU-only, no GPU, no sudo for the server itself).
Verified working December 2026.

## 1. Pieces and their roles

| Piece | Role | Cost |
|---|---|---|
| Hugging Face `speech-to-speech` package | the pipeline: STT + turn detection + TTS + WebSocket server | free, open source |
| Kokoro (`--tts kokoro`) | text-to-speech voice model | free, local |
| Parakeet via `nano-parakeet` (default STT) | speech-to-text | free, local |
| Conduit `conduit_push` plugin Local Live route | the "brain": answers each turn as Hermes | your own LLM setup |
| Conduit app | phone UI + relay | free |

Nothing in the audio path is a paid cloud service.

## 2. Prerequisites

- Linux machine (CPU-only is fine; GPU works too).
- Python 3.12 available (Kokoro is tested on 3.12; the reference box used 3.12.16).
- [`uv`](https://docs.astral.sh/uv/) installed:
  ```bash
  curl -LsSf https://astral.sh/uv/install.sh | sh
  ```
- Hermes installed with the `conduit_push` plugin (plugin 0.42+ required for
  Local Live) and a reachable dashboard URL (LAN or Tailscale, e.g.
  `https://hermes-host.tail1bcba.ts.net`).
- Conduit app paired with that Hermes.
- Roughly 8 GB free RAM for two pipelines (≈7.5 GB RSS observed).

## 3. Install the speech server

```bash
# 3.1 Create a Python 3.12 virtualenv
uv venv ~/src/s2s-server --python 3.12

# 3.2 Install speech-to-speech with Kokoro extra, CPU torch wheels first
uv pip install --python ~/src/s2s-server/bin/python \
  --index-strategy unsafe-best-match \
  --index-url https://download.pytorch.org/whl/cpu \
  --extra-index-url https://pypi.org/simple \
  'speech-to-speech[kokoro]'

# 3.3 Kokoro's G2P needs the spaCy English model (NOT pulled automatically)
uv pip install --python ~/src/s2s-server/bin/python \
  https://github.com/explosion/spacy-models/releases/download/en_core_web_sm-3.8.0/en_core_web_sm-3.8.0-py3-none-any.whl
```

### Pitfalls

- **The pytorch-CPU-first index trick** avoids pulling multi-GB CUDA wheels on
  CPU/AMD boxes. `--index-url` alone REPLACES PyPI (resolution fails) — always
  pair it with `--extra-index-url https://pypi.org/simple`.
- **`libportaudio2`** is missing on a fresh box and apt needs sudo: ignore it.
  `speech-to-speech serve` does NOT need PortAudio (only the `talk` client
  imports `sounddevice` at runtime). You may see
  `OSError: PortAudio library not found` from an import — harmless for `serve`.

### Verified known-good versions

```
speech-to-speech 1.1.0    kokoro 0.9.4       nano-parakeet 0.2.1
spacy 3.8.18              torch 2.15.0+cpu   torchaudio 2.11.1+cpu
transformers 5.24.1       fastapi 0.165.0    Python 3.12.16
en-core-web-sm 3.8.0
```

### Verify install

```bash
~/src/s2s-server/bin/python -c "
import torch; print('torch', torch.__version__)
import torchaudio; print('torchaudio', torchaudio.__version__)
import spacy; print('spacy', spacy.__version__)
from kokoro import KPipeline; print('kokoro OK')
import nano_parakeet; print('parakeet OK')
print('cuda', torch.cuda.is_available())   # should be False for CPU-only
"
```

## 4. Get the Local Live model address and key

The speech server needs an OpenAI-compatible "model address" to ask for the
words of each reply. Conduit's plugin provides one:

- **Model address**: `https://<YOUR_DASHBOARD>/api/plugins/conduit_push/local-live/v1`
- **Key**: the Local Live key, scoped to those two model routes only.

### Option A: from Conduit (preferred)

1. Open Conduit app → Settings → Voice → Local Live.
2. Copy the model address and key shown there.

### Option B: read from the key file (if it exists)

```bash
python3 -c "import json; print(json.load(open('$HOME/.hermes/conduit-local-live.json'))['api_key'])"
```

### Option C: mint it locally (fallback)

If Local Live has never been enabled and you don't have access to Conduit, you
can mint it with the same format the plugin uses (cll1.<profile-part>.<secret>):

```bash
# For the default profile:
python3 scripts/mint-key.py
```

The key is stored at `~/.hermes/conduit-local-live.json` (mode 600). It is
per-profile: different profiles get different keys.

### Verify the key works BEFORE wiring anything

```bash
DASHBOARD=https://your-dashboard.tail1bcba.ts.net:9119
KEY="$(python3 -c "import json; print(json.load(open('$HOME/.hermes/conduit-local-live.json'))['api_key'])")"

curl -s -H "Authorization: Bearer $KEY" \
  "$DASHBOARD/api/plugins/conduit_push/local-live/v1/models"
# Must return: {"object":"list","data":[{"id":"conduit"}]}

curl -s -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
  -d '{"model":"conduit","messages":[{"role":"user","content":"hi"}]}' \
  "$DASHBOARD/api/plugins/conduit_push/local-live/v1/chat/completions"
# With no call open: "Conduit isn't in a Local Live call right now." — this proves the route is alive.
```

**Note:** The key is scoped to the two `/v1/…` model routes only. A 401 on the
status or test routes with a valid key is **expected**, not a broken key. Keys
rotate: issuing a new one in Conduit Settings stops old keys within ~30 s
across processes.

## 5. Run the server as a systemd user service

Create `~/.config/systemd/user/speech-to-speech.service` (template:
[`speech-to-speech.service.example`](speech-to-speech.service.example)):

```ini
[Unit]
Description=Hugging Face speech-to-speech server (Conduit Local Live voice)
After=network-online.target

[Service]
Type=simple
ExecStart=%h/src/s2s-server/bin/speech-to-speech serve \
  --llm_backend chat-completions \
  --responses_api_base_url https://<YOUR_DASHBOARD>/api/plugins/conduit_push/local-live/v1 \
  --responses_api_api_key <LOCAL_LIVE_KEY> \
  --model_name conduit \
  --stream_batch_sentences 1 \
  --num_pipelines 2 \
  --tts kokoro
Restart=on-failure
RestartSec=3
MemoryMax=12G
Nice=5

[Install]
WantedBy=default.target
```

### Flag reference

| Flag | Why |
|---|---|
| `--llm_backend chat-completions` | points the server at Conduit's OpenAI-compatible route instead of a local LLM |
| `--model_name conduit` | the id the `/v1/models` route advertises |
| `--stream_batch_sentences 1` | speaks each sentence as Hermes writes it (low latency) |
| `--num_pipelines 2` | lets Conduit listen and speak on two sockets at once — required for Classic voice overlap |
| `--tts kokoro` | Kokoro voice (default voice `bm_fable`; change with `--kokoro_voice`) |
| `MemoryMax=12G` | two pipelines ≈ 7.5 GB RSS; 8G gets OOM-killed |

### Enable

```bash
systemctl --user daemon-reload
systemctl --user enable --now speech-to-speech.service
loginctl enable-linger $USER               # survives logout
```

The server now listens on `ws://127.0.0.1:8765/v1/realtime` (default HF STS port).

### Watch the warmup

```bash
journalctl --user -u speech-to-speech.service -f
```

Look for:
- `KokoroTTSHandler warmed up`
- `ParakeetTDTSTTHandler: Model warmed up and ready`
- `ChatCompletionsApiModelHandler: warmed up! time: … s` (LLM warmup succeeds)
- `OpenAI Realtime API starting on ws://127.0.0.1:8765/v1/realtime`

### Smoke tests

```bash
# Port must be listening
ss -tlnp | grep 8765

# WebSocket handshake should return a session.created event
cd ~/src/s2s-server && ./bin/python -c '
import asyncio, websockets
async def test():
    async with websockets.connect("ws://127.0.0.1:8765/v1/realtime") as ws:
        msg = await asyncio.wait_for(ws.recv(), timeout=10)
        print(msg[:200])
asyncio.run(test())
'
```

## 6. Hermes-side config

In `~/.hermes/config.yaml` (or via CLI):

```bash
hermes config set voice.speech_server.url ws://127.0.0.1:8765/v1/realtime
hermes config set voice.speech_server.drive_turns false
```

The warning "not a recognized key" is expected — the plugin reads it anyway.
No gateway restart needed: the plugin re-reads config per call.

Rules on the URL: plain `ws://` is only accepted for loopback, private,
link-local and Tailscale addresses. A public host needs `wss://`.
speech-to-speech has no authentication of its own, so keep it on your network
— the plugin relays everything, the server never needs to be exposed outside
your LAN/tailnet.

## 7. Conduit app settings

1. Conduit → Settings → Voice: set the speech server (this writes the same
   `voice.speech_server` keys as step 6).
2. Conduit → Settings → Voice → Local Live: confirm the model address and key
   match what you put in the systemd unit (step 4–5).
3. Start a voice call. speech-to-speech listens, decides when you've finished,
   asks the Local Live route for the reply, and speaks it in Kokoro's voice.

## 8. Verification checklist

From the Hermes host:

```bash
# 1. Server running and listening
systemctl --user status speech-to-speech.service
ss -tlnp | grep 8765

# 2. Model route reachable with the key
curl -s -H "Authorization: Bearer <KEY>" \
  https://<YOUR_DASHBOARD>/api/plugins/conduit_push/local-live/v1/models

# 3. The warmup request succeeded in logs
journalctl --user -u speech-to-speech.service --since "5 min ago" | \
  grep -i "warmed up"

# 4. WebSocket handshake
# (see smoke test in step 5)
```

Then make a real call from the phone and confirm you hear Kokoro answer.

## 9. Pitfalls recap

- A TCP port that accepts then resets every HTTP/WS probe is a non-HTTP or
  firewalled service, not a dead host — sweep the realtime port before
  concluding "server not running".
- `ssh <host>` failing with `Permission denied (publickey)` is an access gap,
  not a host-down signal.
- Local Live key rotates from Conduit Settings → Voice; update the systemd
  unit and restart the server after rotating.
- `MemoryMax=8G` OOM-kills two pipelines; use 12G.
- Missing `en_core_web_sm` spaCy model breaks Kokoro's G2P at first synthesis,
  not at startup — install it (step 3.3).
- The status/test routes 401 with the Local Live key by design; only the two
  `/v1/...` model routes accept it.

## 10. Optional: set up the install script

```bash
./scripts/install.sh
```

This is idempotent: it skips steps that are already done. It does not write
the systemd unit or Hermes config — those need your dashboard URL and key.
