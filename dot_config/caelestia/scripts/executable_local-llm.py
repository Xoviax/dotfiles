#!/usr/bin/env python3
"""On-demand controller for local Ollama + Claude Code + AnythingLLM Desktop.

Subcommands:
  status              Return JSON status (ollama running, loaded model, VRAM, installed models)
  start               Start ollama.service on-demand and wait for API readiness
  stop                Stop ollama.service immediately to free 100% RAM/VRAM
  toggle              Toggle ollama.service on/off
  launch-claude [m]   Ensure ollama.service is running, then launch Kitty with `ollama launch claude`
  launch-anythingllm  Ensure ollama.service is running, then launch AnythingLLMDesktop.AppImage
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

HOME = Path.home()
OLLAMA_API = "http://127.0.0.1:11434"
DEFAULT_MODEL = "gemma4:12b"
ANYTHINGLLM_APPIMAGE = HOME / "AnythingLLM" / "AnythingLLMDesktop.AppImage"
KITTY_LAUNCHER = HOME / ".config" / "caelestia" / "scripts" / "launch-kitty.sh"


def http_get_json(path: str, timeout: float = 0.6) -> dict[str, Any] | None:
    try:
        with urllib.request.urlopen(f"{OLLAMA_API}{path}", timeout=timeout) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception:
        return None


def is_ollama_active() -> bool:
    try:
        proc = subprocess.run(
            ["systemctl", "is-active", "--quiet", "ollama.service"],
            timeout=2,
        )
        return proc.returncode == 0
    except Exception:
        return False


def get_status() -> dict[str, Any]:
    ps = http_get_json("/api/ps", timeout=0.5)
    tags = http_get_json("/api/tags", timeout=0.5)
    running = (ps is not None) or (tags is not None) or is_ollama_active()

    loaded_name = ""
    vram_mb = 0
    if ps and isinstance(ps.get("models"), list) and ps["models"]:
        m0 = ps["models"][0]
        loaded_name = str(m0.get("name") or m0.get("model") or "")
        vram_bytes = int(m0.get("size_vram") or m0.get("size") or 0)
        vram_mb = round(vram_bytes / (1024 * 1024))

    models: list[str] = []
    if tags and isinstance(tags.get("models"), list):
        models = [str(m.get("name") or "") for m in tags["models"] if m.get("name")]

    preferred = DEFAULT_MODEL if DEFAULT_MODEL in models else (models[0] if models else DEFAULT_MODEL)
    return {
        "ollamaRunning": running,
        "loadedModel": loaded_name,
        "vramMb": vram_mb,
        "models": models,
        "defaultModel": preferred,
        "anythingLlmAvailable": ANYTHINGLLM_APPIMAGE.is_file() and os.access(ANYTHINGLLM_APPIMAGE, os.X_OK),
        "claudeAvailable": shutil.which("claude") is not None or (HOME / ".local" / "bin" / "claude").is_file(),
        "ollamaInstalled": shutil.which("ollama") is not None,
        "error": "",
    }


def start_ollama() -> tuple[bool, str]:
    if http_get_json("/api/tags", timeout=0.4) is not None:
        return True, ""
    proc = subprocess.run(
        ["systemctl", "start", "ollama.service"],
        capture_output=True,
        text=True,
        timeout=15,
    )
    if proc.returncode != 0:
        msg = (proc.stderr or proc.stdout or f"systemctl exited {proc.returncode}").strip().splitlines()
        return False, (msg[-1] if msg else "Failed to start ollama.service")[:140]

    for _ in range(25):
        if http_get_json("/api/tags", timeout=0.35) is not None:
            return True, ""
        time.sleep(0.2)
    return True, ""


def stop_ollama() -> tuple[bool, str]:
    proc = subprocess.run(
        ["systemctl", "stop", "ollama.service"],
        capture_output=True,
        text=True,
        timeout=15,
    )
    if proc.returncode != 0:
        msg = (proc.stderr or proc.stdout or f"systemctl exited {proc.returncode}").strip().splitlines()
        return False, (msg[-1] if msg else "Failed to stop ollama.service")[:140]
    return True, ""


def launch_claude(model: str) -> dict[str, Any]:
    ok, err = start_ollama()
    st = get_status()
    if not ok:
        st["error"] = err
        return st

    chosen = (model or "").strip() or st["defaultModel"] or DEFAULT_MODEL
    launcher = str(KITTY_LAUNCHER) if KITTY_LAUNCHER.is_file() else "kitty"
    cmd = f'export PATH="$HOME/.local/bin:$PATH"; exec ollama launch claude --model "{chosen}"'
    subprocess.Popen(
        [launcher, "bash", "-c", cmd],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    return st


def launch_anythingllm() -> dict[str, Any]:
    ok, err = start_ollama()
    st = get_status()
    if not ok:
        st["error"] = err
        return st

    if not st["anythingLlmAvailable"]:
        st["error"] = "AnythingLLMDesktop.AppImage not found"
        return st

    subprocess.Popen(
        [str(ANYTHINGLLM_APPIMAGE), "--ozone-platform=x11"],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    return st


def main() -> int:
    action = sys.argv[1] if len(sys.argv) > 1 else "status"
    if action == "status":
        out = get_status()
    elif action == "start":
        ok, err = start_ollama()
        out = get_status()
        if not ok:
            out["error"] = err
    elif action == "stop":
        ok, err = stop_ollama()
        out = get_status()
        if not ok:
            out["error"] = err
    elif action == "toggle":
        if is_ollama_active() or http_get_json("/api/tags", timeout=0.35) is not None:
            ok, err = stop_ollama()
        else:
            ok, err = start_ollama()
        out = get_status()
        if not ok:
            out["error"] = err
    elif action == "launch-claude":
        model = sys.argv[2] if len(sys.argv) > 2 else ""
        out = launch_claude(model)
    elif action == "launch-anythingllm":
        out = launch_anythingllm()
    else:
        print(json.dumps({"error": f"Unknown action: {action}"}))
        return 2

    print(json.dumps(out, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
