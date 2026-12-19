#!/usr/bin/env python3
"""Caelestia Living 2D RGB Engine for OpenLinkHub + ASUS Aura (Desktop / sandalphon).

Streams a custom 2D spatially-mapped organic RGB effect driven by Caelestia's live
Material You color scheme (~/.local/state/caelestia/scheme.json) directly to:
  1. OpenLinkHub's OpenRGB Target Server (127.0.0.1:6743) for Corsair iCUE LINK
     fans, H150i LCD ring, and Vengeance DDR5 RAM.
  2. The ASUS ROG STRIX motherboard's USB AURA LED Controller (0b05:19af) over raw
     Linux /dev/hidraw — strictly isolated to that single USB PID so it NEVER
     touches Corsair USB/SMBus devices or runs an OpenRGB daemon.

- Maps every fan, the motherboard I/O shroud, the H150i LCD ring, and both Corsair
  Vengeance DDR5 RAM sticks onto their exact 2D physical coordinates in the case.
- Background layer: all richer colors in the scheme gently breathing & drifting.
- Active layer: wandering bioluminescent currents of the scheme's lightest color
  gliding organically across connected components with soft luminous trails.
- Toggling off cleanly stops streaming, disables OpenRGB integration via
  OpenLinkHub's REST API, and restores the motherboard's onboard Aura effect.
"""

from __future__ import annotations

import colorsys
import ctypes
import fcntl
import json
import math
import os
import random
import select
import signal
import socket
import struct
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

OPENLINKHUB_API = "http://127.0.0.1:27003"
OPENRGB_HOST = "127.0.0.1"
OPENRGB_PORT = 6743

SCHEME_PATH = Path.home() / ".local" / "state" / "caelestia" / "scheme.json"
STATE_DIR = Path.home() / ".local" / "state" / "caelestia"
STATE_FILE = STATE_DIR / "openlinkhub-rgb.json"
LOCK_FILE = STATE_DIR / "openlinkhub-rgb.lock"
PID_FILE = STATE_DIR / "openlinkhub-rgb.pid"

FPS = 30.0
CROSSFADE_SECONDS = 1.25

# Exact 2D physical case coordinates from iCUE Layout.png (0..1 left->right, 0..1 top->bottom)
# Keys are matched case-insensitively against OpenLinkHub channel labels.
LABEL_COORDS: dict[str, tuple[float, float, float]] = {
    # label -> (cx, cy, radius)
    "radiator fan 1": (0.28, 0.12, 0.085),
    "radiator fan 2": (0.50, 0.12, 0.085),
    "radiator fan 3": (0.72, 0.12, 0.085),
    "back fan 1":     (0.10, 0.44, 0.085),
    "lcd":            (0.35, 0.44, 0.055),
    "front fan 1":    (0.86, 0.30, 0.085),
    "front fan 2":    (0.86, 0.53, 0.085),
    "front fan 3":    (0.86, 0.76, 0.085),
    "bottom fan 1":   (0.28, 0.89, 0.085),
    "bottom fan 2":   (0.50, 0.89, 0.085),
}

RAM_COORDS: dict[str, tuple[float, float, float]] = {
    # serial suffix -> (x, y_top, y_bottom)
    "dimm-1": (0.48, 0.33, 0.55),
    "dimm-3": (0.53, 0.33, 0.55),
}

# ASUS ROG STRIX Z790-A GAMING WIFI II onboard LEDs (VRM / I/O shroud between Back Fan 1 and CPU LCD)
MOTHERBOARD_COORDS: list[tuple[float, float]] = [
    (0.21, 0.34),
    (0.21, 0.40),
    (0.21, 0.47),
    (0.21, 0.54),
]

# ASUS Aura USB Mainboard Controller constants (strictly isolated to 0b05:19af — never touches Corsair/SMBus)
ASUS_AURA_VID = "00000B05"
ASUS_AURA_PIDS = {"000019AF", "000018F3", "00001939", "00001A52"}
AURA_REPORT_ID = 0xEC
AURA_PACKET_SIZE = 65
AURA_CMD_EFFECT = 0x35
AURA_CMD_DIRECT = 0x40
AURA_CMD_FIRMWARE = 0x82
AURA_CMD_CONFIG = 0xB0
AURA_DIRECT_APPLY = 0x80
AURA_DIRECT_CH_MAINBOARD = 0x04
AURA_MODE_RAINBOW = 0x05
AURA_MODE_DIRECT = 0xFF

# OpenRGB SDK Packet IDs
PKT_REQUEST_CONTROLLER_COUNT = 0
PKT_REQUEST_CONTROLLER_DATA = 1
PKT_REQUEST_PROTOCOL_VERSION = 40
PKT_SET_CLIENT_NAME = 50
PKT_UPDATE_LEDS = 1050


def hex_to_rgb01(hex_str: str) -> tuple[float, float, float] | None:
    s = (hex_str or "").strip().lstrip("#")
    if len(s) != 6:
        return None
    try:
        return (
            int(s[0:2], 16) / 255.0,
            int(s[2:4], 16) / 255.0,
            int(s[4:6], 16) / 255.0,
        )
    except ValueError:
        return None


def luminance(c: tuple[float, float, float]) -> float:
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]


