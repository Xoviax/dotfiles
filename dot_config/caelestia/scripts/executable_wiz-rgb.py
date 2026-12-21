#!/usr/bin/env python3
"""Caelestia Gentle WiZ Smart Bulb RGB Sync (Desktop / sandalphon).

Drives local-LAN WiZ bulbs directly over UDP port 38899 (zero cloud, zero polling spam)
using Caelestia's vibrant Material You palette (~/.local/state/caelestia/scheme.json):

  - static : Sends 1 UDP packet per selected bulb ONLY when the wallpaper/scheme changes.
             Each bulb gets a distinct randomly chosen palette color. Zero idle traffic.
  - drift  : Static sync on scheme change PLUS gentle staggered drift — picks one bulb at
             a time every `interval` seconds (default 10s, 5-60s) and shifts it to a new
             random palette color so bulbs stay varied without hammering the Wi-Fi chip.
  - off    : Stops background syncing cleanly (leaves bulbs in their current state).

Subcommands:
  status                    Print JSON status (mode, brightness, interval, bulbs, rooms)
  discover                  Scan local LAN (broadcast + ARP neighbors) for WiZ bulbs
  mode <static|drift|off>   Set sync mode and start/stop daemon as needed
  brightness <10..100>      Set dimming level (persisted) and apply to selected bulbs
  brightness-live <10..100> Live-update dimming without restarting daemon
  interval <5..60>          Set slow-drift step interval in seconds
  interval-live <5..60>     Live-update interval
  toggle-bulb <mac>         Toggle a single bulb (by MAC) in the sync group
  toggle-room <roomId>      Toggle all discovered bulbs in a room
  shuffle                   Immediately assign fresh random distinct palette colors
  autostart                 Resume daemon on login if mode != off and bulbs are selected
  run                       Internal foreground daemon loop
"""

from __future__ import annotations

import colorsys
import fcntl
import json
import os
import random
import select
import signal
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

WIZ_PORT = 38899
SCHEME_PATH = Path.home() / ".local" / "state" / "caelestia" / "scheme.json"
STATE_DIR = Path.home() / ".local" / "state" / "caelestia"
STATE_FILE = STATE_DIR / "wiz-rgb.json"
LOCK_FILE = STATE_DIR / "wiz-rgb.lock"
PID_FILE = STATE_DIR / "wiz-rgb.pid"
# Excluded outdoor sunrise/sunset bulb (Room 2057550, 10.0.0.60)
IGNORED_ROOMS = {"2057550"}
IGNORED_MACS = {"a8bb50f219b1"}


def default_state() -> dict[str, Any]:
    return {
        "mode": "off",          # "static" | "drift" | "off"
        "brightness": 60,       # 10..100 (capped default keeps drivers cooler)
        "interval": 10,         # 5..60 seconds between single-bulb drift shifts
        "enabledMacs": [],      # list[str] lowercase MACs without colons
        "bulbs": {},            # mac -> {mac, ip, module, roomId, rssi, lastSeen}
    }


def load_state() -> dict[str, Any]:
    st = default_state()
    try:
        if STATE_FILE.is_file():
            raw = json.loads(STATE_FILE.read_text(encoding="utf-8"))
            if isinstance(raw, dict):
                if raw.get("mode") in ("static", "drift", "off"):
                    st["mode"] = raw["mode"]
                st["brightness"] = max(10, min(100, int(raw.get("brightness", 60))))
                st["interval"] = max(5, min(60, int(raw.get("interval", 10))))
                if isinstance(raw.get("enabledMacs"), list):
                    st["enabledMacs"] = sorted({str(m).lower() for m in raw["enabledMacs"] if m})
                if isinstance(raw.get("bulbs"), dict):
                    st["bulbs"] = raw["bulbs"]
    except Exception:
        pass
    return st


