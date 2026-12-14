#!/usr/bin/env python3
"""
Waywallen <-> Caelestia bridge:
  1. Event-driven kernel inotify watcher on ~/.config/waywallen/config.toml (0% CPU).
  2. Maintains a dedicated "Waywallen Live.jpg" card inside ~/Pictures/Wallpapers/
     mirroring the active Waywallen primary-display wallpaper preview with a subtle
     LIVE badge so it integrates natively with Caelestia's wallpaper switcher.
  3. Seamless Live <-> Static switching via Caelestia's `wallpaper.postHook`:
     - Selecting "Waywallen Live.jpg" hides Caelestia's static background layer,
       starts/resumes Waywallen, and syncs Material 3 colors.
     - Selecting any other wallpaper in ~/Pictures/Wallpapers/ stops Waywallen
       playback (0% GPU/VRAM) and re-enables Caelestia's native background layer.
     - Picking a new live wallpaper inside the Waywallen app automatically enters
       Live mode, refreshes the Live card thumbnail, and dynamically updates
       Caelestia's Material 3 color scheme.

Usage:
  waywallen-theme-sync.py sync [--force]
  waywallen-theme-sync.py watch
  waywallen-theme-sync.py on-wallpaper
  waywallen-theme-sync.py open-ui
"""

from __future__ import annotations

import ctypes
import fcntl
import json
import os
import re
import select
import shutil
import sqlite3
import struct
import subprocess
import sys
import tempfile
import time
import tomllib
from pathlib import Path

CONFIG_DIR = Path.home() / ".config" / "waywallen"
CONFIG_FILE = CONFIG_DIR / "config.toml"
DB_FILE = Path.home() / ".local" / "share" / "waywallen" / "waywallen-v2.db"
SHELL_JSON = Path.home() / ".config" / "caelestia" / "shell.json"
STATE_DIR = Path.home() / ".local" / "state" / "caelestia"
LAST_SYNC_FILE = STATE_DIR / "waywallen-last-sync.json"
MODE_FILE = STATE_DIR / "waywallen-mode.json"
WALLPAPER_PATH_FILE = STATE_DIR / "wallpaper" / "path.txt"
WALLPAPERS_DIR = Path(
    os.environ.get("CAELESTIA_WALLPAPERS_DIR", str(Path.home() / "Pictures" / "Wallpapers"))
)
LIVE_CARD_PATH = WALLPAPERS_DIR / "Waywallen Live.jpg"
LOCK_FILE = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / "waywallen-theme-sync.lock"

IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".tif", ".tiff", ".gif"}
VIDEO_EXTS = {".mp4", ".mkv", ".webm", ".mov", ".avi"}
VALID_EXTS = IMAGE_EXTS | VIDEO_EXTS

FONT_CANDIDATES = [
    "/usr/share/fonts/noto-cjk/NotoSansCJK-Bold.ttc",
    "/usr/share/fonts/noto/NotoSans-Bold.ttf",
    "/usr/share/fonts/TTF/OpenSans-Bold.ttf",
    "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/Adwaita/AdwaitaMono-Bold.ttf",
]

IN_CLOSE_WRITE = 0x00000008
IN_MOVED_TO = 0x00000080
IN_CREATE = 0x00000100
IN_CLOEXEC = 0x00080000


def log(msg: str) -> None:
    print(f"[waywallen-theme-sync] {msg}", flush=True)


def atomic_write_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=str(path.parent), prefix=f".{path.name}.tmp.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
            f.flush()
            os.fsync(f.fileno())
        os.chmod(tmp, 0o644)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def load_shell_config() -> dict:
    try:
        return json.loads(SHELL_JSON.read_text(encoding="utf-8"))
    except Exception:
        return {}


