#!/usr/bin/env python3
"""
Windows-style Automatic Display Topology Manager & Unplug Safety Net for Hyprland 0.57 (Lua).

Fingerprints the exact set of physically connected monitors (enabled + disabled) by EDID
(make / model / serial / description) from `hyprctl monitors all -j`, stores per-topology
layouts in ~/.local/state/caelestia/display-profiles.json, and automatically restores them
on startup and physical hotplug/unplug events via Hyprland's IPC socket2 (zero polling).

Guarantees you never get trapped on a black screen: if unplugging an external display ever
leaves 0 enabled outputs (e.g. unplugging HDMI while in External-only mode), the built-in
eDP display (or first remaining connected display) is immediately re-enabled.

Commands:
  save             Save the current monitor layout under the active topology fingerprint
  apply [--silent] Restore the saved layout for the active topology (or run safety check)
  reset            Forget the saved layout for the active topology and restore auto defaults
  status           Print current topology key and whether a saved profile exists
  watch            Event-driven Hyprland socket2 daemon (single-instance via flock)
"""

from __future__ import annotations

import fcntl
import json
import os
import select
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path


STATE_DIR = Path(os.environ.get("XDG_STATE_HOME") or (Path.home() / ".local/state")) / "caelestia"
PROFILES_PATH = STATE_DIR / "display-profiles.json"
PRIMARY_PATH = STATE_DIR / "primary-display"
LAYOUT_LUA_PATH = STATE_DIR / "display-layout.lua"
SDDM_STATE_DIR = Path("/var/lib/caelestia-sddm")
SDDM_KWIN_PATH = SDDM_STATE_DIR / "kwinoutputconfig.json"
USER_KWIN_PATH = Path.home() / ".config" / "kwinoutputconfig.json"
LOCK_PATH = Path("/tmp/caelestia-display-profiles-watch.lock")

HYPR_TO_KWIN_TRANSFORM = {
    0: "Normal",
    1: "Rotated90",
    2: "Rotated180",
    3: "Rotated270",
    4: "Flipped",
    5: "Flipped90",
    6: "Flipped180",
    7: "Flipped270",
}
APPLYING_MARK = Path("/tmp/caelestia-display-profiles.applying")


def hyprctl_json(*args: str) -> list[dict]:
    try:
        out = subprocess.check_output(["hyprctl", *args, "-j"], text=True, stderr=subprocess.DEVNULL, timeout=3)
        data = json.loads(out)
        return data if isinstance(data, list) else []
    except Exception:
        return []


def hyprctl_eval(lua_code: str) -> bool:
    if not lua_code.strip():
        return True
    try:
        proc = subprocess.run(["hyprctl", "eval", lua_code], capture_output=True, text=True, timeout=5)
        return proc.returncode == 0
    except Exception:
        return False