def save_state(st: dict[str, Any]) -> None:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=str(STATE_DIR), prefix=".wiz-rgb.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(st, f, indent=2, sort_keys=True)
            f.write("\n")
        os.replace(tmp, STATE_FILE)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def hex_to_rgb01(hex_str: str) -> tuple[float, float, float] | None:
    s = (hex_str or "").strip().lstrip("#")
    if len(s) != 6:
        return None
    try:
        return (
            int(s[0:2], 16) / 255.0,
            int(s[2:4], 16) / 255.0,
            int(s[4:6], 16) / 255.0,
        )
    except ValueError:
        return None


def tune_for_bulb(c: tuple[float, float, float], sat_boost: float = 1.9, min_sat: float = 0.65) -> tuple[int, int, int]:
    """Keep hues vivid on WiZ RGB LEDs (bulbs wash out pale Material You pastels)."""
    h, s, v = colorsys.rgb_to_hsv(*c)
    if s > 0.04:
        s = min(1.0, max(min_sat, s * sat_boost))
    v = 1.0  # WiZ uses separate `dimming` parameter (10..100) for clean hardware dimming
    r, g, b = colorsys.hsv_to_rgb(h, s, v)
    return (
        max(0, min(255, int(round(r * 255)))),
        max(0, min(255, int(round(g * 255)))),
        max(0, min(255, int(round(b * 255)))),
    )


def extract_palette(scheme_path: Path = SCHEME_PATH) -> list[tuple[int, int, int]]:
    """Extract distinct vivid RGB colors from Caelestia's scheme.json."""
    fallback = [
        (82, 118, 255),
        (165, 92, 255),
        (255, 98, 178),
        (64, 210, 235),
        (255, 170, 88),
    ]
    if not scheme_path.is_file():
        return fallback
    try:
        data = json.loads(scheme_path.read_text(encoding="utf-8"))
        cols = data.get("colours") or {}
    except Exception:
        return fallback

    keys = ("primary", "secondary", "tertiary", "primaryContainer", "secondaryContainer", "tertiaryContainer", "inversePrimary")
    raw_colors: list[tuple[int, int, int]] = []
    seen_hues: list[float] = []

    for k in keys:
        c = hex_to_rgb01(cols.get(k, ""))
        if c is None:
            continue
        rgb = tune_for_bulb(c)
        h, s, _ = colorsys.rgb_to_hsv(rgb[0] / 255.0, rgb[1] / 255.0, rgb[2] / 255.0)
        # Skip near-duplicate hues so bulbs look visibly varied
        if any(min(abs(h - prev), 1.0 - abs(h - prev)) < 0.05 for prev in seen_hues):
            continue
        seen_hues.append(h)
        raw_colors.append(rgb)

    if len(raw_colors) >= 3:
        return raw_colors

    # If the wallpaper is monochromatic, synthesize subtle analogous neighbor hues for variety
    base = raw_colors[0] if raw_colors else fallback[0]
    bh, bs, _ = colorsys.rgb_to_hsv(base[0] / 255.0, base[1] / 255.0, base[2] / 255.0)
    out = [base]
    for offset in (0.07, -0.07, 0.14, -0.14):
        r, g, b = colorsys.hsv_to_rgb((bh + offset) % 1.0, max(0.55, bs), 1.0)
        out.append((int(round(r * 255)), int(round(g * 255)), int(round(b * 255))))
    return out


def udp_send(ip: str, payload: dict[str, Any], timeout: float = 0.35, expect_reply: bool = False) -> dict[str, Any] | None:
    msg = json.dumps(payload).encode("utf-8")
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.settimeout(timeout)
        sock.sendto(msg, (ip, WIZ_PORT))
        if not expect_reply:
            return None
        data, _ = sock.recvfrom(4096)
        return json.loads(data.decode("utf-8", errors="ignore"))
    except Exception:
        return None
    finally:
        sock.close()


def smoothstep(t: float) -> float:
    t = max(0.0, min(1.0, t))
    return t * t * (3.0 - 2.0 * t)


