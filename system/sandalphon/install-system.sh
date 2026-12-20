#!/usr/bin/env bash
# Unified fresh-install system setup for sandalphon (Desktop: 4-monitor + HYTE Y70 + OpenLinkHub + Aura + GMMK Pro)
# Usage: sudo ~/.local/share/chezmoi/system/sandalphon/install-system.sh

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    echo "Please run with sudo: sudo $0" >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TARGET_USER="${SUDO_USER:-xoviax}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"

echo "==> [1/4] Installing Caelestia Wayland SDDM theme & NVIDIA Early KMS..."
SDDM_INSTALLER="$TARGET_HOME/.local/share/sddm-themes/caelestia-locklike/install-system.sh"
if [[ -x "$SDDM_INSTALLER" ]]; then
    SUDO_USER="$TARGET_USER" "$SDDM_INSTALLER"
else
    echo "    Skipped: $SDDM_INSTALLER not found (run 'chezmoi apply' first)." >&2
fi

echo "==> [2/4] Installing Caelestia Quickshell overlay pacman hook..."
install -Dm644 \
    "$REPO_ROOT/system/shared/etc/pacman.d/hooks/99-caelestia-sync-overlay.hook" \
    /etc/pacman.d/hooks/99-caelestia-sync-overlay.hook

echo "==> [3/4] Installing RGB HID udev rules (GMMK Pro VIA + ASUS Aura Motherboard)..."
install -Dm644 \
    "$REPO_ROOT/system/udev/50-gmmk-pro-via.rules" \
    /etc/udev/rules.d/50-gmmk-pro-via.rules
install -Dm644 \
    "$REPO_ROOT/system/udev/51-asus-aura-mb.rules" \
    /etc/udev/rules.d/51-asus-aura-mb.rules
udevadm control --reload-rules
udevadm trigger

echo "==> [4/4] Restoring OpenLinkHub config, fan labels, curves & enabling service..."
OLH_BACKUP="$SCRIPT_DIR/openlinkhub"
OLH_DST="/var/lib/openlinkhub"
if id -u openlinkhub >/dev/null 2>&1 && [[ -d "$OLH_DST" ]]; then
    WAS_ACTIVE=0
    if systemctl is-active --quiet openlinkhub.service; then
        WAS_ACTIVE=1
        systemctl stop openlinkhub.service
    fi

    install -d -o openlinkhub -g openlinkhub -m 755 \
        "$OLH_DST/database/profiles" \
        "$OLH_DST/database/temperatures" \
        "$OLH_DST/database/rgb" \
        "$OLH_DST/database/lcd/images"

    for f in config.json dashboard.json display.json; do
        if [[ -f "$OLH_BACKUP/$f" ]]; then
            install -o openlinkhub -g openlinkhub -m 644 "$OLH_BACKUP/$f" "$OLH_DST/$f"
        fi
    done

    for sub in profiles temperatures rgb lcd lcd/images; do
        [[ -d "$OLH_BACKUP/database/$sub" ]] || continue
        for f in "$OLH_BACKUP"/database/"$sub"/*; do
            [[ -f "$f" ]] || continue
            install -o openlinkhub -g openlinkhub -m 644 "$f" "$OLH_DST/database/$sub/$(basename "$f")"
        done
    done

    systemctl enable --now openlinkhub.service
    echo "    OpenLinkHub config restored & openlinkhub.service enabled (was_active=$WAS_ACTIVE)."
else
    echo "    Skipped OpenLinkHub restore: install 'openlinkhub' first, then re-run this script."
fi

echo "==> [5/5] Installing on-demand Ollama polkit rule & CUDA environment drop-in..."
install -Dm644 \
    "$SCRIPT_DIR/etc/polkit-1/rules.d/50-ollama.rules" \
    /etc/polkit-1/rules.d/50-ollama.rules
install -Dm644 \
    "$SCRIPT_DIR/etc/systemd/system/ollama.service.d/environment.conf" \
    /etc/systemd/system/ollama.service.d/environment.conf
systemctl daemon-reload
systemctl disable ollama.service >/dev/null 2>&1 || true

echo ""
echo "System setup complete! Now run (as your regular user, without sudo):"
echo "  systemctl --user daemon-reload"
echo "  systemctl --user enable --now caelestia-sddm-sync.path"
