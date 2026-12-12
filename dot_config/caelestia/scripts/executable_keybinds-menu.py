#!/usr/bin/env python3
"""Interactive, searchable Omarchy-style keybind cheat sheet for Caelestia + Hyprland.

Reads live keybind overrides from ~/.config/hypr/variables.lua and
~/.config/caelestia/hypr-vars.lua so displayed shortcuts stay in sync,
displays them in Material-You themed fuzzel, and executes the selected action.
"""

import json
import os
import subprocess
import sys
import time
from pathlib import Path

HOME = Path.home()
HYPR_DIR = HOME / ".config" / "hypr"
CAELESTIA_DIR = HOME / ".config" / "caelestia"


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
    proc = subprocess.run(["lua", "-e", lua_code], capture_output=True, text=True)
    if proc.returncode != 0:
        return {}
    return json.loads(proc.stdout)


def fmt_bind(val, suffix: str = "") -> str:
    """Format a Caelestia keybind string or list into a clean readable label."""
    if not val:
        return "—"
    if isinstance(val, list):
        items = [fmt_bind(x, suffix) for x in val if x]
        return "  /  ".join(items[:2])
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
        "Return": "Enter",
        "Escape": "Esc",
        "Delete": "Del",
    }
    for k, v in replacements.items():
        s = s.replace(k, v)
    return s