def lerp_hsv_rgb(
    a: tuple[int, int, int],
    b: tuple[int, int, int],
    t: float,
) -> tuple[int, int, int]:
    """Interpolate along the shortest HSV hue arc so fades stay rich like WiZ Romance."""
    t = smoothstep(t)
    ha, sa, va = colorsys.rgb_to_hsv(a[0] / 255.0, a[1] / 255.0, a[2] / 255.0)
    hb, sb, vb = colorsys.rgb_to_hsv(b[0] / 255.0, b[1] / 255.0, b[2] / 255.0)
    dh = hb - ha
    if dh > 0.5:
        dh -= 1.0
    elif dh < -0.5:
        dh += 1.0
    h = (ha + dh * t) % 1.0
    s = sa + (sb - sa) * t
    v = va + (vb - va) * t
    r, g, bl = colorsys.hsv_to_rgb(h, s, v)
    return (
        max(0, min(255, int(round(r * 255)))),
        max(0, min(255, int(round(g * 255)))),
        max(0, min(255, int(round(bl * 255)))),
    )


def set_bulb_color(
    ip: str,
    rgb: tuple[int, int, int],
    dimming: int,
    sock: socket.socket | None = None,
) -> bool:
    """Send a gentle single setPilot packet (reuses sock during fades)."""
    payload = {
        "method": "setPilot",
        "params": {
            "r": int(rgb[0]),
            "g": int(rgb[1]),
            "b": int(rgb[2]),
            "dimming": max(10, min(100, int(dimming))),
            "state": True,
        },
    }
    if sock is not None:
        try:
            sock.sendto(json.dumps(payload).encode("utf-8"), (ip, WIZ_PORT))
            return True
        except Exception:
            return False
    return udp_send(ip, payload, timeout=0.3, expect_reply=False) is not None or True


def crossfade_bulb(
    ip: str,
    start_rgb: tuple[int, int, int],
    end_rgb: tuple[int, int, int],
    dimming: int,
    duration: float = 3.0,
    step_s: float = 0.22,
    should_abort: Any = None,
) -> tuple[int, int, int]:
    """Smooth Romance-style HSV crossfade burst (~4.5 Hz during fade only, then idle)."""
    if start_rgb == end_rgb or duration <= 0.1:
        set_bulb_color(ip, end_rgb, dimming)
        return end_rgb
    steps = max(2, int(round(duration / step_s)))
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    last_rgb = start_rgb
    try:
        for i in range(1, steps + 1):
            if should_abort is not None and should_abort():
                return last_rgb
            t = i / float(steps)
            rgb = lerp_hsv_rgb(start_rgb, end_rgb, t)
            if rgb != last_rgb:
                set_bulb_color(ip, rgb, dimming, sock=sock)
                last_rgb = rgb
            if i < steps:
                time.sleep(step_s)
    finally:
        sock.close()
    return last_rgb


def crossfade_many(
    transitions: list[tuple[str, tuple[int, int, int], tuple[int, int, int]]],
    dimming: int,
    duration: float = 2.2,
    step_s: float = 0.25,
    should_abort: Any = None,
) -> None:
    """Simultaneously fade multiple bulbs smoothly over `duration` seconds."""
    if not transitions:
        return
    steps = max(2, int(round(duration / step_s)))
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        for i in range(1, steps + 1):
            if should_abort is not None and should_abort():
                return
            t = i / float(steps)
            for ip, start_rgb, end_rgb in transitions:
                rgb = lerp_hsv_rgb(start_rgb, end_rgb, t)
                set_bulb_color(ip, rgb, dimming, sock=sock)
                time.sleep(0.01)  # tiny gap avoids Wi-Fi packet bursts
            if i < steps:
                time.sleep(max(0.05, step_s - 0.01 * len(transitions)))
    finally:
        sock.close()


def _neighbor_ips() -> list[str]:
    ips: set[str] = set()
    try:
        out = subprocess.check_output(["ip", "-4", "neigh", "show"], text=True, stderr=subprocess.DEVNULL, timeout=2)
        for line in out.splitlines():
            parts = line.split()
            if parts and parts[0].count(".") == 3 and "FAILED" not in line:
                ips.add(parts[0])
    except Exception:
        pass
    return sorted(ips)


