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

# Dynamically wire our CustomDisplayPage into Nexus Settings while tracking upstream updates.
# - Always prefers our CustomDisplayPage (replacing upstream's Display slot if/when upstream adds one).
# - Create ~/.config/caelestia/use-upstream-display and re-run this script to test upstream's Display page.
if [[ -d "$OVERLAY/modules/nexus" && -f "$UPSTREAM/modules/nexus/PageRegistry.qml" && -f "$UPSTREAM/modules/nexus/PageCompRegistry.qml" ]]; then
    python3 - "$UPSTREAM/modules/nexus" "$OVERLAY/modules/nexus" "$HOME/.config/caelestia/use-upstream-display" <<'PY'
import os
import re
import sys
from pathlib import Path

upstream_dir = Path(sys.argv[1])
overlay_dir = Path(sys.argv[2])
opt_out_flag = Path(sys.argv[3])

MARKER = "// Managed by sync-quickshell-overlay.sh"
CUSTOM_PAGE = overlay_dir / "pages" / "CustomDisplayPage.qml"

PAGE_REG_ENTRY = """        {
            label: Tr.tr("Display"),
            icon: "monitor",
            description: Tr.tr("Output configuration"),
            category: "connectivity"
        }"""

PAGE_COMP_ENTRY = """        Component {
            // Display (custom)
            StackPage {
                Component {
                    CustomDisplayPage {}
                }
            }
        }"""


def restore_symlink(name: str) -> None:
    dst = overlay_dir / name
    src = upstream_dir / name
    if dst.is_symlink():
        if os.readlink(dst) != str(src):
            dst.unlink()
            dst.symlink_to(src)
        return
    if dst.exists():
        try:
            first_line = dst.read_text(encoding="utf-8", errors="ignore").splitlines()[0]
        except Exception:
            first_line = ""
        if first_line.startswith(MARKER):
            dst.unlink()
            dst.symlink_to(src)
    else:
        dst.symlink_to(src)


def write_managed(name: str, content: str) -> None:
    dst = overlay_dir / name
    if dst.is_symlink():
        dst.unlink()
    elif dst.exists():
        try:
            if dst.read_text(encoding="utf-8") == content:
                return
        except Exception:
            pass
    dst.write_text(content, encoding="utf-8")


def strip_comments(text: str) -> str:
    out = []
    i = 0
    n = len(text)
    in_str = None
    while i < n:
        ch = text[i]
        if in_str:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if ch == in_str:
                in_str = None
            i += 1
        elif ch in ('"', "'"):
            in_str = ch
            out.append(ch)
            i += 1
        elif ch == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                i += 1
        elif ch == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                i += 1
            i += 2
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def find_array_bounds(text: str, prop_pattern: str) -> tuple[int, int] | None:
    m = re.search(prop_pattern, text)
    if not m:
        return None
    start = text.find("[", m.end() - 1)
    if start < 0:
        return None
    depth = 0
    i = start
    n = len(text)
    in_str = None
    while i < n:
        ch = text[i]
        if in_str:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == in_str:
                in_str = None
            i += 1
        elif ch in ('"', "'"):
            in_str = ch
            i += 1
        elif ch == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                i += 1
        elif ch == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                i += 1
            i += 2
        elif ch == "[":
            depth += 1
            i += 1
        elif ch == "]":
            depth -= 1
            if depth == 0:
                return (start + 1, i)
            i += 1
        else:
            i += 1
    return None


def parse_top_level_blocks(text: str, arr_start: int, arr_end: int, kind: str) -> list[tuple[int, int]]:
    """Return list of (start, end) spans for top-level `{...}` or `Component {...}` blocks."""
    blocks = []
    i = arr_start
    in_str = None
    while i < arr_end:
        ch = text[i]
        if in_str:
            if ch == "\\" and i + 1 < arr_end:
                i += 2
                continue
            if ch == in_str:
                in_str = None
            i += 1
            continue
        if ch in ('"', "'"):
            in_str = ch
            i += 1
            continue
        if ch == "/" and i + 1 < arr_end and text[i + 1] == "/":
            while i < arr_end and text[i] != "\n":
                i += 1
            continue
        if ch == "/" and i + 1 < arr_end and text[i + 1] == "*":
            i += 2
            while i + 1 < arr_end and not (text[i] == "*" and text[i + 1] == "/"):
                i += 1
            i += 2
            continue

        block_start = -1
        brace_pos = -1
        if kind == "object" and ch == "{":
            block_start = i
            brace_pos = i
        elif kind == "component" and text.startswith("Component", i) and (i == arr_start or not text[i - 1].isalnum()):
            j = i + len("Component")
            while j < arr_end and text[j].isspace():
                j += 1
            if j < arr_end and text[j] == "{":
                block_start = i
                brace_pos = j

        if brace_pos >= 0:
            depth = 0
            k = brace_pos
            s_in = None
            while k < arr_end:
                c = text[k]
                if s_in:
                    if c == "\\" and k + 1 < arr_end:
                        k += 2
                        continue
                    if c == s_in:
                        s_in = None
                    k += 1
                elif c in ('"', "'"):
                    s_in = c
                    k += 1
                elif c == "/" and k + 1 < arr_end and text[k + 1] == "/":
                    while k < arr_end and text[k] != "\n":
                        k += 1
                elif c == "/" and k + 1 < arr_end and text[k + 1] == "*":
                    k += 2
                    while k + 1 < arr_end and not (text[k] == "*" and text[k + 1] == "/"):
                        k += 1
                    k += 2
                elif c == "{":
                    depth += 1
                    k += 1
                elif c == "}":
                    depth -= 1
                    k += 1
                    if depth == 0:
                        blocks.append((block_start, k))
                        i = k
                        break
                else:
                    k += 1
            else:
                break
        else:
            i += 1
    return blocks


