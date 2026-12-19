#!/usr/bin/env python3
"""Caelestia RGB Sync & VIA + 98-LED Direct 2D Living Engine for Glorious GMMK Pro.

Talks directly to the GMMK Pro's VIA Raw HID interface (VID 320f, PID 5044,
Usage Page 0xFF60 / Usage 0x61) over Linux /dev/hidraw with zero external
Python dependencies and zero EEPROM wear during live syncing.

Modes:
  - scheme : Syncs Caelestia's dynamic wallpaper palette (Hue + Saturation) to
             the keyboard while preserving your chosen QMK RGB Matrix effect,
             brightness, and speed. Works on both sandalphon and camael.
  - living : Streams the EXACT same 2D spatial living bioluminescent RGB engine
             as OpenLinkHub PC RGB across all 98 individual LEDs (82 keys + 16
             sideglow LEDs) at 30 FPS via our custom QMK 0xF0 Direct HID protocol
             (auto-falls back to global VIA color glide on unflashed boards).
  - off    : Disables automatic syncing so manual keyboard settings stay put.
"""

from __future__ import annotations

import colorsys
import fcntl
import json
import math
import os
import random
import select
import signal
import subprocess
import sys
import time
from pathlib import Path

VENDOR_ID = "0000320F"
PRODUCT_ID = "00005044"
VIA_REPORT_PREFIX = bytes([0x06, 0x60, 0xFF, 0x09, 0x61])

# VIA v11+ QMK RGB Matrix channel & commands
CMD_PROTOCOL_VERSION = 0x01
CMD_CUSTOM_SET_VALUE = 0x07
CMD_CUSTOM_GET_VALUE = 0x08
CMD_CUSTOM_SAVE = 0x09
CHANNEL_RGB_MATRIX = 0x03

PROP_BRIGHTNESS = 0x01
PROP_EFFECT = 0x02
PROP_EFFECT_SPEED = 0x03
PROP_COLOR = 0x04

# Caelestia Direct Per-Key RGB extension (implemented in caelestia_via QMK keymap)
CAELESTIA_HID_CMD = 0xF0
CAELESTIA_SUB_QUERY = 0x00
CAELESTIA_SUB_SET_DIRECT = 0x01
CAELESTIA_SUB_SET_LEDS = 0x02

SCHEME_PATH = Path.home() / ".local" / "state" / "caelestia" / "scheme.json"
STATE_DIR = Path.home() / ".local" / "state" / "caelestia"
STATE_FILE = STATE_DIR / "gmmk-pro-rgb.json"
LOCK_FILE = STATE_DIR / "gmmk-pro-rgb.lock"
HID_LOCK_FILE = STATE_DIR / "gmmk-pro-via.lock"
PID_FILE = STATE_DIR / "gmmk-pro-rgb.pid"

DIRECT_FPS = 30.0
FALLBACK_LIVING_FPS = 15.0
CROSSFADE_SECONDS = 1.25

# Exact normalized 2D physical coordinates (0..1, 0..1) for all 98 LEDs of
# Glorious GMMK Pro rev1 ANSI (from QMK keyboards/gmmk/pro/rev1/ansi/keyboard.json).
LED_COORDS_98: list[tuple[float, float]] = [
    (0.0, 0.0), (0.0, 0.2344), (0.0179, 0.4062), (0.0223, 0.5938), (0.0402, 0.7656),
    (0.0089, 0.9531), (0.0804, 0.0), (0.0625, 0.2344), (0.0982, 0.4062), (0.1116, 0.5938),
    (0.1473, 0.7656), (0.0893, 0.9531), (0.1473, 0.0), (0.1295, 0.2344), (0.1607, 0.4062),
    (0.1786, 0.5938), (0.2098, 0.7656), (0.1696, 0.9531), (0.2098, 0.0), (0.192, 0.2344),
    (0.2277, 0.4062), (0.2411, 0.5938), (0.2723, 0.7656), (0.2723, 0.0), (0.2589, 0.2344),
    (0.2902, 0.4062), (0.308, 0.5938), (0.3393, 0.7656), (0.3527, 0.0), (0.3214, 0.2344),
    (0.3527, 0.4062), (0.3705, 0.5938), (0.4018, 0.7656), (0.4107, 0.9531), (0.4196, 0.0),
    (0.3884, 0.2344), (0.4196, 0.4062), (0.4375, 0.5938), (0.4688, 0.7656), (0.4821, 0.0),
    (0.4509, 0.2344), (0.4821, 0.4062), (0.5, 0.5938), (0.5312, 0.7656), (0.5491, 0.0),
    (0.5179, 0.2344), (0.5491, 0.4062), (0.5625, 0.5938), (0.5982, 0.7656), (0.6473, 0.9531),
    (0.6295, 0.0), (0.5804, 0.2344), (0.6116, 0.4062), (0.6295, 0.5938), (0.6607, 0.7656),
    (0.7098, 0.9531), (0.692, 0.0), (0.6473, 0.2344), (0.6786, 0.4062), (0.692, 0.5938),
    (0.7277, 0.7656), (0.7589, 0.0), (0.7098, 0.2344), (0.7411, 0.4062), (0.7589, 0.5938),
    (0.7723, 0.9531), (0.8214, 0.0), (0.0, 0.125), (1.0, 0.125), (0.9018, 0.0),
    (0.0, 0.2344), (1.0, 0.2344), (1.0, 0.2344), (0.0, 0.3281), (1.0, 0.3281),
    (1.0, 0.4062), (0.0, 0.4375), (1.0, 0.4375), (0.7723, 0.2344), (0.9821, 1.0),
    (0.0, 0.5469), (1.0, 0.5469), (1.0, 0.7656), (0.0, 0.6562), (1.0, 0.6562),
    (0.8705, 0.2344), (1.0, 0.5938), (0.0, 0.75), (1.0, 0.75), (0.808, 0.4062),
    (0.8125, 0.7656), (0.0, 0.8594), (1.0, 0.8594), (0.8884, 0.4062), (0.9196, 0.8125),
    (0.8527, 1.0), (0.8616, 0.5938), (0.9196, 1.0),
]