def tune_for_led(
    c: tuple[float, float, float],
    sat_boost: float = 1.35,
    min_sat: float = 0.0,
    val_scale: float = 1.0,
    min_val: float = 0.0,
    max_val: float = 1.0,
) -> tuple[float, float, float]:
    """Boost saturation gently so soft Material You pastels glow vividly on RGB LEDs."""
    h, s, v = colorsys.rgb_to_hsv(*c)
    if s > 0.04:
        s = min(1.0, max(min_sat, s * sat_boost))
    v = max(min_val, min(max_val, v * val_scale))
    return colorsys.hsv_to_rgb(h, s, v)


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def lerp_rgb(
    a: tuple[float, float, float],
    b: tuple[float, float, float],
    t: float,
) -> tuple[float, float, float]:
    t = max(0.0, min(1.0, t))
    return (
        a[0] + (b[0] - a[0]) * t,
        a[1] + (b[1] - a[1]) * t,
        a[2] + (b[2] - a[2]) * t,
    )


def gamma_encode_u8(c: tuple[float, float, float], brightness: float = 1.0) -> tuple[int, int, int]:
    # Gentle perceptual gamma so colors stay bright and punchy while halos remain smooth
    g = 1.45
    r = int(max(0.0, min(1.0, c[0] * brightness)) ** g * 255.0 + 0.5)
    gr = int(max(0.0, min(1.0, c[1] * brightness)) ** g * 255.0 + 0.5)
    b = int(max(0.0, min(1.0, c[2] * brightness)) ** g * 255.0 + 0.5)
    return (r, gr, b)


def extract_palette(scheme_path: Path = SCHEME_PATH) -> dict[str, tuple[float, float, float]]:
    """Extract a rich 5-color living palette from Caelestia's scheme.json."""
    fallback = {
        "deep": (0.14, 0.18, 0.42),
        "primary": (0.38, 0.48, 0.92),
        "secondary": (0.45, 0.34, 0.80),
        "tertiary": (0.76, 0.42, 0.88),
        "lightest": (0.96, 0.88, 1.0),
    }
    if not scheme_path.is_file():
        return fallback
    try:
        data = json.loads(scheme_path.read_text(encoding="utf-8"))
        cols = data.get("colours") or {}
    except Exception:
        return fallback

    def get_col(*keys: str, default: tuple[float, float, float]) -> tuple[float, float, float]:
        for k in keys:
            c = hex_to_rgb01(cols.get(k, ""))
            if c is not None:
                return c
        return default

    raw_deep = get_col("primaryContainer", "secondaryContainer", "onPrimary", default=fallback["deep"])
    raw_pri = get_col("primary", "primaryDim", "surfaceTint", default=fallback["primary"])
    raw_sec = get_col("secondary", "secondaryContainer", "primaryDim", default=fallback["secondary"])
    raw_ter = get_col("tertiary", "tertiaryFixed", "inversePrimary", default=fallback["tertiary"])

    # Pick the truly lightest accent color in the scheme for the most active living current
    light_candidates = []
    for k in ("tertiary", "primaryFixed", "onPrimaryContainer", "onTertiaryContainer", "secondaryFixed", "primary"):
        c = hex_to_rgb01(cols.get(k, ""))
        if c is not None:
            light_candidates.append(c)
    raw_lightest = max(light_candidates, key=luminance) if light_candidates else fallback["lightest"]

    # Calibrate background colors to be bold, bright, and richly saturated on physical RGB LEDs
    deep = tune_for_led(raw_deep, sat_boost=2.20, min_sat=0.78, val_scale=1.15, min_val=0.58, max_val=0.82)
    pri = tune_for_led(raw_pri, sat_boost=2.10, min_sat=0.75, val_scale=1.10, min_val=0.76, max_val=0.96)
    sec = tune_for_led(raw_sec, sat_boost=2.25, min_sat=0.72, val_scale=1.08, min_val=0.70, max_val=0.92)
    ter = tune_for_led(raw_ter, sat_boost=2.05, min_sat=0.75, val_scale=1.12, min_val=0.78, max_val=0.98)

    # Lightest moving pulse: bright, luminous, gently tinted with the lightest scheme color
    # Lower saturation + max value keeps it cutting cleanly through the vivid colored background
    lh, ls, lv = colorsys.rgb_to_hsv(*raw_lightest)
    lightest = colorsys.hsv_to_rgb(lh, min(0.32, ls * 0.85), 1.0)

    return {
        "deep": deep,
        "primary": pri,
        "secondary": sec,
        "tertiary": ter,
        "lightest": lightest,
    }


def api_get(path: str, timeout: float = 3.0) -> dict:
    req = urllib.request.Request(f"{OPENLINKHUB_API}{path}")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def api_post(path: str, payload: dict, timeout: float = 3.0) -> dict:
    body = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        f"{OPENLINKHUB_API}{path}",
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def discover_rgb_device_ids() -> list[str]:
    """Return non-cluster OpenLinkHub device IDs (e.g. iCUE LINK System Hub + i2c9 RAM)."""
    try:
        data = api_get("/api/rgb")
        devs = data.get("device") or {}
        out = []
        for dev_id, info in devs.items():
            if dev_id == "cluster":
                continue
            gd = info.get("GetDevice") or {}
            if gd.get("devices"):
                out.append(dev_id)
        return out
    except Exception:
        return []


