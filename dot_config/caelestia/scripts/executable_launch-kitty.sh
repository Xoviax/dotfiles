#!/usr/bin/env bash
# Launch Kitty with Caelestia dynamic theme when available, keeping ~/.config/kitty/kitty.conf
# untouched on Catppuccin Mocha for KDE Plasma.

THEME="${XDG_STATE_HOME:-$HOME/.local/state}/caelestia/theme/kitty-caelestia.conf"

if [[ -f "$THEME" ]]; then
    exec kitty -o "include $THEME" "$@"
else
    exec kitty "$@"
fi
