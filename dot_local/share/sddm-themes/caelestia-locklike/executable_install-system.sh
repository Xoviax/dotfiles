#!/usr/bin/env bash
# One-shot system installer for Caelestia Locklike SDDM (Wayland via kwin_wayland + NVIDIA Early KMS)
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

echo "==> [1/5] Ensuring sddm + Qt6 Multimedia packages & installing theme to $THEME_DST..."
pacman -S --needed --noconfirm sddm qt6-multimedia qt6-multimedia-ffmpeg
mkdir -p "$THEME_DST"
cp -f "$THEME_SRC/Main.qml" "$THEME_SRC/metadata.desktop" "$THEME_SRC/theme.conf" "$THEME_DST/"
chmod 755 "$THEME_DST"
chmod 644 "$THEME_DST/Main.qml" "$THEME_DST/metadata.desktop" "$THEME_DST/theme.conf"

echo "==> [2/5] Setting up shared dynamic wallpaper/color directory ($STATE_DIR)..."
mkdir -p "$STATE_DIR"
chown "$TARGET_USER:sddm" "$STATE_DIR"
chmod 755 "$STATE_DIR"

# Run initial sync as user so current wallpaper + Material 3 palette are immediately present
chmod +x "$TARGET_HOME/.config/caelestia/scripts/sync-sddm.sh"
su - "$TARGET_USER" -c "caelestia scheme set -n dynamic >/dev/null 2>&1 || true; $TARGET_HOME/.config/caelestia/scripts/sync-sddm.sh"

echo "==> [3/5] Syncing 4-monitor KWin layout to SDDM Wayland..."
if [[ -f "$TARGET_HOME/.config/kwinoutputconfig.json" ]]; then
    install -d -o sddm -g sddm -m 755 /var/lib/sddm/.config
    install -o "$TARGET_USER" -g sddm -m 644 "$TARGET_HOME/.config/kwinoutputconfig.json" "$STATE_DIR/kwinoutputconfig.json"
    ln -sfn "$STATE_DIR/kwinoutputconfig.json" /var/lib/sddm/.config/kwinoutputconfig.json
    echo "    Linked /var/lib/sddm/.config/kwinoutputconfig.json -> $STATE_DIR/kwinoutputconfig.json"
else
    echo "    Note: $TARGET_HOME/.config/kwinoutputconfig.json not found; KWin will auto-detect outputs."
fi

echo "==> [4/5] Configuring SDDM for Wayland (kwin_wayland) + caelestia-locklike..."
mkdir -p /etc/sddm.conf.d
if [[ -f /etc/sddm.conf && ! -f /etc/sddm.conf.pre-caelestia.bak ]]; then
    cp -a /etc/sddm.conf /etc/sddm.conf.pre-caelestia.bak
fi
if [[ -f /etc/sddm.conf.d/theme.conf ]]; then
    mv -f /etc/sddm.conf.d/theme.conf /etc/sddm.conf.theme.pre-caelestia.bak
fi

# Keep /etc/sddm.conf clean so it doesn't override /etc/sddm.conf.d/10-caelestia.conf
cat > /etc/sddm.conf <<'EOF'
[Autologin]
Session=hyprland
EOF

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

echo "==> [5/5] Enabling NVIDIA Early KMS in /etc/mkinitcpio.conf..."
if [[ ! -f /etc/mkinitcpio.conf.pre-caelestia.bak ]]; then
    cp -a /etc/mkinitcpio.conf /etc/mkinitcpio.conf.pre-caelestia.bak
fi

if grep -qE '^MODULES=\(.*nvidia_drm' /etc/mkinitcpio.conf; then
    echo "    NVIDIA modules already present in /etc/mkinitcpio.conf."
else
    if grep -qE '^MODULES=\(\s*\)$' /etc/mkinitcpio.conf; then
        sed -i 's/^MODULES=(\s*)$/MODULES=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)/' /etc/mkinitcpio.conf
    else
        sed -i 's/^MODULES=(\(.*\))$/MODULES=(\1 nvidia nvidia_modeset nvidia_uvm nvidia_drm)/' /etc/mkinitcpio.conf
    fi
    echo "    Updated MODULES line:"
    grep '^MODULES=' /etc/mkinitcpio.conf
    echo "==> Rebuilding initramfs & updating Limine boot entries via limine-mkinitcpio..."
    limine-mkinitcpio
fi

echo ""
echo "Done! Verification:"
ls -la "$STATE_DIR"
echo "You can preview the theme live right now (without logging out) with:"
echo "  sddm-greeter-qt6 --test-mode --theme $THEME_DST"