def insert_after_block(text: str, block_end: int, arr_end: int, entry: str) -> str:
    j = block_end
    while j < arr_end and text[j] in " \t\r\n":
        j += 1
    if j < arr_end and text[j] == ",":
        return text[: j + 1] + "\n" + entry + "," + text[j + 1 :]
    return text[:block_end] + ",\n" + entry + text[block_end:]


if not CUSTOM_PAGE.is_file() or opt_out_flag.exists():
    restore_symlink("PageRegistry.qml")
    restore_symlink("PageCompRegistry.qml")
    sys.exit(0)

try:
    reg_src = (upstream_dir / "PageRegistry.qml").read_text(encoding="utf-8")
    comp_src = (upstream_dir / "PageCompRegistry.qml").read_text(encoding="utf-8")

    reg_bounds = find_array_bounds(reg_src, r"readonly\s+property\s+list<var>\s+pages\s*:\s*\[")
    comp_bounds = find_array_bounds(comp_src, r"readonly\s+property\s+list<Component>\s+pageComps\s*:\s*\[")
    if not reg_bounds or not comp_bounds:
        raise ValueError("Could not locate Nexus pages/pageComps arrays")

    reg_blocks = parse_top_level_blocks(reg_src, reg_bounds[0], reg_bounds[1], "object")
    comp_blocks = parse_top_level_blocks(comp_src, comp_bounds[0], comp_bounds[1], "component")
    if not reg_blocks or len(reg_blocks) != len(comp_blocks):
        raise ValueError(f"Page count mismatch ({len(reg_blocks)} vs {len(comp_blocks)})")

    display_idx = -1
    audio_idx = -1
    last_connectivity_idx = -1
    for idx, (s, e) in enumerate(reg_blocks):
        clean = strip_comments(reg_src[s:e])
        if re.search(r'Tr\.tr(?:Ctx)?\s*\(\s*"Displays?"\s*[,)]', clean):
            display_idx = idx
            break
        if re.search(r'Tr\.tr(?:Ctx)?\s*\(\s*"Audio"\s*[,)]', clean):
            audio_idx = idx
        if re.search(r'category\s*:\s*"connectivity"', clean):
            last_connectivity_idx = idx

    if display_idx >= 0:
        # Upstream now provides an active Display page: keep upstream's PageRegistry index
        # and swap its component for CustomDisplayPage.
        restore_symlink("PageRegistry.qml")
        cs, ce = comp_blocks[display_idx]
        patched_comp = (
            f"{MARKER} (prefer-custom-display: replaced index {display_idx})\n"
            + comp_src[:cs]
            + PAGE_COMP_ENTRY.lstrip()
            + comp_src[ce:]
        )
        write_managed("PageCompRegistry.qml", patched_comp)
    else:
        insert_idx = audio_idx if audio_idx >= 0 else (last_connectivity_idx if last_connectivity_idx >= 0 else len(reg_blocks) - 1)
        patched_reg = (
            f"{MARKER} (prefer-custom-display: injected after index {insert_idx})\n"
            + insert_after_block(reg_src, reg_blocks[insert_idx][1], reg_bounds[1], PAGE_REG_ENTRY)
        )
        patched_comp = (
            f"{MARKER} (prefer-custom-display: injected after index {insert_idx})\n"
            + insert_after_block(comp_src, comp_blocks[insert_idx][1], comp_bounds[1], PAGE_COMP_ENTRY)
        )
        # Sanity-check balanced counts after patching
        new_rb = find_array_bounds(patched_reg, r"readonly\s+property\s+list<var>\s+pages\s*:\s*\[")
        new_cb = find_array_bounds(patched_comp, r"readonly\s+property\s+list<Component>\s+pageComps\s*:\s*\[")
        if not new_rb or not new_cb:
            raise ValueError("Sanity check failed after patching")
        new_r = parse_top_level_blocks(patched_reg, new_rb[0], new_rb[1], "object")
        new_c = parse_top_level_blocks(patched_comp, new_cb[0], new_cb[1], "component")
        if len(new_r) != len(reg_blocks) + 1 or len(new_c) != len(comp_blocks) + 1:
            raise ValueError(f"Post-patch count mismatch ({len(new_r)} vs {len(new_c)})")

        write_managed("PageRegistry.qml", patched_reg)
        write_managed("PageCompRegistry.qml", patched_comp)
except Exception as exc:
    print(f"[sync-quickshell-overlay] Warning: Nexus Display patch skipped ({exc}); using upstream.", file=sys.stderr)
    restore_symlink("PageRegistry.qml")
    restore_symlink("PageCompRegistry.qml")
PY
fi

echo "Synced $OVERLAY with $UPSTREAM."
