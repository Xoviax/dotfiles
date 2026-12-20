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
import io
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
SDDM_META_FILE = STATE_DIR / "waywallen-sddm.json"
CLEAN_WALLPAPER_PATH = STATE_DIR / "waywallen-clean-wallpaper.jpg"
WALLPAPER_PATH_FILE = STATE_DIR / "wallpaper" / "path.txt"
WALLPAPERS_DIR = Path(
    os.environ.get("CAELESTIA_WALLPAPERS_DIR", str(Path.home() / "Pictures" / "Wallpapers"))
)
LIVE_CARD_PATH = WALLPAPERS_DIR / "Waywallen Live.jpg"
LOCK_FILE = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / "waywallen-theme-sync.lock"

IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".tif", ".tiff", ".gif"}
VIDEO_EXTS = {".mp4", ".mkv", ".webm", ".mov", ".avi"}
VALID_EXTS = IMAGE_EXTS | VIDEO_EXTS
SCENE_SKIP_WORDS = (
    "mask", "particle", "effect", "cursor", "fog", "rain", "snow", "dust",
    "smoke", "glow", "flare", "spark", "lut", "noise", "bloom", "shadow",
    "light", "beam", "ring",
)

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
        if isinstance(ccfg, dict) and ccfg.get("members"):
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


def lookup_wallpaper_entry(wallpaper_id: str) -> dict | None:
    """Query Waywallen SQLite DB in read-only mode for full wallpaper metadata."""
    if not DB_FILE.is_file():
        return None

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
        return None

    if not row:
        return None

    display_name, wp_type, item_path, preview_path, lib_path = row
    wp_type = (wp_type or "").lower()

    def resolve_any(raw: str | None) -> Path | None:
        if not raw:
            return None
        p = Path(raw)
        if not p.is_absolute() and lib_path:
            p = Path(lib_path) / p
        try:
            p = p.resolve()
        except OSError:
            return None
        return p if p.is_file() else None

    return {
        "id": str(wallpaper_id),
        "title": display_name or str(wallpaper_id),
        "type": wp_type,
        "resource": resolve_any(item_path),
        "preview": resolve_candidate_path(preview_path, lib_path),
        "image_fallback": resolve_candidate_path(item_path, lib_path),
    }


def _get_liblz4():
    for soname in ("liblz4.so.1", "liblz4.so"):
        try:
            lib = ctypes.CDLL(soname)
            lib.LZ4_decompress_safe.argtypes = [
                ctypes.c_char_p, ctypes.c_char_p, ctypes.c_int, ctypes.c_int
            ]
            lib.LZ4_decompress_safe.restype = ctypes.c_int
            return lib
        except OSError:
            continue
    return None


