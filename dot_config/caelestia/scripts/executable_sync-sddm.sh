#!/usr/bin/env bash
# Sync active Caelestia wallpaper, Material 3 Colors.qml, and ~/.face avatar into /var/lib/caelestia-sddm,
# and refresh dynamic Material 3 Nautilus folder icons + GTK4 symlink under Hyprland.
# Invoked automatically by caelestia-cli postHook AND caelestia-sddm-sync.path (zero sudo needed).

set -euo pipefail

DEST="/var/lib/caelestia-sddm"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/caelestia"

# Sync SDDM state only if /var/lib/caelestia-sddm has been initialized and is writable
if [[ -d "$DEST" && -w "$DEST" ]]; then
    # 1. Sync Material 3 Colors.qml (native QML QtObject — bypasses Qt6 XHR file:// block)
    QML_SRC="$STATE/theme/Colors.qml"
    if [[ -f "$QML_SRC" ]]; then
        tmp_q="$DEST/.Colors.qml.tmp"
        cp -f "$QML_SRC" "$tmp_q"
        chmod 644 "$tmp_q"
        mv -f "$tmp_q" "$DEST/Colors.qml"
    elif [[ -f "$STATE/scheme.json" ]]; then
        python3 - "$STATE/scheme.json" "$DEST/Colors.qml" <<'PY'
import json, sys, os, tempfile
src, dst = sys.argv[1], sys.argv[2]
data = json.loads(open(src).read())
cols = data.get("colours") or data.get("colors") or {}
defaults = {
    "surface": "131317", "surfaceContainer": "201f23", "surfaceContainerHigh": "2a292e",
    "surfaceContainerHighest": "353438", "onSurface": "e5e1e7", "onSurfaceVariant": "c8c5d1",
    "primary": "c2c1ff", "onPrimary": "2a2a60", "primaryContainer": "414178",
    "onPrimaryContainer": "e2dfff", "secondary": "c6c4e0", "onSecondary": "2e2e44",
    "secondaryContainer": "45455c", "tertiary": "f5b2e0", "outline": "918f9a",
    "outlineVariant": "47464f", "error": "ffb4ab", "onError": "690005", "shadow": "000000",
}
mode = data.get("mode", "dark")
lines = ["import QtQuick", "", "QtObject {", f'    readonly property string m3mode: "{mode}"']
for k, fb in defaults.items():
    val = str(cols.get(k, fb)).lstrip("#")
    lines.append(f'    readonly property color m3{k}: "#{val}"')
lines.append("}")
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(dst), prefix=".Colors.qml.")
with os.fdopen(fd, "w") as f:
    f.write("\n".join(lines) + "\n")
os.chmod(tmp, 0o644)
os.replace(tmp, dst)
PY
    fi

    # 2. Sync active wallpaper
    WALL_PATH=""
    if [[ -f "$STATE/wallpaper/path.txt" ]]; then
        WALL_PATH="$(tr -d '\r\n' < "$STATE/wallpaper/path.txt")"
    fi
    if [[ -z "$WALL_PATH" || ! -f "$WALL_PATH" ]] && [[ -e "$STATE/wallpaper/current" ]]; then
        WALL_PATH="$(readlink -f "$STATE/wallpaper/current")"
    fi

    if [[ -n "$WALL_PATH" && -f "$WALL_PATH" ]]; then
        ext="${WALL_PATH##*.}"
        ext="${ext,,}"
        tmp_w="$DEST/.wallpaper.tmp"
        case "$ext" in
            mp4|mkv|webm|mov|gif)
                if command -v ffmpeg >/dev/null 2>&1; then
                    ffmpeg -y -v error -i "$WALL_PATH" -frames:v 1 -f image2 "$tmp_w"
                fi
                ;;
            *)
                cp -f "$WALL_PATH" "$tmp_w"
                ;;
        esac
        if [[ -f "$tmp_w" ]]; then
            chmod 644 "$tmp_w"
            mv -f "$tmp_w" "$DEST/wallpaper"
        fi
    fi

    # 3. Sync Caelestia profile picture (~/.face) -> /var/lib/caelestia-sddm/avatar
    FACE_FILE="$HOME/.face"
    if [[ -e "$FACE_FILE" ]]; then
        REAL_FACE="$(readlink -f "$FACE_FILE" 2>/dev/null || echo "$FACE_FILE")"
        if [[ -f "$REAL_FACE" ]]; then
            tmp_a="$DEST/.avatar.tmp"
            cp -f "$REAL_FACE" "$tmp_a"
            chmod 644 "$tmp_a"
            mv -f "$tmp_a" "$DEST/avatar"
        fi
    else
        rm -f "$DEST/avatar"
    fi
fi

# 4. Sync dynamic Material 3 Nautilus folder icons & ensure Hyprland GTK4 symlink is active
if [[ -x "$HOME/.config/caelestia/scripts/sync-nautilus-icons.py" ]]; then
    "$HOME/.config/caelestia/scripts/sync-nautilus-icons.py" || true
fi
if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" && -x "$HOME/.config/caelestia/scripts/switch-gtk4-theme.sh" ]]; then
    "$HOME/.config/caelestia/scripts/switch-gtk4-theme.sh" caelestia || true
fi
