#!/usr/bin/env python3
"""
Interactive Omarchy-style Keybind Cheat Sheet for Caelestia + Hyprland (Lua 0.57+).
- Launches a Caelestia-themed Rofi fuzzy menu showing all merged Omarchy + Caelestia keybinds
  plus any additional live binds discovered from `hyprctl binds -j`.
- Pressing Return immediately triggers the selected keybind.
"""

from __future__ import annotations

import html
import json
import os
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path


ROFI_THEME = Path.home() / ".config/caelestia/scripts/keybinds-cheatsheet.rasi"
ROFI_COLORS = Path.home() / ".local/state/caelestia/theme/rofi-colors.rasi"
KITTY_WRAPPER = str(Path.home() / ".config/caelestia/scripts/launch-kitty.sh")


@dataclass
class BindEntry:
    keys: str
    category: str
    description: str
    kind: str  # "global" | "lua" | "exec" | "info"
    action: str

    @property
    def norm_key(self) -> str:
        return normalize_combo(self.keys)


def normalize_combo(combo: str) -> str:
    parts = [p.strip().lower() for p in combo.replace(",", "+").split("+") if p.strip()]
    mods = []
    key = ""
    mod_aliases = {
        "super": "super",
        "mod4": "super",
        "win": "super",
        "ctrl": "ctrl",
        "control": "ctrl",
        "alt": "alt",
        "mod1": "alt",
        "shift": "shift",
    }
    for p in parts:
        if p in mod_aliases:
            m = mod_aliases[p]
            if m not in mods:
                mods.append(m)
        else:
            key = p
    order = {"super": 0, "ctrl": 1, "alt": 2, "shift": 3}
    mods.sort(key=lambda m: order.get(m, 99))
    return "+".join(mods + ([key] if key else []))