def fetch_hub_channel_labels() -> list[tuple[int, str, str]]:
    """Return sorted (channel_id, name, label) for iCUE LINK System Hub devices."""
    try:
        data = api_get("/api/rgb")
        devs = data.get("device") or {}
        for dev_id, info in devs.items():
            if dev_id == "cluster" or "iCUE LINK" not in (info.get("Product") or ""):
                continue
            gd = info.get("GetDevice") or {}
            ch_map = gd.get("devices") or {}
            rows = []
            for ch_str, ch_info in ch_map.items():
                if not str(ch_str).isdigit():
                    continue
                rows.append((
                    int(ch_str),
                    (ch_info.get("name") or "").strip(),
                    (ch_info.get("label") or "").strip(),
                ))
            rows.sort(key=lambda r: r[0])
            return rows
    except Exception:
        pass
    return []


def set_openrgb_integration(enabled: bool) -> list[str]:
    """Toggle OpenRGB Integration on every OpenLinkHub RGB controller."""
    mode = 1 if enabled else 0
    toggled = []
    for dev_id in discover_rgb_device_ids():
        try:
            api_post("/api/color/setOpenRgbIntegration", {"deviceId": dev_id, "mode": mode})
            toggled.append(dev_id)
        except Exception:
            pass
    return toggled


class OpenRGBClient:
    """Minimal, dependency-free OpenRGB SDK v4 TCP client."""

    def __init__(self, host: str = OPENRGB_HOST, port: int = OPENRGB_PORT) -> None:
        self.host = host
        self.port = port
        self.sock: socket.socket | None = None
        self.proto = 4
        self.controllers: list[dict] = []

    def connect(self) -> None:
        self.close()
        s = socket.create_connection((self.host, self.port), timeout=4.0)
        s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.sock = s
        self._send(0, PKT_REQUEST_PROTOCOL_VERSION, struct.pack("<I", 4))
        _, _, pv = self._recv()
        self.proto = struct.unpack("<I", pv)[0]
        self._send(0, PKT_SET_CLIENT_NAME, b"CaelestiaLivingRGB\x00")
        self.controllers = self._query_controllers()

    def close(self) -> None:
        if self.sock is not None:
            try:
                self.sock.close()
            except Exception:
                pass
            self.sock = None

    def _send(self, dev_idx: int, pkt_id: int, data: bytes = b"") -> None:
        assert self.sock is not None
        self.sock.sendall(struct.pack("<4sIII", b"ORGB", dev_idx, pkt_id, len(data)) + data)

    def _recv_exact(self, n: int) -> bytes:
        assert self.sock is not None
        buf = bytearray()
        while len(buf) < n:
            chunk = self.sock.recv(n - len(buf))
            if not chunk:
                raise EOFError("OpenRGB server closed connection")
            buf.extend(chunk)
        return bytes(buf)

    def _recv(self) -> tuple[int, int, bytes]:
        hdr = self._recv_exact(16)
        _, dev_idx, pkt_id, length = struct.unpack("<4sIII", hdr)
        data = self._recv_exact(length) if length else b""
        return dev_idx, pkt_id, data

    @staticmethod
    def _read_str(buf: bytes, off: int) -> tuple[str, int]:
        ln = struct.unpack_from("<H", buf, off)[0]
        off += 2
        s = buf[off : off + ln].rstrip(b"\x00").decode("utf-8", errors="replace")
        return s, off + ln

    def _query_controllers(self) -> list[dict]:
        self._send(0, PKT_REQUEST_CONTROLLER_COUNT)
        _, _, cnt_data = self._recv()
        count = struct.unpack("<I", cnt_data)[0]
        out = []
        for idx in range(count):
            self._send(idx, PKT_REQUEST_CONTROLLER_DATA, struct.pack("<I", self.proto))
            _, _, d = self._recv()
            off = 4
            off += 4  # dev_type
            name, off = self._read_str(d, off)
            vendor, off = self._read_str(d, off)
            _, off = self._read_str(d, off)  # desc
            _, off = self._read_str(d, off)  # ver
            serial, off = self._read_str(d, off)
            loc, off = self._read_str(d, off)
            num_modes = struct.unpack_from("<H", d, off)[0]
            off += 2
            off += 4  # active_mode
            for _ in range(num_modes):
                _, off = self._read_str(d, off)
                if self.proto >= 3:
                    vals = struct.unpack_from("<iIIIIIIIIIIIH", d, off)
                    off += 50 + vals[-1] * 4
                else:
                    vals = struct.unpack_from("<iIIIIIIIIH", d, off)
                    off += 38 + vals[-1] * 4
            num_zones = struct.unpack_from("<H", d, off)[0]
            off += 2
            zones = []
            for _ in range(num_zones):
                zname, off = self._read_str(d, off)
                _, _, _, zlcnt, zmlen = struct.unpack_from("<iIIIH", d, off)
                off += 18 + zmlen
                if self.proto >= 4:
                    num_segs = struct.unpack_from("<H", d, off)[0]
                    off += 2
                    for _ in range(num_segs):
                        _, off = self._read_str(d, off)
                        off += 12
                zones.append({"name": zname, "leds_count": zlcnt})
            num_leds = struct.unpack_from("<H", d, off)[0]
            out.append({
                "index": idx,
                "name": name,
                "vendor": vendor,
                "serial": serial,
                "location": loc,
                "num_leds": num_leds,
                "zones": zones,
            })
        return out

    def update_leds(self, dev_idx: int, rgb_bytes: bytes, count: int) -> None:
        # Packet 1050 payload: uint32 data_size, uint16 num_colors, N * (R,G,B,0)
        payload = struct.pack("<IH", 6 + count * 4, count) + rgb_bytes
        self._send(dev_idx, PKT_UPDATE_LEDS, payload)


