#!/usr/bin/env python3
"""
Interactive Omarchy-style Keybind Cheat Sheet for Caelestia + Hyprland (Lua 0.57+).
- Launches a Caelestia-themed Rofi fuzzy menu showing merged Omarchy + Caelestia keybinds
  read live from ~/.config/hypr/variables.lua + ~/.config/caelestia/hypr-vars.lua,
  plus any additional live binds discovered from `hyprctl binds -j`.
- Syncs Material 3 colors from ~/.local/state/caelestia/scheme.json into rofi-colors.rasi.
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


HOME = Path.home()
HYPR_DIR = HOME / ".config" / "hypr"
CAELESTIA_DIR = HOME / ".config" / "caelestia"
ROFI_THEME = CAELESTIA_DIR / "scripts" / "keybinds-cheatsheet.rasi"
ROFI_COLORS = HOME / ".local/state/caelestia/theme/rofi-colors.rasi"
SCHEME_PATH = HOME / ".local/state/caelestia/scheme.json"


@dataclass
class BindEntry:
    keys: str
    category: str
    description: str
    kind: str  # "exec" | "dispatch" | "info"
    action: list[str] | str

    @property
    def norm_key(self) -> str:
        return normalize_combo(self.keys)


def normalize_combo(combo: str) -> str:
    first = combo.split("/")[0]
    parts = [p.strip().lower() for p in first.replace(",", "+").split("+") if p.strip()]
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


def load_vars() -> dict:
    """Evaluate Caelestia's variables.lua + user's hypr-vars.lua using lua."""
    lua_code = f"""
package.path = "{HYPR_DIR}/?.lua;{CAELESTIA_DIR}/?.lua;" .. package.path
package.preload["scheme.current"] = function()
    return setmetatable({{}}, {{ __index = function() return "ffffff" end }})
end
local vars = require("variables")
local ok, overrides = pcall(require, "hypr-vars")
if ok and type(overrides) == "table" then
    for k, v in pairs(overrides) do
        vars[k] = v
    end
