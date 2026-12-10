#!/usr/bin/env bash
# Private Internet Access (PIA) wrapper & live server-sync for Caelestia Shell's VPN service.
# - `connect`    : enables PIA background mode, connects, syncs server name/interface, waits for Connected
# - `disconnect` : disconnects PIA and waits cleanly for Disconnected
# - `sync`       : writes active PIA server region & interface (tun0/wgpia0) into ~/.config/caelestia/shell.json
# - `watch`      : event-driven daemon (zero polling) that keeps Caelestia's PIA server & interface live-synced

set -euo pipefail

PIACTL="$(command -v piactl 2>/dev/null || echo /opt/piavpn/bin/piactl)"
SHELL_JSON="${XDG_CONFIG_HOME:-$HOME/.config}/caelestia/shell.json"

if [[ ! -x "$PIACTL" ]]; then
    echo "piactl not found (is piavpn-bin installed?)" >&2
    exit 1
fi

sync_caelestia_label() {
    [[ -f "$SHELL_JSON" ]] || return 0
    local region proto
    region="$("$PIACTL" get region 2>/dev/null | tr -d '\r\n' || true)"
    proto="$("$PIACTL" get protocol 2>/dev/null | tr -d '\r\n' || true)"

    python3 - "$SHELL_JSON" "$region" "$proto" <<'PY'
import json, os, sys, tempfile

path, region, proto = sys.argv[1], sys.argv[2].strip(), sys.argv[3].strip().lower()

def fmt_region(r: str) -> str:
    if not r or r.lower() == "unknown":
        return ""
    if r.lower() == "auto":
        return "Auto"
    r = r.replace("-streaming-optimized", " (Streaming)")
    parts = r.split("-")
    out = []
    for i, part in enumerate(parts):
        if i == 0 and len(part) == 2 and part.isalpha():
            out.append(part.upper())
        else:
            # Keep parenthesized suffix intact while title-casing words
            words = []
            for w in part.split(" "):
                if w.startswith("(") and w.endswith(")"):
                    words.append(w)
                elif len(w) <= 2 and w.lower() in {"uk", "us", "ua", "de", "nl", "jp", "ca", "au", "nz", "ch", "se", "no", "dk", "fi", "fr", "es", "it", "pt", "br", "mx", "sg", "hk", "tw", "kr", "in", "za", "ae", "il", "tr", "pl", "cz", "at", "be", "ie", "ro", "bg", "gr", "hu", "sk", "si", "hr", "rs", "ba", "mk", "al", "lt", "lv", "ee", "is", "lu", "mt", "cy", "md", "ge", "am", "kz", "vn", "th", "my", "ph", "id", "ar", "cl", "co", "pe", "ve", "ec", "uy", "pa", "cr", "gt", "eg", "ma", "ng", "ke", "sa", "qa", "dc"}:
                    words.append(w.upper())
                else:
                    words.append(w.capitalize())
            out.append(" ".join(words))
    return " ".join(out)

label = fmt_region(region)
display = f"Private Internet Access · {label}" if label else "Private Internet Access"
iface = "wgpia0" if proto == "wireguard" else ("tun0" if proto == "openvpn" else "")

try:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
except Exception:
    sys.exit(0)

providers = data.get("utilities", {}).get("vpn", {}).get("provider", [])
changed = False
for p in providers:
    if isinstance(p, dict) and (p.get("id") == "vpn-pia" or p.get("name") == "pia"):
        if p.get("displayName") != display:
            p["displayName"] = display
            changed = True
        if iface and p.get("interface") != iface:
            p["interface"] = iface
            changed = True

if not changed:
    sys.exit(0)

parent = os.path.dirname(path)
fd, tmp = tempfile.mkstemp(dir=parent, prefix=".shell.json.")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=4, ensure_ascii=False)
        f.write("\n")
    os.replace(tmp, path)
except Exception:
    try:
        os.unlink(tmp)
    except OSError:
        pass
    raise
PY
}

case "${1:-}" in
    sync)
        sync_caelestia_label
        ;;
    watch)
        exec 9>/tmp/caelestia-pia-watch.lock
        flock -n 9 || exit 0

        sync_caelestia_label || true

        # Event-driven listeners: only wake when PIA region or protocol changes
        (
            while true; do
                "$PIACTL" monitor region 2>/dev/null | while IFS= read -r _; do
                    sync_caelestia_label || true
                done
                sleep 5
            done
        ) &
        pid_region=$!

        (
            while true; do
                "$PIACTL" monitor protocol 2>/dev/null | while IFS= read -r _; do
                    sync_caelestia_label || true
                done
                sleep 5
            done
        ) &
        pid_proto=$!

        trap 'kill "$pid_region" "$pid_proto" 2>/dev/null || true' EXIT INT TERM
        wait "$pid_region" "$pid_proto"
        ;;
    connect)
        sync_caelestia_label || true
        "$PIACTL" background enable >/dev/null 2>&1 || true
        "$PIACTL" connect

        # Wait up to 20s for PIA to finish bringing up the tunnel interface
        for _ in $(seq 1 80); do
            state="$("$PIACTL" get connectionstate 2>/dev/null || true)"
            if [[ "$state" == "Connected" ]]; then
                sync_caelestia_label || true
                exit 0
            fi
            sleep 0.25
        done
        echo "Timed out waiting for Private Internet Access to connect (state: ${state:-unknown})" >&2
        exit 1
        ;;
    disconnect)
        "$PIACTL" disconnect

        # Wait up to 10s for the tunnel to tear down cleanly
        for _ in $(seq 1 50); do
            state="$("$PIACTL" get connectionstate 2>/dev/null || true)"
            if [[ "$state" == "Disconnected" ]]; then
                exit 0
            fi
            sleep 0.2
        done
        exit 0
        ;;
    *)
        echo "Usage: $0 <connect|disconnect|sync|watch>" >&2
        exit 2
        ;;
esac