class AsusAuraMainboardHid:
    """Zero-dependency direct Linux /dev/hidraw driver for ASUS Aura USB mainboards.

    Strictly opens ONLY hidraw nodes matching ASUS Aura mainboard VID/PID (0b05:19af),
    never probing Corsair USB devices or SMBus/I2C controllers so OpenLinkHub is 100% untouched.
    """

    def __init__(self) -> None:
        self.fd: int = -1
        self.path: str | None = None
        self.firmware: str = ""
        self.num_leds: int = len(MOTHERBOARD_COORDS)
        self.effect_channel: int = 3
        self.direct_channel: int = AURA_DIRECT_CH_MAINBOARD
        self.coords: list[tuple[float, float]] = list(MOTHERBOARD_COORDS)
        self._last_retry: float = 0.0

    @staticmethod
    def find_hidraw_path() -> str | None:
        base = Path("/sys/class/hidraw")
        if not base.is_dir():
            return None
        for node in sorted(base.iterdir()):
            uevent = node / "device" / "uevent"
            try:
                text = uevent.read_text(encoding="utf-8", errors="ignore")
            except OSError:
                continue
            for line in text.splitlines():
                if line.startswith("HID_ID="):
                    parts = line.split("=", 1)[1].strip().upper().split(":")
                    if len(parts) == 3 and parts[1] == ASUS_AURA_VID and parts[2] in ASUS_AURA_PIDS:
                        dev_path = f"/dev/{node.name}"
                        if os.path.exists(dev_path):
                            return dev_path
        return None

    def _write_pkt(self, payload: list[int] | bytes | bytearray) -> None:
        if self.fd < 0:
            raise OSError("ASUS Aura HID not open")
        buf = bytearray(AURA_PACKET_SIZE)
        n = min(len(payload), AURA_PACKET_SIZE)
        buf[:n] = payload[:n]
        os.write(self.fd, buf)

    def _query(self, payload: list[int], timeout: float = 0.25) -> bytes | None:
        # Drain any stale buffered input first
        while True:
            r, _, _ = select.select([self.fd], [], [], 0.0)
            if not r:
                break
            try:
                os.read(self.fd, 128)
            except OSError:
                break
        self._write_pkt(payload)
        r, _, _ = select.select([self.fd], [], [], timeout)
        if not r:
            return None
        try:
            return os.read(self.fd, 128)
        except OSError:
            return None

    def _set_gen1(self) -> None:
        self._write_pkt([AURA_REPORT_ID, 0x52, 0x53, 0x00, 0x01])

    def _send_effect(self, channel: int, mode: int, shutdown_effect: bool = False) -> None:
        self._write_pkt([
            AURA_REPORT_ID,
            AURA_CMD_EFFECT,
            channel & 0xFF,
            0x00,
            0x01 if shutdown_effect else 0x00,
            mode & 0xFF,
        ])

    def connect(self, enter_direct: bool = True) -> bool:
        self.close()
        dev_path = self.find_hidraw_path()
        if not dev_path:
            return False
        try:
            self.fd = os.open(dev_path, os.O_RDWR | os.O_NONBLOCK)
            self.path = dev_path

            # Query firmware version string (e.g. AULA3-AR32-0309)
            fw_resp = self._query([AURA_REPORT_ID, AURA_CMD_FIRMWARE])
            if fw_resp and len(fw_resp) >= 18:
                self.firmware = fw_resp[2:18].split(b"\x00", 1)[0].decode("ascii", errors="ignore")
            else:
                self.firmware = ""

            # Query config table (starts at byte 4 of the 0xEC 0x30 response)
            cfg_resp = self._query([AURA_REPORT_ID, AURA_CMD_CONFIG])
            num_argb = 3
            num_mb = len(MOTHERBOARD_COORDS)
            if cfg_resp and len(cfg_resp) >= 36:
                cfg = cfg_resp[4:]
                if cfg[0x1B] > 0:
                    num_mb = min(20, int(cfg[0x1B]))
                num_argb = int(cfg[0x02])

            self.num_leds = max(1, num_mb)
            argb_from_zero = self.firmware.startswith("AULA3-AR32")
            self.effect_channel = num_argb if argb_from_zero else 0
            self.direct_channel = AURA_DIRECT_CH_MAINBOARD

            # Build 2D coordinates along the motherboard I/O shroud vertical spine
            if self.num_leds == len(MOTHERBOARD_COORDS):
                self.coords = list(MOTHERBOARD_COORDS)
            else:
                self.coords = [
                    (0.21, lerp(0.34, 0.54, i / max(1, self.num_leds - 1)))
                    for i in range(self.num_leds)
                ]

            self._set_gen1()
            time.sleep(0.02)
            if enter_direct:
                # AULA3-AR32 mainboard effect channel varies across revisions (0 vs 3 vs 4);
                # put channels 0..4 into Direct Mode so the onboard logo always accepts 0x40/0x84 frames.
                for ch in range(5):
                    self._send_effect(ch, AURA_MODE_DIRECT, False)
                    time.sleep(0.005)
            return True
        except Exception:
            self.close()
            return False

    def update_leds(self, colors: list[tuple[int, int, int]]) -> bool:
        if self.fd < 0:
            return False
        count = min(20, len(colors), self.num_leds)
        if count <= 0:
            return True
        pkt = bytearray(AURA_PACKET_SIZE)
        pkt[0] = AURA_REPORT_ID
        pkt[1] = AURA_CMD_DIRECT
        pkt[2] = self.direct_channel | AURA_DIRECT_APPLY
        pkt[3] = 0x00
        pkt[4] = count
        off = 5
        for i in range(count):
            r, g, b = colors[i]
            pkt[off] = r
            pkt[off + 1] = g
            pkt[off + 2] = b
            off += 3
        try:
            os.write(self.fd, pkt)
            return True
        except OSError:
            self.close()
            return False

    def restore_hardware_mode(self, mode: int = AURA_MODE_RAINBOW) -> None:
        if self.fd < 0:
            return
        try:
            for ch in range(5):
                self._send_effect(ch, mode, False)
                time.sleep(0.005)
        except OSError:
            pass

    def close(self) -> None:
        if self.fd >= 0:
            try:
                os.close(self.fd)
            except OSError:
                pass
            self.fd = -1
            self.path = None


