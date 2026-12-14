#!/usr/bin/env python3
"""
Encrypted LAN Wayland Clipboard Sync (Text + Images) between sandalphon <-> camael.

- Uses `wl-paste --watch` (zero polling) + `wl-copy` (integrates natively with cliphist).
- Syncs both plain text and images (PNG / WebP / JPEG screenshots & copied images, up to 25 MB).
- Encrypted & authenticated end-to-end with AES-256-GCM using a local shared secret key
  at ~/.config/caelestia/clipsync.key (0600, never committed to git).
- Automatically skips password-manager copies (`x-kde-passwordManagerHint`).
- Resolves peers over LAN via mDNS (`camael.local` / `sandalphon.local`).

Usage:
  clipsync.py daemon [--peer HOST] [--port PORT]
  clipsync.py init-key
  clipsync.py pause | resume | toggle | status
"""

from __future__ import annotations

import base64
import fcntl
import hashlib
import hmac
import json
import os
import secrets
import shutil
import signal
import socket
import struct
import subprocess
import sys
import threading
import time
from pathlib import Path

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

MAGIC = b"CSY1"
BEACON_MAGIC = b"CSYD"
DEFAULT_PORT = 54821
MAX_PAYLOAD_BYTES = 25 * 1024 * 1024  # 25 MB
REPLAY_WINDOW_SECS = 30.0
DEDUP_COOLDOWN_SECS = 12.0

CONFIG_DIR = Path.home() / ".config" / "caelestia"
KEY_FILE = CONFIG_DIR / "clipsync.key"
PEER_FILE = CONFIG_DIR / "clipsync.peer"
STATE_DIR = Path.home() / ".local" / "state" / "caelestia"
PAUSE_FILE = STATE_DIR / "clipsync.paused"
LOCK_FILE = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / "caelestia-clipsync.lock"

IMAGE_MIMES = ("image/png", "image/webp", "image/jpeg")
TEXT_MIMES = ("text/plain;charset=utf-8", "text/plain", "UTF8_STRING")
SECRET_MIMES = (
    "x-kde-passwordmanagerhint",
    "application/x-password",
    "application/x-keepass",
)


def log(msg: str) -> None:
    print(f"[clipsync] {msg}", flush=True)


def notify(title: str, body: str) -> None:
    if shutil.which("notify-send"):
        subprocess.run(["notify-send", "-a", "ClipSync", title, body], check=False)


def get_hostname() -> str:
    return socket.gethostname().split(".")[0].lower()


def default_peer() -> str:
    if PEER_FILE.is_file():
        val = PEER_FILE.read_text(encoding="utf-8").strip()
        if val:
            return val
    host = get_hostname()
    if host == "sandalphon":
        return "camael"
    if host == "camael":
        return "sandalphon"
    return ""


def load_key() -> bytes | None:
    if not KEY_FILE.is_file():
        return None
    raw = KEY_FILE.read_text(encoding="utf-8").strip()
    try:
        key = base64.b64decode(raw)
        return key if len(key) == 32 else None
    except Exception:
        return None


def is_paused() -> bool:
    return PAUSE_FILE.exists()


def resolve_peer_ip(peer: str) -> str | None:
    if not peer:
        return None
    candidates = [peer]
    if "." not in peer:
        candidates.append(f"{peer}.local")

    for host in candidates:
        try:
            infos = socket.getaddrinfo(host, None, socket.AF_INET, socket.SOCK_STREAM)
            if infos:
                return infos[0][4][0]
        except OSError:
            pass

    if shutil.which("avahi-resolve"):
        for host in candidates:
            if not host.endswith(".local"):
                continue
            try:
                out = subprocess.check_output(
                    ["avahi-resolve", "-n", "-4", host],
                    text=True,
                    stderr=subprocess.DEVNULL,
                    timeout=1.5,
                ).strip()
                parts = out.split()
                if len(parts) >= 2:
                    return parts[1]
            except Exception:
                pass
    return None


def make_beacon(key: bytes, sender: str, port: int) -> bytes:
    body = json.dumps(
        {"sender": sender, "port": port, "ts": int(time.time())},
        separators=(",", ":"),
    ).encode("utf-8")
    sig = hmac.new(key, BEACON_MAGIC + body, hashlib.sha256).digest()
    return BEACON_MAGIC + sig + body


