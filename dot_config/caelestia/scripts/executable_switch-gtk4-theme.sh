#!/usr/bin/env bash
# Toggle ~/.config/gtk-4.0/gtk.css between Caelestia dynamic Material 3 (Hyprland)
# and Catppuccin Mocha (KDE Plasma).

set -euo pipefail

MODE="${1:-caelestia}"
GTK4_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/gtk-4.0"
GTK4_CSS="$GTK4_DIR/gtk.css"
CATPPUCCIN_BAK="$GTK4_DIR/gtk-catppuccin.css"
CAELESTIA_CSS="${XDG_STATE_HOME:-$HOME/.local/state}/caelestia/theme/gtk4.css"

mkdir -p "$GTK4_DIR"

# Preserve original Catppuccin Mocha gtk.css on first run
if [[ -f "$GTK4_CSS" && ! -L "$GTK4_CSS" && ! -f "$CATPPUCCIN_BAK" ]]; then
    cp -a "$GTK4_CSS" "$CATPPUCCIN_BAK"
fi

case "$MODE" in
    caelestia)
        if [[ -f "$CAELESTIA_CSS" ]]; then
            ln -sfn "$CAELESTIA_CSS" "$GTK4_CSS"
        fi
        ;;
    plasma)
        if [[ -f "$CATPPUCCIN_BAK" ]]; then
            ln -sfn "$CATPPUCCIN_BAK" "$GTK4_CSS"
        fi
        ;;
    *)
        echo "Usage: $0 {caelestia|plasma}" >&2
        exit 1
        ;;
esac
