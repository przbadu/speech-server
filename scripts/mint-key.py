#!/usr/bin/env python3
"""Mint a Conduit Local Live key locally, in the exact format the
conduit_push plugin uses, and store it beside the dashboard's other state.

This mirrors the plugin's ``dashboard.api.local_live.local_live_key()`` for
the *default* profile. Use it only when Local Live has never been enabled
(no ``~/.hermes/conduit-local-live.json`` exists) and you can't open the
Conduit app to copy the key. The preferred way is Conduit → Settings → Voice
→ Local Live, or read an existing key from the same file.

Key format: ``cll1.<profile-part>.<urlsafe-random-bytes>``
 - default profile → part ``-``
 - a named profile ``work`` → base64url("work") without padding

The plugin then reads and verifies this file; Conduit will show the same key.
"""
from __future__ import annotations

import base64
import json
import os
import secrets
import sys
import time

PREFIX = "cll1"
FILENAME = "conduit-local-live.json"


def profile_part(profile: str | None) -> str:
    name = (profile or "").strip()
    return base64.urlsafe_b64encode(name.encode()).decode().rstrip("=") or "-"


def main() -> int:
    profile = sys.argv[1] if len(sys.argv) > 1 else None
    hermes_home = os.environ.get("HERMES_HOME", os.path.expanduser("~/.hermes"))
    path = os.path.join(hermes_home, FILENAME)

    if os.path.exists(path):
        existing = json.load(open(path, encoding="utf-8"))
        print(f"Key already exists (not touching): {existing.get('api_key')}")
        return 0

    key = ".".join((PREFIX, profile_part(profile), secrets.token_urlsafe(32)))
    data = {"version": 1, "api_key": key, "created_at": int(time.time())}
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f)
    os.chmod(path, 0o600)
    print(f"Wrote {path}")
    print(key)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())