def restore_asus_aura_hardware(mode: int = AURA_MODE_RAINBOW) -> bool:
    """Switch the ASUS Aura motherboard back out of Direct Mode into onboard Rainbow."""
    aura = AsusAuraMainboardHid()
    if aura.connect(enter_direct=False):
        aura.restore_hardware_mode(mode)
        aura.close()
        return True
    return False


def build_led_coordinates(controllers: list[dict]) -> list[list[tuple[float, float]]]:
    """Map every LED of every controller onto the 2D physical case space (0..1, 0..1)."""
    hub_channels = fetch_hub_channel_labels()
    # Non-AIO fan channels sorted by channelId match OpenLinkHub's QX RGB zone order
    fan_labels = [
        lbl.lower()
        for _, name, lbl in hub_channels
        if "h150i" not in name.lower() and "lcd" not in name.lower()
    ]

    all_coords: list[list[tuple[float, float]]] = []
    for ctrl in controllers:
        name_low = ctrl["name"].lower()
        serial_low = ctrl["serial"].lower()
        coords: list[tuple[float, float]] = []

        if "vengeance" in name_low or "i2c" in serial_low:
            # Vertical DDR5 RAM stick: 10 LEDs top -> bottom
            rx, y0, y1 = (0.50, 0.33, 0.55)
            for key, spec in RAM_COORDS.items():
                if key in serial_low:
                    rx, y0, y1 = spec
                    break
            n = max(1, ctrl["num_leds"])
            for i in range(n):
                frac = i / max(1, n - 1)
                coords.append((rx, lerp(y0, y1, frac)))
        else:
            # iCUE LINK System Hub: map each zone to its exact physical fan / LCD position
            fan_idx = 0
            for z in ctrl["zones"]:
                zname = z["name"].lower()
                zcnt = z["leds_count"]
                if "h150i" in zname or "pump" in zname or "lcd" in zname:
                    cx, cy, rad = LABEL_COORDS["lcd"]
                    ring_r = rad * (1.05 if "pump" in zname else 0.72)
                    for i in range(zcnt):
                        ang = (2.0 * math.pi * i) / max(1, zcnt)
                        coords.append((cx + ring_r * math.cos(ang), cy + ring_r * math.sin(ang)))
                else:
                    lbl = fan_labels[fan_idx] if fan_idx < len(fan_labels) else ""
                    fan_idx += 1
                    cx, cy, rad = LABEL_COORDS.get(lbl, (0.50, 0.50, 0.08))
                    # QX RGB has 34 LEDs (hub + front ring + back ring); map smoothly around concentric rings
                    for i in range(zcnt):
                        if i < 4:
                            r = rad * 0.25
                            ang = (2.0 * math.pi * i) / 4.0
                        elif i < 19:
                            r = rad * 0.85
                            ang = (2.0 * math.pi * (i - 4)) / 15.0
                        else:
                            r = rad * 1.0
                            ang = (2.0 * math.pi * (i - 19)) / max(1, zcnt - 19)
                        coords.append((cx + r * math.cos(ang), cy + r * math.sin(ang)))

        # Pad/trim safely to exact controller num_leds
        while len(coords) < ctrl["num_leds"]:
            coords.append((0.5, 0.5))
        all_coords.append(coords[: ctrl["num_leds"]])

    return all_coords