def parse_beacon(key: bytes, packet: bytes) -> dict | None:
    if len(packet) < 4 + 32 + 2 or packet[:4] != BEACON_MAGIC:
        return None
    sig = packet[4:36]
    body = packet[36:]
    expected = hmac.new(key, BEACON_MAGIC + body, hashlib.sha256).digest()
    if not hmac.compare_digest(sig, expected):
        return None
    try:
        meta = json.loads(body.decode("utf-8"))
    except Exception:
        return None
    if abs(time.time() - float(meta.get("ts", 0))) > REPLAY_WINDOW_SECS:
        return None
    return meta


def recv_exact(conn: socket.socket, n: int) -> bytes | None:
    chunks = bytearray()
    while len(chunks) < n:
        part = conn.recv(n - len(chunks))
        if not part:
            return None
        chunks.extend(part)
    return bytes(chunks)


def pack_message(key: bytes, sender: str, mime: str, data: bytes) -> bytes:
    meta = json.dumps(
        {
            "sender": sender,
            "mime": mime,
            "ts": time.time(),
            "sha256": hashlib.sha256(data).hexdigest(),
        },
        separators=(",", ":"),
    ).encode("utf-8")
    plaintext = struct.pack(">I", len(meta)) + meta + data
    nonce = secrets.token_bytes(12)
    ciphertext = AESGCM(key).encrypt(nonce, plaintext, MAGIC)
    return MAGIC + nonce + struct.pack(">I", len(ciphertext)) + ciphertext


def unpack_message(key: bytes, nonce: bytes, ciphertext: bytes) -> tuple[dict, bytes] | None:
    try:
        plaintext = AESGCM(key).decrypt(nonce, ciphertext, MAGIC)
    except Exception:
        return None
    if len(plaintext) < 4:
        return None
    meta_len = struct.unpack(">I", plaintext[:4])[0]
    if 4 + meta_len > len(plaintext):
        return None
    try:
        meta = json.loads(plaintext[4 : 4 + meta_len].decode("utf-8"))
    except Exception:
        return None
    data = plaintext[4 + meta_len :]
    if abs(time.time() - float(meta.get("ts", 0))) > REPLAY_WINDOW_SECS:
        return None
    if hashlib.sha256(data).hexdigest() != meta.get("sha256"):
        return None
    return meta, data


def read_local_clipboard() -> tuple[str, bytes] | None:
    try:
        types_out = subprocess.check_output(
            ["wl-paste", "--list-types"],
            text=True,
            stderr=subprocess.DEVNULL,
            timeout=1.5,
        )
    except Exception:
        return None

    offered = [t.strip() for t in types_out.splitlines() if t.strip()]
    if not offered:
        return None

    lower_set = {t.lower() for t in offered}
    if any(secret in t for t in lower_set for secret in SECRET_MIMES):
        log("Skipped sensitive password-manager clipboard entry")
        return None

    chosen_mime: str | None = None
    # Prefer images when offered (screenshots, Copy Image in browser)
    for m in IMAGE_MIMES:
        if m in offered:
            chosen_mime = m
            break
    if chosen_mime is None:
        for m in TEXT_MIMES:
            if m in offered:
                chosen_mime = m
                break
    if chosen_mime is None:
        return None

    try:
        res = subprocess.run(
            ["wl-paste", "--no-newline", "--type", chosen_mime],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=3.0,
        )
        if res.returncode != 0 or not res.stdout:
            return None
        data = res.stdout
    except Exception:
        return None

    if len(data) > MAX_PAYLOAD_BYTES:
        log(f"Skipped clipboard payload ({len(data)} bytes > limit)")
        return None

    # Normalize text MIME so peer's wl-copy serves standard UTF-8 text
    out_mime = "text/plain;charset=utf-8" if chosen_mime in TEXT_MIMES else chosen_mime
    return out_mime, data


def write_local_clipboard(mime: str, data: bytes) -> bool:
    try:
        # DEVNULL stdout/stderr so wl-copy's background fork never holds pipes open
        res = subprocess.run(
            ["wl-copy", "--type", mime],
            input=data,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3.0,
        )
        return res.returncode == 0
    except Exception as exc:
        log(f"wl-copy failed: {exc}")
        return False


