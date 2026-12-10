#!/usr/bin/env bash
# Toggle GTK4 (Nautilus) CSS + icon theme between Caelestia dynamic Material 3 (Hyprland)
# and Catppuccin Mocha + Breeze Dark (KDE Plasma).

set -euo pipefail

MODE="${1:-caelestia}"
GTK4_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/gtk-4.0"
GTK4_CSS="$GTK4_DIR/gtk.css"
CATPPUCCIN_BAK="$GTK4_DIR/gtk-catppuccin.css"
GTK4_INI="$GTK4_DIR/settings.ini"
GTK4_INI_BAK="$GTK4_DIR/settings-catppuccin.ini"
CAELESTIA_CSS="${XDG_STATE_HOME:-$HOME/.local/state}/caelestia/theme/gtk4.css"
CAELESTIA_ICONS="$HOME/.local/share/icons/Caelestia-Folders"

mkdir -p "$GTK4_DIR"

# Preserve original Catppuccin Mocha gtk.css and settings.ini on first run
if [[ -f "$GTK4_CSS" && ! -L "$GTK4_CSS" && ! -f "$CATPPUCCIN_BAK" ]]; then
    cp -a "$GTK4_CSS" "$CATPPUCCIN_BAK"
fi
if [[ -f "$GTK4_INI" && ! -L "$GTK4_INI" && ! -f "$GTK4_INI_BAK" ]]; then
    cp -a "$GTK4_INI" "$GTK4_INI_BAK"
fi

case "$MODE" in
    caelestia)
        if [[ -f "$CAELESTIA_CSS" ]]; then
            ln -sfn "$CAELESTIA_CSS" "$GTK4_CSS"
        fi
        if [[ -d "$CAELESTIA_ICONS" ]]; then
            if command -v gsettings >/dev/null 2>&1; then
                gsettings set org.gnome.desktop.interface icon-theme "Caelestia-Folders" 2>/dev/null || true
            fi
            if [[ -f "$GTK4_INI_BAK" ]]; then
                sed 's/^gtk-icon-theme-name=.*/gtk-icon-theme-name=Caelestia-Folders/' "$GTK4_INI_BAK" > "$GTK4_INI"
            fi
        fi
        ;;
    plasma)
        if [[ -f "$CATPPUCCIN_BAK" ]]; then
            ln -sfn "$CATPPUCCIN_BAK" "$GTK4_CSS"
        fi
        if [[ -f "$GTK4_INI_BAK" ]]; then
            cp -a "$GTK4_INI_BAK" "$GTK4_INI"
        fi
        if command -v gsettings >/dev/null 2>&1; then
            gsettings set org.gnome.desktop.interface icon-theme "breeze-dark" 2>/dev/null || true
            gsettings set org.gnome.desktop.interface color-scheme "prefer-dark" 2>/dev/null || true
        fi
        ;;
    *)
        echo "Usage: $0 {caelestia|plasma}" >&2
        exit 1
        ;;
esac
