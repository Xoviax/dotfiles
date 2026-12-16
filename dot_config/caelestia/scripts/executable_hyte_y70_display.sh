#!/usr/bin/env bash
# HYTE Y70 Touch Display (DP-1, Workspace 10) startup tiling for tclock + weathr + btop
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
            focuswindow)
                hyprctl dispatch "hl.dsp.focus({ window = \"$2\" })"
                ;;
            tagwindow)
                hyprctl dispatch "hl.dsp.window.tag({ tag = \"$2\", window = \"$3\" })"
                ;;
            togglespecialworkspace)
                hyprctl dispatch "hl.dsp.workspace.toggle_special(\"$2\")"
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

wait_for_class() {
    local cls="$1"
    local attempts="${2:-50}" # up to 5 seconds (50 * 0.1s)
    local i
    for ((i = 0; i < attempts; i++)); do
        if hyprctl clients 2>/dev/null | grep -Fq "class: $cls"; then
            sleep 0.15
            return 0
        fi
        sleep 0.1
    done
    return 1
}

close_special_on_dp1() {
    local special
    special=$(hyprctl monitors 2>/dev/null | awk '
        /^Monitor DP-1 / { in_dp1 = 1; next }
        /^Monitor / { in_dp1 = 0 }
        in_dp1 && /special workspace:/ {
            sub(/^.*special workspace: */, "")
            sub(/ *\(.*$/, "")
            sub(/^special:/, "")
            print
            exit
        }
    ')
    if [[ -n "$special" ]]; then
        dispatch togglespecialworkspace "$special"
        sleep 0.1
    fi
}

KITTY_WRAPPER="$HOME/.config/caelestia/scripts/launch-kitty.sh"
BTOP_CFG="$HOME/.config/caelestia/btop.conf"
WEATHR_WIDGET="$HOME/.local/bin/weathr-widget"

# Avoid duplicate instances if already running
pkill -f "kitty.*sysmon-tclock" 2>/dev/null || true
pkill -f "kitty.*sysmon-weather" 2>/dev/null || true
pkill -f "kitty.*sysmon-btop" 2>/dev/null || true
sleep 0.25

# 1. Save active workspace so we return to it afterwards
START_WS=$(hyprctl activeworkspace 2>/dev/null | awk '/workspace ID/ {print $3; exit}')
if [[ -z "$START_WS" || "$START_WS" == "10" || "$START_WS" -lt 1 ]] 2>/dev/null; then
    START_WS=1
fi

# 2. Switch to workspace 10 (HYTE Y70) and dismiss any special workspace covering DP-1
dispatch workspace 10
close_special_on_dp1

# 3. Launch tclock using ANSI LightMagenta so it live-updates with Caelestia wallpaper colors
#    Use `clock -S` (no seconds) so HH:MM centers horizontally without clipping, and asymmetric
#    top/bottom padding to offset tclock's 2-row bottom margin so [date + time] is visually centered.
dispatch exec "$KITTY_WRAPPER --class sysmon-tclock --override font_size=13.0 --override placement_strategy=center --override 'window_padding_width=33 16 0' tclock -c LightMagenta clock -S"
wait_for_class "sysmon-tclock"

# 4. Explicitly focus tclock, preselect downward split, and launch weathr
#    font_size=6.2 + 4px padding gives ~100 cols on DP-1 (weathr-widget hides "Press 'q' to quit").
dispatch focuswindow "class:^sysmon-tclock$"
dispatch layoutmsg "preselect d"
dispatch exec "$KITTY_WRAPPER --class sysmon-weather --override font_size=6.2 --override window_padding_width=4 $WEATHR_WIDGET"
wait_for_class "sysmon-weather"

# 5. Explicitly focus weathr, preselect downward split, and launch btop with Caelestia-themed config
#    (keeps ~/.config/btop/btop.conf Catppuccin for Plasma)
dispatch focuswindow "class:^sysmon-weather$"
dispatch layoutmsg "preselect d"
if [[ -f "$BTOP_CFG" ]]; then
    dispatch exec "$KITTY_WRAPPER --class sysmon-btop --override font_size=7.0 btop -c $BTOP_CFG --themes-dir $HOME/.config/btop/themes"
else
    dispatch exec "$KITTY_WRAPPER --class sysmon-btop --override font_size=7.0 btop"
fi
wait_for_class "sysmon-btop"

# 6. Adjust vertical split ratios (550x1920) by targeting exact windows:
#    - Inner split (weathr / btop): give weathr ~380px, btop ~1240px
dispatch focuswindow "class:^sysmon-btop$"
dispatch layoutmsg "splitratio -0.53"
#    - Outer split (tclock / [weathr+btop]): shrink tclock slightly to ~256px for exact X/Y centering
dispatch focuswindow "class:^sysmon-tclock$"
dispatch layoutmsg "splitratio -0.72"

# 7. Lock all three widgets against accidental focus/close/move
#    (matched by the hyte-y70-sysmon-lock rule in hypr-user.lua)
dispatch tagwindow "+sysmon_locked" "class:^sysmon-tclock$"
dispatch tagwindow "+sysmon_locked" "class:^sysmon-weather$"
dispatch tagwindow "+sysmon_locked" "class:^sysmon-btop$"

# 8. Return to starting workspace
dispatch workspace "$START_WS"