def _decode_we_tex(raw: bytes, liblz4, allow_small: bool = False):
    """Decode Wallpaper Engine TEXV/TEXI/TEXB (LZ4, RGBA8888, DXT1/3/5, PNG/JPG/WebP)."""
    from PIL import Image

    pos = 0

    def read_cstr() -> str:
        nonlocal pos
        end = raw.index(b"\x00", pos)
        s = raw[pos:end].decode("ascii", "ignore")
        pos = end + 1
        return s

    def read_u32() -> int:
        nonlocal pos
        v = struct.unpack_from("<I", raw, pos)[0]
        pos += 4
        return v

    def read_i32() -> int:
        nonlocal pos
        v = struct.unpack_from("<i", raw, pos)[0]
        pos += 4
        return v

    if not read_cstr().startswith("TEXV"):
        return None
    if not read_cstr().startswith("TEXI"):
        return None

    fmt = read_u32()
    _flags = read_u32()
    _tex_w, _tex_h, img_w, img_h = read_u32(), read_u32(), read_u32(), read_u32()
    _unk = read_u32()

    if not allow_small:
        if max(img_w, img_h) < 800 or min(img_w, img_h) < 450:
            return None
        ratio = img_w / max(1, img_h)
        if ratio < 0.45 or ratio > 4.5:
            return None

    texb = read_cstr()
    if not texb.startswith("TEXB"):
        return None
    bver = int(texb[4:])
    _img_count = read_u32()
    freeimage_fmt = -1
    is_mp4 = 0
    if bver >= 3:
        freeimage_fmt = read_i32()
    if bver >= 4:
        is_mp4 = read_u32()
    if is_mp4:
        return None
    mip_count = read_u32()
    if mip_count < 1:
        return None

    mip_w, mip_h = read_u32(), read_u32()
    is_lz4 = 0
    decomp_size = 0
    if bver >= 2:
        is_lz4 = read_u32()
        decomp_size = read_u32()
    byte_size = read_u32()
    payload = raw[pos : pos + byte_size]

    if is_lz4 == 1:
        if liblz4 is None or decomp_size <= 0 or decomp_size > 128 * 1024 * 1024:
            return None
        out_buf = ctypes.create_string_buffer(decomp_size)
        n = liblz4.LZ4_decompress_safe(payload, out_buf, len(payload), decomp_size)
        if n < 0:
            return None
        data = out_buf.raw[:n]
    else:
        data = payload

    if freeimage_fmt != -1 or data[:4] in (b"\x89PNG", b"RIFF") or data[:3] == b"\xff\xd8\xff":
        im = Image.open(io.BytesIO(data))
        im.load()
    elif fmt == 0:  # RGBA8888
        im = Image.frombytes("RGBA", (mip_w, mip_h), data)
    elif fmt in (4, 6, 7):  # DXT5=4(BC3), DXT3=6(BC2), DXT1=7(BC1)
        bcn_mode = {7: 1, 6: 2, 4: 3}[fmt]
        im = Image.frombytes("RGBA", (mip_w, mip_h), data, "bcn", bcn_mode)
    else:
        return None

    if 0 < img_w <= im.width and 0 < img_h <= im.height:
        im = im.crop((0, 0, img_w, img_h))
    return im


def _parse_vec(v, default: list[float]) -> list[float]:
    if isinstance(v, dict):
        v = v.get("value", default)
    if isinstance(v, str):
        try:
            parts = [float(x) for x in v.split()]
            return parts if parts else default
        except ValueError:
            return default
    if isinstance(v, (list, tuple)):
        try:
            return [float(x) for x in v]
        except (TypeError, ValueError):
            return default
    return default


def _parse_bool(v, default: bool = True) -> bool:
    if isinstance(v, dict):
        v = v.get("value", default)
    return v if isinstance(v, bool) else default


def _parse_float(v, default: float = 1.0) -> float:
    if isinstance(v, dict):
        v = v.get("value", default)
    try:
        return float(v)
    except (TypeError, ValueError):
        return default