# Standard QMK RGB Matrix effect order compiled into keyboards/gmmk/pro
QMK_EFFECTS: list[tuple[int, str, str]] = [
    (0, "All Off", "Turn off keyboard RGB backlight"),
    (1, "Solid Color", "Uniform static Caelestia accent color"),
    (2, "Alphas Mods", "Distinct accent tint for alphas and modifiers"),
    (3, "Gradient Up / Down", "Vertical gradient across key rows"),
    (4, "Gradient Left / Right", "Horizontal gradient across key columns"),
    (5, "Breathing", "Smooth pulsing brightness in Caelestia color"),
    (6, "Band Sat", "Sweeping saturation band across the board"),
    (7, "Band Val", "Sweeping brightness wave across the board"),
    (8, "Band Pinwheel Sat", "Rotating saturation pinwheel"),
    (9, "Band Pinwheel Val", "Rotating brightness pinwheel"),
    (10, "Band Spiral Sat", "Spinning saturation spiral"),
    (11, "Band Spiral Val", "Spinning brightness spiral"),
    (12, "Cycle All", "Uniform full-spectrum color cycle"),
    (13, "Cycle Left / Right", "Horizontal scrolling spectrum wave"),
    (14, "Cycle Up / Down", "Vertical scrolling spectrum wave"),
    (15, "Rainbow Moving Chevron", "Flowing chevron rainbow wave"),
    (16, "Cycle Out / In", "Spectrum pulsing inward from edges"),
    (17, "Cycle Out / In Dual", "Dual-center inward spectrum wave"),
    (18, "Cycle Pinwheel", "Rotating rainbow pinwheel"),
    (19, "Cycle Spiral", "Spinning rainbow spiral"),
    (20, "Dual Beacon", "Dual rotating color beams"),
    (21, "Rainbow Beacon", "Rotating rainbow lighthouse beam"),
    (22, "Rainbow Pinwheels", "Dual spinning rainbow pinwheels"),
    (23, "Raindrops", "Random pastel raindrops"),
    (24, "Jellybean Raindrops", "Vibrant multicolored raindrops"),
    (25, "Hue Breathing", "Gentle hue drift around Caelestia accent"),
    (26, "Hue Pendulum", "Swinging hue wave around Caelestia accent"),
    (27, "Hue Wave", "Scrolling hue ripple around Caelestia accent"),
    (28, "Pixel Rain", "Falling pixel raindrops"),
    (29, "Pixel Flow", "Drifting pixel stream"),
    (30, "Pixel Fractal", "Symmetric generative pixel fractal"),
    (31, "Typing Heatmap", "Keys glow warmer as you type faster"),
    (32, "Digital Rain", "Matrix-style cascading digital rain"),
    (33, "Solid Reactive Simple", "Pressed keys light up in Caelestia color"),
    (34, "Solid Reactive", "Pressed keys flash and fade smoothly"),
    (35, "Solid Reactive Wide", "Wide soft glow around pressed keys"),
    (36, "Solid Reactive Multiwide", "Multi-key overlapping soft glow"),
    (37, "Solid Reactive Cross", "Crosshair light pulse on keypress"),
    (38, "Solid Reactive Multicross", "Multi-key crosshair pulses"),
    (39, "Solid Reactive Nexus", "Expanding diamond wave from keypress"),
    (40, "Solid Reactive Multinexus", "Multi-key expanding diamond waves"),
    (41, "Splash", "Rainbow ripple outward on keypress"),
    (42, "Multisplash", "Multi-key rainbow ripples"),
    (43, "Solid Splash", "Caelestia-colored ripple on keypress"),
    (44, "Solid Multisplash", "Multi-key Caelestia-colored ripples"),
]

EFFECT_NAME_MAP: dict[int, str] = {eid: name for eid, name, _ in QMK_EFFECTS}

RAINBOW_ONLY_EFFECTS: set[int] = {
    0, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 28, 29, 30, 31, 32, 41, 42
}
REACTIVE_DARK_EFFECTS: set[int] = {33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44}


