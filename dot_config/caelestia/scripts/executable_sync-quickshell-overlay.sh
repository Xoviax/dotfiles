#!/usr/bin/env bash
# Dynamically mirror /etc/xdg/quickshell/caelestia into ~/.config/quickshell/caelestia
# around whatever override files Chezmoi deployed (e.g. StatusIcons.qml, DisplayPopout.qml).
# Safe to run both as the normal user (from chezmoi) and as root (from a pacman PostTransaction hook).

set -euo pipefail
shopt -s nullglob

UPSTREAM="/etc/xdg/quickshell/caelestia"
SCRIPT_PATH="$(readlink -f "$0")"

if [[ "$EUID" -eq 0 ]]; then
    if [[ $# -ge 1 ]]; then
        targets=("$1")
    else
        targets=(/home/*/.config/quickshell/caelestia)
    fi
    for target in "${targets[@]}"; do
        [[ -d "$target" ]] || continue
        owner="$(stat -c '%U' "$target")"
        [[ -n "$owner" && "$owner" != "root" ]] || continue
        /usr/bin/runuser -u "$owner" -- "$SCRIPT_PATH" "$target"
    done
    exit 0
fi

OVERLAY="${1:-$HOME/.config/quickshell/caelestia}"

[[ -d "$UPSTREAM" && -d "$OVERLAY" ]] || exit 0

# Keep shell.qml as a real file (not a symlink) so Quickshell resolves `qs.*` against $OVERLAY
if [[ -f "$UPSTREAM/shell.qml" ]]; then
    if [[ -L "$OVERLAY/shell.qml" || ! -f "$OVERLAY/shell.qml" ]] || ! cmp -s "$UPSTREAM/shell.qml" "$OVERLAY/shell.qml"; then
        rm -f "$OVERLAY/shell.qml"
        cp -f "$UPSTREAM/shell.qml" "$OVERLAY/shell.qml"
    fi
fi

# Walk every real directory in $OVERLAY (do not follow directory symlinks)
while IFS= read -r -d '' dir; do
    rel="${dir#"$OVERLAY"}"
    rel="${rel#/}"
    upstream_dir="$UPSTREAM${rel:+/$rel}"
    [[ -d "$upstream_dir" ]] || continue

    # Prune dangling symlinks pointing into $UPSTREAM
    for existing in "$dir"/* "$dir"/.*; do
        base="$(basename "$existing")"
        [[ "$base" == "." || "$base" == ".." ]] && continue
        if [[ -L "$existing" && ! -e "$existing" ]]; then
            target="$(readlink "$existing" || true)"
            if [[ "$target" == "$UPSTREAM"/* ]]; then
                rm -f "$existing"
            fi
        fi
    done

    # Symlink every unmodified upstream sibling
    for src in "$upstream_dir"/*; do
        [[ -e "$src" ]] || continue
        base="$(basename "$src")"
        [[ -z "$rel" && "$base" == "shell.qml" ]] && continue

        dst="$dir/$base"
        if [[ -L "$dst" ]]; then
            if [[ "$(readlink "$dst")" != "$src" ]]; then
                ln -sfn "$src" "$dst"
            fi
        elif [[ ! -e "$dst" ]]; then
            ln -s "$src" "$dst"
        fi
    done
done < <(find "$OVERLAY" -type d -print0)

echo "Synced $OVERLAY with $UPSTREAM."
