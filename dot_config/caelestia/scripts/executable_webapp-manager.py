#!/usr/bin/env python3
"""Caelestia Web App Manager backend.

Handles:
- Installed Chromium/Firefox browser detection
- Auto-icon resolution (dashboardicons.com match -> website favicon/apple-touch-icon)
- Cached dashboardicons.com catalog search (2,000+ icons)
- Installing & removing ~/.local/share/applications/WebApp-*.desktop entries
"""

from __future__ import annotations

import configparser
import html.parser
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

APPS_DIR = Path.home() / ".local" / "share" / "applications"
ICONS_DIR = APPS_DIR / "icons"
PROFILES_DIR = Path.home() / ".local" / "share" / "caelestia-webapps" / "profiles"
CACHE_DIR = Path.home() / ".cache" / "caelestia"
METADATA_CACHE = CACHE_DIR / "dashboard-icons-metadata.json"

METADATA_URL = "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/metadata.json"
PNG_CDN_FMT = "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/{slug}.png"
SVG_CDN_FMT = "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/{slug}.svg"

USER_AGENT = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36"

BROWSERS = [
    {"id": "chromium", "name": "Chromium", "bin": "chromium", "chromium": True},
    {"id": "brave", "name": "Brave", "bin": "brave", "chromium": True},
    {"id": "chrome", "name": "Google Chrome", "bin": "google-chrome-stable", "chromium": True},
    {"id": "vivaldi", "name": "Vivaldi", "bin": "vivaldi", "chromium": True},
    {"id": "edge", "name": "Edge", "bin": "microsoft-edge-stable", "chromium": True},
    {"id": "firefox", "name": "Firefox", "bin": "firefox", "chromium": False},
]

FEATURED_SLUGS = [
    "youtube", "gmail", "google-calendar", "google-drive", "google-gemini",
    "chatgpt", "claude", "github", "discord", "spotify", "netflix", "twitch",
    "jellyfin", "plex", "home-assistant", "pi-hole", "notion", "figma",
    "reddit", "whatsapp", "telegram", "slack", "microsoft-teams", "outlook",
]


def norm_slug(text: str) -> str:
    s = text.strip().lower()
    s = re.sub(r"[^a-z0-9]+", "-", s).strip("-")
    return s


def normalize_url(raw: str) -> str:
    url = raw.strip()
    if not url:
        return ""
    if not re.match(r"^[a-zA-Z][a-zA-Z0-9+.-]*://", url):
        # Use http:// for local IPs/localhost, https:// otherwise
        host = url.split("/")[0].split(":")[0]
        if host in ("localhost", "127.0.0.1") or re.match(r"^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)", host):
            url = "http://" + url
        else:
            url = "https://" + url
    return url


def http_get(url: str, timeout: float = 5.0, max_bytes: int = 4 * 1024 * 1024) -> tuple[bytes, str]:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        ctype = resp.headers.get("Content-Type", "")
        data = resp.read(max_bytes)
        return data, ctype


def load_metadata(force: bool = False) -> dict:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    if not force and METADATA_CACHE.is_file():
        age = time.time() - METADATA_CACHE.stat().st_mtime
        if age < 86400:
            try:
                return json.loads(METADATA_CACHE.read_text(encoding="utf-8"))
            except Exception:
                pass
    try:
        data, _ = http_get(METADATA_URL, timeout=8.0, max_bytes=12 * 1024 * 1024)
        parsed = json.loads(data.decode("utf-8"))
        if isinstance(parsed, dict) and parsed:
            METADATA_CACHE.write_text(json.dumps(parsed), encoding="utf-8")
            return parsed
    except Exception:
        if METADATA_CACHE.is_file():
            try:
                return json.loads(METADATA_CACHE.read_text(encoding="utf-8"))
            except Exception:
                pass
    return {}


def icon_png_url(slug: str) -> str:
    return PNG_CDN_FMT.format(slug=urllib.parse.quote(slug))


def nice_label(slug: str) -> str:
    return " ".join(w.capitalize() if not w.isupper() else w for w in slug.split("-"))


def cmd_browsers() -> dict:
    found = [b for b in BROWSERS if shutil.which(b["bin"])]
    return {"browsers": found}