def _broadcast_targets() -> list[str]:
    targets = {"255.255.255.255"}
    try:
        out = subprocess.check_output(["ip", "-4", "-o", "addr", "show"], text=True, stderr=subprocess.DEVNULL, timeout=2)
        for line in out.splitlines():
            if " brd " in line:
                brd = line.split(" brd ", 1)[1].split()[0]
                if brd.count(".") == 3:
                    targets.add(brd)
    except Exception:
        pass
    return sorted(targets)


def discover_bulbs(existing: dict[str, Any] | None = None) -> dict[str, Any]:
    """Fast local-LAN discovery using both broadcast and unicast probes to ARP neighbors."""
    bulbs: dict[str, Any] = dict(existing or {})
    now = int(time.time())
    cfg_msg = json.dumps({"method": "getSystemConfig", "params": {}}).encode("utf-8")
    pil_msg = json.dumps({"method": "getPilot", "params": {}}).encode("utf-8")

    # Gather unique candidate IPs (already-known bulbs + live ARP table)
    candidates = set(_neighbor_ips())
    for info in bulbs.values():
        if isinstance(info, dict) and info.get("ip"):
            candidates.add(str(info["ip"]))

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    sock.settimeout(0.18)
    try:
        for bcast in _broadcast_targets():
            try:
                sock.sendto(cfg_msg, (bcast, WIZ_PORT))
            except Exception:
                pass
        for ip in candidates:
            try:
                sock.sendto(cfg_msg, (ip, WIZ_PORT))
            except Exception:
                pass

        seen_ips: dict[str, dict[str, Any]] = {}
        deadline = time.monotonic() + 1.1
        while time.monotonic() < deadline:
            try:
                data, addr = sock.recvfrom(4096)
                parsed = json.loads(data.decode("utf-8", errors="ignore"))
                res = parsed.get("result")
                if isinstance(res, dict) and res.get("mac"):
                    seen_ips[addr[0]] = res
            except socket.timeout:
                continue
            except Exception:
                continue

        # Grab live RSSI/dimming/power state for each responsive bulb
        rssi_map: dict[str, int] = {}
        for ip in seen_ips:
            try:
                sock.sendto(pil_msg, (ip, WIZ_PORT))
            except Exception:
                pass
        deadline = time.monotonic() + 0.55
        while time.monotonic() < deadline:
            try:
                data, addr = sock.recvfrom(4096)
                parsed = json.loads(data.decode("utf-8", errors="ignore"))
                res = parsed.get("result")
                if isinstance(res, dict) and "rssi" in res:
                    rssi_map[addr[0]] = int(res["rssi"])
            except socket.timeout:
                continue
            except Exception:
                continue

        for ip, res in seen_ips.items():
            mac = str(res["mac"]).lower().replace(":", "")
            rid = str(res.get("roomId") or "unknown")
            if mac in IGNORED_MACS or rid in IGNORED_ROOMS:
                bulbs.pop(mac, None)
                continue
            bulbs[mac] = {
                "mac": mac,
                "ip": ip,
                "module": str(res.get("moduleName") or ""),
                "roomId": rid,
                "rssi": rssi_map.get(ip, int(bulbs.get(mac, {}).get("rssi", 0) or 0)),
                "lastSeen": now,
            }
    finally:
        sock.close()

    return bulbs


def daemon_pid() -> int | None:
    try:
        pid = int(PID_FILE.read_text(encoding="utf-8").strip())
        os.kill(pid, 0)
        cmdline = Path(f"/proc/{pid}/cmdline").read_text(encoding="utf-8", errors="ignore")
        if "wiz-rgb.py" in cmdline:
            return pid
    except Exception:
        pass
    return None


def stop_daemon() -> None:
    pid = daemon_pid()
    if pid is not None:
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            pass
        for _ in range(15):
            if daemon_pid() is None:
                break
            time.sleep(0.05)
    try:
        PID_FILE.unlink(missing_ok=True)
    except OSError:
        pass