class ClipSyncDaemon:
    def __init__(self, key: bytes, peer: str, port: int) -> None:
        self.key = key
        self.peer = peer
        self.port = port
        self.hostname = get_hostname()
        self.lock = threading.Lock()
        self.last_received_hash = ""
        self.last_received_at = 0.0
        self.last_sent_hash = ""
        self.last_sent_at = 0.0
        self.stop_event = threading.Event()
        self._cached_ip = ""
        self._cached_ip_at = 0.0

    def _content_hash(self, mime: str, data: bytes) -> str:
        return hashlib.sha256(mime.encode("utf-8") + b"\x00" + data).hexdigest()

    def _get_peer_ip(self) -> str | None:
        now = time.monotonic()
        with self.lock:
            if self._cached_ip and (now - self._cached_ip_at) < 45.0:
                return self._cached_ip
        ip = resolve_peer_ip(self.peer)
        if ip:
            with self.lock:
                self._cached_ip = ip
                self._cached_ip_at = now
        return ip

    def _set_peer_ip(self, ip: str, sender: str) -> None:
        peer_short = self.peer.split(".")[0].lower()
        if peer_short and sender.lower() != peer_short:
            return
        with self.lock:
            changed = self._cached_ip != ip
            self._cached_ip = ip
            self._cached_ip_at = time.monotonic()
        if changed:
            log(f"Discovered peer {sender} at {ip}")

    def _invalidate_peer_ip(self) -> None:
        with self.lock:
            self._cached_ip = ""
            self._cached_ip_at = 0.0

    def _send_beacon(self, sock: socket.socket, target_ip: str = "255.255.255.255") -> None:
        try:
            pkt = make_beacon(self.key, self.hostname, self.port)
            sock.sendto(pkt, (target_ip, self.port))
        except OSError:
            pass

    def _discovery_loop(self) -> None:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        try:
            sock.bind(("0.0.0.0", self.port))
        except OSError as exc:
            log(f"UDP discovery bind failed on :{self.port}: {exc}")
            sock.close()
            return
        sock.settimeout(1.0)
        last_bcast = 0.0
        try:
            while not self.stop_event.is_set():
                now = time.monotonic()
                if now - last_bcast >= 15.0:
                    self._send_beacon(sock, "255.255.255.255")
                    last_bcast = now
                try:
                    data, addr = sock.recvfrom(1024)
                except socket.timeout:
                    continue
                except OSError:
                    break
                meta = parse_beacon(self.key, data)
                if not meta:
                    continue
                sender = str(meta.get("sender", ""))
                if not sender or sender == self.hostname:
                    continue
                prev = self._cached_ip
                self._set_peer_ip(addr[0], sender)
                if prev != addr[0]:
                    # Immediately reply unicast so peer learns our IP even if mDNS differs
                    self._send_beacon(sock, addr[0])
        finally:
            sock.close()

    def _handle_client(self, conn: socket.socket, addr: tuple[str, int]) -> None:
        try:
            conn.settimeout(5.0)
            hdr = recv_exact(conn, 20)
            if not hdr or hdr[:4] != MAGIC:
                return
            nonce = hdr[4:16]
            clen = struct.unpack(">I", hdr[16:20])[0]
            if clen == 0 or clen > MAX_PAYLOAD_BYTES + 4096:
                return
            ciphertext = recv_exact(conn, clen)
            if not ciphertext:
                return
            unpacked = unpack_message(self.key, nonce, ciphertext)
            if unpacked is None:
                log(f"Rejected invalid/unauthenticated packet from {addr[0]}")
                return
            meta, data = unpacked
            sender = str(meta.get("sender", ""))
            mime = str(meta.get("mime", ""))
            if sender == self.hostname or not mime or not data:
                return
            self._set_peer_ip(addr[0], sender)
            if is_paused():
                return

            chash = self._content_hash(mime, data)
            with self.lock:
                self.last_received_hash = chash
                self.last_received_at = time.monotonic()

            if write_local_clipboard(mime, data):
                log(f"Received {mime} ({len(data)} B) from {sender} ({addr[0]})")
        except Exception as exc:
            log(f"Receive error from {addr[0]}: {exc}")
        finally:
            try:
                conn.close()
            except OSError:
                pass

    def _server_loop(self) -> None:
        srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        srv.bind(("0.0.0.0", self.port))
        srv.listen(8)
        srv.settimeout(1.0)
        log(f"Listening on 0.0.0.0:{self.port} (peer={self.peer or 'none'})")
        try:
            while not self.stop_event.is_set():
                try:
                    conn, addr = srv.accept()
                except socket.timeout:
                    continue
                except OSError:
                    break
                threading.Thread(
                    target=self._handle_client,
                    args=(conn, addr),
                    daemon=True,
                ).start()
        finally:
            srv.close()

    def _push_to_peer(self, mime: str, data: bytes) -> None:
        if not self.peer:
            return
        ip = self._get_peer_ip()
        if not ip:
            return
        packet = pack_message(self.key, self.hostname, mime, data)
        for attempt in range(2):
            try:
                with socket.create_connection((ip, self.port), timeout=1.5) as s:
                    s.settimeout(5.0)
                    s.sendall(packet)
                log(f"Sent {mime} ({len(data)} B) -> {self.peer} ({ip})")
                return
            except OSError:
                if attempt == 0:
                    self._invalidate_peer_ip()
                    ip = self._get_peer_ip()
                    if not ip:
                        return
                else:
                    return

    def _on_local_change(self) -> None:
        if is_paused() or not self.peer:
            return
        item = read_local_clipboard()
        if item is None:
            return
        mime, data = item
        chash = self._content_hash(mime, data)
        now = time.monotonic()

        with self.lock:
            if chash == self.last_received_hash and (now - self.last_received_at) < DEDUP_COOLDOWN_SECS:
                return
            if chash == self.last_sent_hash and (now - self.last_sent_at) < 2.0:
                return
            self.last_sent_hash = chash
            self.last_sent_at = now

        threading.Thread(target=self._push_to_peer, args=(mime, data), daemon=True).start()

    def run(self) -> None:
        srv_thread = threading.Thread(target=self._server_loop, daemon=True)
        srv_thread.start()
        disc_thread = threading.Thread(target=self._discovery_loop, daemon=True)
        disc_thread.start()

        while not self.stop_event.is_set():
            proc = subprocess.Popen(
                ["wl-paste", "--watch", "printf", "CHANGE\\n"],
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                text=True,
                bufsize=1,
            )
            assert proc.stdout is not None
            try:
                for line in proc.stdout:
                    if self.stop_event.is_set():
                        break
                    if line.strip() == "CHANGE":
                        self._on_local_change()
            finally:
                proc.terminate()
                try:
                    proc.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    proc.kill()
            if not self.stop_event.is_set():
                time.sleep(1.5)


