#!/usr/bin/env bash
# HYTE Y70 Touch Display (DP-1, Workspace 10) startup tiling for tclock + btop
# Compatible with Caelestia Hyprland Lua config and dynamic wallpaper theming.

# Detect if Hyprland is using Lua or legacy Hyprlang
is_lua=false
if hyprctl systeminfo 2>/dev/null | grep -q "configProvider: lua"; then
    is_lua=true
fi

dispatch() {
    if [ "$is_lua" = true ]; then
        case "$1" in
            workspace)
                hyprctl dispatch "hl.dsp.focus({ workspace = $2 })"
                ;;
            exec)
                shift
                local cmd="$*"
                cmd="${cmd#\"}"
                cmd="${cmd%\"}"
                hyprctl dispatch "hl.dsp.exec_cmd(\"$cmd\")"
                ;;
            layoutmsg)
                shift
                local arg="$*"
                arg="${arg#\"}"
                arg="${arg%\"}"
                hyprctl dispatch "hl.dsp.layout(\"$arg\")"
                ;;
            movefocus)
                case "$2" in
                    l) dir="left" ;;
                    r) dir="right" ;;
                    u) dir="up" ;;
                    d) dir="down" ;;
                    *) dir="$2" ;;
                esac
                hyprctl dispatch "hl.dsp.focus({ direction = '$dir' })"
                ;;
            *)
                hyprctl dispatch "hl.dsp.exec_raw(\"$*\")"
                ;;
        esac
    else
        hyprctl dispatch "$@"
    fi
}

KITTY_WRAPPER="$HOME/.config/caelestia/scripts/launch-kitty.sh"
BTOP_CFG="$HOME/.config/caelestia/btop.conf"

# Avoid duplicate instances if already running
pkill -f "kitty.*sysmon-tclock" 2>/dev/null || true
pkill -f "kitty.*sysmon-btop" 2>/dev/null || true
sleep 0.2

# 1. Save active workspace so we return to it afterwards
START_WS=$(hyprctl activeworkspace 2>/dev/null | awk '/workspace ID/ {print $3; exit}')
[ -z "$START_WS" ] && START_WS=1

# 2. Switch to workspace 10 (HYTE Y70)
dispatch workspace 10

# 3. Launch tclock using ANSI LightMagenta so it live-updates with Caelestia wallpaper colors
dispatch exec "$KITTY_WRAPPER --class sysmon-tclock tclock -c LightMagenta"

sleep 0.8

# 4. Preselect downward split in dwindle layout
dispatch layoutmsg "preselect d"

# 5. Launch btop with Caelestia-themed config (keeps ~/.config/btop/btop.conf Catppuccin for Plasma)
if [[ -f "$BTOP_CFG" ]]; then
    dispatch exec "$KITTY_WRAPPER --class sysmon-btop --override font_size=7.0 btop -c $BTOP_CFG --themes-dir $HOME/.config/btop/themes"
else
    dispatch exec "$KITTY_WRAPPER --class sysmon-btop --override font_size=7.0 btop"
fi

sleep 0.8

# 6. Move focus up to tclock and apply split ratio
dispatch movefocus u
dispatch layoutmsg "splitratio -0.69"

# 7. Return to starting workspace
dispatch workspace "$START_WS"
