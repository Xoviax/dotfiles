<div align="center">

# ❄️ Xoviax's Dotfiles

*A custom **Caelestia Shell** + **Hyprland 0.57 (Native Lua)** desktop on **CachyOS**, combining **Omarchy keybinds**, live **Material 3 wallpaper theming**, a **4-monitor + HYTE Y70 Touch** layout, a custom **Wayland Caelestia SDDM** login screen, and an isolated **Catppuccin Mocha KDE Plasma** backup session.*

[![OS](https://img.shields.io/badge/OS-CachyOS%20%2F%20Arch%20Linux-blue?style=for-the-badge&logo=arch-linux)](https://cachyos.org)
[![WM](https://img.shields.io/badge/WM-Hyprland%200.57%20Lua-00b4d8?style=for-the-badge&logo=wayland)](https://hyprland.org)
[![Shell](https://img.shields.io/badge/Shell-Caelestia%20%2B%20Quickshell-cba6f7?style=for-the-badge)](https://github.com/caelestia-dots/shell)
[![Manager](https://img.shields.io/badge/Managed%20with-chezmoi-brightgreen?style=for-the-badge)](https://www.chezmoi.io)

> **Looking for the previous Waybar + Catppuccin Mocha Hyprland setup?** It is preserved on the [`legacy-waybar`](../../tree/legacy-waybar) branch and the `pre-caelestia-backup` tag.

</div>

---

## 🖥️ Architecture Overview

| Component | Hyprland (Primary) | KDE Plasma (Backup) |
| :--- | :--- | :--- |
| **Desktop Shell** | [Caelestia Shell](https://github.com/caelestia-dots/shell) (`caelestia-shell-git` + `quickshell-git`) on `DP-3` | KDE Plasma 6 (Catppuccin Mocha) |
| **Secondary Displays** | Custom Quickshell top-center workspace notches (`M3Shapes` + live app icons) on `DP-2` & `HDMI-A-1` | Standard Plasma panels |
| **Color Engine** | Dynamic Material 3 from active wallpaper (`caelestia-cli`) | Static Catppuccin Mocha (isolated) |
| **Terminal** | Kitty (`launch-kitty.sh` + live `sequences.txt` + Caelestia ASCII `fastfetch`) | Kitty (`mocha.conf`) |
| **File Manager** | Nautilus (auto-linked dynamic `gtk-4.0/gtk.css`) | Dolphin + Catppuccin GTK4 restored on login |
| **System Monitor** | `btop` via `~/.config/caelestia/btop.conf` (`caelestia.theme`) | `btop` via `~/.config/btop/btop.conf` (`catppuccin_mocha.theme`) |
| **HYTE Y70 Touch (`DP-1`)** | `hyte_y70_display.sh` (`tclock` ANSI accent + dynamic `btop`, Workspace 10) | `hyte_y70_kde.sh` + `kwinrulesrc` |
| **Login Manager** | Custom **Caelestia Locklike SDDM** on `kwin_wayland` (2-step unlock, dynamic wallpaper + Material 3 `Colors.qml` + `~/.face` avatar sync) | Same SDDM (session switcher built in) |
| **Keybinds** | Omarchy-prioritized binds + **`Super + K`** interactive Rofi cheat sheet (search + `Return` to execute) | Default Plasma shortcuts |

> Upstream Caelestia-managed directories (`~/.config/hypr/`, `~/.config/fish/config.fish`, `~/.config/fastfetch/`, `~/.config/starship.toml`) are intentionally **not** tracked here so `caelestia update` stays conflict-free. All personal customizations live cleanly under `~/.config/caelestia/`.

---

## 🖥️ Multi-Monitor Layout

- **`DP-3`** — Samsung Odyssey G5 (`2560×1440 @ 165Hz`, Workspaces `1–5`) · Main display (Caelestia bar, lockscreen card, SDDM wallpaper & login card)
- **`DP-2`** — LG 24GL600F (`1920×1080 @ 144Hz`, Workspaces `6–7`) · Top-center Quickshell workspace notch, blurred lock wallpaper
- **`HDMI-A-1`** — BenQ GW2470 (`1920×1080`, 90° portrait, Workspaces `8–9`) · Top-center Quickshell workspace notch, blurred lock wallpaper
- **`DP-1`** — HYTE Y70 Touch (`3840×1100 @ scale 2`, 270° portrait, Workspace `10`) · Automated `tclock` + `btop` chassis monitor

---

## ⌨️ Keybindings Highlights (Omarchy + Caelestia)

Press **`Super + K`** at any time to open the searchable, Caelestia-themed **interactive keybind cheat sheet**—type to filter and press **`Return`** to run any action immediately.

| Shortcut | Action |
| :--- | :--- |
| `Super + Space` | Caelestia App Launcher *(bare `Super` tap disabled)* |
| `Super + K` | Interactive Keybind Cheat Sheet (Rofi — press `Return` to execute) |
| `Super + Return` | Terminal (Kitty with Caelestia dynamic theme + ASCII `fastfetch`) |
| `Super + W` | Close Active Window |
| `Super + Shift + F` | File Manager (Nautilus) |
| `Super + Shift + B` | Browser (Firefox) |
| `Super + Shift + E` | Code Editor (VS Code) |
| `Super + Arrows` / `Super + Shift + Arrows` | Focus / Move Window |
| `Super + V` / `Super + F` / `Super + J` / `Super + P` | Float / Fullscreen / Toggle Split / Pseudo-tile |
| `Super + 1..0` / `Super + Shift + 1..0` | Focus / Move Window to Workspace `1–10` |
| `Super + Tab` / `Super + Shift + Tab` | Toggle / Move to Scratchpad Special Workspace |
| `Super + N` | Toggle Caelestia Sidebar / Notifications |
| `Super + Escape` | Caelestia Session / Power Menu (`uwsm stop` logout) |
| `Super + Ctrl + L` | Caelestia Lockscreen |
| `Print` / `Shift + Print` / `Ctrl + Print` / `Alt + Print` | Freeze / Region / Fullscreen / Window Screenshot |
| `Super + Ctrl + V` / `Super + Period` | Clipboard History / Emoji Picker |
| `Ctrl + Super + Alt + R` | Restart Caelestia Shell |

---

## 🔄 Full Disaster-Recovery / Fresh Install Guide

### 1. Install Core Packages & Restore Personal Configs
```bash
sudo pacman -S --needed git chezmoi paru
chezmoi init --apply https://github.com/Xoviax/dotfiles.git
```
*(Optional: install all recorded packages via `paru -S --needed - < ~/packages.txt`.)*

### 2. Install Caelestia Stack & Upstream Dotfiles
Install the `-git` packages first so Hyprland 0.57 support is satisfied (if `paru` offers `cachyos/noctalia-qs`, choose **`n`** and build `aur/quickshell-git`):
```bash
paru -S --needed quickshell-git caelestia-cli-git caelestia-shell-git
caelestia install --aur-helper paru --disable-components qt,gtk,btop,foot,thunar,firefox --enable-components uwsm
```
Then enable dynamic wallpaper theming & Nautilus GTK4 + Papirus dynamic folder icons:
```bash
sudo pacman -S --needed papirus-icon-theme
caelestia scheme set -n dynamic
~/.config/caelestia/scripts/sync-nautilus-icons.py
~/.config/caelestia/scripts/switch-gtk4-theme.sh caelestia
```

### 3. Install Wayland Caelestia SDDM + NVIDIA Early KMS
```bash
sudo ~/.local/share/sddm-themes/caelestia-locklike/install-system.sh
systemctl --user daemon-reload
systemctl --user enable --now caelestia-sddm-sync.path
```
*(The installer deploys `caelestia-locklike` to `/usr/share/sddm/themes/`, creates `/var/lib/caelestia-sddm/` for passwordless wallpaper/color/avatar syncing, configures `kwin_wayland` for SDDM, adds NVIDIA early KMS modules to `/etc/mkinitcpio.conf`, and runs `limine-mkinitcpio`.)*

### 4. Verify & Reboot
```bash
Hyprland --verify-config
sddm-greeter-qt6 --test-mode --theme /usr/share/sddm/themes/caelestia-locklike
```

---

## ⏪ Rolling Back to the Legacy Waybar Setup
```bash
chezmoi git -- checkout legacy-waybar
chezmoi apply
```

---

<div align="center">
  <sub>Maintained by <b><a href="https://github.com/Xoviax">Rayn Yorobe (@Xoviax)</a></b></sub>
</div>