def _composite_scene_json(read_entry, liblz4):
    """Composite visible image layers from scene.json onto its orthogonal canvas."""
    from PIL import Image

    sc_raw = read_entry("scene.json")
    if not sc_raw:
        return None
    sc = json.loads(sc_raw.decode("utf-8", "ignore"))
    ortho = (sc.get("general") or {}).get("orthogonalprojection") or {}
    cw = int(ortho.get("width") or 0)
    ch = int(ortho.get("height") or 0)
    if cw < 640 or ch < 360 or cw > 16384 or ch > 16384:
        return None

    # Downscale working canvas early if authored above 2560px wide so compositing stays fast
    work_scale = min(1.0, 2560.0 / cw)
    ww = max(1, int(round(cw * work_scale)))
    wh = max(1, int(round(ch * work_scale)))
    canvas = Image.new("RGBA", (ww, wh), (0, 0, 0, 0))
    layers_drawn = 0

    for obj in sc.get("objects") or []:
        if not isinstance(obj, dict):
            continue
        img_ref = obj.get("image")
        if not img_ref or not _parse_bool(obj.get("visible", True), True):
            continue
        if obj.get("parent") is not None:
            continue
        size = _parse_vec(obj.get("size"), [0.0, 0.0])
        if len(size) < 2 or size[0] < 32 or size[1] < 32:
            continue

        m_raw = read_entry(img_ref)
        if not m_raw:
            continue
        try:
            model = json.loads(m_raw.decode("utf-8", "ignore"))
        except Exception:
            continue
        mat_ref = model.get("material")
        if not mat_ref:
            continue
        mat_raw = read_entry(mat_ref)
        if not mat_raw:
            continue
        try:
            mat = json.loads(mat_raw.decode("utf-8", "ignore"))
        except Exception:
            continue
        passes = mat.get("passes") or []
        if not passes or not isinstance(passes[0], dict):
            continue
        blending = str(passes[0].get("blending", "normal")).lower()
        if blending not in ("normal", "translucent", ""):
            continue
        tex_list = passes[0].get("textures") or []
        if not tex_list or not isinstance(tex_list[0], str):
            continue
        tex_ref = "materials/" + tex_list[0].replace("\\", "/").lstrip("/")
        if not tex_ref.lower().endswith(".tex"):
            tex_ref += ".tex"
        if any(w in tex_ref.lower() for w in SCENE_SKIP_WORDS):
            continue
        t_raw = read_entry(tex_ref)
        if not t_raw:
            continue
        try:
            im = _decode_we_tex(t_raw, liblz4, allow_small=True)
        except Exception:
            continue
        if im is None:
            continue
        im = im.convert("RGBA")

        scale = _parse_vec(obj.get("scale"), [1.0, 1.0, 1.0])
        origin = _parse_vec(obj.get("origin"), [cw / 2.0, ch / 2.0, 0.0])
        alpha = _parse_float(obj.get("alpha"), 1.0)
        if alpha <= 0.01:
            continue

        sx = scale[0] if len(scale) >= 1 else 1.0
        sy = scale[1] if len(scale) >= 2 else 1.0
        if sx < 0:
            im = im.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
        if sy < 0:
            im = im.transpose(Image.Transpose.FLIP_TOP_BOTTOM)

        tw = max(1, int(round(size[0] * abs(sx) * work_scale)))
        th = max(1, int(round(size[1] * abs(sy) * work_scale)))
        if tw > ww * 3 or th > wh * 3:
            continue
        if im.size != (tw, th):
            im = im.resize((tw, th), Image.Resampling.LANCZOS)
        if alpha < 0.999:
            a = im.getchannel("A").point(lambda p: int(p * alpha))
            im.putalpha(a)

        cx = origin[0] * work_scale
        cy = (ch - origin[1]) * work_scale
        paste_x = int(round(cx - tw / 2.0))
        paste_y = int(round(cy - th / 2.0))

        layer = Image.new("RGBA", (ww, wh), (0, 0, 0, 0))
        layer.paste(im, (paste_x, paste_y))
        canvas = Image.alpha_composite(canvas, layer)
        layers_drawn += 1

    if layers_drawn == 0:
        return None

    # Require the composited canvas to be mostly filled (skip purely procedural/empty scenes)
    alpha_bytes = canvas.getchannel("A").resize((64, 64)).tobytes()
    filled_frac = sum(1 for b in alpha_bytes if b >= 200) / len(alpha_bytes)
    if filled_frac < 0.75:
        return None

    bg = Image.new("RGBA", (ww, wh), (0, 0, 0, 255))
    return Image.alpha_composite(bg, canvas).convert("RGB")


