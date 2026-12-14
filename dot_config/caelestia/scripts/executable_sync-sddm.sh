#!/usr/bin/env bash
# Sync active Caelestia/Waywallen wallpaper (live video, extracted scene, static image, or solid fallback),
# Material 3 Colors.qml, Media.qml, and ~/.face avatar into /var/lib/caelestia-sddm,
# and refresh dynamic Material 3 Nautilus folder icons + GTK4 symlink under Hyprland.
# Invoked automatically by caelestia-cli postHook AND caelestia-sddm-sync.path (zero sudo needed).

set -euo pipefail

DEST="/var/lib/caelestia-sddm"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/caelestia"
LIVE_CARD="$HOME/Pictures/Wallpapers/Waywallen Live.jpg"
SDDM_META="$STATE/waywallen-sddm.json"

write_media_qml() {
    local mtype="$1"
    local vfile="$2"
    local ifile="$3"
    local tmp_m="$DEST/.Media.qml.tmp"
    cat > "$tmp_m" <<EOF
import QtQuick

QtObject {
    readonly property string mediaType: "$mtype"
    readonly property string videoFile: "$vfile"
    readonly property string imageFile: "$ifile"
}
EOF
    chmod 644 "$tmp_m"
    mv -f "$tmp_m" "$DEST/Media.qml"
}

clear_sddm_videos() {
    rm -f "$DEST"/wallpaper.mp4 "$DEST"/wallpaper.webm "$DEST"/wallpaper.mkv "$DEST"/wallpaper.mov "$DEST"/wallpaper.avi "$DEST"/wallpaper.video
}

# Copy video into $DEST via instant 0-byte Btrfs reflink when possible;
# on non-reflink filesystems, cap at 300MB so switching stays fast.
sync_video_file() {
    local src="$1"
    local ext="${src##*.}"
    ext="${ext,,}"
    case "$ext" in
        mp4|webm|mkv|mov|avi) ;;
        *) ext="mp4" ;;
    esac
    local target_name="wallpaper.$ext"
    local tmp_v="$DEST/.$target_name.tmp"
    rm -f "$tmp_v"

    if cp --reflink=always -f "$src" "$tmp_v" 2>/dev/null; then
        chmod 644 "$tmp_v"
        clear_sddm_videos
        mv -f "$tmp_v" "$DEST/$target_name"
        echo "$target_name"
        return 0
    fi

    local size_bytes
    size_bytes="$(stat -c '%s' "$src" 2>/dev/null || echo 0)"
    if [[ "$size_bytes" -gt 0 && "$size_bytes" -le 314572800 ]]; then
        if cp -f "$src" "$tmp_v"; then
            chmod 644 "$tmp_v"
            clear_sddm_videos
            mv -f "$tmp_v" "$DEST/$target_name"
            echo "$target_name"
            return 0
        fi
    fi

    rm -f "$tmp_v"
    return 1
}