def cmd_search_icons(query: str, limit: int = 48) -> dict:
    meta = load_metadata()
    q = query.strip().lower()
    q_slug = norm_slug(q)

    if not q:
        items = []
        for slug in FEATURED_SLUGS:
            if slug in meta:
                items.append({
                    "slug": slug,
                    "label": nice_label(slug),
                    "url": icon_png_url(slug),
                    "categories": meta[slug].get("categories", []),
                })
        # Fill up to limit if needed
        if len(items) < limit:
            seen = {i["slug"] for i in items}
            for slug in sorted(meta.keys()):
                if slug in seen:
                    continue
                items.append({
                    "slug": slug,
                    "label": nice_label(slug),
                    "url": icon_png_url(slug),
                    "categories": meta[slug].get("categories", []),
                })
                if len(items) >= limit:
                    break
        return {"icons": items, "total": len(meta)}

    scored = []
    for slug, info in meta.items():
        aliases = [a.lower() for a in (info.get("aliases") or [])]
        cats = [c.lower() for c in (info.get("categories") or [])]
        score = 0
        if slug == q_slug or slug == q or q in aliases:
            score = 1000
        elif slug.startswith(q_slug) or any(a.startswith(q) for a in aliases):
            score = 800 - min(200, len(slug))
        elif q_slug and q_slug in slug:
            score = 600 - slug.find(q_slug)
        elif any(q in a for a in aliases):
            score = 520
        elif any(q in c for c in cats):
            score = 300
        if score > 0:
            scored.append((score, slug, info))

    scored.sort(key=lambda x: (-x[0], x[1]))
    items = [
        {
            "slug": slug,
            "label": nice_label(slug),
            "url": icon_png_url(slug),
            "categories": info.get("categories", []),
        }
        for _, slug, info in scored[:limit]
    ]
    return {"icons": items, "total": len(meta)}


class IconLinkParser(html.parser.HTMLParser):
    def __init__(self) -> None:
        super().__init__()
        self.links: list[tuple[int, str]] = []
        self.manifest: str = ""

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag.lower() != "link":
            return
        ad = {k.lower(): (v or "") for k, v in attrs}
        rel = ad.get("rel", "").lower()
        href = ad.get("href", "").strip()
        if not href:
            return
        if "manifest" in rel and not self.manifest:
            self.manifest = href
            return
        if "icon" not in rel:
            return
        priority = 10
        if "apple-touch-icon" in rel:
            priority = 90
        elif "mask-icon" in rel:
            priority = 20
        sizes = ad.get("sizes", "")
        m = re.search(r"(\d+)x(\d+)", sizes)
        if m:
            sz = int(m.group(1))
            if sz >= 180:
                priority += 50
            elif sz >= 96:
                priority += 35
            elif sz >= 48:
                priority += 20
        if href.lower().endswith(".svg"):
            priority += 25
        elif href.lower().endswith(".png"):
            priority += 15
        self.links.append((priority, href))


def is_valid_image_bytes(data: bytes, ctype: str) -> bool:
    if not data or len(data) < 32:
        return False
    ct = ctype.lower()
    if "text/html" in ct or "application/json" in ct:
        return False
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return True
    if data[:3] == b"\xff\xd8\xff":
        return True
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return True
    if data[:4] in (b"\x00\x00\x01\x00", b"\x00\x00\x02\x00"):
        return True
    head = data[:512].lstrip().lower()
    if b"<svg" in head:
        return True
    return "image/" in ct