def extract_scene_background(pkg_path: Path, dst_path: Path) -> Path | None:
    """Extract & composite full-resolution wallpaper artwork from a Wallpaper Engine scene.pkg."""
    from PIL import Image

    if not pkg_path.is_file() or pkg_path.suffix.lower() != ".pkg":
        return None

    liblz4 = _get_liblz4()
    best_img = None
    try:
        with open(pkg_path, "rb") as f:
            vlen = struct.unpack("<I", f.read(4))[0]
            if not f.read(vlen).decode("utf-8", "ignore").startswith("PKGV"):
                return None
            cnt = struct.unpack("<I", f.read(4))[0]
            if cnt > 100_000:
                return None
            entries = []
            entry_map: dict[str, tuple[int, int]] = {}
            for _ in range(cnt):
                nlen = struct.unpack("<I", f.read(4))[0]
                name = f.read(nlen).decode("utf-8", "ignore")
                off, sz = struct.unpack("<II", f.read(8))
                entries.append((name, off, sz))
                entry_map[name.replace("\\", "/").lower().lstrip("/")] = (off, sz)
            base = f.tell()

            def read_entry(rel: str) -> bytes | None:
                key = rel.replace("\\", "/").lower().lstrip("/")
                hit = entry_map.get(key)
                if not hit:
                    return None
                f.seek(base + hit[0])
                return f.read(hit[1])

            # 1. Preferred: full multi-layer composite from scene.json (preserves eyes/hair/etc.)
            try:
                best_img = _composite_scene_json(read_entry, liblz4)
            except Exception as exc:
                log(f"scene.json composite skipped for {pkg_path.name}: {exc}")

            # 2. Fallback: largest opaque full-canvas .tex inside scene.pkg
            if best_img is None:
                texes = [
                    e for e in entries
                    if e[0].lower().endswith(".tex")
                    and e[2] >= 30_000
                    and not any(w in e[0].lower() for w in SCENE_SKIP_WORDS)
                ]
                texes.sort(key=lambda x: -x[2])

                best_score = -1.0
                for _name, off, sz in texes[:8]:
                    f.seek(base + off)
                    raw = f.read(sz)
                    try:
                        im = _decode_we_tex(raw, liblz4)
                        if im is None:
                            continue
                        if "A" in im.getbands():
                            alpha_bytes = im.getchannel("A").resize((64, 64)).tobytes()
                            opaque_frac = sum(1 for b in alpha_bytes if b >= 240) / len(alpha_bytes)
                            if opaque_frac < 0.90:
                                continue
                        w, h = im.size
                        ratio = w / max(1, h)
                        score = w * h * (1.3 if ratio >= 1.25 else 1.0)
                        if score > best_score:
                            best_score = score
                            best_img = im
                    except Exception:
                        continue
    except Exception as exc:
        log(f"scene.pkg parse failed for {pkg_path}: {exc}")
        return None

    if best_img is None:
        return None

    w, h = best_img.size
    if w > 2560:
        nh = max(1, int(round(h * (2560 / w))))
        best_img = best_img.resize((2560, nh), Image.Resampling.LANCZOS)

    dst_path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_jpg = tempfile.mkstemp(dir=str(dst_path.parent), prefix=".ww-clean.", suffix=".jpg")
    os.close(fd)
    try:
        best_img.convert("RGB").save(tmp_jpg, "JPEG", quality=93, optimize=True)
        os.chmod(tmp_jpg, 0o644)
        os.replace(tmp_jpg, dst_path)
    except BaseException:
        try:
            os.unlink(tmp_jpg)
        except OSError:
            pass
        raise
    return dst_path


def save_clean_image(src_path: Path, dst_path: Path, min_dim: int = 0) -> Path | None:
    """Save an unbadged clean JPEG copy from an image or video file."""
    from PIL import Image

    dst_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_frame: Path | None = None
    open_path = src_path

    if src_path.suffix.lower() in VIDEO_EXTS:
        fd, tmp_str = tempfile.mkstemp(suffix=".png", prefix="ww-vframe-")
        os.close(fd)
        tmp_frame = Path(tmp_str)
        # Seek 1s in to skip black fade-ins; fall back to frame 0 for ultra-short loops
        r = subprocess.run(
            ["ffmpeg", "-y", "-v", "error", "-ss", "1", "-i", str(src_path), "-frames:v", "1", str(tmp_frame)],
            capture_output=True,
        )
        if r.returncode != 0 or not tmp_frame.is_file() or tmp_frame.stat().st_size == 0:
            r2 = subprocess.run(
                ["ffmpeg", "-y", "-v", "error", "-i", str(src_path), "-frames:v", "1", str(tmp_frame)],
                capture_output=True,
            )
            if r2.returncode != 0 or not tmp_frame.is_file() or tmp_frame.stat().st_size == 0:
                tmp_frame.unlink(missing_ok=True)
                return None
        open_path = tmp_frame

    try:
        with Image.open(open_path) as im:
            try:
                im.seek(0)
            except EOFError:
                pass
            im.load()
            w, h = im.size
            if min_dim > 0 and max(w, h) < min_dim:
                return None
            rgb = im.convert("RGB")
            if w > 2560:
                nh = max(1, int(round(h * (2560 / w))))
                rgb = rgb.resize((2560, nh), Image.Resampling.LANCZOS)
    except Exception:
        return None
    finally:
        if tmp_frame and tmp_frame.exists():
            tmp_frame.unlink(missing_ok=True)

    fd, tmp_jpg = tempfile.mkstemp(dir=str(dst_path.parent), prefix=".ww-clean.", suffix=".jpg")
    os.close(fd)
    try:
        rgb.save(tmp_jpg, "JPEG", quality=93, optimize=True)
        os.chmod(tmp_jpg, 0o644)
        os.replace(tmp_jpg, dst_path)
    except BaseException:
        try:
            os.unlink(tmp_jpg)
        except OSError:
            pass
        raise
    return dst_path