end
local json = require("utils.json")
io.write(json.encode(vars))
"""
    try:
        proc = subprocess.run(["lua", "-e", lua_code], capture_output=True, text=True, timeout=2)
        if proc.returncode == 0 and proc.stdout.strip():
            return json.loads(proc.stdout)
    except Exception:
        pass
    return {}


def fmt_bind(val, suffix: str = "") -> str:
    """Format a Caelestia keybind string or list into a clean readable label."""
    if not val:
        return "Caelestia"
    if isinstance(val, list):
        items = [fmt_bind(x, suffix) for x in val if x]
        return " / ".join(items[:2]) if items else "Caelestia"
    s = str(val).strip()
    if suffix:
        s = f"{s} + {suffix}"
    replacements = {
        "SUPER": "Super",
        "CTRL": "Ctrl",
        "SHIFT": "Shift",
        "ALT": "Alt",
        "mouse_down": "Scroll↓",
        "mouse_up": "Scroll↑",
        "mouse:272": "LMB",
        "mouse:273": "RMB",
        "Backslash": "\\",
        "Period": ".",
        "Comma": ",",
        "Minus": "-",
        "Equal": "=",
        "Return": "Return",
        "Escape": "Escape",
        "Delete": "Del",
    }
    for k, v in replacements.items():
        s = s.replace(k, v)
    return s


def curated_binds() -> list[BindEntry]:
    """Full Omarchy + Caelestia merged binding catalog matching this machine's live config."""
    v = load_vars()
    term = v.get("terminal", "foot")
    browser = v.get("browser", "firefox")
    editor = v.get("editor", "codium")
    explorer = v.get("fileExplorer", "thunar")
    audio = v.get("audioSettings", "pwvucontrol")
    sleep_cmd = v.get("sleepGestureCmd", "systemctl suspend-then-hibernate")
    scripts = str(CAELESTIA_DIR / "scripts")
    rgb_cycle = str(HOME / ".local/bin/msi-rgb-cycle")

    entries: list[BindEntry] = [
        # Themes & Aesthetics
        *([BindEntry("Super + Ctrl + Shift + Space", "Theme", "Theme / Color Scheme Picker", "exec", [f"{scripts}/theme-menu.py"])] if Path(f"{scripts}/theme-menu.py").exists() else []),
        BindEntry("Super + Alt + Space", "Theme", "Next / Random Wallpaper", "exec", ["caelestia", "wallpaper", "-r"]),
        BindEntry("Caelestia", "Theme", "Random Color Scheme", "exec", ["caelestia", "scheme", "set", "-r"]),
        *([BindEntry("Caelestia", "Theme", "Toggle Light / Dark Mode", "exec", [f"{scripts}/aesthetic-toggles.sh", "mode"])] if Path(f"{scripts}/aesthetic-toggles.sh").exists() else []),
        BindEntry("Super + Alt + ,", "Theme", "Open Caelestia Settings (Nexus)", "exec", ["caelestia", "shell", "nexus", "open"]),
        BindEntry("Super + Shift + Space", "Theme", "Toggle Caelestia Bar", "exec", ["caelestia", "shell", "drawers", "toggle", "bar"]),
        *([
            BindEntry("Super + Alt + Backspace", "Theme", "Toggle Window Transparency", "exec", [f"{scripts}/aesthetic-toggles.sh", "opacity"]),
            BindEntry("Super + Shift + Backspace", "Theme", "Toggle Window Gaps", "exec", [f"{scripts}/aesthetic-toggles.sh", "gaps"]),
        ] if Path(f"{scripts}/aesthetic-toggles.sh").exists() else []),

        # Shell & Menus
        BindEntry(fmt_bind(v.get("kbLauncher")), "Shell", "Open App Launcher", "exec", ["caelestia", "shell", "drawers", "toggle", "launcher"]),
        BindEntry(fmt_bind(v.get("kbSession")), "Shell", "Open Session / Power Menu", "exec", ["caelestia", "shell", "drawers", "toggle", "session"]),
        BindEntry(fmt_bind(v.get("kbShowSidebar")), "Shell", "Toggle Notification / Sidebar Drawer", "exec", ["caelestia", "shell", "drawers", "toggle", "sidebar"]),
        BindEntry("Caelestia", "Shell", "Toggle Dashboard Panel", "exec", ["caelestia", "shell", "drawers", "toggle", "dashboard"]),
        BindEntry(fmt_bind(v.get("kbShowPanels")), "Shell", "Show All Shell Panels", "dispatch", ["global", "caelestia:showall"]),
        BindEntry(fmt_bind(v.get("kbClearNotifs")), "Shell", "Clear All Notifications", "exec", ["caelestia", "shell", "notifs", "clear"]),
        BindEntry("Caelestia", "Shell", "Toggle Do Not Disturb", "exec", ["caelestia", "shell", "notifs", "toggleDnd"]),
        BindEntry("Caelestia", "Shell", "Toggle Game Mode", "exec", ["caelestia", "shell", "gameMode", "toggle"]),
        BindEntry("Caelestia", "Shell", "Toggle Idle Inhibitor", "exec", ["caelestia", "shell", "idleInhibitor", "toggle"]),
        BindEntry(fmt_bind(v.get("kbLock")), "Shell", "Lock Screen", "exec", ["caelestia", "shell", "lock", "lock"]),
        BindEntry(fmt_bind(v.get("kbRestoreLock")), "Shell", "Restore Shell & Lock Screen", "exec", "caelestia shell -d && sleep 0.5 && caelestia shell lock lock"),
        BindEntry(fmt_bind(v.get("kbSleep")), "Shell", "Suspend / Sleep System", "exec", sleep_cmd),
        BindEntry("Ctrl + Super + Alt + R", "Shell", "Restart Caelestia Shell", "exec", ["caelestia", "shell", "-r", "-d"]),
        BindEntry("Ctrl + Super + Shift + R", "Shell", "Kill Caelestia Shell", "exec", ["caelestia", "shell", "-k"]),

        # Apps
        BindEntry(fmt_bind(v.get("kbTerminal")), "Apps", f"Open Terminal ({'kitty' if 'kitty' in term else term})", "exec", term),
        BindEntry(fmt_bind(v.get("kbBrowser")), "Apps", f"Open Browser ({browser})", "exec", browser),
        BindEntry(fmt_bind(v.get("kbFileExplorer")), "Apps", f"Open File Manager ({explorer})", "exec", explorer),
        BindEntry(fmt_bind(v.get("kbEditor")), "Apps", f"Open Code Editor ({editor})", "exec", editor),
        BindEntry(fmt_bind(v.get("kbAudioSettings")), "Apps", f"Open Audio Settings ({audio})", "exec", audio),
        BindEntry(fmt_bind(v.get("kbSystemMonitorWs")), "Apps", "Toggle System Monitor (btop)", "exec", ["caelestia", "toggle", "sysmon"]),

        # Window Management
        BindEntry(fmt_bind(v.get("kbCloseWindow")), "Window", "Close Active Window", "dispatch", ["killactive"]),
        BindEntry(fmt_bind(v.get("kbToggleWindowFloating")), "Window", "Toggle Floating / Tiling", "dispatch", ["togglefloating"]),
        BindEntry(fmt_bind(v.get("kbWindowFullscreen")), "Window", "Toggle Fullscreen", "dispatch", ["fullscreen", "0"]),
        BindEntry(fmt_bind(v.get("kbWindowBorderedFullscreen")), "Window", "Toggle Maximized (Bordered)", "dispatch", ["fullscreen", "1"]),
        BindEntry("Super + Ctrl + F", "Window", "Toggle Tiled Fullscreen", "dispatch", ["fullscreenstate", "0", "2"]),
        BindEntry("Super + J", "Window", "Toggle Dwindle Split Direction", "dispatch", ["layoutmsg", "togglesplit"]),
        BindEntry("Super + P", "Window", "Toggle Pseudo-Tiling", "dispatch", ["pseudo"]),
        BindEntry(fmt_bind(v.get("kbWindowPip")), "Window", "Pop-out / PiP (Float & Pin)", "exec", "hyprctl --batch 'dispatch togglefloating ; dispatch pin'"),
        BindEntry(fmt_bind(v.get("kbPinWindow")), "Window", "Pin Floating Window (All Workspaces)", "dispatch", ["pin"]),
        BindEntry(fmt_bind(v.get("kbCenterWindow")), "Window", "Center Active Floating Window", "dispatch", ["centerwindow"]),
        BindEntry(fmt_bind(v.get("kbToggleGroup")), "Window", "Toggle Window Group (Tabs)", "dispatch", ["togglegroup"]),
        BindEntry(fmt_bind(v.get("kbUngroup")), "Window", "Remove Window from Group", "dispatch", ["moveoutofgroup"]),
        BindEntry(fmt_bind(v.get("kbGroupLockActive")), "Window", "Lock Active Window Group", "dispatch", ["lockactivegroup", "toggle"]),
        BindEntry(fmt_bind(v.get("kbWindowGroupCycleNext")), "Window", "Next Window in Group", "dispatch", ["changegroupactive", "f"]),
        BindEntry(fmt_bind(v.get("kbWindowGroupCyclePrev")), "Window", "Previous Window in Group", "dispatch", ["changegroupactive", "b"]),
        BindEntry(fmt_bind(v.get("kbWindowCycleNext")), "Window", "Cycle Next Window", "dispatch", ["cyclenext"]),
        BindEntry(fmt_bind(v.get("kbWindowCyclePrev")), "Window", "Cycle Previous Window", "dispatch", ["cyclenext", "prev"]),
        BindEntry("Super + Left/Right/Up/Down", "Window", "Focus Window in Direction", "info", "Press Super + Arrow Keys to move focus between windows."),
        BindEntry("Super + Shift + Arrows", "Window", "Move Window in Direction", "info", "Press Super + Shift + Arrow Keys to move the active window."),
        BindEntry(fmt_bind(v.get("kbWindowDecreaseWidth")), "Window", "Shrink Window Width", "dispatch", ["resizeactive", "-50", "0"]),
        BindEntry(fmt_bind(v.get("kbWindowIncreaseWidth")), "Window", "Expand Window Width", "dispatch", ["resizeactive", "50", "0"]),
        BindEntry(fmt_bind(v.get("kbWindowDecreaseHeight")), "Window", "Shrink Window Height", "dispatch", ["resizeactive", "0", "-50"]),
        BindEntry(fmt_bind(v.get("kbWindowIncreaseHeight")), "Window", "Expand Window Height", "dispatch", ["resizeactive", "0", "50"]),
        BindEntry("Super + LMB / RMB Drag", "Window", "Move / Resize Window (Mouse)", "info", "Hold Super + LMB to drag-move or Super + RMB to drag-resize."),

        # Special Workspaces
        BindEntry(fmt_bind(v.get("kbSpecialWs")), "Special", "Toggle Scratchpad Special Workspace", "exec", ["caelestia", "toggle", "specialws"]),
        BindEntry(fmt_bind(v.get("kbMoveWinToWsSpecial")), "Special", "Move Window to Scratchpad", "dispatch", ["movetoworkspace", "special:special"]),
        BindEntry(fmt_bind(v.get("kbMoveWinFromWsSpecial")), "Special", "Move Window Out of Scratchpad", "dispatch", ["movetoworkspace", "e+0"]),
        BindEntry(fmt_bind(v.get("kbMusicWs")), "Special", "Toggle Music Workspace", "exec", ["caelestia", "toggle", "music"]),
        BindEntry(fmt_bind(v.get("kbCommunicationWs")), "Special", "Toggle Communication Workspace", "exec", ["caelestia", "toggle", "communication"]),
        BindEntry(fmt_bind(v.get("kbTodoWs")), "Special", "Toggle Todo Workspace", "exec", ["caelestia", "toggle", "todo"]),

        # Workspaces
        BindEntry(fmt_bind(v.get("kbNextWs")), "Workspace", "Switch to Next Workspace", "dispatch", ["workspace", "+1"]),
        BindEntry(fmt_bind(v.get("kbPrevWs")), "Workspace", "Switch to Previous Workspace", "dispatch", ["workspace", "-1"]),
        BindEntry("Super + Ctrl + Tab", "Workspace", "Switch to Previous (Last) Workspace", "dispatch", ["workspace", "previous"]),
        *[
            BindEntry(
                fmt_bind(v.get("kbGoToWs"), str(i % 10)),
                "Workspace",
                f"Switch to Workspace {i}",
                "dispatch",
                ["workspace", str(i)],
            )
            for i in range(1, 11)
        ],
        *[
            BindEntry(
                fmt_bind(v.get("kbMoveWinToWs"), str(i % 10)),
                "Workspace",
                f"Move Active Window to Workspace {i}",
                "dispatch",
                ["movetoworkspace", str(i)],
            )
            for i in range(1, 11)
        ],

        # Capture & Screenshots
        BindEntry(fmt_bind(v.get("kbScreenshotFreeze")), "Capture", "Interactive Screenshot (Freeze Region)", "exec", ["caelestia", "shell", "picker", "openFreezeClip"]),
        BindEntry(fmt_bind(v.get("kbScreenshotRegion")), "Capture", "Region Screenshot (Live)", "exec", ["caelestia", "shell", "picker", "openClip"]),
        BindEntry(fmt_bind(v.get("kbScreenshot")), "Capture", "Fullscreen Screenshot", "exec", ["caelestia", "screenshot"]),
        BindEntry("Alt + Print", "Capture", "Active Region / Window Screenshot", "exec", ["caelestia", "screenshot", "-r"]),
        BindEntry(fmt_bind(v.get("kbColorPicker")), "Capture", "Color Picker (Copy Hex)", "exec", ["hyprpicker", "-a"]),
        BindEntry(fmt_bind(v.get("kbRecord")), "Capture", "Record Fullscreen (Toggle)", "exec", ["caelestia", "record"]),
        BindEntry(fmt_bind(v.get("kbRecordSound")), "Capture", "Record Fullscreen with Audio", "exec", ["caelestia", "record", "-s"]),
        BindEntry(fmt_bind(v.get("kbRecordRegion")), "Capture", "Record Region (Toggle)", "exec", ["caelestia", "record", "-r"]),

        # Clipboard & Utilities
        BindEntry(fmt_bind(v.get("kbClipboard")), "Clipboard", "Open Clipboard History", "exec", "pkill fuzzel || caelestia clipboard"),
        BindEntry(fmt_bind(v.get("kbClipboardDel")), "Clipboard", "Delete Clipboard Entry", "exec", "pkill fuzzel || caelestia clipboard -d"),
        BindEntry(fmt_bind(v.get("kbEmoji")), "Clipboard", "Open Emoji Picker", "exec", "pkill fuzzel || caelestia emoji -p"),
        *([
            BindEntry("Super + Ctrl + Z", "Tools", "Zoom Screen In", "exec", [f"{scripts}/aesthetic-toggles.sh", "zoom-in"]),
            BindEntry("Super + Ctrl + Alt + Z", "Tools", "Reset Screen Zoom", "exec", [f"{scripts}/aesthetic-toggles.sh", "zoom-reset"]),
        ] if Path(f"{scripts}/aesthetic-toggles.sh").exists() else []),

        # Media & Audio
        BindEntry(fmt_bind(v.get("kbMediaToggle")), "Media", "Play / Pause Media", "exec", ["caelestia", "shell", "mpris", "playPause"]),
        BindEntry(fmt_bind(v.get("kbMediaNext")), "Media", "Next Track", "exec", ["caelestia", "shell", "mpris", "next"]),
        BindEntry(fmt_bind(v.get("kbMediaPrev")), "Media", "Previous Track", "exec", ["caelestia", "shell", "mpris", "previous"]),
        BindEntry(fmt_bind(v.get("kbMediaStop")), "Media", "Stop Media", "exec", ["caelestia", "shell", "mpris", "stop"]),
        BindEntry(fmt_bind(v.get("kbVolumeMute")), "Media", "Mute / Unmute Audio", "exec", ["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"]),
        BindEntry("Caelestia", "Media", "Cycle Audio Output Device", "exec", ["caelestia", "shell", "audio", "cycleOutput"]),
    ]

    if Path(rgb_cycle).exists():
        entries.extend([
            BindEntry("XF86Launch3", "Hardware", "Next Keyboard RGB Effect", "exec", [rgb_cycle, "next"]),
            BindEntry("Shift + XF86Launch3", "Hardware", "Previous Keyboard RGB Effect", "exec", [rgb_cycle, "prev"]),
        ])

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
    skip_keys = {
        "super+k", "super+alt+f12", "xf86audiolowervolume", "xf86audioraisevolume",
        "xf86audiomute", "xf86audiomicmute", "xf86audioplay", "xf86audiopause",
        "xf86audionext", "xf86audioprev", "xf86audiostop", "xf86monbrightnessup",
        "xf86monbrightnessdown", "xf86poweroff",
    }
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
        dispatcher = str(b.get("dispatcher") or "").strip()
        arg = str(b.get("arg") or "").strip()
        desc = str(b.get("description") or "").strip()
        if not dispatcher or dispatcher.startswith("HL.Dispatcher") or dispatcher.startswith("function:") or dispatcher.lower() == "lua":
            continue
        if "keybinds-cheatsheet" in arg or "keybinds-menu" in arg:
            continue
        if not desc:
            desc = f"{dispatcher}: {arg}" if arg else dispatcher
        existing_keys.add(norm)
        if dispatcher.lower() == "exec":
            extras.append(BindEntry(combo, "Custom", desc, "exec", arg))
        else:
            extras.append(BindEntry(combo, "Custom", desc, "dispatch", [dispatcher, arg] if arg else [dispatcher]))
    return extras