def toast(title: str, message: str, icon: str = "monitor") -> None:
    try:
        subprocess.Popen(
            ["caelestia", "shell", "toaster", "info", title, message, icon],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    except Exception:
        pass


def base_monitor_id(m: dict) -> str:
    make = (m.get("make") or "").strip()
    model = (m.get("model") or "").strip()
    serial = (m.get("serial") or "").strip()
    desc = (m.get("description") or "").strip()
    name = (m.get("name") or "").strip()

    if serial:
        return f"{make}|{model}|{serial}"
    if desc:
        return desc
    if make or model:
        return f"{make} {model}".strip()
    return name


def assign_monitor_ids(monitors: list[dict]) -> dict[str, str]:
    """Return connector_name -> stable unique EDID id (disambiguating identical monitors if needed)."""
    raw_ids = {m["name"]: base_monitor_id(m) for m in monitors if m.get("name")}
    counts: dict[str, int] = {}
    for mid in raw_ids.values():
        counts[mid] = counts.get(mid, 0) + 1

    result: dict[str, str] = {}
    for name, mid in raw_ids.items():
        result[name] = f"{mid}#{name}" if counts[mid] > 1 else mid
    return result


def topology_key(monitors: list[dict]) -> str:
    ids = assign_monitor_ids(monitors)
    return " + ".join(sorted(ids.values()))


def load_store() -> dict:
    try:
        data = json.loads(PROFILES_PATH.read_text(encoding="utf-8"))
        if isinstance(data, dict) and isinstance(data.get("profiles"), dict):
            return data
    except Exception:
        pass
    return {"version": 1, "profiles": {}}


def save_store(store: dict) -> None:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=STATE_DIR, prefix=".display-profiles.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(store, f, indent=2, sort_keys=True)
            f.write("\n")
        os.replace(tmp, PROFILES_PATH)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def monitor_to_spec(m: dict, id_map: dict[str, str], num_to_name: dict[str, str]) -> dict:
    w = int(m.get("width") or 0)
    h = int(m.get("height") or 0)
    hz = float(m.get("refreshRate") or 60.0)
    mode = f"{w}x{h}@{hz:.2f}" if (w > 0 and h > 0) else "preferred"
    mirror_of = str(m.get("mirrorOf") or "none").strip()
    mirror_name = num_to_name.get(mirror_of, mirror_of)
    mirror_id = id_map.get(mirror_name, "") if (mirror_of and mirror_of != "none") else ""
    return {
        "id": id_map[m["name"]],
        "name": m["name"],
        "disabled": bool(m.get("disabled", False)),
        "mode": mode,
        "width": w,
        "height": h,
        "refreshRate": round(hz, 2),
        "x": int(m.get("x") or 0),
        "y": int(m.get("y") or 0),
        "scale": round(float(m.get("scale") or 1.0), 4),
        "transform": int(m.get("transform") or 0),
        "mirror_id": mirror_id,
        "vrr": bool(m.get("vrr", False)),
    }


def format_lua_monitor(output: str, spec: dict, id_to_name: dict[str, str], is_desktop: bool = True) -> str:
    parts = [f'output = "{output}"']
    if spec.get("disabled"):
        parts.append("disabled = true")
    else:
        parts.append("disabled = false")
        mode = spec.get("mode") or "preferred"
        parts.append(f'mode = "{mode}"')
        x = int(spec.get("x", 0))
        y = int(spec.get("y", 0))
        parts.append(f'position = "{x}x{y}"')
        scale = spec.get("scale", 1)
        parts.append(f"scale = {scale}")
        transform = int(spec.get("transform", 0))
        parts.append(f"transform = {transform}")
        mirror_id = spec.get("mirror_id") or ""
        if mirror_id and mirror_id in id_to_name and id_to_name[mirror_id] != output:
            parts.append(f'mirror = "{id_to_name[mirror_id]}"')
        vrr = 1 if spec.get("vrr") else 0
        parts.append(f"vrr = {vrr}")
        # Keep HDR-capable desktop outputs pinned to 8-bit sRGB to avoid Hyprland 0.57.2
        # CImageDescription/initFB crashes and nvidia-drm atomic EINVAL crop on hotplug.
        if is_desktop and output in ("DP-3", "HDMI-A-1"):
            parts.append("bitdepth = 8")
            parts.append('cm = "srgb"')
    return f'hl.monitor({{ {", ".join(parts)} }})'


def state_matches_profile(monitors: list[dict], profile_monitors: list[dict], id_map: dict[str, str]) -> bool:
    num_to_name = {str(m["id"]): m["name"] for m in monitors if "id" in m and m.get("name")}
    live_by_id = {id_map[m["name"]]: monitor_to_spec(m, id_map, num_to_name) for m in monitors if m.get("name") in id_map}
    for saved in profile_monitors:
        sid = saved.get("id")
        live = live_by_id.get(sid)
        if not live:
            return False
        if bool(live["disabled"]) != bool(saved.get("disabled", False)):
            return False
        if saved.get("disabled"):
            continue
        if (
            live["width"] != int(saved.get("width", live["width"]))
            or live["height"] != int(saved.get("height", live["height"]))
            or abs(round(live["refreshRate"]) - round(float(saved.get("refreshRate", live["refreshRate"])))) > 1
            or live["x"] != int(saved.get("x", live["x"]))
            or live["y"] != int(saved.get("y", live["y"]))
            or abs(live["scale"] - float(saved.get("scale", 1.0))) > 0.02
            or live["transform"] != int(saved.get("transform", 0))
            or (live.get("mirror_id") or "") != (saved.get("mirror_id") or "")
        ):
            return False
    return True


def mark_applying() -> None:
    try:
        APPLYING_MARK.write_text(str(time.monotonic()), encoding="utf-8")
    except OSError:
        pass


def recently_applied(window_s: float = 1.5) -> bool:
    try:
        ts = float(APPLYING_MARK.read_text(encoding="utf-8").strip())
        return (time.monotonic() - ts) < window_s
    except Exception:
        return False


def ensure_at_least_one_enabled(monitors: list[dict], silent: bool = False) -> bool:
    """Safety net: if 0 monitors are active, immediately re-enable built-in eDP (laptop)
    or all remaining connected monitors (desktop, prioritizing DP-3)."""
    if not monitors:
        return False
    if any(not m.get("disabled", False) for m in monitors):
        return False

    edp = next((m for m in monitors if (m.get("name") or "").startswith("eDP")), None)
    if edp is not None:
        name = edp["name"]
        mark_applying()
        ok = hyprctl_eval(f'hl.monitor({{ output = "{name}", disabled = false, mode = "preferred", position = "0x0", scale = 1, transform = 0 }})')
        if ok and not silent:
            toast("Display restored", f"Re-enabled {name} after disconnect", "monitor")
        return ok

    # Desktop fallback: re-enable all remaining displays (DP-3 first) so we never strand on DP-1 only
    ordered = sorted(monitors, key=lambda m: (0 if m.get("name") == "DP-3" else 1, str(m.get("name", ""))))
    calls: list[str] = []
    for m in ordered:
        name = m.get("name")
        if not name:
            continue
        extra = ', bitdepth = 8, cm = "srgb"' if name in ("DP-3", "HDMI-A-1") else ""
        calls.append(f'hl.monitor({{ output = "{name}", disabled = false, mode = "preferred", position = "auto", scale = 1, transform = 0{extra} }})')
    if not calls:
        return False
    mark_applying()
    ok = hyprctl_eval("; ".join(calls))
    if ok and not silent:
        toast("Displays restored", f"Re-enabled {', '.join(m['name'] for m in ordered if m.get('name'))}", "monitor")
    return ok


def compute_laptop_workspace_plan(all_monitors: list[dict]) -> dict[int, tuple[str, bool, bool]] | None:
    """Compute dynamic workspace -> (monitor, persistent, default) plan for laptop hosts.
    Returns None on desktops (no eDP-* panel) so desktop static workspace rules stay untouched.

    Allocation rules (matching sandalphon muscle memory):
      - 1 active display (Internal only, External only, or Mirror): 1..5 on primary; 6..10 non-persistent
      - 2 active displays (Internal + 1 Ext, or 2 Externals):       1..5 on primary, 6..10 on secondary (5:5)
      - 3 active displays (Internal + 2 Ext, or 3 Externals):       1..5 primary, 6..7 Ext1, 8..9 Ext2 (5:2:2)
      - 4+ active displays:                                         1..5 primary, 6..10 split across externals
    """
    if not any(str(m.get("name", "")).startswith("eDP") for m in all_monitors):
        return None

    active = [
        m for m in all_monitors
        if m.get("name")
        and not m.get("disabled", False)
        and str(m.get("mirrorOf") or "none") == "none"
    ]
    if not active:
        return None

    internals = [m for m in active if str(m["name"]).startswith("eDP")]
    externals = sorted(
        [m for m in active if not str(m["name"]).startswith("eDP")],
        key=lambda m: (int(m.get("x", 0)), int(m.get("y", 0)), str(m["name"])),
    )

    if internals:
        primary = internals[0]["name"]
        others = [m["name"] for m in externals]
    else:
        primary = externals[0]["name"]
        others = [m["name"] for m in externals[1:]]

    # Plan maps workspace_id -> (monitor_name, persistent, is_default)
    plan: dict[int, tuple[str, bool, bool]] = {}
    for ws in range(1, 6):
        plan[ws] = (primary, True, ws == 1)

    if len(others) == 0:
        for ws in range(6, 11):
            plan[ws] = (primary, False, False)
    elif len(others) == 1:
        ext = others[0]
        for ws in range(6, 11):
            plan[ws] = (ext, True, ws == 6)
    elif len(others) == 2:
        ext1, ext2 = others[0], others[1]
        plan[6] = (ext1, True, True)
        plan[7] = (ext1, True, False)
        plan[8] = (ext2, True, True)
        plan[9] = (ext2, True, False)
        plan[10] = (primary, False, False)
    else:
        # 3+ externals: distribute workspaces 6..10 across externals (at least 1 each up to 5)
        slots = list(range(6, 11))
        for idx, ws in enumerate(slots):
            target = others[idx % len(others)]
            is_def = idx < len(others)
            plan[ws] = (target, True, is_def)

    return plan


def resolve_primary(
    monitors: list[dict],
    profile: dict | None,
    id_map: dict[str, str],
    id_to_name: dict[str, str],
) -> tuple[str, str]:
    """Return (primary_id, primary_name) for the active topology, honoring the saved choice."""
    enabled = [m for m in monitors if m.get("name") and not m.get("disabled", False)]
    if not enabled:
        return "", ""
    enabled_names = {m["name"] for m in enabled}

    if profile:
        saved_pid = str(profile.get("primary") or "")
        if saved_pid and saved_pid in id_to_name and id_to_name[saved_pid] in enabled_names:
            return saved_pid, id_to_name[saved_pid]

    # Fallback defaults when no saved primary applies to the currently enabled displays
    edp = next((m for m in enabled if str(m["name"]).startswith("eDP")), None)
    if edp:
        n = edp["name"]
        return id_map.get(n, ""), n

    dp3 = next((m for m in enabled if m["name"] == "DP-3"), None)
    if dp3:
        return id_map.get("DP-3", ""), "DP-3"

    non_touch = [m for m in enabled if m["name"] != "DP-1"]
    chosen = non_touch[0] if non_touch else enabled[0]
    n = chosen["name"]
    return id_map.get(n, ""), n


def _detect_x11_display() -> str | None:
    disp = os.environ.get("DISPLAY")
    if disp:
        return disp
    xdir = Path("/tmp/.X11-unix")
    if xdir.is_dir():
        socks = sorted(p for p in xdir.iterdir() if p.name.startswith("X"))
        if socks:
            return ":" + socks[0].name[1:]
    return None


def apply_primary_monitor(
    monitors: list[dict],
    profile: dict | None = None,
    id_map: dict[str, str] | None = None,
    id_to_name: dict[str, str] | None = None,
) -> str:
    """Persist runtime primary-display file for Caelestia bar, update XWayland primary
    via xrandr, and retarget Nexus Settings window rule on desktop."""
    if not monitors:
        return ""
    if id_map is None:
        id_map = assign_monitor_ids(monitors)
    if id_to_name is None:
        id_to_name = {v: k for k, v in id_map.items()}
    if profile is None:
        store = load_store()
        profile = store.get("profiles", {}).get(topology_key(monitors))

    _, primary_name = resolve_primary(monitors, profile, id_map, id_to_name)
    if not primary_name:
        return ""

    # 1. Atomic write for Caelestia BarWrapper.qml (FileView watches this file)
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    current = ""
    try:
        current = PRIMARY_PATH.read_text(encoding="utf-8").strip()
    except OSError:
        pass
    if current != primary_name:
        fd, tmp = tempfile.mkstemp(dir=STATE_DIR, prefix=".primary-display.")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write(primary_name + "\n")
            os.chmod(tmp, 0o644)
            os.replace(tmp, PRIMARY_PATH)
        except Exception:
            try:
                os.unlink(tmp)
            except OSError:
                pass

    # 2. Set XWayland primary output so Steam/Proton/X11 games launch on the chosen display.
    #    Pass current framebuffer size (--fb WxH) to avoid XWayland RRSetScreenSize BadMatch.
    disp = _detect_x11_display()
    if disp:
        env = dict(os.environ)
        env["DISPLAY"] = disp
        try:
            cmd = ["xrandr", "--output", primary_name, "--primary"]
            q = subprocess.run(["xrandr", "--query"], env=env, capture_output=True, text=True, timeout=3)
            if q.returncode == 0:
                for line in q.stdout.splitlines():
                    if line.startswith("Screen ") and "current " in line:
                        # e.g. "Screen 0: minimum 16 x 16, current 6110 x 3840, maximum 32767 x 32767"
                        part = line.split("current ", 1)[1].split(",", 1)[0].strip()
                        toks = [t.strip() for t in part.split("x")]
                        if len(toks) == 2 and toks[0].isdigit() and toks[1].isdigit():
                            cmd.extend(["--fb", f"{toks[0]}x{toks[1]}"])
                        break
            subprocess.run(cmd, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3)
        except Exception:
            pass

    # 3. Desktop: keep Nexus Settings window rule targeting the active primary (if non-touch)
    is_desktop = not any(str(m.get("name", "")).startswith("eDP") for m in monitors)
    if is_desktop and primary_name != "DP-1":
        hyprctl_eval(
            f'hl.window_rule({{ name = "caelestia-nexus-main-monitor", match = {{ title = "^Nexus — " }}, monitor = "{primary_name}", float = true, center = true }})'
        )

    return primary_name


def sync_sddm_kwin_layout(monitors: list[dict] | None = None, primary_name: str = "") -> None:
    """Sync live Hyprland monitor positions, rotations, scales, and enabled state into
    /var/lib/caelestia-sddm/kwinoutputconfig.json (symlinked from /var/lib/sddm/.config/)
    so SDDM's kwin_wayland login screen matches your Hyprland display arrangement 1:1."""
    if not SDDM_STATE_DIR.is_dir() or not os.access(SDDM_STATE_DIR, os.W_OK):
        return
    live = monitors if monitors is not None else hyprctl_json("monitors", "all")
    if not live:
        return

    src_path = SDDM_KWIN_PATH if SDDM_KWIN_PATH.is_file() else USER_KWIN_PATH
    if not src_path.is_file():
        return
    try:
        doc = json.loads(src_path.read_text(encoding="utf-8"))
    except Exception:
        return
    if not isinstance(doc, list):
        return

    outputs_block = next((b for b in doc if isinstance(b, dict) and b.get("name") == "outputs"), None)
    setups_block = next((b for b in doc if isinstance(b, dict) and b.get("name") == "setups"), None)
    if not outputs_block or not setups_block:
        return
    outputs_data = outputs_block.get("data")
    setups_data = setups_block.get("data")
    if not isinstance(outputs_data, list) or not isinstance(setups_data, list):
        return

    live_by_name = {m["name"]: m for m in live if m.get("name")}
    num_to_name = {str(m["id"]): m["name"] for m in live if "id" in m and m.get("name")}

    # Map connectorName -> (outputIndex, uuid) and update per-output scale/transform
    conn_to_idx: dict[str, int] = {}
    conn_to_uuid: dict[str, str] = {}
    for idx, out in enumerate(outputs_data):
        if not isinstance(out, dict):
            continue
        cname = str(out.get("connectorName") or "")
        if not cname:
            continue
        conn_to_idx[cname] = idx
        if out.get("uuid"):
            conn_to_uuid[cname] = str(out["uuid"])
        m = live_by_name.get(cname)
        if m:
            out["scale"] = round(float(m.get("scale") or 1.0), 4)
            t = int(m.get("transform") or 0)
            out["transform"] = HYPR_TO_KWIN_TRANSFORM.get(t, "Normal")

    matched_indices = {conn_to_idx[name] for name in live_by_name if name in conn_to_idx}
    if not matched_indices:
        return

    # Determine priority order: saved primary first, then eDP-* (laptop) / DP-3 (desktop), else x-sorted
    enabled_names = [
        name for name, m in live_by_name.items()
        if name in conn_to_idx and not m.get("disabled", False)
    ]
    enabled_names.sort(
        key=lambda n: (
            0 if (primary_name and n == primary_name) else 1,
            0 if n.startswith("eDP") else (1 if n == "DP-3" else 2),
            int(live_by_name[n].get("x") or 0),
            n,
        )
    )
    priority_map = {name: i + 1 for i, name in enumerate(enabled_names)}

    new_setup_outputs = []
    for name in sorted(matched_indices, key=lambda i: i):
        # Find connector name for this outputIndex
        cname = next((k for k, v in conn_to_idx.items() if v == name), "")
        m = live_by_name.get(cname)
        if not m:
            continue
        disabled = bool(m.get("disabled", False))
        mirror_ref = str(m.get("mirrorOf") or "none")
        rep_src = ""
        if mirror_ref != "none":
            target_name = num_to_name.get(mirror_ref, mirror_ref)
            rep_src = conn_to_uuid.get(target_name, "")
        new_setup_outputs.append({
            "enabled": not disabled,
            "outputIndex": name,
            "position": {
                "x": int(m.get("x") or 0),
                "y": int(m.get("y") or 0),
            },
            "priority": priority_map.get(cname, 0) if not disabled else 0,
            "replicationSource": rep_src,
        })

    # Update matching setup in setups_data (lidClosed == false, same set of outputIndex)
    updated_setup = False
    for setup in setups_data:
        if not isinstance(setup, dict) or setup.get("lidClosed"):
            continue
        s_outs = setup.get("outputs")
        if not isinstance(s_outs, list):
            continue
        s_indices = {int(o.get("outputIndex", -1)) for o in s_outs if isinstance(o, dict)}
        if s_indices == matched_indices:
            setup["outputs"] = new_setup_outputs
            updated_setup = True
            break

    if not updated_setup:
        setups_data.insert(0, {"lidClosed": False, "outputs": new_setup_outputs})

    fd, tmp_path = tempfile.mkstemp(dir=str(SDDM_STATE_DIR), prefix=".kwinoutputconfig.", suffix=".json")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(doc, f, indent=4)
            f.write("\n")
        os.chmod(tmp_path, 0o644)
        os.replace(tmp_path, SDDM_KWIN_PATH)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass


def write_layout_lua(monitors: list[dict] | None = None) -> None:
    """Persist the active laptop monitor + workspace layout as a Lua snippet loaded by
    hypr-user.lua so Hyprland config reloads (variant/scheme/wallpaper changes, hyprctl reload)
    preserve custom positions, rotations, scales, and workspace splits with zero flicker."""
    live = monitors if monitors is not None else hyprctl_json("monitors", "all")
    if not live:
        return
    if not any(str(m.get("name", "")).startswith("eDP") for m in live):
        return

    id_map = assign_monitor_ids(live)
    id_to_name = {v: k for k, v in id_map.items()}
    num_to_name = {str(m["id"]): m["name"] for m in live if "id" in m and m.get("name")}
    specs = [
        (m["name"], monitor_to_spec(m, id_map, num_to_name))
        for m in live
        if m.get("name") in id_map
    ]
    enabled_names = [name for name, sp in specs if not sp.get("disabled")]
    if not enabled_names:
        return

    lines: list[str] = [
        "-- Auto-generated by display-profiles.py (loaded by hypr-user.lua on config reload).",
        "-- Keeps custom monitor arrangement, rotation, scale, and workspace split intact.",
        "local function drm_connected(conn)",
        '    local p = io.popen("cat /sys/class/drm/card*-" .. conn .. "/status 2>/dev/null")',
        "    if not p then return false end",
        "    local ok = false",
        "    for line in p:lines() do",
        '        if line == "connected" then ok = true end',
        "    end",
        "    p:close()",
        "    return ok",
        "end",
        "",
    ]

    # Enabled outputs first (only apply if physically connected so stale rules stay harmless)
    for name, sp in specs:
        if sp.get("disabled"):
            continue
        call = format_lua_monitor(name, sp, id_to_name, is_desktop=False)
        lines.append(f'if drm_connected("{name}") then {call} end')

    # Disabled outputs second, guarded so we never disable eDP unless an enabled external is connected
    guard_cond = " or ".join(f'drm_connected("{n}")' for n in enabled_names)
    for name, sp in specs:
        if not sp.get("disabled"):
            continue
        call = format_lua_monitor(name, sp, id_to_name, is_desktop=False)
        lines.append(f'if {guard_cond} then {call} end')

    plan = compute_laptop_workspace_plan(live)
    if plan:
        lines.append("")
        for ws in range(1, 11):
            mon, persistent, is_default = plan[ws]
            p_str = "true" if persistent else "false"
            d_str = ", default = true" if is_default else ""
            lines.append(
                f'hl.workspace_rule({{ workspace = {ws}, monitor = "{mon}", persistent = {p_str}{d_str} }})'
            )

    STATE_DIR.mkdir(parents=True, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(dir=str(STATE_DIR), prefix=".display-layout.", suffix=".lua")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        os.chmod(tmp_path, 0o644)
        os.replace(tmp_path, LAYOUT_LUA_PATH)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass


def sync_laptop_workspaces(all_monitors: list[dict] | None = None) -> bool:
    """Apply dynamic workspace-to-monitor rules on laptops (no-op on desktops)."""
    monitors = all_monitors if all_monitors is not None else hyprctl_json("monitors", "all")
    if not monitors:
        return False

    plan = compute_laptop_workspace_plan(monitors)
    if plan is None:
        return False

    calls: list[str] = []
    for ws in range(1, 11):
        mon, persistent, is_default = plan[ws]
        p_str = "true" if persistent else "false"
        d_str = ", default = true" if is_default else ""
        calls.append(
            f'hl.workspace_rule({{ workspace = {ws}, monitor = "{mon}", persistent = {p_str}{d_str} }})'
        )
    ok = hyprctl_eval("; ".join(calls))
    write_layout_lua(monitors)
    return ok


def cmd_save() -> int:
    monitors = hyprctl_json("monitors", "all")
    if not monitors:
        return 1
    if not any(not m.get("disabled", False) for m in monitors):
        # Never persist a 0-active-monitor state
        return 1
    # Never corrupt a saved layout with a ghost 0x0 enabled output
    if any(not m.get("disabled", False) and (int(m.get("width") or 0) == 0 or int(m.get("height") or 0) == 0) for m in monitors):
        return 1

    id_map = assign_monitor_ids(monitors)
    id_to_name = {v: k for k, v in id_map.items()}
    num_to_name = {str(m["id"]): m["name"] for m in monitors if "id" in m and m.get("name")}
    key = topology_key(monitors)
    store = load_store()
    existing = store.get("profiles", {}).get(key) or {}
    primary_id, primary_name = resolve_primary(monitors, existing, id_map, id_to_name)

    entry: dict = {
        "updated": int(time.time()),
        "monitors": [monitor_to_spec(m, id_map, num_to_name) for m in monitors if m.get("name") in id_map],
    }
    if primary_id:
        entry["primary"] = primary_id
    store["profiles"][key] = entry
    save_store(store)
    sync_laptop_workspaces(monitors)
    write_layout_lua(monitors)
    apply_primary_monitor(monitors, entry, id_map, id_to_name)
    sync_sddm_kwin_layout(monitors, primary_name)
    return 0


def cmd_set_primary(target_name: str) -> int:
    monitors = hyprctl_json("monitors", "all")
    if not monitors:
        return 1
    target = next((m for m in monitors if m.get("name") == target_name), None)
    if not target or target.get("disabled", False):
        return 1

    id_map = assign_monitor_ids(monitors)
    id_to_name = {v: k for k, v in id_map.items()}
    num_to_name = {str(m["id"]): m["name"] for m in monitors if "id" in m and m.get("name")}
    key = topology_key(monitors)
    store = load_store()
    existing = store.get("profiles", {}).get(key)

    has_ghost = any(
        not m.get("disabled", False) and (int(m.get("width") or 0) == 0 or int(m.get("height") or 0) == 0)
        for m in monitors
    )
    if isinstance(existing, dict) and isinstance(existing.get("monitors"), list):
        entry = dict(existing)
    elif not has_ghost:
        entry = {
            "monitors": [monitor_to_spec(m, id_map, num_to_name) for m in monitors if m.get("name") in id_map],
        }
    else:
        entry = {"monitors": []}

    entry["primary"] = id_map[target_name]
    entry["updated"] = int(time.time())
    store["profiles"][key] = entry
    save_store(store)

    primary_name = apply_primary_monitor(monitors, entry, id_map, id_to_name)
    sync_sddm_kwin_layout(monitors, primary_name)
    toast("Primary display set", f"{primary_name} remembered for this layout", "star")
    return 0


def logical_size(spec: dict) -> tuple[int, int]:
    w = int(spec.get("width") or 1920)
    h = int(spec.get("height") or 1080)
    scale = max(0.25, float(spec.get("scale") or 1.0))
    transform = int(spec.get("transform") or 0)
    if transform % 2 == 1:
        w, h = h, w
    return max(1, round(w / scale)), max(1, round(h / scale))


def _get_nvidia_hdmi_sink_labels(card_prefix: str) -> dict[str, str]:
    """Return mapping of sink name -> current node.nick/alsa.name for HDMI sinks on card_prefix."""
    try:
        out = subprocess.check_output(["pactl", "list", "sinks"], text=True, stderr=subprocess.DEVNULL, timeout=3)
    except Exception:
        return {}

    labels: dict[str, str] = {}
    cur_name = ""
    cur_nick = ""
    cur_alsa = ""

    def flush_sink() -> None:
        if cur_name and cur_name.startswith(card_prefix):
            labels[cur_name] = (cur_nick or cur_alsa).strip()

    for raw in out.splitlines():
        line = raw.rstrip()
        if line.startswith("Sink #"):
            flush_sink()
            cur_name = ""
            cur_nick = ""
            cur_alsa = ""
        elif line.startswith("\tName: "):
            cur_name = line.split(": ", 1)[1].strip()
        elif "node.nick = " in line:
            cur_nick = line.split("=", 1)[1].strip().strip('"')
        elif "alsa.name = " in line:
            cur_alsa = line.split("=", 1)[1].strip().strip('"')

    flush_sink()
    return labels


def sync_hdmi_tv_audio() -> None:
    """When an HDMI TV (e.g. 'Beyond TV') is connected on the NVIDIA audio card,
    automatically switch that card's active profile to the TV's HDMI port.
    If a monitor/TV is swapped onto the *same* HDMI jack (e.g. BenQ <-> Beyond TV on
    hdmi-output-2), PipeWire keeps the old sink node label unless the profile is bounced."""
    try:
        out = subprocess.check_output(["pactl", "list", "cards"], text=True, stderr=subprocess.DEVNULL, timeout=3)
    except Exception:
        return

    card_name = ""
    active_profile = ""
    in_nvidia = False
    in_ports = False
    cur_port_available = False
    cur_port_product = ""
    cur_port_profiles: list[str] = []
    ports: list[tuple[bool, str, list[str]]] = []

    def flush_port() -> None:
        if cur_port_profiles:
            ports.append((cur_port_available, cur_port_product, list(cur_port_profiles)))

    for raw in out.splitlines():
        line = raw.rstrip()
        if line.startswith("Card #"):
            if in_nvidia:
                flush_port()
                break
            in_nvidia = False
            in_ports = False
            card_name = ""
            active_profile = ""
            ports = []
        elif line.startswith("\tName: "):
            name = line.split(": ", 1)[1].strip()
            if name.startswith("alsa_card.pci-") and ("01_00" in name or "hdmi" in name.lower()):
                in_nvidia = True
                card_name = name
        elif in_nvidia:
            if line.startswith("\tActive Profile: "):
                active_profile = line.split(": ", 1)[1].strip()
            elif line.startswith("\tPorts:"):
                in_ports = True
            elif in_ports and line.startswith("\t\t") and not line.startswith("\t\t\t"):
                flush_port()
                cur_port_available = (", available)" in line) or (", availability unknown)" in line)
                cur_port_product = ""
                cur_port_profiles = []
            elif in_ports and "device.product.name = " in line:
                cur_port_product = line.split("=", 1)[1].strip().strip('"')
            elif in_ports and "Part of profile(s): " in line:
                profs = line.split(": ", 1)[1].strip()
                cur_port_profiles = [p.strip() for p in profs.split(",") if p.strip()]

    if in_nvidia:
        flush_port()

    if not card_name:
        return

    tv_profile = ""
    tv_product = ""
    active_port_product = ""
    active_port_available = False

    for available, product, profiles in ports:
        if active_profile and active_profile in profiles:
            active_port_product = product
            active_port_available = available
        if available and product and "tv" in product.lower():
            stereo = [p for p in profiles if p.startswith("output:hdmi-stereo")]
            if stereo and not tv_profile:
                tv_profile = stereo[0]
                tv_product = product

    target_profile = tv_profile or active_profile
    target_product = tv_product if tv_profile else (active_port_product if active_port_available else "")
    if not target_profile or target_profile == "off":
        return

    if target_profile != active_profile:
        subprocess.run(
            ["pactl", "set-card-profile", card_name, target_profile],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3,
        )
        return

    # Same profile is already active — verify PipeWire's sink label matches the connected ELD name.
    if not target_product:
        return

    sink_prefix = card_name.replace("alsa_card.", "alsa_output.", 1) + "."
    sink_labels = _get_nvidia_hdmi_sink_labels(sink_prefix)
    expected_suffix = target_profile.split(":", 1)[1] if ":" in target_profile else target_profile
    expected_sink = sink_prefix + expected_suffix
    live_label = sink_labels.get(expected_sink)

    if live_label is None or live_label.strip().lower() != target_product.strip().lower():
        subprocess.run(
            ["pactl", "set-card-profile", card_name, "off"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3,
        )
        time.sleep(0.25)
        subprocess.run(
            ["pactl", "set-card-profile", card_name, target_profile],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3,
        )


def sanitize_non_mirror_overlaps(saved_list: list[dict]) -> list[dict]:
    """If enabled non-mirrored monitors overlap or leave a horizontal gap (e.g. after unplug),
    reflow them cleanly side-by-side starting at x=0."""
    active = [s for s in saved_list if not s.get("disabled", False) and not s.get("mirror_id")]
    if not active:
        return saved_list

    ordered = sorted(active, key=lambda s: (int(s.get("x", 0)), int(s.get("y", 0)), str(s.get("name", ""))))
    needs_reflow = int(ordered[0].get("x", 0)) != 0

    for i in range(len(ordered) - 1):
        ax = int(ordered[i].get("x", 0))
        aw, _ = logical_size(ordered[i])
        bx = int(ordered[i + 1].get("x", 0))
        if abs(bx - (ax + aw)) > 1:
            needs_reflow = True
            break

    if not needs_reflow:
        return saved_list

    cursor_x = 0
    reflowed_by_id: dict[str, int] = {}
    for s in ordered:
        w, _ = logical_size(s)
        reflowed_by_id[str(s.get("id") or s.get("name"))] = cursor_x
        cursor_x += w

    out: list[dict] = []
    for s in saved_list:
        copy = dict(s)
        key = str(copy.get("id") or copy.get("name"))
        if key in reflowed_by_id:
            copy["x"] = reflowed_by_id[key]
        out.append(copy)
    return out


def cmd_apply(silent: bool = False, replaced_outputs: set[str] | None = None) -> int:
    monitors = hyprctl_json("monitors", "all")
    if not monitors:
        return 0

    id_map = assign_monitor_ids(monitors)
    id_to_name = {v: k for k, v in id_map.items()}
    key = topology_key(monitors)
    store = load_store()
    profile = store.get("profiles", {}).get(key)

    if not profile or not isinstance(profile.get("monitors"), list):
        ensure_at_least_one_enabled(monitors, silent=silent)
        fresh = hyprctl_json("monitors", "all") or monitors
        f_id_map = assign_monitor_ids(fresh)
        f_id_to_name = {v: k for k, v in f_id_map.items()}
        sync_laptop_workspaces(fresh)
        primary_name = apply_primary_monitor(fresh, None, f_id_map, f_id_to_name)
        sync_sddm_kwin_layout(fresh, primary_name)
        sync_hdmi_tv_audio()
        return 0

    saved_list = sanitize_non_mirror_overlaps(profile["monitors"])
    # Safety check: refuse to apply a profile that disables every connected monitor
    enabled_in_profile = [s for s in saved_list if not s.get("disabled", False) and s.get("id") in id_to_name]
    if not enabled_in_profile:
        ensure_at_least_one_enabled(monitors, silent=silent)
        sync_laptop_workspaces()
        return 0

    _, target_primary = resolve_primary(monitors, profile, id_map, id_to_name)

    if not replaced_outputs and state_matches_profile(monitors, saved_list, id_map):
        sync_laptop_workspaces(monitors)
        primary_name = apply_primary_monitor(monitors, profile, id_map, id_to_name)
        sync_sddm_kwin_layout(monitors, primary_name)
        sync_hdmi_tv_audio()
        return 0

    # Enable target monitors FIRST (saved primary first, then DP-3 on desktop), disable others SECOND
    is_desktop = not any(str(m.get("name", "")).startswith("eDP") for m in monitors)
    enable_pairs: list[tuple[str, str]] = []
    enable_call_by_name: dict[str, str] = {}
    disable_calls: list[str] = []
    for spec in saved_list:
        sid = spec.get("id")
        output = id_to_name.get(sid)
        if not output:
            continue
        call = format_lua_monitor(output, spec, id_to_name, is_desktop=is_desktop)
        if spec.get("disabled"):
            disable_calls.append(call)
        else:
            enable_pairs.append((output, call))
            enable_call_by_name[output] = call

    enable_pairs.sort(
        key=lambda pair: (
            0 if (target_primary and pair[0] == target_primary) else 1,
            0 if pair[0] == "DP-3" else 1,
            pair[0],
        )
    )
    calls = [c for _, c in enable_pairs] + disable_calls
    if not calls:
        return 0

    # Pre-disable outputs that:
    #  1. Are transitioning out of mirror mode (Hyprland 0.57 wl_output workaround), OR
    #  2. Swapped physical EDID device on the same connector (e.g. Beyond TV 4K <-> BenQ 1080p
    #     on HDMI-A-1) so Aquamarine/nvidia-drm flushes the stale swapchain instead of
    #     failing ATOMIC_TEST_ONLY down to a ghost 0x0 output.
    live_by_name = {m["name"]: m for m in monitors if m.get("name")}
    reset_outputs: list[str] = []
    for spec in saved_list:
        output = id_to_name.get(spec.get("id"))
        if not output or spec.get("disabled") or spec.get("mirror_id"):
            continue
        live = live_by_name.get(output)
        needs_unmirror = bool(live and str(live.get("mirrorOf") or "none") != "none")
        was_replaced = bool(replaced_outputs and output in replaced_outputs)
        is_ghost = bool(live and not live.get("disabled", False) and (int(live.get("width") or 0) == 0 or int(live.get("height") or 0) == 0))
        if needs_unmirror or was_replaced or is_ghost:
            reset_outputs.append(output)

    mark_applying()
    if reset_outputs:
        reset_disable = [f'hl.monitor({{ output = "{out}", disabled = true }})' for out in reset_outputs]
        hyprctl_eval("; ".join(reset_disable))
        time.sleep(0.45)
    ok = hyprctl_eval("; ".join(calls))
    if ok:
        time.sleep(0.35)
        fresh = hyprctl_json("monitors", "all")
        # Ghost recovery: if any enabled target is still 0x0 or unexpectedly disabled on nvidia-drm,
        # cycle *just that output* off -> wait -> on (up to 2 attempts).
        enabled_names = {id_to_name[s["id"]] for s in enabled_in_profile}
        for attempt in range(2):
            stuck = [
                m["name"] for m in fresh
                if m.get("name") in enabled_names
                and (m.get("disabled", False) or int(m.get("width") or 0) == 0 or int(m.get("height") or 0) == 0)
            ]
            if not stuck:
                break
            mark_applying()
            hyprctl_eval("; ".join(f'hl.monitor({{ output = "{n}", disabled = true }})' for n in stuck))
            time.sleep(0.55 + attempt * 0.45)
            mark_applying()
            hyprctl_eval("; ".join(enable_call_by_name[n] for n in stuck if n in enable_call_by_name))
            time.sleep(0.45)
            fresh = hyprctl_json("monitors", "all")
        sync_laptop_workspaces(fresh)
        primary_name = apply_primary_monitor(fresh, profile, id_map, id_to_name)
        sync_sddm_kwin_layout(fresh, primary_name)
        sync_hdmi_tv_audio()
    if ok and not silent:
        active_names = [id_to_name[s["id"]] for s in enabled_in_profile]
        toast("Display profile restored", f"Active: {', '.join(active_names)}", "monitor")
    return 0 if ok else 1


def cmd_reset() -> int:
    monitors = hyprctl_json("monitors", "all")
    if not monitors:
        return 1

    key = topology_key(monitors)
    store = load_store()
    store.get("profiles", {}).pop(key, None)
    save_store(store)

    mark_applying()
    unmirror = [
        f'hl.monitor({{ output = "{m["name"]}", disabled = true }})'
        for m in monitors
        if m.get("name") and str(m.get("mirrorOf") or "none") != "none"
    ]
    if unmirror:
        hyprctl_eval("; ".join(unmirror))
        time.sleep(0.35)
    calls = [
        f'hl.monitor({{ output = "{m["name"]}", disabled = false, mode = "preferred", position = "auto", scale = 1, transform = 0 }})'
        for m in monitors
        if m.get("name")
    ]
    if calls:
        hyprctl_eval("; ".join(calls))
        time.sleep(0.25)
        fresh = hyprctl_json("monitors", "all")
        sync_laptop_workspaces(fresh)
        write_layout_lua(fresh)
        sync_sddm_kwin_layout(fresh)
    toast("Display layout reset", "Cleared saved setup for these displays", "restart_alt")
    return 0


def cmd_status() -> int:
    monitors = hyprctl_json("monitors", "all")
    id_map = assign_monitor_ids(monitors)
    id_to_name = {v: k for k, v in id_map.items()}
    key = topology_key(monitors)
    store = load_store()
    profile = store.get("profiles", {}).get(key)
    primary_id, primary_name = resolve_primary(monitors, profile, id_map, id_to_name)
    print(json.dumps({
        "topology": key,
        "hasProfile": profile is not None,
        "profileCount": len(store.get("profiles", {})),
        "primaryId": primary_id,
        "primaryName": primary_name,
    }))
    return 0


def hypr_socket2_path() -> Path | None:
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    if not sig:
        hypr_dir = Path(runtime) / "hypr"
        if hypr_dir.is_dir():
            candidates = sorted(hypr_dir.iterdir(), key=lambda p: p.stat().st_mtime, reverse=True)
            for c in candidates:
                sock = c / ".socket2.sock"
                if sock.exists():
                    return sock
        return None
    sock = Path(runtime) / "hypr" / sig / ".socket2.sock"
    return sock if sock.exists() else None


def cmd_watch() -> int:
    lock_file = open(LOCK_PATH, "w")
    try:
        fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return 0

    # Brief settle on login before restoring saved topology
    time.sleep(1.0)
    initial_monitors = hyprctl_json("monitors", "all")
    last_key = topology_key(initial_monitors)
    last_id_by_output = assign_monitor_ids(initial_monitors)
    cmd_apply(silent=True)

    debounce_until: float | None = None
    reload_pending = False

    while True:
        sock_path = hypr_socket2_path()
        if not sock_path:
            time.sleep(2.0)
            continue

        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            sock.connect(str(sock_path))
            sock.setblocking(False)
            buf = ""

            while True:
                timeout = max(0.05, debounce_until - time.monotonic()) if debounce_until is not None else 5.0
                rlist, _, _ = select.select([sock], [], [], timeout)

                if rlist:
                    chunk = sock.recv(4096)
                    if not chunk:
                        break
                    buf += chunk.decode("utf-8", errors="ignore")
                    while "\n" in buf:
                        line, buf = buf.split("\n", 1)
                        if line.startswith(("monitoradded>>", "monitoraddedv2>>", "monitorremoved>>", "monitorremovedv2>>")):
                            debounce_until = time.monotonic() + 1.2
                        elif line.startswith("configreloaded>>"):
                            reload_pending = True
                            if debounce_until is None:
                                debounce_until = time.monotonic() + 0.25

                if debounce_until is not None and time.monotonic() >= debounce_until:
                    debounce_until = None
                    was_reload = reload_pending
                    reload_pending = False
                    current_monitors = hyprctl_json("monitors", "all")
                    if not current_monitors:
                        continue
                    new_key = topology_key(current_monitors)
                    new_id_by_output = assign_monitor_ids(current_monitors)
                    replaced_outputs = {
                        out for out, nid in new_id_by_output.items()
                        if out in last_id_by_output and last_id_by_output[out] != nid
                    }
                    # Also detect a connector that disappeared & reappeared with a different device
                    for out, nid in new_id_by_output.items():
                        if out not in last_id_by_output and nid not in last_id_by_output.values():
                            replaced_outputs.add(out)
                    if recently_applied() and new_key == last_key:
                        # Ignore echoes from our own apply when the physical topology hasn't changed
                        sync_laptop_workspaces(current_monitors)
                        continue
                    if new_key != last_key:
                        # Physical display topology changed (plug or unplug) — NEVER swallow even inside recently_applied()
                        last_key = new_key
                        last_id_by_output = new_id_by_output
                        cmd_apply(silent=False, replaced_outputs=replaced_outputs)
                    elif was_reload:
                        # Hyprland config reloaded (e.g. variant/scheme/wallpaper change, hyprctl reload):
                        # silently re-enforce saved layout + laptop workspace split if anything drifted
                        last_id_by_output = new_id_by_output
                        cmd_apply(silent=True)
                    else:
                        # Same physical monitors (e.g. user toggled in widget): enforce safety net & resync workspaces
                        last_id_by_output = new_id_by_output
                        ensure_at_least_one_enabled(current_monitors, silent=False)
                        sync_laptop_workspaces()
        except OSError:
            time.sleep(2.0)
        finally:
            try:
                sock.close()
            except OSError:
                pass


def main() -> int:
    if len(sys.argv) < 2:
        print("Usage: display-profiles.py <save|apply|reset|status|set-primary <output>|workspaces|watch> [--silent]", file=sys.stderr)
        return 2

    cmd = sys.argv[1]
    silent = "--silent" in sys.argv[2:]

    if cmd == "save":
        return cmd_save()
    if cmd == "apply":
        return cmd_apply(silent=silent)
    if cmd == "reset":
        return cmd_reset()
    if cmd == "status":
        return cmd_status()
    if cmd == "set-primary":
        if len(sys.argv) < 3:
            print("Usage: display-profiles.py set-primary <output_name>", file=sys.stderr)
            return 2
        return cmd_set_primary(sys.argv[2])
    if cmd == "workspaces":
        sync_laptop_workspaces()
        sync_sddm_kwin_layout()
        return 0
    if cmd == "watch":
        return cmd_watch()

    print(f"Unknown command: {cmd}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
