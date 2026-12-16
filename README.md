<div align="center">

# ❄️ Xoviax's Dotfiles

*A unified multi-host **Caelestia Shell** + **Hyprland 0.57 (Native Lua)** setup on **CachyOS**, managed with **Chezmoi** across both **`sandalphon` (4-monitor + HYTE Y70 Touch desktop)** and **`camael` (MSI GE75 Raider 9SE laptop)** — featuring **Omarchy keybinds**, live **Material 3 wallpaper theming**, a bespoke **Antigravity / Gemini Agent bar widget**, a dynamic **audio output switcher**, **auto-hide / Dynamic Island workspace notches**, **PIA VPN integration**, a custom **Wayland Caelestia SDDM** login screen, and an isolated **Catppuccin Mocha KDE Plasma** backup session.*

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
| **Desktop Shell** | [Caelestia Shell](https://github.com/caelestia-dots/shell) (`caelestia-shell` + `quickshell-git`) with hover-reveal bar icons and an Omarchy-inspired **`Super + Space`** command hub (Apps, Appearance, Web App Installer/Editor, Install/Remove/Update TUIs, Trigger, System) | KDE Plasma 6 (Catppuccin Mocha) |
| **Unified Living RGB** | Custom 30 FPS 2D spatially-mapped bioluminescent RGB engine syncing **9 Corsair QX fans, H150i LCD, 2 Vengeance DDR5 sticks** (via OpenLinkHub), **ASUS ROG STRIX Z790-A motherboard** (direct isolated `/dev/hidraw` `0b05:19af`, zero OpenRGB conflict), and **Glorious GMMK Pro rev1** (custom QMK + VIA + 98-LED Direct RGB `0xF0` firmware with inline brightness & speed sliders) to Caelestia's live Material 3 palette | OpenLinkHub / Hardware profiles |
| **HYTE Y70 Touch UI** | Bespoke Samsung One UI touch display (`TouchDisplayWindow.qml` on `DP-1`): top-left swipe/drag Notifications shade, top-right swipe/drag Quick Toggles shade, bottom-middle swipe/drag Power Bar, 1-finger horizontal workspace swipe (`10 ↔ 11`), and focus-locked `tclock` + `weathr` + `btop` system monitor | — |
| **Audio Switcher** | Built-in bar `AudioPopout` + custom `StatusIcons.qml` dynamic device glyphs (`earbuds`, `headphones`, `tv`, `speaker`, muted) via version-proof Quickshell overlay | Standard Plasma audio applet |
| **Display Widget** | Native Material 3 bar `DisplayPopout.qml` + Caelestia Nexus Settings Display Page (`CustomDisplayPage.qml`) + floating **Arrange** overlay (`DisplayArrange.qml`), multi-external laptop & desktop modes, DDC/CI + backlight brightness, **Smart Bar Fallback** (`BarWrapper.qml`), and automatic per-topology EDID memory (`display-profiles.py`) *(gated by `enableDisplayWidget`)* | Standard Plasma display settings |
| **Agent Widget** | Bespoke Material 3 **Antigravity / Gemini** bar icon (circular 5h quota ring) + hover popout (`AntigravityPopout.qml`: Gemini 5h/weekly bars & reset countdowns, compact Claude/GPT row, ★ Favourites, expandable Recent Chats, `New agy` / `Continue` launchers) | — |
| **Workspace Notches** | Auto-hide Quickshell top-center workspace notch using native `Caelestia.Blobs` GPU SDF animation (1:1 with launcher/dashboard) on `DP-2`/`HDMI-A-1`/`DP-1` (`sandalphon`) and external displays only (`camael`) | Standard Plasma panels |
| **Color Engine** | Dynamic Material 3 from active static or Waywallen live wallpaper (`caelestia-cli` + `waywallen-theme-sync.py`) | Static Catppuccin Mocha (isolated) |
| **Live Wallpapers** | **Waywallen** + `open-wallpaper-engine` (interactive Steam Wallpaper Engine Scenes, Web, Video, 3D glTF on Hyprland `wlr-layer-shell` with Vulkan DMA-BUF, auto-pause on fullscreen/GameMode/lock/battery) integrated into Caelestia's wallpaper switcher via a live preview card (`Waywallen Live`) + dedicated **`Waywallen`** button *(gated by `enableWaywallen`)* | Standard Plasma wallpaper |
| **LAN Clipboard Sync** | AES-256-GCM encrypted LAN clipboard daemon (`clipsync.py` + `wl-paste`/`wl-copy`) syncing **text & images/screenshots** between `sandalphon` ↔ `camael` with HMAC UDP auto-discovery and password-manager exclusion *(gated by `enableClipSync`)* | — |
| **Terminal** | Kitty (`launch-kitty.sh` + live `sequences.txt` + Caelestia ASCII `fastfetch` + NVIDIA wake palette restore on `sandalphon`) | Kitty (`mocha.conf`) |
| **File Manager** | Nautilus (auto-linked dynamic `gtk-4.0/gtk.css` + dynamic Material 3 Papirus folder icons via `sync-nautilus-icons.py`) | Dolphin + Plasma/Catppuccin GTK4 restored on login |
| **VPN** | Private Internet Access (`pia-vpn.sh` event-driven server region & protocol sync into Caelestia's VPN panel) | PIA Desktop client |
| **Screenshots** | Caelestia picker + `swappy` (saves to `~/Pictures/Screenshots`, exits on save) | Spectacle |
| **Login Manager** | Custom **Caelestia Locklike SDDM** on `kwin_wayland` (2-step unlock, dynamic wallpaper + vibrant secondary fill + Material 3 `Colors.qml` + `~/.face` avatar sync) | Same SDDM (session switcher built in) |
| **Keybinds** | Omarchy-prioritized binds + **`Super + K`** interactive Rofi cheat sheet (live Lua-parsed + search & `Return` to execute) | Default Plasma shortcuts |

> Upstream Caelestia-managed directories (`~/.config/hypr/`, `~/.config/fish/config.fish`, `~/.config/fastfetch/`, `~/.config/starship.toml`) are intentionally **not** tracked here so `caelestia update` stays conflict-free. All personal customizations live cleanly under `~/.config/caelestia/` and `~/.config/quickshell/caelestia/`.

---

## 🔀 Multi-Host Profiles & Selective Syncing (Chezmoi)

This repo uses [`.chezmoi.toml.tmpl`](.chezmoi.toml.tmpl) and [`.chezmoiignore`](.chezmoiignore) to keep shared features synced across machines while isolating hardware-specific configs:

- **Auto-detected profiles** (based on hostname):
  - **Desktop — `sandalphon`** (`isDesktop = true`, i7-14700KF + RTX 4070): 4-monitor + HYTE Y70 Touch layout (`tclock` + `weathr` + `btop`), `btop` Caelestia/Catppuccin split, `code` editor, NVIDIA VRR safeguard + suspend/resume Kitty palette restore (`kitty-wake-restore.sh`), Discord silent Workspace 6 routing, `DP-3` primary SDDM.
  - **Laptop — `camael`** (`isLaptop = true`, MSI GE75 Raider 9SE): Hybrid Intel UHD 630 + RTX 2060 `AQ_DRM_DEVICES` resolver, `codium` editor, SteelSeries per-key RGB cycler (`msi-rgb-cycle`, `XF86Launch3` hardware button, live wallpaper preview hook), PipeWire/ALSA headphone mixer fix (`analog-output-headphones.conf`), extra aesthetics/zoom/theme menu binds, `eDP-1` primary SDDM.
  - **Other hosts** (`profile = "generic"`): Prompts once during `chezmoi init` (`generic` / `desktop` / `laptop`), defaulting safely to shared Caelestia + Omarchy configs without deploying hardware-specific monitor/RGB rules.
- **Per-machine feature flags** in `~/.config/chezmoi/chezmoi.toml`:
  `enableSwappy`, `enableMiniNotch`, `enablePiaVpn`, `enableAgentWidget`, `enableDisplayWidget`, `enableWaywallen`, `enableClipSync`, `enableMsiRgb`, `enableHyteY70`.
- **Version-proof Quickshell overlay**: [`sync-quickshell-overlay.sh`](dot_config/caelestia/scripts/executable_sync-quickshell-overlay.sh) (run automatically via [`run_after_sync-quickshell-overlay.sh.tmpl`](run_after_sync-quickshell-overlay.sh.tmpl) and the shared pacman PostTransaction hook [`99-caelestia-sync-overlay.hook`](system/shared/etc/pacman.d/hooks/99-caelestia-sync-overlay.hook)) mirrors `/etc/xdg/quickshell/caelestia/` around tracked overrides so `shell.qml` and upstream symlinks stay synced automatically across every `caelestia-shell` upgrade.

### Common Sync Workflows
```bash
# Push changes from the machine you edited on
chezmoi re-add && chezmoi cd && git add -A && git commit -m "feat(...): ..." && git push

# Pull all applicable updates on the other machine (host-specific files are auto-filtered)
chezmoi update

# Selective pull: preview changes and apply interactively per file
chezmoi git pull && chezmoi diff
chezmoi apply -i

# Selective pull: apply only a specific feature/path
chezmoi git pull && chezmoi apply ~/.config/swappy ~/.config/caelestia/scripts
```

---

## 🖥️ Host Hardware & Display Layouts

### Desktop (`sandalphon` — Intel Core i7-14700KF + NVIDIA RTX 4070, 4-Monitor + HYTE Y70 Touch)
- **`DP-3`** — Samsung Odyssey G5 (`2560×1440 @ 165Hz`, Workspaces `1–5`) · Main display (Caelestia bar, lockscreen card, SDDM wallpaper & login card)
- **`DP-2`** — LG 24GL600F (`1920×1080 @ 144Hz`, Workspaces `6–7`) · Auto-hide / Dynamic Island top-center workspace notch, Discord silent routing
- **`HDMI-A-1`** — BenQ GW2470 (`1920×1080`, 90° portrait, Workspaces `8–9`) · Auto-hide / Dynamic Island top-center workspace notch
- **`DP-1`** — HYTE Y70 Touch (`3840×1100 @ scale 2`, 270° portrait, Workspaces `10–11`) · Bespoke Samsung One UI touch shades (`TouchDisplayWindow.qml`) + automated focus-locked 3-panel `tclock` + `weathr` + `btop` chassis monitor (`hyte_y70_display.sh`) with NVIDIA resume palette recovery (`kitty-wake-restore.sh`)
- **Unified Living RGB (`openlinkhub-rgb.py` + `gmmk-pro-rgb.py`)** — 30 FPS 2D living palette across 9 Corsair QX fans, H150i LCD, 2 Vengeance DDR5 sticks (OpenLinkHub OpenRGB server `127.0.0.1:6743`), ASUS ROG STRIX Z790-A motherboard (direct isolated `/dev/hidraw` `0b05:19af`), and Glorious GMMK Pro rev1 (custom QMK 0.35.1 + VIA + 98-LED Direct RGB `0xF0` firmware backed up in [`system/qmk/`](system/qmk/gmmk_pro_rev1_ansi_caelestia_via/))

### Laptop (`camael` — MSI GE75 Raider 9SE)
- **`eDP-1`** — `1920×1080` primary display on Intel UHD 630 + NVIDIA RTX 2060 Mobile secondary (`AQ_DRM_DEVICES` resolved from stable PCI paths in `hypr-user.lua` & `uwsm/env-hyprland`); Caelestia bar renders on `eDP-1` only and falls back automatically onto external displays in External-only mode (`BarWrapper.qml`)
- **Display Widget & Automatic Topology Memory** — Native bar `DisplayPopout.qml` + floating `DisplayArrange.qml` spatial overlay + `display-profiles.py watch` daemon remembering per-EDID display layouts automatically across plug/unplug & reboot, with a 0-active-display unplug safety net
- **SteelSeries Per-Key RGB Keyboard** — `msi-rgb-cycle` (wallpaper-synced + preset modes), `XF86Launch3` hardware button (`system/camael/etc/udev/`), live wallpaper preview patch (`msi-rgb-patch-caelestia` + pacman hook), and systemd user auto-sync units
- **Headphone Audio Fix** — User-level PipeWire/ALSA mixer override (`~/.config/alsa-card-profile/mixer/paths/analog-output-headphones.conf`) keeping `[Element Speaker]` at `volume = zero`
- **NVIDIA S3 Suspend / HDMI Resume Fix** — `system/camael/etc/modprobe.d/nvidia-suspend.conf` (`NVreg_UseKernelSuspendNotifiers=0`, `NVreg_PreserveVideoMemoryAllocations=1`, `NVreg_TemporaryFilePath=/var/tmp`) + `nvidia-{suspend,resume,hibernate,suspend-then-hibernate}.service` so external HDMI on the RTX 2060 Mobile survives S3 sleep cleanly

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
| `Super + Shift + E` | Code Editor (`code` on `sandalphon` / `codium` on `camael`) |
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
| `Super + Ctrl + Shift + Space` / `Super + Alt + Space` *(camael)* | Theme Menu / Random Wallpaper |
| `Super + Alt/Shift + Backspace` / `Super + Ctrl + Z` *(camael)* | Toggle Opacity / Gaps / Screen Zoom |
| `XF86Launch3` / `Shift + XF86Launch3` *(camael)* | Next / Previous SteelSeries Keyboard RGB Effect *(works while locked)* |

---

## 🔄 Full Disaster-Recovery / Fresh Install Guide

### 1. Install Core Packages & Restore Personal Configs
*(Set hostname to `sandalphon` on desktop or `camael` on laptop so Chezmoi auto-selects the right profile.)*
```bash
sudo pacman -S --needed git chezmoi paru
chezmoi init --apply https://github.com/Xoviax/dotfiles.git
```
Install recorded packages (`openrgb` is intentionally excluded so it never conflicts with OpenLinkHub):
```bash
paru -S --needed - < ~/.local/share/chezmoi/packages.txt
# Optional HYTE Y70 weather TUI (installs ~/.local/bin/weathr):
paru -S --needed weathr-bin
```

### 2. Install Caelestia Stack & Upstream Dotfiles
Install the `-git` packages first so Hyprland 0.57 support is satisfied (if `paru` offers `cachyos/noctalia-qs`, choose **`n`** and build `aur/quickshell-git`):
```bash
paru -S --needed quickshell-git caelestia-cli caelestia-shell
caelestia install --aur-helper paru --disable-components qt,gtk,btop,foot,thunar,firefox --enable-components uwsm
```
Then enable dynamic wallpaper theming, Nautilus GTK4 + Papirus dynamic folder icons, and refresh the Quickshell overlay:
```bash
sudo pacman -S --needed papirus-icon-theme swappy
caelestia scheme set -n dynamic
~/.config/caelestia/scripts/sync-nautilus-icons.py
~/.config/caelestia/scripts/switch-gtk4-theme.sh caelestia
chezmoi apply
```

### 3. Install Wayland Caelestia SDDM, RGB Udev Rules & System Services
- **Desktop (`sandalphon` — Wayland SDDM + NVIDIA Early KMS + pacman overlay hook + GMMK Pro & ASUS Aura udev rules + OpenLinkHub fan labels/curves/OpenRGB server config):**
  ```bash
  sudo ~/.local/share/chezmoi/system/sandalphon/install-system.sh
  systemctl --user daemon-reload
  systemctl --user enable --now caelestia-sddm-sync.path
  ```
  *(Once logged into Hyprland, toggle **PC RGB Sync** and **Keyboard RGB → Living PC RGB Sync** on once in `Super + Space` → Appearance; your GMMK Pro's custom firmware persists on the keyboard's own flash.)*
- **Laptop (`camael` — Wayland SDDM + MSI RGB & GMMK Pro udev/hwdb/pacman hooks + NVIDIA S3 HDMI fix):**
  ```bash
  sudo ~/.local/share/chezmoi/system/camael/install-sddm.sh
  sudo install -Dm644 ~/.local/share/chezmoi/system/shared/etc/pacman.d/hooks/99-caelestia-sync-overlay.hook /etc/pacman.d/hooks/99-caelestia-sync-overlay.hook
  sudo install -Dm644 ~/.local/share/chezmoi/system/udev/50-gmmk-pro-via.rules /etc/udev/rules.d/50-gmmk-pro-via.rules
  sudo install -Dm644 ~/.local/share/chezmoi/system/camael/etc/modprobe.d/nvidia-suspend.conf /etc/modprobe.d/nvidia-suspend.conf
  sudo install -Dm644 ~/.local/share/chezmoi/system/camael/etc/udev/rules.d/99-msi-rgb.rules /etc/udev/rules.d/99-msi-rgb.rules
  sudo install -Dm644 ~/.local/share/chezmoi/system/camael/etc/udev/hwdb.d/99-msi-steelseries.hwdb /etc/udev/hwdb.d/99-msi-steelseries.hwdb
  sudo install -Dm644 ~/.local/share/chezmoi/system/camael/etc/pacman.d/hooks/99-msi-rgb-caelestia-preview.hook /etc/pacman.d/hooks/99-msi-rgb-caelestia-preview.hook
  sudo systemctl enable nvidia-suspend.service nvidia-resume.service nvidia-hibernate.service nvidia-suspend-then-hibernate.service
  sudo limine-mkinitcpio
  sudo systemd-hwdb update && sudo udevadm control --reload-rules && sudo udevadm trigger
  systemctl --user daemon-reload
  systemctl --user enable --now caelestia-sddm-sync.path msi-rgb-caelestia.path
  systemctl --user enable msi-rgb-restore.service
  ```

### 4. Optional: Live Wallpapers (Waywallen + Wallpaper Engine)
Install `waywallen-bin` and run `chezmoi apply` — Chezmoi's post-apply hooks ([`run_after_install-waywallen-plugin.sh.tmpl`](run_after_install-waywallen-plugin.sh.tmpl) and [`run_after_sync-caelestia-services.sh.tmpl`](run_after_sync-caelestia-services.sh.tmpl)) automatically fix `/opt/waywallen-bin/usr` permissions, download & extract the latest [`open-wallpaper-engine`](https://github.com/waywallen/open-wallpaper-engine/releases) plugin, ensure `qt6-multimedia` + SDDM `Main.qml` are synced, and start the Waywallen + theme-sync daemons:
```bash
paru -S --needed waywallen-bin
chezmoi apply
# Optional: backfill Waywallen Date Added timestamps from Steam Workshop ACF:
~/.config/caelestia/scripts/waywallen-theme-sync.py backfill-dates
```
- Selecting **`Waywallen Live`** in Caelestia's wallpaper switcher hides Caelestia's static layer and resumes Waywallen; selecting any static wallpaper stops Waywallen (`0% GPU`) and restores Caelestia's static layer.
- Changing wallpapers inside Waywallen automatically refreshes the `Waywallen Live` card (with full PangoCairo Unicode/CJK support) and updates Caelestia's Material 3 color scheme.
- On `camael`, `config.toml` defaults to `on_battery = "pause"` to preserve laptop battery life.

### 5. Verify & Reboot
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