def curated_binds() -> list[BindEntry]:
    """Full Omarchy + Caelestia merged binding catalog with executable actions."""
    entries: list[BindEntry] = [
        # Shell & Menus (direct Caelestia Shell IPC)
        BindEntry("Super + Space", "Shell", "Open App Launcher", "exec", "caelestia shell drawers toggle launcher"),
        BindEntry("Super + Escape", "Shell", "Open Session / Power Menu", "exec", "caelestia shell drawers toggle session"),
        BindEntry("Super + N", "Shell", "Toggle Notification / Sidebar Drawer", "exec", "caelestia shell drawers toggle sidebar"),
        BindEntry("Super + Shift + K", "Shell", "Toggle Dashboard Panel", "exec", "caelestia shell drawers toggle dashboard"),
        BindEntry("Ctrl + Alt + C", "Shell", "Clear All Notifications", "exec", "caelestia shell notifs clear"),
        BindEntry("Super + Ctrl + L", "Shell", "Lock Screen", "exec", "caelestia shell lock lock"),
        BindEntry("Super + Alt + L", "Shell", "Restore Shell & Lock Screen", "exec", "caelestia shell -d && sleep 0.5 && caelestia shell lock lock"),
        BindEntry("Ctrl + Alt + L", "Shell", "Suspend / Sleep System", "exec", "systemctl suspend-then-hibernate"),
        BindEntry("Ctrl + Super + Alt + R", "Shell", "Restart Caelestia Shell", "exec", "caelestia shell -r -d"),
        BindEntry("Ctrl + Super + Shift + R", "Shell", "Kill Caelestia Shell", "exec", "caelestia shell -k"),
        BindEntry("Caelestia", "Shell", "Toggle Do Not Disturb", "exec", "caelestia shell notifs toggleDnd"),
        BindEntry("Caelestia", "Shell", "Toggle Game Mode", "exec", "caelestia shell gameMode toggle"),
        BindEntry("Caelestia", "Shell", "Toggle Idle Inhibitor", "exec", "caelestia shell idleInhibitor toggle"),
        BindEntry("Caelestia", "Shell", "Cycle Audio Output Device", "exec", "caelestia shell audio cycleOutput"),

        # Apps
        BindEntry("Super + Return", "Apps", "Open Terminal (Kitty)", "exec", KITTY_WRAPPER),
        BindEntry("Super + Shift + B", "Apps", "Open Browser (Firefox)", "exec", "firefox"),
        BindEntry("Super + Shift + F", "Apps", "Open File Manager (Nautilus)", "exec", "nautilus"),
        BindEntry("Super + Shift + E", "Apps", "Open Code Editor (VS Code)", "exec", "code"),
        BindEntry("Ctrl + Alt + V", "Apps", "Open Audio Settings (pwvucontrol)", "exec", "pwvucontrol"),

        # Window Management (Omarchy + Caelestia)
        BindEntry("Super + W", "Window", "Close Active Window", "lua", "hl.dsp.window.close()"),
        BindEntry("Super + V", "Window", "Toggle Floating Mode", "lua", "hl.dsp.window.float()"),
        BindEntry("Super + F", "Window", "Toggle Fullscreen", "lua", 'hl.dsp.window.fullscreen({ mode = "fullscreen" })'),
        BindEntry("Super + Alt + F", "Window", "Toggle Maximized (Bordered Fullscreen)", "lua", 'hl.dsp.window.fullscreen({ mode = "maximized" })'),
        BindEntry("Super + J", "Window", "Toggle Dwindle Split Direction", "lua", 'hl.dsp.layout("togglesplit")'),
        BindEntry("Super + P", "Window", "Toggle Pseudo-Tiling", "lua", "hl.dsp.window.pseudo()"),
        BindEntry("Super + Shift + P", "Window", "Pin Window (All Workspaces)", "lua", "hl.dsp.window.pin()"),
        BindEntry("Ctrl + Super + Backslash", "Window", "Center Active Floating Window", "lua", "hl.dsp.window.center()"),
        BindEntry("Super + Left", "Window", "Focus Window Left", "lua", 'hl.dsp.focus({ direction = "left" })'),
        BindEntry("Super + Right", "Window", "Focus Window Right", "lua", 'hl.dsp.focus({ direction = "right" })'),
        BindEntry("Super + Up", "Window", "Focus Window Up", "lua", 'hl.dsp.focus({ direction = "up" })'),
        BindEntry("Super + Down", "Window", "Focus Window Down", "lua", 'hl.dsp.focus({ direction = "down" })'),
        BindEntry("Super + Shift + Left", "Window", "Move Window Left", "lua", 'hl.dsp.window.move({ direction = "left" })'),
        BindEntry("Super + Shift + Right", "Window", "Move Window Right", "lua", 'hl.dsp.window.move({ direction = "right" })'),
        BindEntry("Super + Shift + Up", "Window", "Move Window Up", "lua", 'hl.dsp.window.move({ direction = "up" })'),
        BindEntry("Super + Shift + Down", "Window", "Move Window Down", "lua", 'hl.dsp.window.move({ direction = "down" })'),
        BindEntry("Super + Comma", "Window", "Toggle Window Group (Tabs)", "lua", "hl.dsp.group.toggle()"),
        BindEntry("Super + U", "Window", "Remove Window from Group", "lua", "hl.dsp.window.move({ out_of_group = true })"),
        BindEntry("Super + Shift + Comma", "Window", "Lock Active Window Group", "lua", "hl.dsp.group.lock()"),
        BindEntry("Alt + Tab", "Window", "Cycle Next Window", "lua", "hl.dsp.window.cycle_next()"),
        BindEntry("Shift + Alt + Tab", "Window", "Cycle Previous Window", "lua", "hl.dsp.window.cycle_next({ next = false })"),
        BindEntry("Super + LMB Drag", "Window", "Move Floating Window (Mouse)", "info", "Hold Super + Left Mouse Button and drag a window to move it."),
        BindEntry("Super + RMB Drag", "Window", "Resize Window (Mouse)", "info", "Hold Super + Right Mouse Button and drag to resize a window."),

        # Special Workspaces
        BindEntry("Super + Tab", "Special", "Toggle Scratchpad Special Workspace", "exec", "caelestia toggle specialws"),
        BindEntry("Super + Shift + Tab", "Special", "Move Window to Scratchpad Workspace", "lua", 'hl.dsp.window.move({ workspace = "special:special" })'),
        BindEntry("Ctrl + Super + Shift + Down", "Special", "Move Window Out of Special Workspace", "lua", 'hl.dsp.window.move({ workspace = "e+0" })'),
        BindEntry("Ctrl + Shift + Escape", "Special", "Toggle System Monitor Workspace", "exec", "caelestia toggle sysmon"),
        BindEntry("Super + M", "Special", "Toggle Music Workspace", "exec", "caelestia toggle music"),
        BindEntry("Super + D", "Special", "Toggle Communication Workspace", "exec", "caelestia toggle communication"),
        BindEntry("Super + R", "Special", "Toggle Todo Workspace", "exec", "caelestia toggle todo"),

        # Workspaces (1-10 + Prev/Next)
        BindEntry("Ctrl + Super + Right", "Workspace", "Switch to Next Workspace", "lua", 'hl.dsp.focus({ workspace = "+1" })'),
        BindEntry("Ctrl + Super + Left", "Workspace", "Switch to Previous Workspace", "lua", 'hl.dsp.focus({ workspace = "-1" })'),
        *[
            BindEntry(
                f"Super + {i % 10}",
                "Workspace",
                f"Switch to Workspace {i}",
                "lua",
                f"hl.dsp.focus({{ workspace = {i} }})",
            )
            for i in range(1, 11)
        ],
        *[
            BindEntry(
                f"Super + Shift + {i % 10}",
                "Workspace",
                f"Move Active Window to Workspace {i}",
                "lua",
                f"hl.dsp.window.move({{ workspace = {i} }})",
            )
            for i in range(1, 11)
        ],

        # Screenshots, Recording & Picker
        BindEntry("Print", "Capture", "Interactive Screenshot (Freeze Region)", "exec", "caelestia shell picker openFreezeClip"),
        BindEntry("Shift + Print", "Capture", "Region Screenshot (Live)", "exec", "caelestia shell picker openClip"),
        BindEntry("Ctrl + Print", "Capture", "Fullscreen Screenshot", "exec", "caelestia screenshot"),
        BindEntry("Alt + Print", "Capture", "Active Region / Window Screenshot", "exec", "caelestia screenshot -r"),
        BindEntry("Super + Shift + C", "Capture", "Color Picker (Copy Hex)", "exec", "hyprpicker -a"),
        BindEntry("Ctrl + Alt + R", "Capture", "Record Fullscreen", "exec", "caelestia record"),
        BindEntry("Super + Alt + R", "Capture", "Record Fullscreen with Audio", "exec", "caelestia record -s"),
        BindEntry("Super + Shift + Alt + R", "Capture", "Record Region", "exec", "caelestia record -r"),

        # Clipboard & Emoji
        BindEntry("Super + Ctrl + V", "Clipboard", "Open Clipboard History", "exec", "pkill fuzzel || caelestia clipboard"),
        BindEntry("Super + Ctrl + Alt + V", "Clipboard", "Delete Clipboard Entry", "exec", "pkill fuzzel || caelestia clipboard -d"),
        BindEntry("Ctrl + Shift + Alt + V", "Clipboard", "Paste Latest Clipboard Entry", "exec", 'sleep 0.5s && ydotool type -d 1 "$(cliphist list | head -1 | cliphist decode)"'),
        BindEntry("Super + Period", "Clipboard", "Open Emoji Picker", "exec", "pkill fuzzel || caelestia emoji -p"),

        # Media & Audio
        BindEntry("Ctrl + Super + Space", "Media", "Play / Pause Media", "exec", "caelestia shell mpris playPause"),
        BindEntry("Ctrl + Super + Equal", "Media", "Next Track", "exec", "caelestia shell mpris next"),
        BindEntry("Ctrl + Super + Minus", "Media", "Previous Track", "exec", "caelestia shell mpris previous"),
        BindEntry("Ctrl + Super + Backspace", "Media", "Stop Media", "exec", "caelestia shell mpris stop"),
        BindEntry("Super + Shift + M", "Media", "Mute / Unmute Audio", "exec", "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),

        # HYTE Y70
        BindEntry("HYTE Y70", "Hardware", "Relaunch HYTE Y70 Display (tclock + btop)", "exec", str(Path.home() / ".config/caelestia/scripts/hyte_y70_display.sh")),
    ]
    return entries


def modmask_to_names(mask: int) -> list[str]:
    mods = []
    if mask & 64:
        mods.append("Super")
    if mask & 4:
        mods.append("Ctrl")
    if mask & 8:
        mods.append("Alt")
    if mask & 1:
        mods.append("Shift")
    return mods


def translate_legacy_dispatcher(dispatcher: str, arg: str) -> tuple[str, str] | None:
    d = dispatcher.strip().lower()
    a = arg.strip()
    if not d:
        return None
    if d == "exec":
        return ("exec", a)
    if d == "global":
        return ("global", a)
    if a.startswith("hl."):
        return ("lua", a)
    if d in ("workspace", "focusworkspaceoncurrentmonitor"):
        return ("lua", f'hl.dsp.focus({{ workspace = "{a}" }})')
    if d == "movetoworkspace":
        return ("lua", f'hl.dsp.window.move({{ workspace = "{a}" }})')
    if d == "movetoworkspacesilent":
        return ("lua", f'hl.dsp.window.move({{ workspace = "{a}", silent = true }})')
    if d in ("killactive", "closewindow"):
        return ("lua", "hl.dsp.window.close()")
    if d == "togglefloating":
        return ("lua", "hl.dsp.window.float()")
    if d == "fullscreen":
        return ("lua", 'hl.dsp.window.fullscreen({ mode = "fullscreen" })')
    if d == "pseudo":
        return ("lua", "hl.dsp.window.pseudo()")
    if d == "pin":
        return ("lua", "hl.dsp.window.pin()")
    if d == "centerwindow":
        return ("lua", "hl.dsp.window.center()")
    if d == "layoutmsg":
        return ("lua", f'hl.dsp.layout("{a}")')
    if d == "togglespecialworkspace":
        return ("lua", f'hl.dsp.workspace.toggle_special("{a}")' if a else "hl.dsp.workspace.toggle_special()")
    if d == "movefocus":
        dir_map = {"l": "left", "r": "right", "u": "up", "d": "down"}
        return ("lua", f'hl.dsp.focus({{ direction = "{dir_map.get(a, a)}" }})')
    if d == "lua" or dispatcher.startswith("HL.Dispatcher") or dispatcher.startswith("function:"):
        return None
    return ("lua", f'hl.dsp.exec_raw("{dispatcher} {arg}".gsub("%s+$", ""))')


def discover_extra_live_binds(existing_keys: set[str]) -> list[BindEntry]:
    """Query `hyprctl binds -j` so any future user binds appear automatically."""
    if not shutil.which("hyprctl") or not os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        return []
    try:
        out = subprocess.check_output(["hyprctl", "binds", "-j"], text=True, stderr=subprocess.DEVNULL, timeout=2)
        raw_binds = json.loads(out)
    except Exception:
        return []

    extras: list[BindEntry] = []
    skip_keys = {"super+k", "super+alt+f12", "xf86audiolowervolume", "xf86audioraisevolume", "xf86audiomute",
                 "xf86audiomicmute", "xf86audioplay", "xf86audiopause", "xf86audionext", "xf86audioprev",
                 "xf86audiostop", "xf86monbrightnessup", "xf86monbrightnessdown", "xf86poweroff"}
    for b in raw_binds:
        if b.get("mouse"):
            continue
        key = str(b.get("key") or "").strip()
        if not key or key.startswith("mouse"):
            continue
        mods = modmask_to_names(int(b.get("modmask") or 0))
        combo = " + ".join(mods + [key])
        norm = normalize_combo(combo)
        if norm in existing_keys or norm in skip_keys:
            continue
        dispatcher = str(b.get("dispatcher") or "")
        arg = str(b.get("arg") or "")
        desc = str(b.get("description") or "").strip()
        translated = translate_legacy_dispatcher(dispatcher, arg)
        if not translated:
            continue
        if not desc:
            desc = f"{dispatcher}: {arg}" if arg else dispatcher
        if "keybinds-cheatsheet" in arg:
            continue
        existing_keys.add(norm)
        extras.append(BindEntry(combo, "Custom", desc, translated[0], translated[1]))
    return extras


def ensure_fallback_colors() -> None:
    """Create a default Caelestia color palette file for Rofi if CLI hasn't generated one yet."""
    if ROFI_COLORS.exists():
        return
    ROFI_COLORS.parent.mkdir(parents=True, exist_ok=True)
    ROFI_COLORS.write_text(
        "/* Default Caelestia fallback colors — overwritten automatically on theme change */\n"
        "* {\n"
        "    bg: #131317e6;\n"
        "    bg-alt: #201f23ff;\n"
        "    bg-elevated: #2a292eff;\n"
        "    fg: #e5e1e7ff;\n"
        "    fg-muted: #c8c5d1ff;\n"
        "    accent: #c2c1ffff;\n"
        "    on-accent: #2a2a60ff;\n"
        "    border-col: #47464fff;\n"
        "}\n"
    )


def format_row(entry: BindEntry) -> str:
    key_col = html.escape(entry.keys.ljust(26))
    cat_col = html.escape(f"[{entry.category}]".ljust(12))
    desc_col = html.escape(entry.description)
    return (
        f"<span weight='bold' foreground='#c2c1ff'>{key_col}</span>"
        f"<span alpha='65%'>{cat_col}</span>"
        f"{desc_col}"
    )


def get_primary_hex() -> str:
    """Read live Caelestia primary hex color for Pango keycap highlight."""
    scheme_path = Path.home() / ".local/state/caelestia/scheme.json"
    try:
        data = json.loads(scheme_path.read_text())
        colours = data.get("colours") or data.get("colors") or {}
        primary = colours.get("primary")
        if isinstance(primary, str) and len(primary.lstrip("#")) == 6:
            return "#" + primary.lstrip("#")
    except Exception:
        pass
    return "#c2c1ff"


def run_action(entry: BindEntry) -> None:
    # Let Rofi unmap cleanly so focus returns to the previously focused Hyprland window
    time.sleep(0.10)

    if entry.kind == "info":
        if shutil.which("notify-send"):
            subprocess.Popen(["notify-send", "-a", "Keybinds", entry.keys, entry.action], start_new_session=True)
        return

    if entry.kind == "global":
        cmd = f'hl.dsp.global("{entry.action}")'
        subprocess.run(["hyprctl", "dispatch", cmd], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return

    if entry.kind == "lua":
        subprocess.run(["hyprctl", "dispatch", entry.action], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return

    if entry.kind == "exec":
        subprocess.Popen(["bash", "-lc", entry.action], start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return


def main() -> int:
    entries = curated_binds()
    existing_keys = {e.norm_key for e in entries}
    entries.extend(discover_extra_live_binds(existing_keys))

    if "--list" in sys.argv:
        for e in entries:
            print(f"{e.keys:<26} [{e.category:<9}] {e.description}  ->  ({e.kind}) {e.action}")
        return 0

    # Toggle off if already open
    if subprocess.run(["pgrep", "-f", "rofi.*Keybinds"], stdout=subprocess.DEVNULL).returncode == 0:
        subprocess.run(["pkill", "-f", "rofi.*Keybinds"], stdout=subprocess.DEVNULL)
        return 0

    ensure_fallback_colors()
    primary_hex = get_primary_hex()

    rows = []
    for e in entries:
        key_col = html.escape(e.keys.ljust(26))
        cat_col = html.escape(f"[{e.category}]".ljust(12))
        desc_col = html.escape(e.description)
        rows.append(
            f"<span weight='bold' foreground='{primary_hex}'>{key_col}</span>"
            f"<span alpha='65%'>{cat_col}</span>"
            f"{desc_col}"
        )

    rofi_cmd = [
        "rofi",
        "-dmenu",
        "-i",
        "-matching", "fuzzy",
        "-markup-rows",
        "-format", "i",
        "-p", "Keybinds",
        "-mesg", "Search by shortcut, category, or action — press Return to run",
    ]
    if ROFI_THEME.exists():
        rofi_cmd.extend(["-theme", str(ROFI_THEME)])

    proc = subprocess.run(
        rofi_cmd,
        input="\n".join(rows),
        text=True,
        capture_output=True,
    )
    if proc.returncode != 0:
        return 0

    choice = proc.stdout.strip()
    if not choice.isdigit():
        return 0

    idx = int(choice)
    if 0 <= idx < len(entries):
        if "--dry-run" in sys.argv:
            print(f"WOULD RUN: ({entries[idx].kind}) {entries[idx].action}")
            return 0
        run_action(entries[idx])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
