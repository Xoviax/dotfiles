#!/usr/bin/env bash
# Re-apply Caelestia terminal OSC color sequences to open Kitty PTYs after suspend/resume.
# Works around an NVIDIA OpenGL resume quirk where Kitty's GPU-cached 256-color ANSI palette
# (used by tclock's LightMagenta digits) gets zeroed out to black in VRAM on wake.
# Launched only from Hyprland (hypr-user.lua) so KDE Plasma Kitty stays untouched.

set -euo pipefail

SEQ_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/caelestia/sequences.txt"

apply_sequences() {
    [[ -f "$SEQ_FILE" ]] || return 0
    local pts
    for pts in /dev/pts/[0-9]*; do
        [[ -c "$pts" && -O "$pts" && -w "$pts" ]] || continue
        timeout 1 bash -c 'cat "$1" > "$2"' _ "$SEQ_FILE" "$pts" 2>/dev/null || true
    done
}

case "${1:-watch}" in
    apply)
        apply_sequences
        ;;
    watch)
        exec 9>/tmp/caelestia-kitty-wake.lock
        flock -n 9 || exit 0

        while true; do
            gdbus monitor --system \
                --dest org.freedesktop.login1 \
                --object-path /org/freedesktop/login1 2>/dev/null \
            | while IFS= read -r line; do
                if [[ "$line" == *"PrepareForSleep (false,)"* ]]; then
                    # Wait for NVIDIA resume & DRM displays to come back online, then re-upload palette
                    (
                        sleep 1.5
                        apply_sequences
                        sleep 3.0
                        apply_sequences
                    ) &
                fi
            done
            sleep 5
        done
        ;;
    *)
        echo "Usage: $0 [watch|apply]" >&2
        exit 2
        ;;
esac