def fetch_site_icon_url(url: str) -> str:
    parsed = urllib.parse.urlparse(url)
    if not parsed.scheme or not parsed.netloc:
        return ""
    origin = f"{parsed.scheme}://{parsed.netloc}"

    candidates: list[tuple[int, str]] = []
    try:
        raw_html, ctype = http_get(url, timeout=3.5, max_bytes=256 * 1024)
        if "html" in ctype.lower() or b"<html" in raw_html[:1024].lower():
            parser = IconLinkParser()
            parser.feed(raw_html.decode("utf-8", errors="ignore"))
            for prio, href in parser.links:
                candidates.append((prio, urllib.parse.urljoin(url, href)))
            if parser.manifest:
                try:
                    m_url = urllib.parse.urljoin(url, parser.manifest)
                    m_raw, _ = http_get(m_url, timeout=2.5, max_bytes=128 * 1024)
                    m_json = json.loads(m_raw.decode("utf-8", errors="ignore"))
                    for ic in (m_json.get("icons") or []):
                        src = (ic.get("src") or "").strip()
                        if not src:
                            continue
                        prio = 75
                        sz_m = re.search(r"(\d+)", str(ic.get("sizes", "")))
                        if sz_m:
                            sz = int(sz_m.group(1))
                            prio += min(80, sz // 4)
                        candidates.append((prio, urllib.parse.urljoin(m_url, src)))
                except Exception:
                    pass
    except Exception:
        pass

    candidates.append((5, f"{origin}/apple-touch-icon.png"))
    candidates.append((1, f"{origin}/favicon.ico"))
    candidates.sort(key=lambda x: -x[0])

    seen = set()
    for _, cand in candidates[:8]:
        if cand in seen or cand.startswith("data:"):
            continue
        seen.add(cand)
        try:
            data, ctype = http_get(cand, timeout=2.5, max_bytes=1024 * 1024)
            if is_valid_image_bytes(data, ctype):
                return cand
        except Exception:
            continue
    return ""


def match_dashboard_icon(name: str, url: str, meta: dict) -> str:
    candidates: list[str] = []
    if name:
        n = norm_slug(name)
        if n:
            candidates.append(n)
            candidates.append(n.replace("-", ""))
    if url:
        parsed = urllib.parse.urlparse(normalize_url(url))
        host = (parsed.hostname or "").lower()
        if host and not re.match(r"^\d+\.\d+\.\d+\.\d+$", host) and host != "localhost":
            parts = [p for p in host.split(".") if p not in ("www", "app", "web", "m", "my", "mail", "play", "music", "open")]
            if len(parts) >= 2:
                stem = parts[-2]
                candidates.append(norm_slug(stem))
                if len(parts) >= 3:
                    candidates.append(norm_slug(f"{parts[-3]}-{stem}"))
                    candidates.append(norm_slug(parts[-3]))

    # Exact slug match first
    for c in candidates:
        if c and c in meta:
            return c

    # Exact alias match second
    alias_map: dict[str, str] = {}
    for slug, info in meta.items():
        for al in (info.get("aliases") or []):
            ns = norm_slug(al)
            if ns and ns not in alias_map:
                alias_map[ns] = slug
    for c in candidates:
        if c and c in alias_map:
            return alias_map[c]

    return ""


def cmd_resolve_icon(name: str, raw_url: str) -> dict:
    url = normalize_url(raw_url) if raw_url.strip() else ""
    meta = load_metadata()

    slug = match_dashboard_icon(name, url, meta)
    if slug:
        return {
            "found": True,
            "source": "dashboardicons",
            "slug": slug,
            "label": nice_label(slug),
            "icon_url": icon_png_url(slug),
        }

    if url:
        site_icon = fetch_site_icon_url(url)
        if site_icon:
            return {
                "found": True,
                "source": "website",
                "slug": "",
                "label": "Website icon",
                "icon_url": site_icon,
            }

    return {"found": False, "source": "none", "slug": "", "label": "", "icon_url": ""}


def save_icon_asset(icon_source: str, slug: str) -> str:
    ICONS_DIR.mkdir(parents=True, exist_ok=True)
    src = icon_source.strip()
    if not src:
        return "applications-internet"

    local_path = Path(src).expanduser()
    if local_path.is_file():
        ext = local_path.suffix.lower() or ".png"
        dest = ICONS_DIR / f"webapp-{slug}{ext}"
        shutil.copy2(local_path, dest)
        return str(dest)

    data, ctype = http_get(src, timeout=10.0, max_bytes=6 * 1024 * 1024)
    head = data[:512].lstrip().lower()
    if b"<svg" in head or "svg" in ctype.lower() or src.lower().endswith(".svg"):
        dest = ICONS_DIR / f"webapp-{slug}.svg"
        dest.write_bytes(data)
        return str(dest)

    dest = ICONS_DIR / f"webapp-{slug}.png"
    try:
        from io import BytesIO
        from PIL import Image

        img = Image.open(BytesIO(data))
        img = img.convert("RGBA")
        if max(img.size) > 512:
            img.thumbnail((512, 512), Image.Resampling.LANCZOS)
        img.save(dest, format="PNG")
        return str(dest)
    except Exception:
        # Raw PNG fallback if Pillow couldn't decode
        if data[:8] == b"\x89PNG\r\n\x1a\n":
            dest.write_bytes(data)
            return str(dest)
        raise RuntimeError("Could not decode downloaded icon image")


def cmd_install(payload_json: str) -> dict:
    payload = json.loads(payload_json)
    name = (payload.get("name") or "").strip()
    raw_url = (payload.get("url") or "").strip()
    browser_id = (payload.get("browser") or "chromium").strip()
    icon_source = (payload.get("icon_url") or "").strip()
    isolated = bool(payload.get("isolated", False))
    existing_desktop_str = (payload.get("existing_desktop_path") or "").strip()

    if not name:
        return {"ok": False, "error": "App name is required"}
    url = normalize_url(raw_url)
    if not url:
        return {"ok": False, "error": "URL is required"}

    browser = next((b for b in BROWSERS if b["id"] == browser_id and shutil.which(b["bin"])), None)
    if not browser:
        browser = next((b for b in BROWSERS if shutil.which(b["bin"])), None)
    if not browser:
        return {"ok": False, "error": "No supported browser found"}

    APPS_DIR.mkdir(parents=True, exist_ok=True)
    existing_path: Path | None = None
    existing_profile_dir = ""
    existing_icon = ""
    existing_wm_class = ""

    if existing_desktop_str:
        cand = Path(existing_desktop_str).resolve()
        if cand.parent == APPS_DIR.resolve() and cand.suffix == ".desktop" and cand.is_file():
            existing_path = cand
            try:
                cp = configparser.RawConfigParser(interpolation=None)
                cp.read_string(cand.read_text(encoding="utf-8", errors="ignore"))
                sec = cp["Desktop Entry"]
                existing_icon = sec.get("Icon", "")
                existing_wm_class = sec.get("StartupWMClass", "")
                m = re.search(r'--user-data-dir="?([^"\s]+)"?', sec.get("Exec", ""))
                if m:
                    existing_profile_dir = m.group(1)
            except Exception:
                pass

    slug = norm_slug(name) or "webapp"
    if existing_path:
        desktop_path = existing_path
        wm_class = existing_wm_class or existing_path.stem
    else:
        wm_class = f"WebApp-{slug}"
        desktop_path = APPS_DIR / f"{wm_class}.desktop"

    icon_path = "applications-internet"
    if icon_source:
        if existing_path and icon_source == existing_icon:
            icon_path = existing_icon
        else:
            try:
                icon_path = save_icon_asset(icon_source, slug)
            except Exception as exc:
                return {"ok": False, "error": f"Failed to download icon: {exc}"}

    safe_url = url.replace('"', "%22")
    profile_arg = ""
    if browser["chromium"]:
        if isolated:
            if existing_profile_dir:
                pdir = Path(existing_profile_dir)
            else:
                pdir = PROFILES_DIR / slug
            pdir.mkdir(parents=True, exist_ok=True)
            profile_arg = f' --user-data-dir="{pdir}"'
        exec_line = f'{browser["bin"]} --app="{safe_url}" --class={wm_class} --name={wm_class}{profile_arg}'
    else:
        exec_line = f'{browser["bin"]} --new-window "{safe_url}"'

    desktop_content = "\n".join([
        "[Desktop Entry]",
        "Version=1.0",
        f"Name={name}",
        f"Comment=Web App ({urllib.parse.urlparse(url).netloc or url})",
        f"Exec={exec_line}",
        "Terminal=false",
        "Type=Application",
        f"Icon={icon_path}",
        "Categories=GTK;WebApps;",
        f"StartupWMClass={wm_class}",
        "StartupNotify=true",
        f"X-WebApp-Browser={browser['name']}",
        f"X-WebApp-URL={url}",
        f"X-WebApp-Isolated={'true' if isolated else 'false'}",
        "X-Caelestia-WebApp=true",
        "",
    ])
    desktop_path.write_text(desktop_content, encoding="utf-8")
    desktop_path.chmod(0o755)

    if shutil.which("update-desktop-database"):
        subprocess.run(["update-desktop-database", str(APPS_DIR)], check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    return {
        "ok": True,
        "edited": bool(existing_path),
        "name": name,
        "url": url,
        "desktop_path": str(desktop_path),
        "icon_path": icon_path,
    }


def detect_browser_id(exec_val: str, browser_name: str) -> str:
    low_exec = (exec_val or "").lower()
    low_name = (browser_name or "").lower()
    for b in BROWSERS:
        if b["bin"] in low_exec or b["name"].lower() == low_name or b["id"] == low_name:
            return b["id"]
    return BROWSERS[0]["id"]


def cmd_list() -> dict:
    items = []
    if not APPS_DIR.is_dir():
        return {"apps": items}

    for f in sorted(APPS_DIR.glob("*.desktop")):
        try:
            text = f.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        is_webapp = (
            f.name.startswith("WebApp-")
            or "X-Caelestia-WebApp=true" in text
            or "X-WebApp-URL=" in text
            or "Categories=GTK;WebApps;" in text
        )
        if not is_webapp:
            continue
        cp = configparser.RawConfigParser(interpolation=None)
        try:
            cp.read_string(text)
            sec = cp["Desktop Entry"]
        except Exception:
            continue
        name = sec.get("Name", f.stem)
        exec_val = sec.get("Exec", "")
        url = sec.get("X-WebApp-URL", "")
        if not url:
            m = re.search(r'--app="?([^"\s]+)"?', exec_val)
            if m:
                url = m.group(1)
        browser_name = sec.get("X-WebApp-Browser", "Browser")
        isolated_str = sec.get("X-WebApp-Isolated", "").strip().lower()
        isolated = isolated_str == "true" or ("--user-data-dir=" in exec_val)
        items.append({
            "desktop_path": str(f),
            "name": name,
            "url": url,
            "icon": sec.get("Icon", "applications-internet"),
            "browser": browser_name,
            "browser_id": detect_browser_id(exec_val, browser_name),
            "isolated": isolated,
            "exec": exec_val,
        })

    items.sort(key=lambda x: x["name"].lower())
    return {"apps": items}


def cmd_remove(desktop_path_str: str) -> dict:
    p = Path(desktop_path_str).resolve()
    apps_root = APPS_DIR.resolve()
    if p.parent != apps_root or p.suffix != ".desktop" or not p.is_file():
        return {"ok": False, "error": "Invalid web app desktop file"}

    icon_to_delete = None
    profile_to_delete = None
    try:
        text = p.read_text(encoding="utf-8", errors="ignore")
        cp = configparser.RawConfigParser(interpolation=None)
        cp.read_string(text)
        sec = cp["Desktop Entry"]
        icon_val = sec.get("Icon", "")
        if icon_val:
            ip = Path(icon_val).resolve()
            if ip.parent == ICONS_DIR.resolve() and ip.name.startswith("webapp-"):
                icon_to_delete = ip
        exec_val = sec.get("Exec", "")
        m = re.search(r'--user-data-dir="?([^"\s]+)"?', exec_val)
        if m:
            pp = Path(m.group(1)).resolve()
            if pp.parent == PROFILES_DIR.resolve():
                profile_to_delete = pp
    except Exception:
        pass

    p.unlink(missing_ok=True)
    if icon_to_delete and icon_to_delete.is_file():
        icon_to_delete.unlink(missing_ok=True)
    if profile_to_delete and profile_to_delete.is_dir():
        shutil.rmtree(profile_to_delete, ignore_errors=True)

    if shutil.which("update-desktop-database"):
        subprocess.run(["update-desktop-database", str(APPS_DIR)], check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    return {"ok": True}


def main() -> int:
    if len(sys.argv) < 2:
        print(json.dumps({"ok": False, "error": "Missing subcommand"}))
        return 2
    cmd = sys.argv[1]
    if cmd == "browsers":
        print(json.dumps(cmd_browsers()))
    elif cmd == "search-icons":
        q = sys.argv[2] if len(sys.argv) > 2 else ""
        print(json.dumps(cmd_search_icons(q)))
    elif cmd == "resolve-icon":
        name = sys.argv[2] if len(sys.argv) > 2 else ""
        url = sys.argv[3] if len(sys.argv) > 3 else ""
        print(json.dumps(cmd_resolve_icon(name, url)))
    elif cmd == "install":
        payload = sys.argv[2] if len(sys.argv) > 2 else "{}"
        print(json.dumps(cmd_install(payload)))
    elif cmd == "list":
        print(json.dumps(cmd_list()))
    elif cmd == "remove":
        path = sys.argv[2] if len(sys.argv) > 2 else ""
        print(json.dumps(cmd_remove(path)))
    else:
        print(json.dumps({"ok": False, "error": f"Unknown subcommand: {cmd}"}))
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