def prepare_sddm_media(entry: dict) -> tuple[dict, Path | None]:
    """Prepare clean SDDM/Lockscreen media (video / extracted scene / preview / solid fallback).
    Returns (sddm_meta_dict, best_source_image_for_live_card)."""
    wp_type = entry["type"]
    resource: Path | None = entry["resource"]
    preview: Path | None = entry["preview"]
    image_fallback: Path | None = entry["image_fallback"]

    # 1. Video wallpaper -> Live looping video + full-res extracted poster frame
    if wp_type == "video" and resource and resource.suffix.lower() in VIDEO_EXTS:
        poster = save_clean_image(resource, CLEAN_WALLPAPER_PATH)
        if poster is None and preview:
            poster = save_clean_image(preview, CLEAN_WALLPAPER_PATH)
        meta = {
            "type": "video",
            "video": str(resource),
            "image": str(poster) if poster else "",
        }
        return meta, (poster or preview)

    # 2. Scene wallpaper -> Extract full-res opaque background from scene.pkg
    if wp_type == "scene" and resource and resource.suffix.lower() == ".pkg":
        extracted = extract_scene_background(resource, CLEAN_WALLPAPER_PATH)
        if extracted is not None:
            return {"type": "image", "image": str(extracted)}, extracted
        # Fallback to crisp unbadged preview (>= 480px), else vibrant solid fill
        if preview:
            clean_prev = save_clean_image(preview, CLEAN_WALLPAPER_PATH, min_dim=480)
            if clean_prev is not None:
                return {"type": "image", "image": str(clean_prev)}, clean_prev
        return {"type": "solid"}, preview

    # 3. Static image wallpaper inside Waywallen
    if wp_type == "image" and image_fallback:
        clean_img = save_clean_image(image_fallback, CLEAN_WALLPAPER_PATH)
        if clean_img is not None:
            return {"type": "image", "image": str(clean_img)}, clean_img

    # 4. Web / glTF / other -> Crisp unbadged preview (>= 480px), else solid fill
    if preview:
        clean_prev = save_clean_image(preview, CLEAN_WALLPAPER_PATH, min_dim=480)
        if clean_prev is not None:
            return {"type": "image", "image": str(clean_prev)}, clean_prev

    return {"type": "solid"}, (preview or image_fallback)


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

    entry = lookup_wallpaper_entry(wid)
    if entry is None:
        log(f"No DB entry found for id={wid}")
        return False

    title = entry["title"]
    fallback_img = entry["preview"] or entry["image_fallback"]
    if fallback_img is None and entry["type"] != "scene" and entry["type"] != "video":
        log(f"No usable preview/image found for id={wid} ({title})")
        return False

    last = load_last_sync()
    sig_path = str(entry["resource"] or fallback_img or "")
    changed = (
        last.get("wallpaper_id") != wid
        or last.get("image_path") != sig_path
        or not LIVE_CARD_PATH.is_file()
        or not SDDM_META_FILE.is_file()
    )

    if not force and not changed:
        return False

    # Prepare clean SDDM/Lockscreen media (video / extracted scene / preview / solid fallback)
    sddm_meta, card_src = prepare_sddm_media(entry)
    atomic_write_text(SDDM_META_FILE, json.dumps(sddm_meta) + "\n")
    if sddm_meta.get("type") == "solid" and CLEAN_WALLPAPER_PATH.exists():
        CLEAN_WALLPAPER_PATH.unlink(missing_ok=True)

    card_image = card_src or fallback_img
    if card_image is None:
        log(f"No usable card artwork found for id={wid} ({title})")
        return False

    # Always keep the Live card thumbnail fresh
    try:
        generate_live_card(card_image, LIVE_CARD_PATH, title=title)
    except Exception as exc:
        log(f"Failed to generate {LIVE_CARD_PATH}: {exc}")
        return False

    # If the user actively chose a new live wallpaper in Waywallen UI, ensure Live mode is active
    if from_waywallen_event and (last.get("wallpaper_id") != wid or last.get("image_path") != sig_path):
        if get_mode() != "live":
            log("New wallpaper chosen in Waywallen UI -> switching back to Live mode")
            set_mode("live")
            set_caelestia_background_enabled(False)
            ensure_waywallen_running()

    # In static mode (without an explicit Waywallen wallpaper change), only refresh the card thumbnail
    if get_mode() == "static" and not force:
        save_last_sync(wid, sig_path)
        return False

    log(f"Syncing Caelestia theme from {source}: '{title}' (id={wid}, sddm={sddm_meta.get('type')}) -> {LIVE_CARD_PATH}")
    if not apply_caelestia_theme_from_live_card():
        return False

    save_last_sync(wid, sig_path)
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