def find_via_hidraw() -> tuple[str | None, bool]:
    """Return (device_path, has_rw_permission) for the GMMK Pro VIA Raw HID node."""
    sys_hidraw = Path("/sys/class/hidraw")
    if not sys_hidraw.is_dir():
        return (None, False)
    for entry in sorted(sys_hidraw.iterdir()):
        uevent = entry / "device" / "uevent"
        rdesc = entry / "device" / "report_descriptor"
        try:
            text = uevent.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        if f"{VENDOR_ID}:{PRODUCT_ID}" not in text.upper():
            continue
        try:
            head = rdesc.read_bytes()[:5]
        except Exception:
            continue
        if head != VIA_REPORT_PREFIX:
            continue
        dev = f"/dev/{entry.name}"
        if os.path.exists(dev):
            return (dev, os.access(dev, os.R_OK | os.W_OK))
    return (None, False)


class ViaDevice:
    def __init__(self, path: str) -> None:
        self.path = path
        self.fd: int | None = None

    def open(self) -> bool:
        if self.fd is not None:
            return True
        try:
            self.fd = os.open(self.path, os.O_RDWR | os.O_NONBLOCK)
            return True
        except OSError:
            self.fd = None
            return False

    def close(self) -> None:
        if self.fd is not None:
            try:
                os.close(self.fd)
            except OSError:
                pass
            self.fd = None

    def xfer(self, payload: list[int], timeout: float = 0.6) -> list[int] | None:
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        hid_lock_fd = os.open(str(HID_LOCK_FILE), os.O_CREAT | os.O_RDWR, 0o600)
        try:
            fcntl.flock(hid_lock_fd, fcntl.LOCK_EX)
            if self.fd is None and not self.open():
                return None
            assert self.fd is not None
            while True:
                r, _, _ = select.select([self.fd], [], [], 0.0)
                if not r:
                    break
                try:
                    os.read(self.fd, 64)
                except OSError:
                    break

            buf = bytes([0x00] + payload + [0] * (32 - len(payload)))
            try:
                os.write(self.fd, buf)
            except OSError:
                self.close()
                return None

            expected = payload[: min(3, len(payload))]
            deadline = time.monotonic() + timeout
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return None
                r, _, _ = select.select([self.fd], [], [], remaining)
                if not r:
                    return None
                try:
                    data = list(os.read(self.fd, 64))
                except OSError:
                    self.close()
                    return None
                if len(data) >= len(expected) and data[: len(expected)] == expected:
                    return data
        finally:
            try:
                fcntl.flock(hid_lock_fd, fcntl.LOCK_UN)
                os.close(hid_lock_fd)
            except OSError:
                pass

    def write_frame_direct(self, rgb_list: list[tuple[int, int, int]]) -> bool:
        """Stream all 98 RGB LEDs in 11 fire-and-forget 32-byte HID packets under one lock."""
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        hid_lock_fd = os.open(str(HID_LOCK_FILE), os.O_CREAT | os.O_RDWR, 0o600)
        try:
            fcntl.flock(hid_lock_fd, fcntl.LOCK_EX)
            if self.fd is None and not self.open():
                return False
            assert self.fd is not None
            n = len(rgb_list)
            for start in range(0, n, 9):
                chunk = rgb_list[start : start + 9]
                cnt = len(chunk)
                pkt = bytearray(33)
                pkt[0] = 0x00  # Linux hidraw report ID
                pkt[1] = CAELESTIA_HID_CMD
                pkt[2] = CAELESTIA_SUB_SET_LEDS
                pkt[3] = start
                pkt[4] = cnt
                off = 5
                for r, g, b in chunk:
                    pkt[off] = r
                    pkt[off + 1] = g
                    pkt[off + 2] = b
                    off += 3
                try:
                    os.write(self.fd, pkt)
                except OSError:
                    self.close()
                    return False
            return True
        finally:
            try:
                fcntl.flock(hid_lock_fd, fcntl.LOCK_UN)
                os.close(hid_lock_fd)
            except OSError:
                pass

    def query_direct(self) -> tuple[bool, int]:
        """Return (supports_direct_rgb, led_count)."""
        res = self.xfer([CAELESTIA_HID_CMD, CAELESTIA_SUB_QUERY], timeout=0.25)
        if res and len(res) >= 4 and res[0] == CAELESTIA_HID_CMD and res[1] == CAELESTIA_SUB_QUERY and res[2] >= 1:
            return (True, res[3])
        return (False, 0)

    def set_direct_mode(self, enabled: bool) -> bool:
        res = self.xfer([CAELESTIA_HID_CMD, CAELESTIA_SUB_SET_DIRECT, 1 if enabled else 0], timeout=0.25)
        return res is not None and len(res) >= 3 and res[0] == CAELESTIA_HID_CMD

    def get_rgb_state(self) -> dict[str, int] | None:
        br = self.xfer([CMD_CUSTOM_GET_VALUE, CHANNEL_RGB_MATRIX, PROP_BRIGHTNESS])
        ef = self.xfer([CMD_CUSTOM_GET_VALUE, CHANNEL_RGB_MATRIX, PROP_EFFECT])
        sp = self.xfer([CMD_CUSTOM_GET_VALUE, CHANNEL_RGB_MATRIX, PROP_EFFECT_SPEED])
        co = self.xfer([CMD_CUSTOM_GET_VALUE, CHANNEL_RGB_MATRIX, PROP_COLOR])
        if not (br and ef and sp and co) or len(co) < 5:
            return None
        return {
            "brightness": br[3],
            "effect": ef[3],
            "speed": sp[3],
            "hue": co[3],
            "sat": co[4],
        }

    def set_color(self, hue: int, sat: int) -> bool:
        res = self.xfer([
            CMD_CUSTOM_SET_VALUE,
            CHANNEL_RGB_MATRIX,
            PROP_COLOR,
            max(0, min(255, int(hue))),
            max(0, min(255, int(sat))),
        ])
        return res is not None

    def set_brightness(self, val: int, save: bool = False) -> bool:
        res = self.xfer([
            CMD_CUSTOM_SET_VALUE,
            CHANNEL_RGB_MATRIX,
            PROP_BRIGHTNESS,
            max(0, min(255, int(val))),
        ])
        if res is not None and save:
            self.xfer([CMD_CUSTOM_SAVE, CHANNEL_RGB_MATRIX])
        return res is not None

    def set_effect(self, effect_id: int, save: bool = True) -> bool:
        res = self.xfer([
            CMD_CUSTOM_SET_VALUE,
            CHANNEL_RGB_MATRIX,
            PROP_EFFECT,
            max(0, min(255, int(effect_id))),
        ])
        if res is not None and save:
            self.xfer([CMD_CUSTOM_SAVE, CHANNEL_RGB_MATRIX])
        return res is not None

    def set_speed(self, speed: int, save: bool = True) -> bool:
        res = self.xfer([
            CMD_CUSTOM_SET_VALUE,
            CHANNEL_RGB_MATRIX,
            PROP_EFFECT_SPEED,
            max(0, min(255, int(speed))),
        ])
        if res is not None and save:
            self.xfer([CMD_CUSTOM_SAVE, CHANNEL_RGB_MATRIX])
        return res is not None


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
    sat_boost: float = 1.45,
    min_sat: float = 0.0,
    val_scale: float = 1.0,
    min_val: float = 0.0,
    max_val: float = 1.0,
) -> tuple[float, float, float]:
    h, s, v = colorsys.rgb_to_hsv(*c)
    if s > 0.04:
        s = min(1.0, max(min_sat, s * sat_boost))
    v = max(min_val, min(max_val, v * val_scale))
    return colorsys.hsv_to_rgb(h, s, v)