def set_caelestia_background_enabled(enabled: bool) -> None:
    cfg = load_shell_config()
    bg = cfg.get("background")
    if isinstance(bg, dict) and bg.get("enabled") is enabled:
        return
    if not isinstance(bg, dict):
        bg = {}
    bg["enabled"] = enabled
    cfg["background"] = bg
    atomic_write_text(SHELL_JSON, json.dumps(cfg, indent=4) + "\n")
    log(f"Set Caelestia background.enabled = {enabled}")


def get_mode() -> str:
    try:
        data = json.loads(MODE_FILE.read_text(encoding="utf-8"))
        m = data.get("mode")
        if m in ("live", "static"):
            return m
    except Exception:
        pass
    bg = (load_shell_config().get("background") or {})
    return "static" if bg.get("enabled", True) else "live"


def set_mode(mode: str) -> None:
    try:
        atomic_write_text(MODE_FILE, json.dumps({"mode": mode}))
    except Exception:
        pass


def get_waywallen_switch() -> str:
    local_bin = Path.home() / ".local" / "bin" / "waywallen-switch"
    if local_bin.is_file() and os.access(local_bin, os.X_OK):
        return str(local_bin)
    found = shutil.which("waywallen-switch")
    return found or str(local_bin)


def waywallen_switch(*args: str, timeout: float = 3.0) -> subprocess.CompletedProcess | None:
    try:
        return subprocess.run(
            [get_waywallen_switch(), *args],
            capture_output=True,
            text=True,
            timeout=timeout,
        )
    except Exception:
        return None