def _load_steam_subscription_times() -> dict[str, int]:
    """Read exact per-user Steam Workshop subscription timestamps (`time_subscribed`)
    from ~/.local/share/Steam/userdata/*/ugc/431960_subscriptions.vdf, falling back
    to appworkshop_431960.acf `timeupdated` only for items missing from the VDF."""
    times_sec: dict[str, int] = {}

    # 1. Exact personal subscription timestamps from Steam userdata VDF
    userdata_root = Path.home() / ".local/share/Steam/userdata"
    if userdata_root.is_dir():
        for vdf in sorted(userdata_root.glob("*/ugc/431960_subscriptions.vdf")):
            try:
                text = vdf.read_text(encoding="utf-8", errors="ignore")
            except OSError:
                continue
            for wid, ts_str in re.findall(
                r'"publishedfileid"\s+"(\d+)"\s+"time_subscribed"\s+"(\d+)"',
                text,
            ):
                ts = int(ts_str)
                if ts > 0 and ts > times_sec.get(wid, 0):
                    times_sec[wid] = ts

    # 2. Fallback to appworkshop_431960.acf timeupdated only if absent from subscriptions VDF
    acf = Path.home() / ".local/share/Steam/steamapps/workshop/appworkshop_431960.acf"
    if acf.is_file():
        try:
            text = acf.read_text(encoding="utf-8", errors="ignore")
            m_block = re.search(r'"WorkshopItemsInstalled"\s*\{(.*?)\n\t\}', text, re.S)
            if m_block:
                for wid, body in re.findall(r'"(\d+)"\s*\{([^}]*)\}', m_block.group(1)):
                    if wid in times_sec:
                        continue
                    mt = re.search(r'"timeupdated"\s+"(\d+)"', body)
                    if mt and int(mt.group(1)) > 0:
                        times_sec[wid] = int(mt.group(1))
        except OSError:
            pass

    return times_sec


def _set_item_mtime(p: Path, ts: int) -> None:
    targets: list[Path] = []
    if p.exists():
        targets.append(p)
        if p.is_file():
            targets.append(p.parent)
            pj = p.parent / "project.json"
            if pj.exists():
                targets.append(pj)
        elif p.is_dir():
            pj = p / "project.json"
            if pj.exists():
                targets.append(pj)
    for t in targets:
        try:
            os.utime(t, (ts, ts))
        except OSError:
            pass