def rgb01_to_qmk_hs(c: tuple[float, float, float]) -> tuple[int, int]:
    h, s, _ = colorsys.rgb_to_hsv(*c)
    return (int(round(h * 255.0)) % 256, max(0, min(255, int(round(s * 255.0)))))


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
    # Exact same perceptual gamma (1.45) as OpenLinkHub PC RGB
    g = 1.45
    r = int(max(0.0, min(1.0, c[0] * brightness)) ** g * 255.0 + 0.5)
    gr = int(max(0.0, min(1.0, c[1] * brightness)) ** g * 255.0 + 0.5)
    b = int(max(0.0, min(1.0, c[2] * brightness)) ** g * 255.0 + 0.5)
    return (r, gr, b)


def extract_palette(scheme_path: Path = SCHEME_PATH) -> dict[str, tuple[float, float, float]]:
    """Extract the exact same 5-color vibrant living palette as openlinkhub-rgb.py."""
    fallback = {
        "deep": (0.24, 0.30, 0.72),
        "primary": (0.45, 0.55, 0.98),
        "secondary": (0.55, 0.38, 0.90),
        "tertiary": (0.85, 0.45, 0.92),
        "lightest": (0.98, 0.92, 1.0),
    }
    if not scheme_path.is_file():
        return fallback
    try:
        data = json.loads(scheme_path.read_text(encoding="utf-8"))
        cols = data.get("colours") or data.get("colors") or {}
    except Exception:
        return fallback

    def pick(*keys: str, default: tuple[float, float, float]) -> tuple[float, float, float]:
        for k in keys:
            c = hex_to_rgb01(cols.get(k, ""))
            if c is not None:
                return c
        return default

    raw_deep = pick("primaryContainer", "secondaryContainer", "surfaceContainerHigh", default=fallback["deep"])
    raw_primary = pick("primary_paletteKeyColor", "primary", "sky", default=fallback["primary"])
    raw_secondary = pick("secondary_paletteKeyColor", "secondary", "mauve", default=fallback["secondary"])
    raw_tertiary = pick("tertiary_paletteKeyColor", "tertiary", "pink", default=fallback["tertiary"])

    # Pick the scheme's brightest color for the wandering bioluminescent currents
    light_candidates = [
        pick("primaryFixed", default=raw_primary),
        pick("tertiaryFixed", default=raw_tertiary),
        pick("secondaryFixed", default=raw_secondary),
        pick("onPrimaryContainer", default=raw_primary),
        pick("primary", default=raw_primary),
    ]
    raw_lightest = max(light_candidates, key=luminance)

    _, p_sat, _ = colorsys.rgb_to_hsv(*raw_primary)
    min_sat = 0.0 if p_sat < 0.05 else 0.75

    return {
        "deep": tune_for_led(raw_deep, sat_boost=1.65, min_sat=min_sat * 0.95, val_scale=1.25, min_val=0.52, max_val=0.90),
        "primary": tune_for_led(raw_primary, sat_boost=1.60, min_sat=min_sat, val_scale=1.18, min_val=0.68, max_val=0.98),
        "secondary": tune_for_led(raw_secondary, sat_boost=1.60, min_sat=min_sat * 0.92, val_scale=1.18, min_val=0.64, max_val=0.96),
        "tertiary": tune_for_led(raw_tertiary, sat_boost=1.65, min_sat=min_sat, val_scale=1.20, min_val=0.68, max_val=0.98),
        "lightest": tune_for_led(raw_lightest, sat_boost=1.15, min_sat=min_sat * 0.25, val_scale=1.15, min_val=0.92, max_val=1.00),
    }