def ensure_waywallen_running() -> None:
    res = waywallen_switch("status", timeout=2.0)
    if res is None or res.returncode != 0:
        ww = shutil.which("waywallen") or "/usr/bin/waywallen"
        log("Starting waywallen daemon...")
        subprocess.Popen(
            [ww, "--display-backend", "layer-shell", "--no-ui"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        for _ in range(20):
            time.sleep(0.25)
            chk = waywallen_switch("status", timeout=1.5)
            if chk is not None and chk.returncode == 0:
                break
    waywallen_switch("start", timeout=3.0)
    waywallen_switch("resume", timeout=3.0)


def stop_waywallen_playback() -> None:
    res = waywallen_switch("stop", timeout=3.0)
    if res is not None and res.returncode == 0:
        log("Stopped Waywallen playback (0% GPU)")


def get_displays() -> list[dict]:
    res = waywallen_switch("--json", "display", "list", timeout=3.0)
    if res is None or res.returncode != 0:
        return []
    try:
        data = json.loads(res.stdout)
        return data.get("displays", []) if isinstance(data, dict) else []
    except Exception:
        return []


def is_screen_excluded(name: str, excluded_patterns: list[str]) -> bool:
    for pat in excluded_patterns:
        if not pat:
            continue
        if name == pat:
            return True
        try:
            if re.fullmatch(pat, name):
                return True
        except re.error:
            pass
    return False


def pick_active_wallpaper_id(cfg: dict) -> tuple[str | None, str]:
    """Return (wallpaper_id, source_label) prioritizing the primary bar monitor."""
    displays_cfg = cfg.get("display") or {}
    canvases_cfg = cfg.get("canvas") or {}

    shell_cfg = load_shell_config()
    excluded = list((shell_cfg.get("bar") or {}).get("excludedScreens") or [])

    live_displays = get_displays()
    ordered = sorted(
        live_displays,
        key=lambda d: (1 if is_screen_excluded(str(d.get("name", "")), excluded) else 0, str(d.get("name", ""))),
    )

    for disp in ordered:
        name = disp.get("name", "?")
        canvas_id = str(disp.get("canvas_id") or "").strip()
        if canvas_id:
            ccfg = canvases_cfg.get(canvas_id) or {}
            wid = str(ccfg.get("last_wallpaper") or "").strip()
            if wid:
                return wid, f"canvas:{canvas_id} ({name})"

        skey = str(disp.get("settings_key") or "").strip()
        if skey:
            dcfg = displays_cfg.get(skey) or {}
            wid = str(dcfg.get("last_wallpaper") or "").strip()
            if wid:
                return wid, f"display:{name}"

    for cid, ccfg in canvases_cfg.items():
        if isinstance(ccfg, dict):
            wid = str(ccfg.get("last_wallpaper") or "").strip()
            if wid:
                return wid, f"canvas:{cid}"

    for skey, dcfg in displays_cfg.items():
        if isinstance(dcfg, dict):
            wid = str(dcfg.get("last_wallpaper") or "").strip()
            if wid:
                return wid, f"display:{skey}"

    return None, ""


def resolve_candidate_path(raw: str | None, library_root: str | None) -> Path | None:
    if not raw:
        return None
    p = Path(raw)
    if not p.is_absolute() and library_root:
        p = Path(library_root) / p
    try:
        p = p.resolve()
    except OSError:
        return None
    if p.is_file() and p.suffix.lower() in VALID_EXTS:
        return p
    return None


def lookup_wallpaper_image(wallpaper_id: str) -> tuple[Path | None, str]:
    """Query Waywallen SQLite DB in read-only mode to find the best image/preview."""
    if not DB_FILE.is_file():
        return None, ""

    uri = f"file:{DB_FILE}?mode=ro"
    try:
        conn = sqlite3.connect(uri, uri=True, timeout=2.0)
        row = conn.execute(
            """
            SELECT i.display_name, i.type, i.path, i.preview_path, l.path
            FROM item i
            LEFT JOIN library l ON i.library_id = l.id
            WHERE i.id = ?
            """,
            (int(wallpaper_id),),
        ).fetchone()
        conn.close()
    except Exception as exc:
        log(f"DB lookup failed for id={wallpaper_id}: {exc}")
        return None, ""

    if not row:
        return None, ""

    display_name, wp_type, item_path, preview_path, lib_path = row
    wp_type = (wp_type or "").lower()

    candidates: list[str | None]
    if wp_type == "image":
        candidates = [item_path, preview_path]
    else:
        candidates = [preview_path, item_path]

    for cand in candidates:
        resolved = resolve_candidate_path(cand, lib_path)
        if resolved is not None:
            return resolved, display_name or wallpaper_id

    return None, display_name or wallpaper_id


def generate_live_card(src_path: Path, dst_path: Path, title: str = "") -> Path:
    """Create a distinctive 16:9 Waywallen Live card for Caelestia's wallpaper switcher."""
    from PIL import Image, ImageDraw, ImageFont

    dst_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_frame: Path | None = None
    open_path = src_path

    if src_path.suffix.lower() in VIDEO_EXTS:
        fd, tmp_str = tempfile.mkstemp(suffix=".png", prefix="ww-frame-")
        os.close(fd)
        tmp_frame = Path(tmp_str)
        subprocess.run(
            ["ffmpeg", "-y", "-v", "error", "-i", str(src_path), "-frames:v", "1", str(tmp_frame)],
            check=True,
        )
        open_path = tmp_frame

    try:
        with Image.open(open_path) as im:
            try:
                im.seek(0)
            except EOFError:
                pass
            img = im.convert("RGBA")
    finally:
        if tmp_frame and tmp_frame.exists():
            tmp_frame.unlink(missing_ok=True)

    # Center-crop to 16:9 (matching Caelestia's wallpaper switcher card)
    w, h = img.size
    target_ratio = 16 / 9
    cur_ratio = w / max(1, h)
    if cur_ratio > target_ratio:
        new_w = max(1, int(round(h * target_ratio)))
        left = (w - new_w) // 2
        img = img.crop((left, 0, left + new_w, h))
    elif cur_ratio < target_ratio:
        new_h = max(1, int(round(w / target_ratio)))
        top = (h - new_h) // 2
        img = img.crop((0, top, w, top + new_h))

    img = img.resize((960, 540), Image.Resampling.LANCZOS)
    w, h = img.size

    def load_font(size: int) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
        for fp in FONT_CANDIDATES:
            if Path(fp).is_file():
                try:
                    return ImageFont.truetype(fp, size)
                except Exception:
                    pass
        return ImageFont.load_default()

    overlay = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)

    # 1. Smooth dark bottom gradient scrim so typography pops cleanly
    scrim_top = int(h * 0.36)
    for y in range(scrim_top, h):
        t = (y - scrim_top) / max(1, h - scrim_top)
        alpha = int(235 * (t ** 1.45))
        draw.line([(0, y), (w, y)], fill=(10, 12, 18, alpha))

    # 2. Crisp frosted glass frame border (neutral luminance so Material You colors stay unbiased)
    border_w = 8
    draw.rectangle(
        [0, 0, w - 1, h - 1],
        outline=(248, 250, 252, 175),
        width=border_w,
    )
    draw.rectangle(
        [border_w, border_w, w - 1 - border_w, h - 1 - border_w],
        outline=(15, 18, 26, 150),
        width=3,
    )

    margin = 30

    # 3. Bottom-right translucent circular glass play emblem
    emblem_r = 38
    emblem_cx = w - margin - emblem_r
    emblem_cy = h - margin - emblem_r
    draw.ellipse(
        [emblem_cx - emblem_r, emblem_cy - emblem_r, emblem_cx + emblem_r, emblem_cy + emblem_r],
        fill=(255, 255, 255, 36),
        outline=(255, 255, 255, 195),
        width=3,
    )
    tri_r = 16
    draw.polygon(
        [
            (emblem_cx - tri_r * 0.55, emblem_cy - tri_r * 0.9),
            (emblem_cx - tri_r * 0.55, emblem_cy + tri_r * 0.9),
            (emblem_cx + tri_r * 1.05, emblem_cy),
        ],
        fill=(248, 250, 252, 245),
    )

    # 4. Bottom-left overline ("WAYWALLEN") + big bold active scene title
    # Use PangoCairo for full Fontconfig fallback (Japanese, Chinese, Korean, Cyrillic, Emoji, etc.)
    clean_title = (title or "Active Scene").strip()
    max_title_w = (emblem_cx - emblem_r - 24) - margin
    overline_text = "WAYWALLEN"
    rendered_with_pango = False

    try:
        import cairo
        import gi

        gi.require_version("Pango", "1.0")
        gi.require_version("PangoCairo", "1.0")
        from gi.repository import Pango, PangoCairo

        surface = cairo.ImageSurface(cairo.FORMAT_ARGB32, w, h)
        ctx = cairo.Context(surface)

        # Active wallpaper title (bold, single-line ellipsized)
        t_layout = PangoCairo.create_layout(ctx)
        t_layout.set_font_description(Pango.FontDescription.from_string("Sans Bold 44"))
        t_layout.set_width(int(max_title_w * Pango.SCALE))
        t_layout.set_ellipsize(Pango.EllipsizeMode.END)
        t_layout.set_single_paragraph_mode(True)
        t_layout.set_text(clean_title, -1)
        _, t_logical = t_layout.get_pixel_extents()
        title_h = t_logical.height

        # Overline ("WAYWALLEN")
        o_layout = PangoCairo.create_layout(ctx)
        o_layout.set_font_description(Pango.FontDescription.from_string("Sans Bold 17"))
        o_layout.set_text(overline_text, -1)
        _, o_logical = o_layout.get_pixel_extents()
        overline_h = o_logical.height

        title_y = h - margin - title_h
        overline_y = title_y - overline_h - 4

        ctx.set_source_rgba(215 / 255, 222 / 255, 232 / 255, 220 / 255)
        ctx.move_to(margin, overline_y)
        PangoCairo.show_layout(ctx, o_layout)

        ctx.set_source_rgba(248 / 255, 250 / 255, 252 / 255, 1.0)
        ctx.move_to(margin, title_y)
        PangoCairo.show_layout(ctx, t_layout)

        # Cairo ARGB32 on little-endian is premultiplied BGRA -> convert cleanly to Pillow RGBA
        raw = bytes(surface.get_data())
        text_img = Image.frombuffer("RGBA", (w, h), raw, "raw", "BGRa", 0, 1).copy()
        overlay = Image.alpha_composite(overlay, text_img)
        rendered_with_pango = True
    except Exception as exc:
        log(f"PangoCairo text render fallback ({exc})")

    if not rendered_with_pango:
        overline_font = load_font(24)
        title_font = load_font(60)
        while len(clean_title) > 4:
            tb = draw.textbbox((0, 0), clean_title, font=title_font)
            if (tb[2] - tb[0]) <= max_title_w:
                break
            clean_title = clean_title[:-2].rstrip() + "…"

        tb = draw.textbbox((0, 0), clean_title, font=title_font)
        title_h = tb[3] - tb[1]
        title_y = h - margin - title_h - 6 - tb[1]

        ob = draw.textbbox((0, 0), overline_text, font=overline_font)
        overline_h = ob[3] - ob[1]
        overline_y = (h - margin - title_h - 6) - overline_h - 12 - ob[1]

        draw.text((margin - ob[0], overline_y), overline_text, font=overline_font, fill=(215, 222, 232, 220))
        draw.text((margin - tb[0], title_y), clean_title, font=title_font, fill=(248, 250, 252, 255))

    composited = Image.alpha_composite(img, overlay).convert("RGB")

    fd, tmp_jpg = tempfile.mkstemp(dir=str(dst_path.parent), prefix=".waywallen-live.", suffix=".jpg")
    os.close(fd)
    try:
        composited.save(tmp_jpg, "JPEG", quality=92, optimize=True)
        os.chmod(tmp_jpg, 0o644)
        os.replace(tmp_jpg, dst_path)
    except BaseException:
        try:
            os.unlink(tmp_jpg)
        except OSError:
            pass
        raise

    return dst_path


def load_last_sync() -> dict:
    try:
        return json.loads(LAST_SYNC_FILE.read_text(encoding="utf-8"))
    except Exception:
        return {}


def save_last_sync(wallpaper_id: str, image_path: str) -> None:
    try:
        atomic_write_text(
            LAST_SYNC_FILE,
            json.dumps({"wallpaper_id": wallpaper_id, "image_path": image_path}),
        )
    except Exception:
        pass


def apply_caelestia_theme_from_live_card() -> bool:
    shell_cfg = load_shell_config()
    smart_scheme = bool((shell_cfg.get("services") or {}).get("smartScheme", False))
    cmd = ["caelestia", "wallpaper", "-f", str(LIVE_CARD_PATH)]
    if not smart_scheme:
        cmd.append("--no-smart")

    env = {**os.environ, "WAYWALLEN_SYNC_INTERNAL": "1"}
    res = subprocess.run(cmd, env=env, capture_output=True, text=True)
    if res.returncode != 0:
        log(f"caelestia wallpaper failed ({res.returncode}): {res.stderr.strip()}")
        return False
    return True


def sync_once(force: bool = False, from_waywallen_event: bool = False) -> bool:
    if not CONFIG_FILE.is_file():
        return False

    try:
        cfg = tomllib.loads(CONFIG_FILE.read_text(encoding="utf-8"))
    except Exception as exc:
        log(f"Failed to parse {CONFIG_FILE}: {exc}")
        return False

    wid, source = pick_active_wallpaper_id(cfg)
    if not wid:
        return False

    image_path, title = lookup_wallpaper_image(wid)
    if image_path is None:
        log(f"No usable preview/image found for id={wid} ({title})")
        return False

    last = load_last_sync()
    changed = (
        last.get("wallpaper_id") != wid
        or last.get("image_path") != str(image_path)
        or not LIVE_CARD_PATH.is_file()
    )

    if not force and not changed:
        return False

    # Always keep the Live card thumbnail fresh
    try:
        generate_live_card(image_path, LIVE_CARD_PATH, title=title)
    except Exception as exc:
        log(f"Failed to generate {LIVE_CARD_PATH}: {exc}")
        return False

    # If the user actively chose a new live wallpaper in Waywallen UI, ensure Live mode is active
    if from_waywallen_event and (last.get("wallpaper_id") != wid or last.get("image_path") != str(image_path)):
        if get_mode() != "live":
            log("New wallpaper chosen in Waywallen UI -> switching back to Live mode")
            set_mode("live")
            set_caelestia_background_enabled(False)
            ensure_waywallen_running()

    # In static mode (without an explicit Waywallen wallpaper change), only refresh the card thumbnail
    if get_mode() == "static" and not force:
        save_last_sync(wid, str(image_path))
        return False

    log(f"Syncing Caelestia theme from {source}: '{title}' (id={wid}) -> {LIVE_CARD_PATH}")
    if not apply_caelestia_theme_from_live_card():
        return False

    save_last_sync(wid, str(image_path))
    return True


def on_caelestia_wallpaper() -> None:
    """Invoked by caelestia-cli wallpaper.postHook when user picks a wallpaper in Caelestia."""
    if os.environ.get("WAYWALLEN_SYNC_INTERNAL") == "1":
        return

    raw_path = os.environ.get("WALLPAPER_PATH", "").strip()
    if not raw_path and WALLPAPER_PATH_FILE.is_file():
        raw_path = WALLPAPER_PATH_FILE.read_text(encoding="utf-8").strip()
    if not raw_path:
        return

    try:
        chosen = Path(raw_path).resolve()
        live_card = LIVE_CARD_PATH.resolve()
    except OSError:
        return

    if chosen == live_card:
        log("Selected 'Waywallen Live' card -> enabling Live mode")
        set_mode("live")
        set_caelestia_background_enabled(False)
        ensure_waywallen_running()
        # Refresh card & colors if Waywallen's active wallpaper drifted while paused
        sync_once(force=False, from_waywallen_event=False)
    else:
        log(f"Selected static wallpaper ({chosen.name}) -> stopping Waywallen & enabling static mode")
        set_mode("static")
        stop_waywallen_playback()
        set_caelestia_background_enabled(True)


def open_ui() -> None:
    ww = shutil.which("waywallen") or ("/usr/bin/waywallen" if Path("/usr/bin/waywallen").exists() else "")
    if not ww:
        if shutil.which("notify-send"):
            subprocess.run(
                [
                    "notify-send",
                    "-a",
                    "Waywallen",
                    "Waywallen is not installed",
                    "Install with: paru -S waywallen-bin",
                ],
                check=False,
            )
        return
    ensure_waywallen_running()
    subprocess.Popen(
        [ww],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )


def backfill_dates() -> int:
    """Backfill Waywallen item.added_at, item.file_mtime_ns, and resource file mtime
    from Steam Workshop appworkshop_431960.acf timeupdated so Waywallen's
    'Last Modified' sort orders wallpapers chronologically instead of by bulk download order."""
    acf = Path.home() / ".local/share/Steam/steamapps/workshop/appworkshop_431960.acf"
    if not acf.is_file() or not DB_FILE.is_file():
        log("Steam Workshop ACF or Waywallen DB not found; nothing to backfill.")
        return 1
    text = acf.read_text(encoding="utf-8", errors="ignore")
    m_block = re.search(r'"WorkshopItemsInstalled"\s*\{(.*?)\n\t\}', text, re.S)
    times_sec: dict[str, int] = {}
    if m_block:
        for wid, body in re.findall(r'"(\d+)"\s*\{([^}]*)\}', m_block.group(1)):
            mt = re.search(r'"timeupdated"\s+"(\d+)"', body)
            if mt and int(mt.group(1)) > 0:
                times_sec[wid] = int(mt.group(1))
    conn = sqlite3.connect(DB_FILE, timeout=5.0)
    cur = conn.cursor()
    rows = cur.execute(
        """
        SELECT i.id, i.external_id, i.path, l.path
        FROM item i
        LEFT JOIN library l ON i.library_id = l.id
        WHERE i.external_id IS NOT NULL AND i.external_id != ''
        """
    ).fetchall()
    updated = 0
    for item_id, wid, rel_path, lib_path in rows:
        ts = times_sec.get(str(wid))
        if not ts:
            continue
        cur.execute(
            "UPDATE item SET added_at = ?, file_mtime_ns = ? WHERE id = ?",
            (ts * 1000, ts * 1_000_000_000, item_id),
        )
        updated += cur.rowcount
        if rel_path:
            p = Path(rel_path)
            if not p.is_absolute() and lib_path:
                p = Path(lib_path) / p
            if p.exists():
                try:
                    os.utime(p, (ts, ts))
                except OSError:
                    pass
    conn.commit()
    conn.close()
    log(f"Backfilled added_at + file_mtime_ns + file mtime for {updated} Workshop items.")
    return 0


def watch() -> None:
    lock_fd = open(LOCK_FILE, "w", encoding="utf-8")
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        log("Another watcher instance is already running; exiting.")
        return

    CONFIG_DIR.mkdir(parents=True, exist_ok=True)

    # On startup, respect saved mode: if in static mode keep Waywallen stopped;
    # if in live mode ensure Live card & colors are synced.
    if get_mode() == "static":
        stop_waywallen_playback()
        set_caelestia_background_enabled(True)
    else:
        set_caelestia_background_enabled(False)
        sync_once(force=False, from_waywallen_event=False)

    libc = ctypes.CDLL("libc.so.6", use_errno=True)
    fd = libc.inotify_init1(IN_CLOEXEC)
    if fd < 0:
        raise OSError(ctypes.get_errno(), "inotify_init1 failed")

    wd = libc.inotify_add_watch(
        fd,
        str(CONFIG_DIR).encode("utf-8"),
        IN_CLOSE_WRITE | IN_MOVED_TO | IN_CREATE,
    )
    if wd < 0:
        os.close(fd)
        raise OSError(ctypes.get_errno(), "inotify_add_watch failed")

    log(f"Watching {CONFIG_DIR} via kernel inotify (mode={get_mode()})")
    header_size = struct.calcsize("iIII")

    try:
        while True:
            ready, _, _ = select.select([fd], [], [], 60.0)
            if not ready:
                continue

            triggered = False
            buf = os.read(fd, 4096)
            offset = 0
            while offset + header_size <= len(buf):
                _, _mask, _cookie, name_len = struct.unpack_from("iIII", buf, offset)
                offset += header_size
                name = buf[offset : offset + name_len].rstrip(b"\x00").decode("utf-8", "ignore")
                offset += name_len
                if name == "config.toml":
                    triggered = True

            if triggered:
                time.sleep(0.35)
                while select.select([fd], [], [], 0.05)[0]:
                    os.read(fd, 4096)
                sync_once(force=False, from_waywallen_event=True)
    finally:
        os.close(fd)


def main() -> int:
    mode = sys.argv[1] if len(sys.argv) > 1 else "sync"
    if mode == "watch":
        watch()
        return 0
    if mode == "sync":
        force = "--force" in sys.argv[2:]
        sync_once(force=force, from_waywallen_event=False)
        return 0
    if mode == "on-wallpaper":
        on_caelestia_wallpaper()
        return 0
    if mode == "open-ui":
        open_ui()
        return 0
    if mode == "backfill-dates":
        return backfill_dates()
    print(
        "Usage: waywallen-theme-sync.py [sync [--force] | watch | on-wallpaper | open-ui | backfill-dates]",
        file=sys.stderr,
    )
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