def backfill_dates() -> int:
    """Backfill Waywallen item.added_at, item.file_mtime_ns, and on-disk mtimes
    from Steam's real `time_subscribed` (431960_subscriptions.vdf) and push built-in
    stock defaultprojects to a fixed older baseline so Waywallen's 'Last modified'
    sort matches Wallpaper Engine's exact Subscription Date order."""
    if not DB_FILE.is_file():
        log("Waywallen DB not found; nothing to backfill.")
        return 1
    times_sec = _load_steam_subscription_times()
    if not times_sec:
        log("No Steam Workshop subscription timestamps found; nothing to backfill.")
        return 1

    # Stock Wallpaper Engine built-in presets sit below user subscriptions (2016-01-01)
    STOCK_BASELINE_TS = 1451606400

    conn = sqlite3.connect(DB_FILE, timeout=5.0)
    cur = conn.cursor()
    rows = cur.execute(
        """
        SELECT i.id, i.external_id, i.path, l.path
        FROM item i
        LEFT JOIN library l ON i.library_id = l.id
        """
    ).fetchall()
    updated_workshop = 0
    updated_stock = 0
    for item_id, wid, rel_path, lib_path in rows:
        p = None
        if rel_path:
            cand = Path(rel_path)
            if not cand.is_absolute() and lib_path:
                cand = Path(lib_path) / cand
            p = cand

        if wid:
            ts = times_sec.get(str(wid))
            if not ts:
                continue
            cur.execute(
                "UPDATE item SET added_at = ?, file_mtime_ns = ? WHERE id = ?",
                (ts * 1000, ts * 1_000_000_000, item_id),
            )
            updated_workshop += cur.rowcount
            if p is not None:
                _set_item_mtime(p, ts)
        elif rel_path and "defaultprojects/" in str(rel_path):
            cur.execute(
                "UPDATE item SET added_at = ?, file_mtime_ns = ? WHERE id = ?",
                (STOCK_BASELINE_TS * 1000, STOCK_BASELINE_TS * 1_000_000_000, item_id),
            )
            updated_stock += cur.rowcount
            if p is not None:
                _set_item_mtime(p, STOCK_BASELINE_TS)
    conn.commit()
    conn.close()
    log(
        f"Synced Steam subscription dates for {updated_workshop} Workshop items "
        f"(and ordered {updated_stock} stock presets to baseline)."
    )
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
        # On boot, wait briefly for waywallen-layer-shell IPC to register monitors so we pick the real primary display
        for _ in range(16):
            if get_displays():
                break
            time.sleep(0.25)
        sync_once(force=False, from_waywallen_event=False)

    # Keep Steam Workshop subscription dates synced into Waywallen's Last modified order
    try:
        backfill_dates()
    except Exception as exc:
        log(f"Initial subscription date sync skipped: {exc}")

    libc = ctypes.CDLL("libc.so.6", use_errno=True)
    fd = libc.inotify_init1(IN_CLOEXEC)
    if fd < 0:
        raise OSError(ctypes.get_errno(), "inotify_init1 failed")

    wd_config = libc.inotify_add_watch(
        fd,
        str(CONFIG_DIR).encode("utf-8"),
        IN_CLOSE_WRITE | IN_MOVED_TO | IN_CREATE,
    )
    if wd_config < 0:
        os.close(fd)
        raise OSError(ctypes.get_errno(), "inotify_add_watch failed")

    # Also watch Steam userdata/*/ugc so newly subscribed wallpapers auto-sync their dates
    ugc_wds: set[int] = set()
    userdata_root = Path.home() / ".local/share/Steam/userdata"
    if userdata_root.is_dir():
        for ugc_dir in userdata_root.glob("*/ugc"):
            if ugc_dir.is_dir():
                uwd = libc.inotify_add_watch(
                    fd,
                    str(ugc_dir).encode("utf-8"),
                    IN_CLOSE_WRITE | IN_MOVED_TO | IN_CREATE,
                )
                if uwd >= 0:
                    ugc_wds.add(uwd)

    log(f"Watching {CONFIG_DIR} (+ {len(ugc_wds)} Steam UGC dir(s)) via kernel inotify (mode={get_mode()})")
    header_size = struct.calcsize("iIII")

    try:
        while True:
            ready, _, _ = select.select([fd], [], [], 60.0)
            if not ready:
                continue

            triggered_config = False
            triggered_subs = False
            buf = os.read(fd, 4096)
            offset = 0
            while offset + header_size <= len(buf):
                ev_wd, _mask, _cookie, name_len = struct.unpack_from("iIII", buf, offset)
                offset += header_size
                name = buf[offset : offset + name_len].rstrip(b"\x00").decode("utf-8", "ignore")
                offset += name_len
                if ev_wd == wd_config and name == "config.toml":
                    triggered_config = True
                elif ev_wd in ugc_wds and name == "431960_subscriptions.vdf":
                    triggered_subs = True

            if triggered_config or triggered_subs:
                time.sleep(0.35)
                while select.select([fd], [], [], 0.05)[0]:
                    os.read(fd, 4096)
                if triggered_config:
                    sync_once(force=False, from_waywallen_event=True)
                if triggered_subs:
                    time.sleep(2.0)
                    try:
                        backfill_dates()
                    except Exception as exc:
                        log(f"Subscription date sync error: {exc}")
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