sync_image_file() {
    local src="$1"
    local ext="${src##*.}"
    ext="${ext,,}"
    local tmp_w="$DEST/.wallpaper.tmp"
    rm -f "$tmp_w"
    case "$ext" in
        mp4|mkv|webm|mov|avi|gif)
            if command -v ffmpeg >/dev/null 2>&1; then
                ffmpeg -y -v error -ss 1 -i "$src" -frames:v 1 -f image2 "$tmp_w" 2>/dev/null \
                    || ffmpeg -y -v error -i "$src" -frames:v 1 -f image2 "$tmp_w" 2>/dev/null \
                    || true
            fi
            ;;
        *)
            cp --reflink=auto -f "$src" "$tmp_w"
            ;;
    esac
    if [[ -s "$tmp_w" ]]; then
        chmod 644 "$tmp_w"
        mv -f "$tmp_w" "$DEST/wallpaper"
        return 0
    fi
    rm -f "$tmp_w"
    return 1
}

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

    # 2. Sync active wallpaper media (live video / extracted scene / static image / solid fallback)
    WALL_PATH=""
    if [[ -f "$STATE/wallpaper/path.txt" ]]; then
        WALL_PATH="$(tr -d '\r\n' < "$STATE/wallpaper/path.txt")"
    fi
    if [[ -z "$WALL_PATH" || ! -f "$WALL_PATH" ]] && [[ -e "$STATE/wallpaper/current" ]]; then
        WALL_PATH="$(readlink -f "$STATE/wallpaper/current")"
    fi

    IS_WAYWALLEN_LIVE=0
    if [[ -n "$WALL_PATH" && -e "$LIVE_CARD" ]]; then
        if [[ "$(readlink -f "$WALL_PATH" 2>/dev/null || echo "$WALL_PATH")" == "$(readlink -f "$LIVE_CARD" 2>/dev/null || echo "$LIVE_CARD")" ]]; then
            IS_WAYWALLEN_LIVE=1
        fi
    fi

    if [[ "$IS_WAYWALLEN_LIVE" -eq 1 && -f "$SDDM_META" ]]; then
        readarray -t META_LINES < <(python3 - "$SDDM_META" <<'PY'
import json, sys
try:
    d = json.loads(open(sys.argv[1], encoding="utf-8").read())
except Exception:
    d = {}
print(d.get("type", "solid"))
print(d.get("video", ""))
print(d.get("image", ""))
PY
)
        MTYPE="${META_LINES[0]:-solid}"
        MVIDEO="${META_LINES[1]:-}"
        MIMAGE="${META_LINES[2]:-}"

        if [[ "$MTYPE" == "video" && -n "$MVIDEO" && -f "$MVIDEO" ]]; then
            POSTER_OK=0
            if [[ -n "$MIMAGE" && -f "$MIMAGE" ]] && sync_image_file "$MIMAGE"; then
                POSTER_OK=1
            elif sync_image_file "$MVIDEO"; then
                POSTER_OK=1
            fi

            if VNAME="$(sync_video_file "$MVIDEO")"; then
                if [[ "$POSTER_OK" -eq 1 ]]; then
                    write_media_qml "video" "$VNAME" "wallpaper"
                else
                    rm -f "$DEST/wallpaper"
                    write_media_qml "video" "$VNAME" ""
                fi
            elif [[ "$POSTER_OK" -eq 1 ]]; then
                clear_sddm_videos
                write_media_qml "image" "" "wallpaper"
            else
                clear_sddm_videos
                rm -f "$DEST/wallpaper"
                write_media_qml "solid" "" ""
            fi
        elif [[ "$MTYPE" == "image" && -n "$MIMAGE" && -f "$MIMAGE" ]]; then
            clear_sddm_videos
            if sync_image_file "$MIMAGE"; then
                write_media_qml "image" "" "wallpaper"
            else
                rm -f "$DEST/wallpaper"
                write_media_qml "solid" "" ""
            fi
        else
            # Clean vibrant Material 3 solid fill fallback
            clear_sddm_videos
            rm -f "$DEST/wallpaper"
            write_media_qml "solid" "" ""
        fi
    elif [[ -n "$WALL_PATH" && -f "$WALL_PATH" ]]; then
        ext="${WALL_PATH##*.}"
        ext="${ext,,}"
        case "$ext" in
            mp4|mkv|webm|mov|avi)
                POSTER_OK=0
                sync_image_file "$WALL_PATH" && POSTER_OK=1
                if VNAME="$(sync_video_file "$WALL_PATH")"; then
                    write_media_qml "video" "$VNAME" "$( [[ "$POSTER_OK" -eq 1 ]] && echo "wallpaper" || echo "" )"
                elif [[ "$POSTER_OK" -eq 1 ]]; then
                    clear_sddm_videos
                    write_media_qml "image" "" "wallpaper"
                else
                    clear_sddm_videos
                    rm -f "$DEST/wallpaper"
                    write_media_qml "solid" "" ""
                fi
                ;;
            *)
                clear_sddm_videos
                if sync_image_file "$WALL_PATH"; then
                    write_media_qml "image" "" "wallpaper"
                else
                    rm -f "$DEST/wallpaper"
                    write_media_qml "solid" "" ""
                fi
                ;;
        esac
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