class LivingWisp:
    """Organic wandering bioluminescent current (exact match to openlinkhub-rgb.py)."""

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
        if now >= self.next_nudge:
            # Allow rich 360-degree turns (vertical, diagonal, horizontal loops)
            self.turn_rate = random.uniform(-2.3, 2.3)
            self.speed = self.base_speed * random.uniform(0.75, 1.45)
            self.next_nudge = now + random.uniform(0.65, 1.9)

        self.angle += self.turn_rate * dt + 0.55 * math.sin(now * 0.85 + self.phase) * dt

        # Soft edge steering near the full 0..1 perimeter so wisps travel all the way
        # from F-row to Spacebar and left sideglow to right sideglow, then curve back.
        cx, cy = 0.50, 0.50
        if self.x < 0.04 or self.x > 0.96 or self.y < 0.04 or self.y > 0.96:
            target = math.atan2(cy - self.y, cx - self.x)
            diff = (target - self.angle + math.pi) % math.tau - math.pi
            self.angle += diff * min(1.0, dt * 3.6)

        for other in others:
            if other is self:
                continue
            ox = self.x - other.x
            oy = self.y - other.y
            d2 = ox * ox + oy * oy
            if 0.0001 < d2 < 0.08:
                away = math.atan2(oy, ox)
                diff = (away - self.angle + math.pi) % math.tau - math.pi
                self.angle += diff * min(1.0, dt * 1.6)

        # Equal perceptual velocity in X and Y across the wide 6-row keyboard
        self.x = max(0.0, min(1.0, self.x + math.cos(self.angle) * self.speed * dt))
        self.y = max(0.0, min(1.0, self.y + math.sin(self.angle) * self.speed * 1.35 * dt))

        self.trail.insert(0, (self.x, self.y))
        if len(self.trail) > 12:
            self.trail.pop()


