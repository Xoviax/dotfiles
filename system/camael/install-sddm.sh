#!/usr/bin/env bash
# One-shot system installer for Caelestia Locklike SDDM (Wayland via kwin_wayland)
# Adapted for this laptop (eDP-1 1920x1080, switching from plasmalogin to sddm)
# Usage: sudo /home/xoviax/.local/share/sddm-themes/caelestia-locklike/install-system.sh

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    echo "Please run with sudo: sudo $0" >&2
    exit 1
fi

TARGET_USER="${SUDO_USER:-xoviax}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
THEME_SRC="$TARGET_HOME/.local/share/sddm-themes/caelestia-locklike"
THEME_DST="/usr/share/sddm/themes/caelestia-locklike"
STATE_DIR="/var/lib/caelestia-sddm"

echo "==> [1/5] Installing sddm + Qt6 Multimedia packages..."
pacman -S --needed --noconfirm sddm qt6-multimedia qt6-multimedia-ffmpeg

echo "==> [2/5] Installing Caelestia Locklike SDDM theme to $THEME_DST..."
mkdir -p "$THEME_DST"
cp -f "$THEME_SRC/Main.qml" "$THEME_SRC/metadata.desktop" "$THEME_SRC/theme.conf" "$THEME_DST/"
chmod 755 "$THEME_DST"
chmod 644 "$THEME_DST/Main.qml" "$THEME_DST/metadata.desktop" "$THEME_DST/theme.conf"

echo "==> [3/5] Setting up shared dynamic wallpaper/color directory ($STATE_DIR)..."
mkdir -p "$STATE_DIR"
chown "$TARGET_USER:sddm" "$STATE_DIR"
chmod 755 "$STATE_DIR"

chmod +x "$TARGET_HOME/.config/caelestia/scripts/sync-sddm.sh"
su - "$TARGET_USER" -c "$TARGET_HOME/.config/caelestia/scripts/sync-sddm.sh"

if [[ -f "$TARGET_HOME/.config/kwinoutputconfig.json" ]]; then
    install -d -o sddm -g sddm -m 755 /var/lib/sddm/.config
    install -o "$TARGET_USER" -g sddm -m 644 "$TARGET_HOME/.config/kwinoutputconfig.json" "$STATE_DIR/kwinoutputconfig.json"
    ln -sfn "$STATE_DIR/kwinoutputconfig.json" /var/lib/sddm/.config/kwinoutputconfig.json
    echo "    Linked /var/lib/sddm/.config/kwinoutputconfig.json -> $STATE_DIR/kwinoutputconfig.json"
fi

echo "==> [4/5] Configuring SDDM for Wayland (kwin_wayland) + caelestia-locklike..."
mkdir -p /etc/sddm.conf.d
cat > /etc/sddm.conf.d/10-caelestia.conf <<'EOF'
[General]
DisplayServer=wayland
GreeterEnvironment=QT_WAYLAND_SHELL_INTEGRATION=layer-shell

[Wayland]
CompositorCommand=kwin_wayland --drm --no-lockscreen --no-global-shortcuts --locale1
EnableHiDPI=true

[Theme]
Current=caelestia-locklike
CursorTheme=breeze_cursors
CursorSize=24
EOF

echo "==> [5/5] Switching display manager from plasmalogin to sddm..."
systemctl disable plasmalogin.service || true
systemctl enable --force sddm.service

echo ""
echo "Done! Verification:"
ls -la /etc/systemd/system/display-manager.service "$STATE_DIR"
echo ""
echo "You can preview the theme live right now (without logging out) with:"
echo "  sddm-greeter-qt6 --test-mode --theme $THEME_DST"
echo ""
echo "Then reboot when ready to see the new SDDM login screen!"