class LivingWisp:
    """An organic wandering energy pulse that glides smoothly across the 2D case."""

    def __init__(self, x: float, y: float, angle: float, base_speed: float, radius: float, intensity: float) -> None:
        self.x = x
        self.y = y
        self.angle = angle
        self.turn_rate = 0.0
        self.base_speed = base_speed
        self.speed = base_speed
        self.radius = radius
        self.intensity = intensity
        self.phase = random.uniform(0.0, math.tau)
        self.next_nudge = 0.0
        self.trail: list[tuple[float, float]] = [(x, y)] * 12

    def step(self, dt: float, now: float, others: list[LivingWisp]) -> None:
        # Smooth organic wandering: gentle random steering impulses, never chaotic snapping
        if now >= self.next_nudge:
            self.turn_rate = random.uniform(-1.45, 1.45)
            self.speed = self.base_speed * random.uniform(0.75, 1.38)
            self.next_nudge = now + random.uniform(0.9, 2.4)

        self.angle += self.turn_rate * dt + 0.35 * math.sin(now * 0.7 + self.phase) * dt

        # Soft boundary steering so wisps curve naturally back through the case components
        cx, cy = 0.50, 0.50
        dx_c = cx - self.x
        dy_c = cy - self.y
        if self.x < 0.08 or self.x > 0.92 or self.y < 0.08 or self.y > 0.92:
            target = math.atan2(dy_c, dx_c)
            diff = (target - self.angle + math.pi) % math.tau - math.pi
            self.angle += diff * min(1.0, dt * 3.0)

        # Gentle mutual spacing so wisps weave and pass energy without clumping
        for other in others:
            if other is self:
                continue
            ox = self.x - other.x
            oy = self.y - other.y
            d2 = ox * ox + oy * oy
            if 0.0001 < d2 < 0.07:
                away = math.atan2(oy, ox)
                diff = (away - self.angle + math.pi) % math.tau - math.pi
                self.angle += diff * min(1.0, dt * 1.4)

        self.x = max(0.02, min(0.98, self.x + math.cos(self.angle) * self.speed * dt))
        self.y = max(0.02, min(0.98, self.y + math.sin(self.angle) * self.speed * dt))

        self.trail.insert(0, (self.x, self.y))
        if len(self.trail) > 12:
            self.trail.pop()


class SchemeWatcher:
    """Debounced kernel inotify watcher (with 1s stat fallback) on scheme.json."""

    IN_CLOSE_WRITE = 0x00000008
    IN_MOVED_TO = 0x00000080
    IN_CREATE = 0x00000100

    def __init__(self, path: Path, debounce_sec: float = 0.15, fallback_sec: float = 1.0) -> None:
        self.path = path
        self.debounce_sec = debounce_sec
        self.fallback_sec = fallback_sec
        self.fd = -1
        self.last_mtime_ns = self._mtime()
        self.last_fallback_check = time.monotonic()
        self.pending_since = 0.0
        try:
            libc = ctypes.CDLL("libc.so.6", use_errno=True)
            fd = libc.inotify_init1(0o0004000 | 0o2000000)  # NONBLOCK | CLOEXEC
            if fd >= 0:
                path.parent.mkdir(parents=True, exist_ok=True)
                mask = self.IN_CLOSE_WRITE | self.IN_MOVED_TO | self.IN_CREATE
                wd = libc.inotify_add_watch(fd, os.fsencode(path.parent), ctypes.c_uint32(mask))
                if wd >= 0:
                    self.fd = fd
                else:
                    os.close(fd)
        except Exception:
            self.fd = -1

    def _mtime(self) -> int:
        try:
            return self.path.stat().st_mtime_ns
        except OSError:
            return 0

    def sync_mtime(self) -> None:
        self.last_mtime_ns = self._mtime()
        self.last_fallback_check = time.monotonic()
        self.pending_since = 0.0

    def poll_changed(self, now: float | None = None) -> bool:
        if now is None:
            now = time.monotonic()
        should_stat = self.fd < 0
        if self.fd >= 0:
            r, _, _ = select.select([self.fd], [], [], 0.0)
            if r:
                try:
                    os.read(self.fd, 4096)
                except OSError:
                    pass
                should_stat = True
        if not should_stat and (now - self.last_fallback_check) >= self.fallback_sec:
            should_stat = True

        if should_stat:
            self.last_fallback_check = now
            cur = self._mtime()
            if cur != self.last_mtime_ns:
                self.last_mtime_ns = cur
                self.pending_since = now

        if self.pending_since > 0.0 and (now - self.pending_since) >= self.debounce_sec:
            self.pending_since = 0.0
            return True
        return False

    def close(self) -> None:
        if self.fd >= 0:
            try:
                os.close(self.fd)
            except OSError:
                pass
            self.fd = -1


def read_state() -> dict:
    try:
        return json.loads(STATE_FILE.read_text(encoding="utf-8"))
    except Exception:
        return {"enabled": False}


def write_state(enabled: bool) -> None:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    STATE_FILE.write_text(json.dumps({"enabled": enabled}, indent=2) + "\n", encoding="utf-8")


def is_daemon_running() -> tuple[bool, int]:
    if not PID_FILE.is_file():
        return False, 0
    try:
        pid = int(PID_FILE.read_text().strip())
        os.kill(pid, 0)
        cmdline = Path(f"/proc/{pid}/cmdline").read_text(errors="ignore")
        if "openlinkhub-rgb.py" in cmdline:
            return True, pid
    except Exception:
        pass
    return False, 0