def load_state() -> dict:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    if STATE_FILE.is_file():
        try:
            data = json.loads(STATE_FILE.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                return data
        except Exception:
            pass
    return {"mode": "scheme", "baseBrightness": 255}


def save_state(state: dict) -> None:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    STATE_FILE.write_text(json.dumps(state, indent=2) + "\n", encoding="utf-8")


def is_daemon_running() -> int | None:
    if not PID_FILE.is_file():
        return None
    try:
        pid = int(PID_FILE.read_text(encoding="utf-8").strip())
        os.kill(pid, 0)
        cmdline = Path(f"/proc/{pid}/cmdline").read_text(errors="ignore")
        if "gmmk-pro-rgb.py" in cmdline:
            return pid
    except Exception:
        pass
    return None


def stop_daemon() -> None:
    pid = is_daemon_running()
    if pid is None:
        return
    try:
        os.kill(pid, signal.SIGTERM)
    except OSError:
        return
    deadline = time.monotonic() + 2.0
    while time.monotonic() < deadline:
        try:
            os.kill(pid, 0)
            time.sleep(0.05)
        except OSError:
            break


def start_daemon_bg() -> None:
    if is_daemon_running() is not None:
        return
    script = str(Path(__file__).resolve())
    subprocess.Popen(
        [sys.executable, script, "daemon"],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    deadline = time.monotonic() + 0.4
    while time.monotonic() < deadline:
        if is_daemon_running() is not None:
            return
        time.sleep(0.02)


def get_status() -> dict:
    dev_path, perm = find_via_hidraw()
    st = load_state()
    mode = st.get("mode", "off")
    pid = is_daemon_running()
    out: dict = {
        "connected": dev_path is not None,
        "permission": perm,
        "directSupported": False,
        "device": dev_path or "",
        "mode": mode,
        "running": pid is not None,
        "baseBrightness": int(st.get("baseBrightness", 255)),
        "effect": -1,
        "effectName": "",
        "brightness": int(st.get("baseBrightness", 255)),
        "speed": 128,
        "hue": 0,
        "sat": 0,
    }
    if dev_path and perm:
        dev = ViaDevice(dev_path)
        try:
            direct_ok, _ = dev.query_direct()
            out["directSupported"] = direct_ok
            rgb = dev.get_rgb_state()
            if rgb:
                out.update(rgb)
                out["effectName"] = EFFECT_NAME_MAP.get(rgb["effect"], f"Effect #{rgb['effect']}")
        finally:
            dev.close()
    return out


def apply_scheme_once(dev: ViaDevice | None = None) -> bool:
    own = dev is None
    if own:
        path, perm = find_via_hidraw()
        if not path or not perm:
            return False
        dev = ViaDevice(path)
    try:
        pal = extract_palette()
        hue, sat = rgb01_to_qmk_hs(pal["primary"])
        return dev.set_color(hue, sat)
    finally:
        if own:
            dev.close()


def run_daemon() -> int:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    lock_fd = os.open(str(LOCK_FILE), os.O_CREAT | os.O_RDWR, 0o600)
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return 0

    PID_FILE.write_text(str(os.getpid()), encoding="utf-8")
    running = True

    def handle_sig(_signum, _frame):
        nonlocal running
        running = False

    signal.signal(signal.SIGTERM, handle_sig)
    signal.signal(signal.SIGINT, handle_sig)

    dev: ViaDevice | None = None
    cur_path: str | None = None
    direct_supported = False
    direct_led_count = 0
    try:
        last_scheme_mtime_ns: int = SCHEME_PATH.stat().st_mtime_ns if SCHEME_PATH.is_file() else 0
    except OSError:
        last_scheme_mtime_ns = 0
    scheme_pending_since: float = 0.0
    last_state_mtime_ns: int = -1
    mode = load_state().get("mode", "scheme")
    base_brightness = int(load_state().get("baseBrightness", 255))
    effect_speed = int(load_state().get("effectSpeed", 128))

    pal_cur = extract_palette()
    pal_prev = dict(pal_cur)
    fade_start = time.monotonic() - CROSSFADE_SECONDS
    last_sent_hs: tuple[int, int] | None = None
    last_sent_br: int | None = None
    applied_scheme_to_dev = False

    wisps = [
        LivingWisp(0.18, 0.15, 0.95,  base_speed=0.29, radius=0.14, intensity=1.00),
        LivingWisp(0.82, 0.85, -2.15, base_speed=0.26, radius=0.13, intensity=0.92),
        LivingWisp(0.50, 0.10, 1.55,  base_speed=0.23, radius=0.12, intensity=0.84),
        LivingWisp(0.30, 0.90, -0.75, base_speed=0.21, radius=0.11, intensity=0.78),
    ]
    last_frame = time.monotonic()

    try:
        while running:
            # Reload saved state (mode / baseBrightness) when changed
            try:
                st_m = STATE_FILE.stat().st_mtime_ns if STATE_FILE.is_file() else 0
            except OSError:
                st_m = 0
            if st_m != last_state_mtime_ns:
                last_state_mtime_ns = st_m
                st = load_state()
                new_mode = st.get("mode", "off")
                new_br = int(st.get("baseBrightness", 255))
                effect_speed = int(st.get("effectSpeed", 128))
                if new_mode == "off":
                    break
                if new_mode != mode:
                    if mode == "living" and dev is not None and direct_supported:
                        dev.set_direct_mode(False)
                    mode = new_mode
                    applied_scheme_to_dev = False
                    last_sent_hs = None
                    if mode == "scheme" and dev is not None:
                        dev.set_brightness(new_br, save=False)
                base_brightness = new_br

            # Reload Caelestia scheme.json when changed (debounced 150ms for multi-write bursts)
            try:
                sc_m = SCHEME_PATH.stat().st_mtime_ns if SCHEME_PATH.is_file() else 0
            except OSError:
                sc_m = 0
            now_mono = time.monotonic()
            if sc_m != last_scheme_mtime_ns:
                last_scheme_mtime_ns = sc_m
                scheme_pending_since = now_mono
            if scheme_pending_since > 0.0 and (now_mono - scheme_pending_since) >= 0.15:
                scheme_pending_since = 0.0
                pal_prev = dict(pal_cur)
                pal_cur = extract_palette()
                fade_start = now_mono
                applied_scheme_to_dev = False

            # Hotplug discovery
            path, perm = find_via_hidraw()
            if not path or not perm:
                if dev is not None:
                    dev.close()
                    dev = None
                    cur_path = None
                direct_supported = False
                applied_scheme_to_dev = False
                last_sent_hs = None
                time.sleep(1.5)
                continue

            if dev is None or cur_path != path:
                if dev is not None:
                    dev.close()
                dev = ViaDevice(path)
                cur_path = path
                direct_supported, direct_led_count = dev.query_direct()
                applied_scheme_to_dev = False
                last_sent_hs = None
                rgb = dev.get_rgb_state()
                if rgb and rgb["brightness"] > 0:
                    st = load_state()
                    if "baseBrightness" not in st:
                        base_brightness = rgb["brightness"]
                        st["baseBrightness"] = base_brightness
                        save_state(st)

            if mode == "scheme":
                if not applied_scheme_to_dev:
                    if direct_supported:
                        dev.set_direct_mode(False)
                    hue, sat = rgb01_to_qmk_hs(pal_cur["primary"])
                    if dev.set_color(hue, sat):
                        applied_scheme_to_dev = True
                        last_sent_hs = (hue, sat)
                    else:
                        dev.close()
                        dev = None
                time.sleep(0.5)

            elif mode == "living" and direct_supported:
                now = time.monotonic()
                dt = min(0.1, max(0.005, now - last_frame))
                last_frame = now
                speed_mul = 0.45 + (effect_speed / 255.0) * 1.40

                alpha = (now - fade_start) / CROSSFADE_SECONDS
                if alpha >= 1.0:
                    active_pal = pal_cur
                else:
                    s = alpha * alpha * (3.0 - 2.0 * alpha)
                    active_pal = {k: lerp_rgb(pal_prev[k], pal_cur[k], s) for k in pal_cur}

                for w in wisps:
                    w.step(dt * speed_mul, now, wisps)

                # Exact same 2D living bioluminescent math as OpenLinkHub PC RGB
                breath = 0.84 + 0.14 * math.sin(now * 0.55)
                deep = active_pal["deep"]
                pri = active_pal["primary"]
                sec = active_pal["secondary"]
                ter = active_pal["tertiary"]
                light = active_pal["lightest"]

                wisp_samples: list[tuple[float, float, float, float]] = []
                for w in wisps:
                    inv_r2_head = 1.0 / (w.radius * w.radius)
                    wisp_samples.append((w.x, w.y, inv_r2_head, w.intensity))
                    for idx_t, falloff, r_mult in ((3, 0.56, 0.90), (7, 0.30, 0.78), (11, 0.14, 0.65)):
                        tx, ty = w.trail[idx_t]
                        r_t = w.radius * r_mult
                        wisp_samples.append((tx, ty, 1.0 / (r_t * r_t), w.intensity * falloff))

                coords = LED_COORDS_98[: (direct_led_count or 98)]
                frame_rgb: list[tuple[int, int, int]] = []
                for x, y in coords:
                    # Multi-directional organic background waves (horizontal, vertical & diagonal)
                    w1 = 0.5 + 0.5 * math.sin(x * 3.4 + y * 4.2 + now * 0.45)
                    w2 = 0.5 + 0.5 * math.sin(x * -2.8 + y * 4.8 - now * 0.36 + 1.3)
                    dist_center = math.hypot(x - 0.50, y - 0.50)
                    w3 = 0.5 + 0.5 * math.sin(dist_center * 5.8 - now * 0.68)

                    bg_mix_1 = lerp_rgb(deep, pri, 0.25 + 0.75 * w1)
                    bg_mix_2 = lerp_rgb(sec, ter, w2)
                    bg = lerp_rgb(bg_mix_1, bg_mix_2, 0.38 + 0.34 * w3)
                    bg_r = bg[0] * breath
                    bg_g = bg[1] * breath
                    bg_b = bg[2] * breath

                    # Tight localized 2D glowing orbs so vertical, diagonal, and horizontal
                    # paths are distinctly visible across all 6 key rows + side diffuser bars!
                    glow = 0.0
                    for sx, sy, inv_r2, inten in wisp_samples:
                        dx = x - sx
                        dy = (y - sy) * 0.95
                        d2 = dx * dx + dy * dy
                        if d2 < 0.14:
                            g = inten * math.exp(-d2 * inv_r2 * 2.8)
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
                    frame_rgb.append(gamma_encode_u8(out_c, 1.0))

                if not dev.write_frame_direct(frame_rgb):
                    dev.close()
                    dev = None
                    continue

                elapsed = time.monotonic() - now
                sleep_for = (1.0 / DIRECT_FPS) - elapsed
                if sleep_for > 0.001:
                    time.sleep(sleep_for)

            elif mode == "living":
                # Fallback single-color living glide for stock VIA boards without 0xF0 firmware
                now = time.monotonic()
                fade_t = min(1.0, max(0.0, (now - fade_start) / CROSSFADE_SECONDS))
                p_prim = lerp_rgb(pal_prev["primary"], pal_cur["primary"], fade_t)
                p_sec = lerp_rgb(pal_prev["secondary"], pal_cur["secondary"], fade_t)
                p_tert = lerp_rgb(pal_prev["tertiary"], pal_cur["tertiary"], fade_t)
                p_light = lerp_rgb(pal_prev["lightest"], pal_cur["lightest"], fade_t)

                w1 = 0.5 + 0.5 * math.sin(now * 0.42)
                w2 = 0.5 + 0.5 * math.sin(now * 0.27 + 1.9)
                bg = lerp_rgb(p_prim, p_sec, w1 * 0.65)
                bg = lerp_rgb(bg, p_tert, w2 * 0.55)
                pulse = max(0.0, math.sin(now * 0.68 + 0.7 * math.sin(now * 0.23))) ** 3
                rgb_col = lerp_rgb(bg, p_light, pulse * 0.62)

                hue, sat = rgb01_to_qmk_hs(rgb_col)
                breath = 0.80 + 0.20 * (0.5 + 0.5 * math.sin(now * 0.55 + pulse * 1.4))
                target_br = max(24, min(255, int(round(base_brightness * breath))))

                ok = True
                if last_sent_hs != (hue, sat):
                    ok = dev.set_color(hue, sat)
                    if ok:
                        last_sent_hs = (hue, sat)
                if ok and last_sent_br != target_br and abs((last_sent_br or -99) - target_br) >= 2:
                    ok = dev.set_brightness(target_br, save=False)
                    if ok:
                        last_sent_br = target_br
                if not ok:
                    dev.close()
                    dev = None
                    last_sent_hs = None
                    last_sent_br = None

                time.sleep(1.0 / FALLBACK_LIVING_FPS)
            else:
                break
    finally:
        if dev is not None:
            if direct_supported:
                dev.set_direct_mode(False)
            elif mode == "living":
                dev.set_brightness(base_brightness, save=False)
            dev.close()
        try:
            PID_FILE.unlink(missing_ok=True)
        except OSError:
            pass
        try:
            os.close(lock_fd)
        except OSError:
            pass

    return 0


def main() -> int:
    args = sys.argv[1:]
    cmd = args[0] if args else "status"

    if cmd == "status":
        print(json.dumps(get_status()))
        return 0

    if cmd == "effects":
        print(json.dumps([{"id": eid, "name": name, "desc": desc} for eid, name, desc in QMK_EFFECTS]))
        return 0

    if cmd == "mode":
        if len(args) < 2 or args[1] not in ("scheme", "living", "off"):
            print("Usage: gmmk-pro-rgb.py mode <scheme|living|off>", file=sys.stderr)
            return 2
        new_mode = args[1]
        st = load_state()
        path, perm = find_via_hidraw()
        cur_rgb = None
        direct_ok = False
        if path and perm:
            dev = ViaDevice(path)
            try:
                direct_ok, _ = dev.query_direct()
                cur_rgb = dev.get_rgb_state()
                if cur_rgb and st.get("mode") != "living" and cur_rgb["brightness"] > 0:
                    st["baseBrightness"] = cur_rgb["brightness"]
            finally:
                dev.close()
        st["mode"] = new_mode
        save_state(st)

        if new_mode == "off":
            stop_daemon()
            if path and perm:
                dev = ViaDevice(path)
                try:
                    if direct_ok:
                        dev.set_direct_mode(False)
                    dev.set_brightness(int(st.get("baseBrightness", 255)), save=False)
                finally:
                    dev.close()
        else:
            if path and perm:
                dev = ViaDevice(path)
                try:
                    cur_eff = cur_rgb["effect"] if cur_rgb else 1
                    if new_mode == "scheme":
                        if direct_ok:
                            dev.set_direct_mode(False)
                        if cur_eff == 42:
                            dev.set_effect(44, save=True)
                        elif cur_eff == 41:
                            dev.set_effect(43, save=True)
                        elif cur_eff in RAINBOW_ONLY_EFFECTS:
                            dev.set_effect(1, save=True)
                        apply_scheme_once(dev)
                        dev.set_brightness(int(st.get("baseBrightness", 255)), save=False)
                    elif new_mode == "living":
                        if direct_ok:
                            # Ensure RGB matrix is enabled (not All Off) so indicator hook runs;
                            # preserve user's chosen QMK effect for when they exit Living Sync!
                            if cur_eff == 0:
                                dev.set_effect(1, save=True)
                            dev.set_brightness(int(st.get("baseBrightness", 255)), save=False)
                        else:
                            if cur_eff in RAINBOW_ONLY_EFFECTS or cur_eff in REACTIVE_DARK_EFFECTS:
                                dev.set_effect(1, save=True)
                            apply_scheme_once(dev)
                finally:
                    dev.close()
            start_daemon_bg()
        print(json.dumps(get_status()))
        return 0

    if cmd == "effect":
        if len(args) < 2:
            return 2
        eid = int(args[1])
        st = load_state()
        # Selecting a built-in QMK effect while in Living Direct mode switches cleanly to Scheme Sync
        # so the chosen QMK effect is immediately visible!
        switched_from_living = (st.get("mode") == "living")
        if switched_from_living:
            st["mode"] = "scheme"
            save_state(st)
        path, perm = find_via_hidraw()
        if path and perm:
            dev = ViaDevice(path)
            try:
                direct_ok, _ = dev.query_direct()
                if direct_ok and switched_from_living:
                    dev.set_direct_mode(False)
                dev.set_effect(eid, save=True)
                if st.get("mode") == "scheme":
                    apply_scheme_once(dev)
            finally:
                dev.close()
        print(json.dumps(get_status()))
        return 0

    if cmd in ("brightness", "brightness-live"):
        if len(args) < 2:
            return 2
        val = max(0, min(255, int(args[1])))
        save_eeprom = (cmd == "brightness")
        st = load_state()
        st["baseBrightness"] = val
        save_state(st)
        path, perm = find_via_hidraw()
        if path and perm:
            dev = ViaDevice(path)
            try:
                dev.set_brightness(val, save=save_eeprom)
            finally:
                dev.close()
        if save_eeprom:
            print(json.dumps(get_status()))
        return 0

    if cmd in ("speed", "speed-live"):
        if len(args) < 2:
            return 2
        val = max(0, min(255, int(args[1])))
        save_eeprom = (cmd == "speed")
        st = load_state()
        st["effectSpeed"] = val
        save_state(st)
        path, perm = find_via_hidraw()
        if path and perm:
            dev = ViaDevice(path)
            try:
                dev.set_speed(val, save=save_eeprom)
            finally:
                dev.close()
        if save_eeprom:
            print(json.dumps(get_status()))
        return 0

    if cmd == "sync-once":
        apply_scheme_once()
        print(json.dumps(get_status()))
        return 0

    if cmd == "autostart":
        st = load_state()
        if st.get("mode", "scheme") in ("scheme", "living"):
            start_daemon_bg()
        return 0

    if cmd == "daemon":
        return run_daemon()

    print(f"Unknown command: {cmd}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
