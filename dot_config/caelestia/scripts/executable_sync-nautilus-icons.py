#!/usr/bin/env python3
"""
Generate a user-local Material 3 dynamic icon theme (~/.local/share/icons/Caelestia-Folders)
inheriting from Papirus-Dark / Papirus-Light, recoloring all folder SVGs to the exact live
Caelestia wallpaper palette (zero sudo required, 100% isolated from KDE Plasma).
"""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
from pathlib import Path

STATE_DIR = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "caelestia"
SCHEME_FILE = STATE_DIR / "scheme.json"
PAPIRUS_DIR = Path("/usr/share/icons/Papirus")
OUT_DIR = Path.home() / ".local/share/icons/Caelestia-Folders"
SIZES = ("16x16", "22x22", "24x24", "32x32", "48x48", "64x64")

# Standard Papirus default blue folder colors
PAPIRUS_FRONT = "#5294e2"
PAPIRUS_BACK = "#4877b1"
PAPIRUS_GLYPH = "#1d344f"


def darken_hex(hex_col: str, factor: float = 0.78) -> str:
    h = hex_col.lstrip("#")
    if len(h) != 6:
        return hex_col
    r = max(0, min(255, int(int(h[0:2], 16) * factor)))
    g = max(0, min(255, int(int(h[2:4], 16) * factor)))
    b = max(0, min(255, int(int(h[4:6], 16) * factor)))
    return f"#{r:02x}{g:02x}{b:02x}"


def load_palette() -> tuple[str, str, str, str]:
    mode = "dark"
    primary = "#c2c1ff"
    on_primary = "#2a2a60"
    if SCHEME_FILE.exists():
        try:
            data = json.loads(SCHEME_FILE.read_text())
            mode = data.get("mode", "dark")
            cols = data.get("colours") or data.get("colors") or {}
            if cols.get("primary"):
                primary = "#" + str(cols["primary"]).lstrip("#")
            if cols.get("onPrimary"):
                on_primary = "#" + str(cols["onPrimary"]).lstrip("#")
        except Exception:
            pass
    back = darken_hex(primary, 0.76)
    return mode, primary, back, on_primary


def write_index_theme(mode: str) -> None:
    parent = "Papirus-Light" if mode == "light" else "Papirus-Dark"
    dirs = ",".join(f"{s}/places" for s in SIZES)
    sections = [
        "[Icon Theme]",
        "Name=Caelestia-Folders",
        "Comment=Dynamic Material 3 folder icons synced with Caelestia wallpaper",
        f"Inherits={parent},Papirus,Adwaita,hicolor",
        f"Directories={dirs}",
        "",
    ]
    for s in SIZES:
        px = s.split("x")[0]
        sections.extend([
            f"[{s}/places]",
            f"Size={px}",
            "Context=Places",
            "Type=Fixed",
            "",
        ])
    (OUT_DIR / "index.theme").write_text("\n".join(sections))


def is_default_folder_svg(name: str) -> bool:
    if not name.endswith(".svg"):
        return False
    # Skip alternate color variants (folder-red.svg, folder-cyan-music.svg, etc.)
    # and symbolic icons; keep all default blue folder & user place icons.
    if name.endswith("-symbolic.svg"):
        return False
    if name in ("inode-directory.svg", "folder.svg", "folder-open.svg", "user-home.svg", "user-desktop.svg"):
        return True
    if name.startswith("folder-blue"):
        return True
    if name.startswith("user-blue-"):
        return True
    # Standard unprefixed folder-* icons (e.g. folder-documents.svg, folder-download.svg)
    color_variants = (
        "adwaita", "black", "bluegrey", "breeze", "brown", "carmine", "cyan", "darkcyan",
        "deeporange", "green", "grey", "indigo", "magenta", "nordic", "orange", "palebrown",
        "paleorange", "pink", "red", "teal", "violet", "white", "yaru", "yellow",
    )
    if name.startswith("folder-"):
        rest = name[len("folder-"):]
        for c in color_variants:
            if rest == f"{c}.svg" or rest.startswith(f"{c}-"):
                return False
        return True
    return False


def main() -> int:
    if not PAPIRUS_DIR.is_dir():
        return 0

    mode, primary, back, on_primary = load_palette()

    # Skip redundant rebuild if palette + mode haven't changed
    stamp_file = OUT_DIR / ".palette_stamp"
    stamp = f"{mode}:{primary}:{back}:{on_primary}"
    if stamp_file.exists() and stamp_file.read_text().strip() == stamp:
        return 0

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    write_index_theme(mode)

    pattern = re.compile(
        f"{re.escape(PAPIRUS_FRONT)}|{re.escape(PAPIRUS_BACK)}|{re.escape(PAPIRUS_GLYPH)}",
        re.IGNORECASE,
    )
    repl_map = {
        PAPIRUS_FRONT.lower(): primary,
        PAPIRUS_BACK.lower(): back,
        PAPIRUS_GLYPH.lower(): on_primary,
    }

    def repl(match: re.Match) -> str:
        return repl_map[match.group(0).lower()]

    for size in SIZES:
        src_places = PAPIRUS_DIR / size / "places"
        if not src_places.is_dir():
            continue
        dst_places = OUT_DIR / size / "places"
        dst_places.mkdir(parents=True, exist_ok=True)

        for item in src_places.iterdir():
            if not is_default_folder_svg(item.name):
                continue
            try:
                target = item.resolve()
                if not target.is_file():
                    continue
                svg = target.read_text(encoding="utf-8", errors="ignore")
                if PAPIRUS_FRONT in svg.lower() or PAPIRUS_BACK in svg.lower():
                    new_svg = pattern.sub(repl, svg)
                    (dst_places / item.name).write_text(new_svg, encoding="utf-8")
            except OSError:
                continue

    stamp_file.write_text(stamp + "\n")

    if shutil.which("gtk-update-icon-cache"):
        subprocess.run(
            ["gtk-update-icon-cache", "-f", "-q", "-t", str(OUT_DIR)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

    # Under Hyprland, nudge GTK4/dconf so even open Nautilus windows refresh icons + dark/light mode live
    if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE") and shutil.which("gsettings"):
        color_scheme = "prefer-light" if mode == "light" else "prefer-dark"
        subprocess.run(
            ["gsettings", "set", "org.gnome.desktop.interface", "color-scheme", color_scheme],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        subprocess.run(
            ["gsettings", "set", "org.gnome.desktop.interface", "icon-theme", "Papirus-Dark" if mode == "dark" else "Papirus-Light"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        subprocess.run(
            ["gsettings", "set", "org.gnome.desktop.interface", "icon-theme", "Caelestia-Folders"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