def cmd_init_key() -> int:
    CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    if KEY_FILE.is_file() and load_key() is not None:
        print(f"Key already exists at {KEY_FILE} (leaving unchanged).")
    else:
        key_b64 = base64.b64encode(secrets.token_bytes(32)).decode("ascii")
        fd = os.open(KEY_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(key_b64 + "\n")
        os.chmod(KEY_FILE, 0o600)
        print(f"Generated 256-bit shared key at {KEY_FILE} (mode 0600).")
    return 0


def cmd_daemon(args: list[str]) -> int:
    peer = default_peer()
    port = DEFAULT_PORT
    i = 0
    while i < len(args):
        if args[i] == "--peer" and i + 1 < len(args):
            peer = args[i + 1]
            i += 2
        elif args[i] == "--port" and i + 1 < len(args):
            port = int(args[i + 1])
            i += 2
        else:
            i += 1

    key = load_key()
    if key is None:
        log(f"Missing or invalid {KEY_FILE}; run `clipsync.py init-key` first.")
        return 1

    lock_fd = open(LOCK_FILE, "w", encoding="utf-8")
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        log("Another clipsync daemon is already running; exiting.")
        return 0

    daemon = ClipSyncDaemon(key=key, peer=peer, port=port)

    def _stop(_sig, _frame):
        daemon.stop_event.set()

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)
    daemon.run()
    return 0


def main() -> int:
    cmd = sys.argv[1] if len(sys.argv) > 1 else "status"
    if cmd == "daemon":
        return cmd_daemon(sys.argv[2:])
    if cmd == "init-key":
        return cmd_init_key()
    if cmd == "pause":
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        PAUSE_FILE.touch()
        notify("Clipboard Sync Paused", "LAN clipboard sharing is paused")
        print("paused")
        return 0
    if cmd == "resume":
        PAUSE_FILE.unlink(missing_ok=True)
        notify("Clipboard Sync Resumed", f"Syncing with {default_peer() or 'peer'}")
        print("active")
        return 0
    if cmd == "toggle":
        if is_paused():
            PAUSE_FILE.unlink(missing_ok=True)
            notify("Clipboard Sync Resumed", f"Syncing with {default_peer() or 'peer'}")
            print("active")
        else:
            STATE_DIR.mkdir(parents=True, exist_ok=True)
            PAUSE_FILE.touch()
            notify("Clipboard Sync Paused", "LAN clipboard sharing is paused")
            print("paused")
        return 0
    if cmd == "status":
        peer = default_peer()
        ip = resolve_peer_ip(peer) if peer else None
        state = "paused" if is_paused() else "active"
        has_key = load_key() is not None
        print(f"state={state} host={get_hostname()} peer={peer} ({ip or 'unreachable'}) key={'ok' if has_key else 'missing'}")
        return 0
    print("Usage: clipsync.py [daemon | init-key | pause | resume | toggle | status]", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