def load_scheme_colours() -> dict[str, str]:
    defaults = {
        "surface": "131317",
        "surfaceContainer": "201f23",
        "surfaceContainerHigh": "2a292e",
        "onSurface": "e5e1e7",
        "onSurfaceVariant": "c8c5d1",
        "primary": "c2c1ff",
        "onPrimary": "2a2a60",
        "outlineVariant": "47464f",
    }
    try:
        data = json.loads(SCHEME_PATH.read_text())
        cols = data.get("colours") or data.get("colors") or {}
        for k in list(defaults.keys()):
            val = cols.get(k)
            if isinstance(val, str) and len(val.lstrip("#")) == 6:
                defaults[k] = val.lstrip("#")
    except Exception:
        pass
    return defaults


def sync_rofi_colors() -> str:
    """Keep ~/.local/state/caelestia/theme/rofi-colors.rasi synced with live Material 3 scheme.json."""
    c = load_scheme_colours()
    ROFI_COLORS.parent.mkdir(parents=True, exist_ok=True)
    content = (
        "/* Synced from ~/.local/state/caelestia/scheme.json */\n"
        "* {\n"
        f"    bg: #{c['surface']}e6;\n"
        f"    bg-alt: #{c['surfaceContainer']}ff;\n"
        f"    bg-elevated: #{c['surfaceContainerHigh']}ff;\n"
        f"    fg: #{c['onSurface']}ff;\n"
        f"    fg-muted: #{c['onSurfaceVariant']}ff;\n"
        f"    accent: #{c['primary']}ff;\n"
        f"    on-accent: #{c['onPrimary']}ff;\n"
        f"    border-col: #{c['outlineVariant']}ff;\n"
        "}\n"
    )
    if not ROFI_COLORS.exists() or ROFI_COLORS.read_text() != content:
        ROFI_COLORS.write_text(content)
    return f"#{c['primary']}"