def build_entries(v: dict) -> list[tuple[str, str, str, list[str] | str | None]]:
    """Return list of (category, description, keybind_display, action)."""
    term = v.get("terminal", "foot")
    browser = v.get("browser", "firefox")
    editor = v.get("editor", "codium")
    explorer = v.get("fileExplorer", "thunar")
    audio = v.get("audioSettings", "pwvucontrol")
    sleep_cmd = v.get("sleepGestureCmd", "systemctl suspend-then-hibernate")

    scripts = str(CAELESTIA_DIR / "scripts")
    return [
        # --- Themes & Aesthetics ---
        ("Theme", "Theme / color scheme picker", "Super + Ctrl + Shift + Space", [f"{scripts}/theme-menu.py"]),
        ("Theme", "Next / random wallpaper", "Super + Ctrl + Space", ["caelestia", "wallpaper", "-r"]),
        ("Theme", "Random color scheme", "—", ["caelestia", "scheme", "set", "-r"]),
        ("Theme", "Toggle Light / Dark mode", "—", [f"{scripts}/aesthetic-toggles.sh", "mode"]),
        ("Theme", "Open Caelestia Settings (Nexus)", "Super + Alt + ,", ["caelestia", "shell", "nexus", "open"]),
        ("Theme", "Toggle Caelestia bar", "Super + Shift + Space", ["caelestia", "shell", "drawers", "toggle", "bar"]),
        ("Theme", "Toggle window transparency", "Super + Backspace", [f"{scripts}/aesthetic-toggles.sh", "opacity"]),
        ("Theme", "Toggle window gaps", "Super + Shift + Backspace", [f"{scripts}/aesthetic-toggles.sh", "gaps"]),
        # --- Shell & System ---
        ("Shell", "Open app launcher", fmt_bind(v.get("kbLauncher")), ["caelestia", "shell", "drawers", "toggle", "launcher"]),
        ("Shell", "Session / power menu", fmt_bind(v.get("kbSession")), ["caelestia", "shell", "drawers", "toggle", "session"]),
        ("Shell", "Toggle sidebar & notifications", fmt_bind(v.get("kbShowSidebar")), ["caelestia", "shell", "drawers", "toggle", "sidebar"]),
        ("Shell", "Toggle dashboard", "—", ["caelestia", "shell", "drawers", "toggle", "dashboard"]),
        ("Shell", "Show all shell panels", fmt_bind(v.get("kbShowPanels")), ["hyprctl", "dispatch", "global", "caelestia:showall"]),
        ("Shell", "Clear all notifications", fmt_bind(v.get("kbClearNotifs")), ["caelestia", "shell", "notifs", "clear"]),
        ("Shell", "Toggle Do Not Disturb", "—", ["caelestia", "shell", "notifs", "toggleDnd"]),
        ("Shell", "Toggle Game Mode", "—", ["caelestia", "shell", "gameMode", "toggle"]),
        ("Shell", "Toggle Idle Inhibitor (keep awake)", "—", ["caelestia", "shell", "idleInhibitor", "toggle"]),
        ("Shell", "Lock screen", fmt_bind(v.get("kbLock")), ["caelestia", "shell", "lock", "lock"]),
        ("Shell", "Sleep / suspend system", fmt_bind(v.get("kbSleep")), sleep_cmd),
        ("Shell", "Restart Caelestia shell", "Ctrl + Super + Alt + R", ["caelestia", "shell", "-r", "-d"]),
        ("Shell", "Kill Caelestia shell", "Ctrl + Super + Shift + R", ["caelestia", "shell", "-k"]),

        # --- Apps ---
        ("Apps", f"Open terminal ({term})", fmt_bind(v.get("kbTerminal")), term),
        ("Apps", f"Open browser ({browser})", fmt_bind(v.get("kbBrowser")), browser),
        ("Apps", f"Open file manager ({explorer})", fmt_bind(v.get("kbFileExplorer")), explorer),
        ("Apps", f"Open editor ({editor})", fmt_bind(v.get("kbEditor")), editor),
        ("Apps", f"Open audio settings ({audio})", fmt_bind(v.get("kbAudioSettings")), audio),
        ("Apps", "Toggle system monitor (btop)", fmt_bind(v.get("kbSystemMonitorWs")), ["caelestia", "toggle", "sysmon"]),

        # --- Window & Tiling ---
        ("Window", "Close active window", fmt_bind(v.get("kbCloseWindow")), ["hyprctl", "dispatch", "killactive"]),
        ("Window", "Toggle floating / tiling", fmt_bind(v.get("kbToggleWindowFloating")), ["hyprctl", "dispatch", "togglefloating"]),
        ("Window", "Toggle fullscreen", fmt_bind(v.get("kbWindowFullscreen")), ["hyprctl", "dispatch", "fullscreen", "0"]),
        ("Window", "Toggle maximized (bordered)", fmt_bind(v.get("kbWindowBorderedFullscreen")), ["hyprctl", "dispatch", "fullscreen", "1"]),
        ("Window", "Toggle tiled fullscreen", "Super + Ctrl + F", ["hyprctl", "dispatch", "fullscreenstate", "0", "2"]),
        ("Window", "Toggle split direction (H/V)", "Super + J", ["hyprctl", "dispatch", "layoutmsg", "togglesplit"]),
        ("Window", "Toggle pseudo-tile", "Super + P", ["hyprctl", "dispatch", "pseudo"]),
        ("Window", "Pop-out / PiP (float & pin)", fmt_bind(v.get("kbWindowPip")), "hyprctl --batch 'dispatch togglefloating ; dispatch pin'"),
        ("Window", "Pin floating window", fmt_bind(v.get("kbPinWindow")), ["hyprctl", "dispatch", "pin"]),
        ("Window", "Center floating window", fmt_bind(v.get("kbCenterWindow")), ["hyprctl", "dispatch", "centerwindow"]),
        ("Window", "Toggle window group (tabbed)", fmt_bind(v.get("kbToggleGroup")), ["hyprctl", "dispatch", "togglegroup"]),
        ("Window", "Move window out of group", fmt_bind(v.get("kbUngroup")), ["hyprctl", "dispatch", "moveoutofgroup"]),
        ("Window", "Lock active window group", fmt_bind(v.get("kbGroupLockActive")), ["hyprctl", "dispatch", "lockactivegroup", "toggle"]),
        ("Window", "Next window in group", fmt_bind(v.get("kbWindowGroupCycleNext")), ["hyprctl", "dispatch", "changegroupactive", "f"]),
        ("Window", "Previous window in group", fmt_bind(v.get("kbWindowGroupCyclePrev")), ["hyprctl", "dispatch", "changegroupactive", "b"]),
        ("Window", "Cycle next window", fmt_bind(v.get("kbWindowCycleNext")), ["hyprctl", "dispatch", "cyclenext"]),
        ("Window", "Cycle previous window", fmt_bind(v.get("kbWindowCyclePrev")), ["hyprctl", "dispatch", "cyclenext", "prev"]),
        ("Window", "Focus window (Left/Right/Up/Down)", "Super + Arrow Keys", None),
        ("Window", "Move window (Left/Right/Up/Down)", "Super + Shift + Arrow Keys", None),
        ("Window", "Shrink window width", fmt_bind(v.get("kbWindowDecreaseWidth")), ["hyprctl", "dispatch", "resizeactive", "-50", "0"]),
        ("Window", "Expand window width", fmt_bind(v.get("kbWindowIncreaseWidth")), ["hyprctl", "dispatch", "resizeactive", "50", "0"]),
        ("Window", "Shrink window height", fmt_bind(v.get("kbWindowDecreaseHeight")), ["hyprctl", "dispatch", "resizeactive", "0", "-50"]),
        ("Window", "Expand window height", fmt_bind(v.get("kbWindowIncreaseHeight")), ["hyprctl", "dispatch", "resizeactive", "0", "50"]),
        ("Window", "Drag to move / resize window", "Super + LMB  /  Super + RMB", None),

        # --- Workspaces ---
        ("Workspace", "Switch to workspace 1–10", fmt_bind(v.get("kbGoToWs"), "1..0"), None),
        ("Workspace", "Move window to workspace 1–10", fmt_bind(v.get("kbMoveWinToWs"), "1..0"), None),
        ("Workspace", "Move window silently to 1–10", fmt_bind(v.get("kbMoveWinToWsSilent"), "1..0"), None),
        ("Workspace", "Next workspace", fmt_bind(v.get("kbNextWs")), ["hyprctl", "dispatch", "workspace", "+1"]),
        ("Workspace", "Previous workspace", fmt_bind(v.get("kbPrevWs")), ["hyprctl", "dispatch", "workspace", "-1"]),
        ("Workspace", "Former (last) workspace", "Super + Ctrl + Tab", ["hyprctl", "dispatch", "workspace", "previous"]),
        ("Workspace", "Toggle scratchpad workspace", fmt_bind(v.get("kbSpecialWs")), ["caelestia", "toggle", "specialws"]),
        ("Workspace", "Move window to scratchpad", fmt_bind(v.get("kbMoveWinToWsSpecial")), ["hyprctl", "dispatch", "movetoworkspace", "special:special"]),
        ("Workspace", "Move window out of scratchpad", fmt_bind(v.get("kbMoveWinFromWsSpecial")), ["hyprctl", "dispatch", "movetoworkspace", "e+0"]),
        ("Workspace", "Toggle Music workspace", fmt_bind(v.get("kbMusicWs")), ["caelestia", "toggle", "music"]),
        ("Workspace", "Toggle Communication workspace", fmt_bind(v.get("kbCommunicationWs")), ["caelestia", "toggle", "communication"]),
        ("Workspace", "Toggle Todo workspace", fmt_bind(v.get("kbTodoWs")), ["caelestia", "toggle", "todo"]),

        # --- Capture & Screenshots ---
        ("Capture", "Screenshot region (freeze screen)", fmt_bind(v.get("kbScreenshotFreeze")), ["caelestia", "shell", "picker", "openFreezeClip"]),
        ("Capture", "Screenshot region (live screen)", fmt_bind(v.get("kbScreenshotRegion")), ["caelestia", "shell", "picker", "openClip"]),
        ("Capture", "Screenshot full screen", fmt_bind(v.get("kbScreenshot")), ["caelestia", "screenshot"]),
        ("Capture", "Screen record (toggle)", fmt_bind(v.get("kbRecord")), ["caelestia", "record"]),
        ("Capture", "Screen record with audio (toggle)", fmt_bind(v.get("kbRecordSound")), ["caelestia", "record", "-s"]),
        ("Capture", "Screen record region (toggle)", fmt_bind(v.get("kbRecordRegion")), ["caelestia", "record", "-r"]),
        ("Capture", "Color picker (copy hex)", fmt_bind(v.get("kbColorPicker")), ["hyprpicker", "-a"]),

        # --- Utilities & Media ---
        ("Tools", "Clipboard history", fmt_bind(v.get("kbClipboard")), ["caelestia", "clipboard"]),
        ("Tools", "Delete item from clipboard", fmt_bind(v.get("kbClipboardDel")), ["caelestia", "clipboard", "-d"]),
        ("Tools", "Emoji & symbol picker", fmt_bind(v.get("kbEmoji")), ["caelestia", "emoji", "-p"]),
        ("Tools", "Screen zoom in", "Super + Ctrl + Z", [f"{scripts}/aesthetic-toggles.sh", "zoom-in"]),
        ("Tools", "Reset screen zoom", "Super + Ctrl + Alt + Z", [f"{scripts}/aesthetic-toggles.sh", "zoom-reset"]),
        ("Media", "Play / Pause media", fmt_bind(v.get("kbMediaToggle")), ["caelestia", "shell", "mpris", "playPause"]),
        ("Media", "Next media track", fmt_bind(v.get("kbMediaNext")), ["caelestia", "shell", "mpris", "next"]),
        ("Media", "Previous media track", fmt_bind(v.get("kbMediaPrev")), ["caelestia", "shell", "mpris", "previous"]),
        ("Media", "Stop media playback", fmt_bind(v.get("kbMediaStop")), ["caelestia", "shell", "mpris", "stop"]),
        ("Media", "Mute / unmute audio", fmt_bind(v.get("kbVolumeMute")), ["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"]),
        ("Media", "Cycle audio output device", "—", ["caelestia", "shell", "audio", "cycleOutput"]),
    ]


def main() -> None:
    # Toggle off if fuzzel is already running
    if subprocess.run(["pkill", "-x", "fuzzel"]).returncode == 0:
        return

    v = load_vars()
    entries = build_entries(v)

    lines = []
    for cat, desc, bind, action in entries:
        tag = f"[{cat}]"
        runnable = "▸ " if action else "  "
        lines.append(f"{runnable}{tag:<12} {desc:<36}  {bind}")

    fuzzel = subprocess.run(
        [
            "fuzzel",
            "--dmenu",
            "--index",
            "--width=84",
            "--lines=18",
            "--prompt=Keys > ",
            "--placeholder=Search keybinds or actions (Enter / click to run)",
        ],
        input="\n".join(lines) + "\n",
        capture_output=True,
        text=True,
    )

    if fuzzel.returncode != 0 or not fuzzel.stdout.strip():
        return

    idx = int(fuzzel.stdout.strip())
    _, desc, _, action = entries[idx]
    if not action:
        return

    # Brief settle so Hyprland restores focus to the previous window after fuzzel closes
    time.sleep(0.08)

    if isinstance(action, str):
        subprocess.Popen(action, shell=True, start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        subprocess.Popen(action, start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


if __name__ == "__main__":
    main()