def start_daemon() -> None:
    if daemon_pid() is not None:
        return
    subprocess.Popen(
        [sys.executable, str(Path(__file__).resolve()), "run"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )


def assign_random_distinct(
    macs: list[str],
    palette: list[tuple[int, int, int]],
    previous: dict[str, tuple[int, int, int]] | None = None,
) -> dict[str, tuple[int, int, int]]:
    """Assign each bulb a different randomly shuffled color from palette."""
    if not macs or not palette:
        return {}
    pool = list(palette)
    random.shuffle(pool)
    out: dict[str, tuple[int, int, int]] = {}
    for idx, mac in enumerate(macs):
        color = pool[idx % len(pool)]
        # When possible, avoid assigning the exact same color this bulb already had
        if previous and previous.get(mac) == color and len(pool) > 1:
            alt = pool[(idx + 1) % len(pool)]
            color = alt
        out[mac] = color
        if (idx + 1) % len(pool) == 0:
            random.shuffle(pool)
    return out


def apply_all_selected(
    st: dict[str, Any],
    palette: list[tuple[int, int, int]],
    current_colors: dict[str, tuple[int, int, int]] | None = None,
    fade_duration: float = 0.0,
    should_abort: Any = None,
) -> dict[str, tuple[int, int, int]]:
    bulbs = st.get("bulbs") or {}
    enabled = [m for m in st.get("enabledMacs", []) if m in bulbs and bulbs[m].get("ip")]
    if not enabled:
        return {}
    random.shuffle(enabled)
    assignments = assign_random_distinct(enabled, palette, current_colors)
    dim = int(st.get("brightness", 60))

    if fade_duration > 0.2 and current_colors:
        transitions = [
            (bulbs[mac]["ip"], current_colors.get(mac, assignments[mac]), assignments[mac])
            for mac in enabled
        ]
        crossfade_many(transitions, dim, duration=fade_duration, should_abort=should_abort)
    else:
        for i, mac in enumerate(enabled):
            set_bulb_color(bulbs[mac]["ip"], assignments[mac], dim)
            if i + 1 < len(enabled):
                time.sleep(0.08)  # gentle stagger so Wi-Fi airtime stays smooth
    return assignments


def status_payload(st: dict[str, Any] | None = None) -> dict[str, Any]:
    s = st if st is not None else load_state()
    bulbs_map = s.get("bulbs") or {}
    enabled_set = set(s.get("enabledMacs") or [])

    bulb_list = []
    rooms_map: dict[str, dict[str, Any]] = {}
    for mac, info in sorted(bulbs_map.items(), key=lambda kv: (str(kv[1].get("roomId", "")), str(kv[1].get("ip", "")))):
        rid = str(info.get("roomId") or "unknown")
        if mac in IGNORED_MACS or rid in IGNORED_ROOMS:
            continue
        en = mac in enabled_set
        bulb_list.append({
            "mac": mac,
            "ip": info.get("ip", ""),
            "module": info.get("module", ""),
            "roomId": rid,
            "rssi": int(info.get("rssi") or 0),
            "enabled": en,
        })
        rm = rooms_map.setdefault(rid, {"roomId": rid, "total": 0, "enabled": 0})
        rm["total"] += 1
        if en:
            rm["enabled"] += 1

    rooms = sorted(rooms_map.values(), key=lambda r: (-r["total"], r["roomId"]))
    return {
        "mode": s["mode"],
        "running": daemon_pid() is not None,
        "brightness": int(s["brightness"]),
        "interval": int(s["interval"]),
        "selectedCount": sum(1 for b in bulb_list if b["enabled"]),
        "totalCount": len(bulb_list),
        "rooms": rooms,
        "bulbs": bulb_list,
    }


def run_daemon() -> int:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    lock_fh = open(LOCK_FILE, "w")
    try:
        fcntl.flock(lock_fh.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return 0

    PID_FILE.write_text(str(os.getpid()), encoding="utf-8")
    running = True

    def _handle_stop(_signum: int, _frame: Any) -> None:
        nonlocal running
        running = False

    signal.signal(signal.SIGTERM, _handle_stop)
    signal.signal(signal.SIGINT, _handle_stop)

    last_scheme_mtime = 0
    last_state_mtime = 0
    st = load_state()
    palette = extract_palette()
    current_colors: dict[str, tuple[int, int, int]] = {}
    drift_queue: list[str] = []
    next_drift_at = time.monotonic() + float(st.get("interval", 10))
    pending_scheme_apply = 0.0

    # Initial static sync on daemon startup
    try:
        last_scheme_mtime = SCHEME_PATH.stat().st_mtime_ns
    except OSError:
        pass
    try:
        last_state_mtime = STATE_FILE.stat().st_mtime_ns
    except OSError:
        pass

    if st["mode"] != "off" and st["enabledMacs"]:
        current_colors = apply_all_selected(st, palette, current_colors)

    try:
        while running:
            time.sleep(0.5)
            now = time.monotonic()

            # Check scheme.json changes (150ms+ debounce via next loop tick)
            try:
                sm = SCHEME_PATH.stat().st_mtime_ns
                if sm != last_scheme_mtime:
                    last_scheme_mtime = sm
                    pending_scheme_apply = now + 0.2
            except OSError:
                pass

            # Check wiz-rgb.json changes (live brightness/interval/mode/bulb updates)
            try:
                stm = STATE_FILE.stat().st_mtime_ns
                if stm != last_state_mtime:
                    last_state_mtime = stm
                    new_st = load_state()
                    mode_changed = new_st["mode"] != st["mode"]
                    bright_changed = new_st["brightness"] != st["brightness"]
                    macs_changed = set(new_st["enabledMacs"]) != set(st["enabledMacs"])
                    st = new_st
                    if st["mode"] == "off":
                        break
                    if mode_changed or macs_changed:
                        drift_queue = []
                        current_colors = apply_all_selected(st, palette, current_colors)
                        next_drift_at = now + float(st["interval"])
                    elif bright_changed:
                        # Push live dimming update smoothly using current assigned colors
                        bulbs = st.get("bulbs") or {}
                        dim = int(st["brightness"])
                        for i, mac in enumerate(st["enabledMacs"]):
                            if mac in bulbs and bulbs[mac].get("ip"):
                                col = current_colors.get(mac) or random.choice(palette)
                                set_bulb_color(bulbs[mac]["ip"], col, dim)
                                if i + 1 < len(st["enabledMacs"]):
                                    time.sleep(0.05)
            except OSError:
                pass

            if pending_scheme_apply and now >= pending_scheme_apply:
                pending_scheme_apply = 0.0
                palette = extract_palette()
                if st["mode"] != "off" and st["enabledMacs"]:
                    drift_queue = []
                    current_colors = apply_all_selected(
                        st,
                        palette,
                        current_colors,
                        fade_duration=2.2 if current_colors else 0.0,
                        should_abort=lambda: not running,
                    )
                    next_drift_at = time.monotonic() + float(st["interval"])
                continue

            # Gentle single-bulb Romance-style HSV crossfade (1 bulb per tick, then idle)
            if st["mode"] == "drift" and st["enabledMacs"] and now >= next_drift_at:
                bulbs = st.get("bulbs") or {}
                enabled = [m for m in st["enabledMacs"] if m in bulbs and bulbs[m].get("ip")]
                if enabled:
                    if not drift_queue:
                        drift_queue = list(enabled)
                        random.shuffle(drift_queue)
                    mac = drift_queue.pop(0)
                    if mac not in bulbs or not bulbs[mac].get("ip"):
                        continue
                    prev = current_colors.get(mac)
                    choices = [c for c in palette if c != prev] or palette
                    # Prefer colors not currently shown on other bulbs when palette allows
                    used_others = {v for k, v in current_colors.items() if k != mac}
                    unused = [c for c in choices if c not in used_others]
                    new_col = random.choice(unused if unused else choices)
                    interval_s = float(max(5, int(st.get("interval", 10))))
                    fade_s = min(3.2, max(1.8, interval_s * 0.55))
                    if prev is not None:
                        def _abort() -> bool:
                            if not running:
                                return True
                            try:
                                return (
                                    SCHEME_PATH.stat().st_mtime_ns != last_scheme_mtime
                                    or STATE_FILE.stat().st_mtime_ns != last_state_mtime
                                )
                            except OSError:
                                return False
                        current_colors[mac] = crossfade_bulb(
                            bulbs[mac]["ip"],
                            prev,
                            new_col,
                            int(st["brightness"]),
                            duration=fade_s,
                            step_s=0.22,
                            should_abort=_abort,
                        )
                    else:
                        current_colors[mac] = new_col
                        set_bulb_color(bulbs[mac]["ip"], new_col, int(st["brightness"]))
                next_drift_at = time.monotonic() + float(max(5, int(st.get("interval", 10))))
    finally:
        try:
            PID_FILE.unlink(missing_ok=True)
        except OSError:
            pass
    return 0


def main() -> int:
    cmd = sys.argv[1] if len(sys.argv) > 1 else "status"

    if cmd == "run":
        return run_daemon()

    if cmd == "status":
        print(json.dumps(status_payload()))
        return 0

    if cmd == "discover":
        st = load_state()
        st["bulbs"] = discover_bulbs(st.get("bulbs"))
        save_state(st)
        print(json.dumps(status_payload(st)))
        return 0

    if cmd == "mode":
        if len(sys.argv) < 3 or sys.argv[2] not in ("static", "drift", "off"):
            print("Usage: wiz-rgb.py mode <static|drift|off>", file=sys.stderr)
            return 2
        st = load_state()
        st["mode"] = sys.argv[2]
        save_state(st)
        if st["mode"] == "off":
            stop_daemon()
        elif st["enabledMacs"]:
            if daemon_pid() is None:
                start_daemon()
            else:
                # Daemon watches STATE_FILE and applies immediately
                pass
        print(json.dumps(status_payload(st)))
        return 0

    if cmd in ("brightness", "brightness-live"):
        if len(sys.argv) < 3:
            return 2
        st = load_state()
        st["brightness"] = max(10, min(100, int(float(sys.argv[2]))))
        save_state(st)
        if cmd == "brightness":
            print(json.dumps(status_payload(st)))
        return 0

    if cmd in ("interval", "interval-live"):
        if len(sys.argv) < 3:
            return 2
        st = load_state()
        st["interval"] = max(5, min(60, int(float(sys.argv[2]))))
        save_state(st)
        if cmd == "interval":
            print(json.dumps(status_payload(st)))
        return 0

    if cmd == "toggle-bulb":
        if len(sys.argv) < 3:
            return 2
        mac = sys.argv[2].strip().lower().replace(":", "")
        st = load_state()
        enabled = set(st["enabledMacs"])
        if mac in enabled:
            enabled.remove(mac)
        else:
            enabled.add(mac)
        st["enabledMacs"] = sorted(enabled)
        save_state(st)
        if st["mode"] != "off" and st["enabledMacs"] and daemon_pid() is None:
            start_daemon()
        elif not st["enabledMacs"]:
            stop_daemon()
        print(json.dumps(status_payload(st)))
        return 0

    if cmd == "toggle-room":
        if len(sys.argv) < 3:
            return 2
        rid = sys.argv[2].strip()
        st = load_state()
        room_macs = [m for m, info in (st.get("bulbs") or {}).items() if str(info.get("roomId") or "unknown") == rid]
        enabled = set(st["enabledMacs"])
        if room_macs and all(m in enabled for m in room_macs):
            enabled.difference_update(room_macs)
        else:
            enabled.update(room_macs)
        st["enabledMacs"] = sorted(enabled)
        save_state(st)
        if st["mode"] != "off" and st["enabledMacs"] and daemon_pid() is None:
            start_daemon()
        elif not st["enabledMacs"]:
            stop_daemon()
        print(json.dumps(status_payload(st)))
        return 0

    if cmd == "shuffle":
        st = load_state()
        if st["enabledMacs"]:
            apply_all_selected(st, extract_palette())
        print(json.dumps(status_payload(st)))
        return 0

    if cmd == "autostart":
        st = load_state()
        if st["mode"] != "off" and st["enabledMacs"]:
            start_daemon()
        return 0

    print(f"Unknown command: {cmd}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