def run_action(entry: BindEntry) -> None:
    # Let Rofi unmap cleanly so focus returns to the previously focused Hyprland window
    time.sleep(0.10)

    if entry.kind == "info":
        if shutil.which("notify-send"):
            subprocess.Popen(["notify-send", "-a", "Keybinds", entry.keys, str(entry.action)], start_new_session=True)
        return

    if entry.kind == "dispatch":
        args = entry.action if isinstance(entry.action, list) else [entry.action]
        subprocess.run(["hyprctl", "dispatch", *args], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return

    if entry.kind == "exec":
        if isinstance(entry.action, list):
            subprocess.Popen(entry.action, start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        else:
            subprocess.Popen(["bash", "-lc", entry.action], start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return


def main() -> int:
    entries = curated_binds()
    existing_keys = {e.norm_key for e in entries}
    entries.extend(discover_extra_live_binds(existing_keys))

    primary_hex = sync_rofi_colors()

    if "--list" in sys.argv:
        for e in entries:
            print(f"{e.keys:<30} [{e.category:<9}] {e.description}  ->  ({e.kind}) {e.action}")
        return 0

    if not shutil.which("rofi"):
        if shutil.which("notify-send"):
            subprocess.Popen(["notify-send", "-a", "Keybinds", "Rofi not installed", "Install rofi with: sudo pacman -S rofi"])
        print("Error: rofi is not installed. Install it with: sudo pacman -S rofi", file=sys.stderr)
        return 1

    # Toggle off if already open
    if subprocess.run(["pgrep", "-f", "rofi.*Keybinds"], stdout=subprocess.DEVNULL).returncode == 0:
        subprocess.run(["pkill", "-f", "rofi.*Keybinds"], stdout=subprocess.DEVNULL)
        return 0

    rows = []
    for e in entries:
        key_col = html.escape(e.keys.ljust(30) + "  ")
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