def stop_daemon() -> None:
    running, pid = is_daemon_running()
    if running and pid > 0:
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            pass
        for _ in range(25):
            if not is_daemon_running()[0]:
                break
            time.sleep(0.05)
        if is_daemon_running()[0]:
            try:
                os.kill(pid, signal.SIGKILL)
            except OSError:
                pass
    PID_FILE.unlink(missing_ok=True)


def run_daemon() -> int:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    lock_fh = open(LOCK_FILE, "w")
    try:
        fcntl.flock(lock_fh.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return 0

    PID_FILE.write_text(str(os.getpid()))

    stopping = False

    def handle_sig(_signum: int, _frame: object) -> None:
        nonlocal stopping
        stopping = True

    signal.signal(signal.SIGTERM, handle_sig)
    signal.signal(signal.SIGINT, handle_sig)

    watcher = SchemeWatcher(SCHEME_PATH)
    client = OpenRGBClient()
    aura = AsusAuraMainboardHid()
    aura.connect(enter_direct=True)
    aura._last_retry = time.monotonic()

    cur_pal = extract_palette()
    prev_pal = dict(cur_pal)
    target_pal = dict(cur_pal)
    fade_start = 0.0
    fading = False

    wisps = [
        LivingWisp(0.28, 0.16, 0.3,  base_speed=0.26, radius=0.22, intensity=1.00),
        LivingWisp(0.84, 0.62, 2.5,  base_speed=0.22, radius=0.20, intensity=0.88),
        LivingWisp(0.35, 0.85, -1.2, base_speed=0.19, radius=0.18, intensity=0.78),
    ]

    led_coords: list[list[tuple[float, float]]] = []
    connected = False
    last_frame = time.monotonic()
    frame_dt_target = 1.0 / FPS

    try:
        while not stopping:
            if not connected:
                try:
                    set_openrgb_integration(True)
                    time.sleep(0.15)
                    client.connect()
                    led_coords = build_led_coordinates(client.controllers)
                    cur_pal = extract_palette()
                    prev_pal = dict(cur_pal)
                    target_pal = dict(cur_pal)
                    fading = False
                    watcher.sync_mtime()
                    connected = True
                except Exception:
                    time.sleep(2.0)
                    continue

            now = time.monotonic()
            dt = min(0.1, max(0.005, now - last_frame))
            last_frame = now

            if watcher.poll_changed(now):
                prev_pal = dict(cur_pal)
                target_pal = extract_palette()
                fade_start = now
                fading = True

            if fading:
                alpha = (now - fade_start) / CROSSFADE_SECONDS
                if alpha >= 1.0:
                    cur_pal = dict(target_pal)
                    fading = False
                else:
                    # Smoothstep crossfade
                    s = alpha * alpha * (3.0 - 2.0 * alpha)
                    cur_pal = {k: lerp_rgb(prev_pal[k], target_pal[k], s) for k in target_pal}

            for w in wisps:
                w.step(dt, now, wisps)

            # Global subtle breathing rhythm (bright & vivid baseline, ~11s heartbeat)
            breath = 0.84 + 0.14 * math.sin(now * 0.55)
            deep = cur_pal["deep"]
            pri = cur_pal["primary"]
            sec = cur_pal["secondary"]
            ter = cur_pal["tertiary"]
            light = cur_pal["lightest"]

            # Precompute trail sample weights for fast inner loop
            wisp_samples: list[tuple[float, float, float, float]] = []
            for w in wisps:
                inv_r2_head = 1.0 / (w.radius * w.radius)
                wisp_samples.append((w.x, w.y, inv_r2_head, w.intensity))
                # Trailing luminous wake (sampled at 3 points along trail for silky tail)
                for idx_t, falloff, r_mult in ((3, 0.56, 0.90), (7, 0.30, 0.78), (11, 0.14, 0.65)):
                    tx, ty = w.trail[idx_t]
                    r_t = w.radius * r_mult
                    wisp_samples.append((tx, ty, 1.0 / (r_t * r_t), w.intensity * falloff))

            try:
                for c_idx, ctrl in enumerate(client.controllers):
                    coords = led_coords[c_idx]
                    buf = bytearray(len(coords) * 4)
                    off = 0
                    for x, y in coords:
                        # Layer 1: slow organic multi-wave living background showing ALL scheme colors
                        w1 = 0.5 + 0.5 * math.sin(x * 3.1 + y * 2.2 + now * 0.42)
                        w2 = 0.5 + 0.5 * math.sin(x * -2.4 + y * 3.4 - now * 0.31 + 1.3)
                        dist_center = math.hypot(x - 0.45, y - 0.46)
                        w3 = 0.5 + 0.5 * math.sin(dist_center * 5.2 - now * 0.65)

                        bg_mix_1 = lerp_rgb(deep, pri, 0.25 + 0.75 * w1)
                        bg_mix_2 = lerp_rgb(sec, ter, w2)
                        bg = lerp_rgb(bg_mix_1, bg_mix_2, 0.38 + 0.34 * w3)
                        bg_r = bg[0] * breath
                        bg_g = bg[1] * breath
                        bg_b = bg[2] * breath

                        # Layer 2: wandering lightest-color living current with soft Gaussian glow
                        glow = 0.0
                        for sx, sy, inv_r2, inten in wisp_samples:
                            dx = x - sx
                            dy = y - sy
                            d2 = dx * dx + dy * dy
                            if d2 < 0.22:
                                g = inten * math.exp(-d2 * inv_r2 * 2.6)
                                if g > glow:
                                    glow = g
                                else:
                                    glow = min(1.0, glow + g * 0.28)

                        glow = min(1.0, glow)
                        # Blend living brightest color smoothly over moving background
                        out_c = (
                            bg_r + (light[0] - bg_r) * glow,
                            bg_g + (light[1] - bg_g) * glow,
                            bg_b + (light[2] - bg_b) * glow,
                        )
                        r8, g8, b8 = gamma_encode_u8(out_c, 1.0)
                        buf[off] = r8
                        buf[off + 1] = g8
                        buf[off + 2] = b8
                        buf[off + 3] = 0
                        off += 4

                    client.update_leds(ctrl["index"], bytes(buf), len(coords))
            except Exception:
                connected = False
                client.close()
                time.sleep(1.0)
                continue

            # Stream the exact same 2D living field to the ASUS Aura motherboard LEDs (best-effort, isolated)
            if aura.fd < 0 and (now - aura._last_retry) >= 5.0:
                aura._last_retry = now
                aura.connect(enter_direct=True)
            if aura.fd >= 0:
                mb_colors: list[tuple[int, int, int]] = []
                for x, y in aura.coords:
                    w1 = 0.5 + 0.5 * math.sin(x * 3.1 + y * 2.2 + now * 0.42)
                    w2 = 0.5 + 0.5 * math.sin(x * -2.4 + y * 3.4 - now * 0.31 + 1.3)
                    dist_center = math.hypot(x - 0.45, y - 0.46)
                    w3 = 0.5 + 0.5 * math.sin(dist_center * 5.2 - now * 0.65)

                    bg_mix_1 = lerp_rgb(deep, pri, 0.25 + 0.75 * w1)
                    bg_mix_2 = lerp_rgb(sec, ter, w2)
                    bg = lerp_rgb(bg_mix_1, bg_mix_2, 0.38 + 0.34 * w3)
                    bg_r = bg[0] * breath
                    bg_g = bg[1] * breath
                    bg_b = bg[2] * breath

                    glow = 0.0
                    for sx, sy, inv_r2, inten in wisp_samples:
                        dx = x - sx
                        dy = y - sy
                        d2 = dx * dx + dy * dy
                        if d2 < 0.22:
                            g = inten * math.exp(-d2 * inv_r2 * 2.6)
                            if g > glow:
                                glow = g
                            else:
                                glow = min(1.0, glow + g * 0.28)

                    glow = min(1.0, glow)
                    out_c = (
                        bg_r + (light[0] - bg_r) * glow,
                        bg_g + (light[1] - bg_g) * glow,
                        bg_b + (light[2] - bg_b) * glow,
                    )
                    mb_colors.append(gamma_encode_u8(out_c, 1.0))
                aura.update_leds(mb_colors)

            elapsed = time.monotonic() - now
            sleep_for = frame_dt_target - elapsed
            if sleep_for > 0.001:
                time.sleep(sleep_for)
    finally:
        aura.restore_hardware_mode(AURA_MODE_RAINBOW)
        aura.close()
        client.close()
        watcher.close()
        PID_FILE.unlink(missing_ok=True)
        try:
            fcntl.flock(lock_fh.fileno(), fcntl.LOCK_UN)
            lock_fh.close()
        except Exception:
            pass

    return 0


def cmd_enable() -> dict:
    write_state(True)
    set_openrgb_integration(True)
    running, _ = is_daemon_running()
    if not running:
        subprocess.Popen(
            [sys.executable, str(Path(__file__).resolve()), "daemon"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    return {"enabled": True, "running": True}


def cmd_disable() -> dict:
    write_state(False)
    stop_daemon()
    set_openrgb_integration(False)
    restore_asus_aura_hardware(AURA_MODE_RAINBOW)
    return {"enabled": False, "running": False}


def cmd_status() -> dict:
    st = read_state()
    running, _ = is_daemon_running()
    return {
        "enabled": bool(st.get("enabled", False)),
        "running": running,
        "auraDevice": AsusAuraMainboardHid.find_hidraw_path(),
    }


def main() -> int:
    cmd = sys.argv[1] if len(sys.argv) > 1 else "status"
    if cmd == "daemon":
        return run_daemon()
    if cmd == "enable":
        print(json.dumps(cmd_enable()))
        return 0
    if cmd == "disable":
        print(json.dumps(cmd_disable()))
        return 0
    if cmd == "restart":
        stop_daemon()
        print(json.dumps(cmd_enable()))
        return 0
    if cmd == "toggle":
        cur = cmd_status()
        res = cmd_disable() if (cur["enabled"] or cur["running"]) else cmd_enable()
        print(json.dumps(res))
        return 0
    if cmd == "autostart":
        if read_state().get("enabled", False):
            cmd_enable()
        return 0
    if cmd == "status":
        print(json.dumps(cmd_status()))
        return 0
    print(json.dumps({"error": f"Unknown command: {cmd}"}))
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
