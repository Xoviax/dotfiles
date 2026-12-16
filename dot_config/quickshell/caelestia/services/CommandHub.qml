pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia
import Caelestia.Config
import Caelestia.Services
import Caelestia.State
import qs.services
import qs.modules.launcher.services
import qs.modules.nexus

Singleton {
    id: root

    property bool hubMode: true
    property var navStack: []
    property int stateTick: 0
    property bool pcRgbEnabled: false

    readonly property string currentView: navStack.length > 0 ? navStack[navStack.length - 1] : "root"
    readonly property string homeDir: Quickshell.env("HOME")
    readonly property string scriptsDir: `${homeDir}/.config/caelestia/scripts`
    readonly property bool isLaptopHost: Quickshell.screens.some(s => s.name.startsWith("eDP"))

    readonly property var rootCategories: [
        {
            kind: "category",
            id: "apps",
            title: "Apps",
            subtitle: "Launch installed applications",
            icon: "apps",
            keywords: "applications programs launch run"
        },
        {
            kind: "category",
            id: "appearance",
            title: "Appearance",
            subtitle: "Wallpapers, Waywallen, color schemes, dark/light",
            icon: "palette",
            keywords: "theme style wallpaper waywallen colors dark light variant"
        },
        {
            kind: "category",
            id: "capture",
            title: "Capture & Tools",
            subtitle: "Screenshot, color picker, clipboard, calculator, record",
            icon: "screenshot_region",
            keywords: "screenshot capture record picker clipboard calc calculator emoji tools"
        },
        {
            kind: "category",
            id: "setup",
            title: "Setup",
            subtitle: "Settings, displays, audio, VPN, dotfiles",
            icon: "tune",
            keywords: "settings nexus display monitor arrange wifi bluetooth audio vpn config"
        },
        {
            kind: "category",
            id: "install",
            title: "Install",
            subtitle: "Install Arch, AUR, Flatpak, or Web Apps",
            icon: "download",
            keywords: "install package paru pacman aur flatpak webapp web app software"
        },
        {
            kind: "category",
            id: "remove",
            title: "Remove",
            subtitle: "Uninstall packages, Flatpaks, or Web Apps",
            icon: "delete_outline",
            keywords: "remove uninstall delete package paru pacman flatpak webapp web app"
        },
        {
            kind: "category",
            id: "update",
            title: "Update",
            subtitle: "CachyOS update, dotfiles sync, Waywallen dates",
            icon: "system_update_alt",
            keywords: "update upgrade sync cachy paru chezmoi dotfiles waywallen"
        },
        {
            kind: "category",
            id: "learn",
            title: "Learn",
            subtitle: "Keybinds cheatsheet, Hyprland, Caelestia & Arch docs",
            icon: "menu_book",
            keywords: "help docs wiki keybinds shortcuts manual learn"
        },
        {
            kind: "category",
            id: "system",
            title: "System",
            subtitle: "Lock, Game Mode, DND, reload shell, power",
            icon: "power_settings_new",
            keywords: "power shutdown reboot restart logout suspend sleep lock gamemode dnd reload"
        }
    ]

    function resetNav(): void {
        if (navStack.length > 0)
            navStack = [];
    }

    function refreshPcRgbStatus(): void {
        if (isLaptopHost || rgbStatusProc.running)
            return;
        rgbStatusProc.running = true;
    }

    function togglePcRgb(): void {
        if (isLaptopHost || rgbToggleProc.running)
            return;
        rgbToggleProc.running = true;
    }

    Process {
        id: rgbStatusProc
        command: [`${root.scriptsDir}/openlinkhub-rgb.py`, "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = JSON.parse(text);
                    root.pcRgbEnabled = !!(data.enabled || data.running);
                    root.stateTick++;
                } catch (e) {}
            }
        }
    }

    Process {
        id: rgbToggleProc
        command: [`${root.scriptsDir}/openlinkhub-rgb.py`, "toggle"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = JSON.parse(text);
                    root.pcRgbEnabled = !!(data.enabled || data.running);
                    root.stateTick++;
                    Toaster.toast(
                        root.pcRgbEnabled ? "PC RGB Sync enabled" : "PC RGB Sync disabled",
                        root.pcRgbEnabled ? "Fans, AIO & RAM now follow Caelestia's living palette" : "Restored your OpenLinkHub profiles",
                        "flare"
                    );
                } catch (e) {}
            }
        }
    }

    function toggleHub(): void {
        const screenState = ShellState.forActive();
        if (!screenState)
            return;
        if (screenState.launcher && hubMode) {
            screenState.launcher = false;
            return;
        }
        hubMode = true;
        navStack = [];
        stateTick++;
        Schemes.reload();
        refreshPcRgbStatus();
        screenState.launcher = true;
    }

    function openHub(): void {
        const screenState = ShellState.forActive();
        if (!screenState)
            return;
        hubMode = true;
        navStack = [];
        stateTick++;
        Schemes.reload();
        refreshPcRgbStatus();
        screenState.launcher = true;
    }

    function close(): void {
        const screenState = ShellState.forActive();
        if (screenState)
            screenState.launcher = false;
    }

    function toggleClassic(): void {
        const screenState = ShellState.forActive();
        if (!screenState)
            return;
        if (screenState.launcher && !hubMode) {
            screenState.launcher = false;
            return;
        }
        hubMode = false;
        navStack = [];
        screenState.launcher = true;
    }

    function categoryTitle(id: string): string {
        const found = rootCategories.find(c => c.id === id);
        return found ? found.title : id;
    }

    function pushView(viewId: string, search: var): void {
        const next = navStack.slice();
        next.push(viewId);
        navStack = next;
        if (search)
            search.text = "";
    }

    function popView(search: var, screenState: var): void {
        const prefix = GlobalConfig.launcher.actionPrefix;
        if (search && search.text.startsWith(prefix)) {
            search.text = "";
            return;
        }
        if (navStack.length > 0) {
            navStack = navStack.slice(0, navStack.length - 1);
            if (search)
                search.text = "";
            return;
        }
        if (screenState)
            screenState.launcher = false;
    }

    function actionsForCategory(catId: string): var {
        const _dark = !Colours.currentLight;
        const _gm = RuntimeState.gameMode;
        const _dnd = PersistentState.doNotDisturb;
        const _vpn = VPN.connected;
        const _rgb = root.pcRgbEnabled;
        const _tick = stateTick;
        void _tick;

        if (catId === "appearance") {
            const items = [
                {
                    kind: "action",
                    id: "open-wallpapers",
                    category: "Appearance",
                    title: "Wallpaper Switcher",
                    subtitle: "Browse and preview static & Waywallen Live wallpapers",
                    icon: "wallpaper",
                    keywords: "static background pictures wallpaper switcher carousel"
                },
                {
                    kind: "action",
                    id: "waywallen-ui",
                    category: "Appearance",
                    title: "Waywallen Live Wallpapers",
                    subtitle: "Browse and apply interactive & video wallpapers",
                    icon: "wallpaper_slideshow",
                    keywords: "live wallpaper engine animated video scene"
                },
                {
                    kind: "action",
                    id: "random-wallpaper",
                    category: "Appearance",
                    title: "Random Wallpaper",
                    subtitle: "Pick a random static wallpaper",
                    icon: "shuffle",
                    keywords: "shuffle wallpaper random"
                },
                {
                    kind: "action",
                    id: "open-schemes",
                    category: "Appearance",
                    title: "Color Scheme",
                    subtitle: Schemes.currentScheme ? `Current: ${Schemes.currentScheme}` : "Switch Caelestia color palette",
                    icon: "color_lens",
                    hasSubmenu: true,
                    keywords: "palette scheme theme colors catppuccin dynamic"
                },
                {
                    kind: "action",
                    id: "open-variants",
                    category: "Appearance",
                    title: "Material You Variant",
                    subtitle: Schemes.currentVariant ? `Current: ${Schemes.currentVariant}` : "Adjust Material 3 palette chroma & style",
                    icon: "auto_awesome",
                    hasSubmenu: true,
                    keywords: "variant tonalspot vibrant expressive fidelity monochrome"
                },
                {
                    kind: "action",
                    id: "toggle-mode",
                    category: "Appearance",
                    title: "Toggle Dark / Light Mode",
                    subtitle: _dark ? "Switch to light mode" : "Switch to dark mode",
                    icon: _dark ? "dark_mode" : "light_mode",
                    badge: _dark ? "Dark" : "Light",
                    badgeActive: true,
                    keywords: "dark light mode theme appearance"
                }
            ];
            if (!isLaptopHost) {
                items.push({
                    kind: "action",
                    id: "toggle-pc-rgb",
                    category: "Appearance",
                    title: "PC RGB Sync (OpenLinkHub)",
                    subtitle: _rgb ? "Disable living Caelestia RGB & restore OpenLinkHub profiles" : "Sync fans, AIO & RAM with Caelestia's living palette",
                    icon: "flare",
                    badge: _rgb ? "On" : "Off",
                    badgeActive: _rgb,
                    keywords: "rgb icue openlinkhub corsair fans aio ram lighting led sync"
                });
            }
            if (isLaptopHost) {
                items.push(
                    {
                        kind: "action",
                        id: "toggle-opacity",
                        category: "Appearance",
                        title: "Toggle Window Opacity",
                        subtitle: "Switch translucent / opaque windows",
                        icon: "opacity",
                        keywords: "transparency opacity blur aesthetic"
                    },
                    {
                        kind: "action",
                        id: "toggle-gaps",
                        category: "Appearance",
                        title: "Toggle Window Gaps",
                        subtitle: "Toggle Hyprland gaps on or off",
                        icon: "grid_view",
                        keywords: "gaps borders spacing layout"
                    }
                );
            }
            return items;
        }

        if (catId === "capture") {
            return [
                {
                    kind: "action",
                    id: "screenshot-freeze",
                    category: "Capture",
                    title: "Screenshot Region (Freeze)",
                    subtitle: "Freeze screen and capture a selected area",
                    icon: "screenshot_region",
                    keywords: "snip capture area region printscreen"
                },
                {
                    kind: "action",
                    id: "screenshot-region",
                    category: "Capture",
                    title: "Screenshot Region (Live)",
                    subtitle: "Select a live screen area to capture",
                    icon: "crop",
                    keywords: "snip capture area region"
                },
                {
                    kind: "action",
                    id: "screenshot-full",
                    category: "Capture",
                    title: "Screenshot Fullscreen",
                    subtitle: "Capture the active monitor immediately",
                    icon: "screenshot_monitor",
                    keywords: "full screen capture printscreen"
                },
                {
                    kind: "action",
                    id: "color-picker",
                    category: "Capture",
                    title: "Color Picker",
                    subtitle: "Pick any screen pixel color to clipboard (hyprpicker)",
                    icon: "colorize",
                    keywords: "eyedropper hex rgb hyprpicker colour"
                },
                {
                    kind: "action",
                    id: "clipboard",
                    category: "Capture",
                    title: "Clipboard History",
                    subtitle: "Browse and paste previous clipboard entries",
                    icon: "content_paste",
                    keywords: "cliphist copy paste history"
                },
                {
                    kind: "action",
                    id: "open-calc",
                    category: "Capture",
                    title: "Calculator",
                    subtitle: "Evaluate math expressions inline (>calc)",
                    icon: "calculate",
                    hasSubmenu: true,
                    keywords: "math calc calculator qalc"
                },
                {
                    kind: "action",
                    id: "record-region",
                    category: "Capture",
                    title: "Screen Record (Region)",
                    subtitle: "Start or stop recording a selected area",
                    icon: "videocam",
                    keywords: "video capture screen recorder"
                },
                {
                    kind: "action",
                    id: "record-screen",
                    category: "Capture",
                    title: "Screen Record (Fullscreen + Audio)",
                    subtitle: "Start or stop full-screen recording with sound",
                    icon: "screen_record",
                    keywords: "video capture audio screen recorder"
                }
            ];
        }

        if (catId === "setup") {
            return [
                {
                    kind: "action",
                    id: "open-settings",
                    category: "Setup",
                    title: "Caelestia Settings",
                    subtitle: "Open Nexus settings (Display, Network, Bluetooth, Audio, Panels)",
                    icon: "settings",
                    keywords: "nexus preferences config wifi bluetooth audio display"
                },
                {
                    kind: "action",
                    id: "arrange-displays",
                    category: "Setup",
                    title: "Arrange Displays",
                    subtitle: "Drag to snap monitor edges & corners, or rotate",
                    icon: "open_with",
                    keywords: "monitor screen layout tv hdmi position rotate"
                },
                {
                    kind: "action",
                    id: "audio-mixer",
                    category: "Setup",
                    title: "Audio Mixer (pwvucontrol)",
                    subtitle: "Advanced PipeWire volume & routing control",
                    icon: "tune",
                    keywords: "sound volume pipewire pulseaudio mic speakers"
                },
                {
                    kind: "action",
                    id: "toggle-vpn",
                    category: "Setup",
                    title: "Toggle PIA VPN",
                    subtitle: _vpn ? "Disconnect Private Internet Access" : "Connect Private Internet Access",
                    icon: "vpn_key",
                    badge: _vpn ? "Connected" : "Off",
                    badgeActive: _vpn,
                    keywords: "vpn pia private internet access network"
                },
                {
                    kind: "action",
                    id: "dotfiles-shell",
                    category: "Setup",
                    title: "Dotfiles Terminal (Chezmoi)",
                    subtitle: "Open floating terminal in ~/.local/share/chezmoi",
                    icon: "terminal",
                    keywords: "chezmoi git config dotfiles edit"
                }
            ];
        }

        if (catId === "install") {
            return [
                {
                    kind: "action",
                    id: "pkg-install",
                    category: "Install",
                    title: "Install Package (Arch / AUR)",
                    subtitle: "Fuzzy search official repos & AUR via paru + fzf",
                    icon: "download",
                    keywords: "pacman paru aur package install software"
                },
                {
                    kind: "action",
                    id: "pkg-install-flatpak",
                    category: "Install",
                    title: "Install Flatpak App",
                    subtitle: "Browse and install apps from Flathub",
                    icon: "inventory_2",
                    keywords: "flatpak flathub install app"
                },
                {
                    kind: "action",
                    id: "webapp-install",
                    category: "Install",
                    title: "Install Web App",
                    subtitle: "Create a standalone web app with auto-icon & dashboardicons.com",
                    icon: "web",
                    keywords: "webapp web app pwa website shortcut dashboardicons browser"
                }
            ];
        }

        if (catId === "remove") {
            return [
                {
                    kind: "action",
                    id: "webapp-remove",
                    category: "Remove",
                    title: "Manage / Edit / Remove Web Apps",
                    subtitle: "Edit, launch, or uninstall installed web apps",
                    icon: "web_asset_off",
                    keywords: "webapp web app pwa edit manage remove uninstall delete"
                },
                {
                    kind: "action",
                    id: "pkg-remove",
                    category: "Remove",
                    title: "Remove Package (Arch / AUR)",
                    subtitle: "Fuzzy pick installed packages to uninstall (paru -Rns)",
                    icon: "delete_outline",
                    keywords: "uninstall delete remove pacman paru package"
                },
                {
                    kind: "action",
                    id: "pkg-remove-flatpak",
                    category: "Remove",
                    title: "Remove Flatpak App",
                    subtitle: "Uninstall installed Flatpak applications",
                    icon: "delete_sweep",
                    keywords: "uninstall delete remove flatpak"
                }
            ];
        }

        if (catId === "update") {
            return [
                {
                    kind: "action",
                    id: "pkg-update",
                    category: "Update",
                    title: "System Update (CachyOS)",
                    subtitle: "Run CachyOS system updater (cachy-update) in Kitty",
                    icon: "system_update_alt",
                    keywords: "upgrade cachy update arch-update paru pacman flatpak system"
                },
                {
                    kind: "action",
                    id: "update-dotfiles",
                    category: "Update",
                    title: "Update Dotfiles (Chezmoi)",
                    subtitle: "Pull and apply latest Xoviax/dotfiles changes",
                    icon: "sync",
                    keywords: "chezmoi pull sync dotfiles git"
                },
                {
                    kind: "action",
                    id: "sync-waywallen",
                    category: "Update",
                    title: "Sync Waywallen Steam Dates",
                    subtitle: "Backfill subscription timestamps from Steam Workshop",
                    icon: "history",
                    keywords: "waywallen steam dates sort backfill"
                }
            ];
        }

        if (catId === "learn") {
            return [
                {
                    kind: "action",
                    id: "keybinds-cheatsheet",
                    category: "Learn",
                    title: "Keybinds Cheatsheet",
                    subtitle: "Interactive Hyprland & Caelestia shortcut reference (Super + K)",
                    icon: "keyboard",
                    keywords: "shortcuts hotkeys keybinds cheatsheet help"
                },
                {
                    kind: "action",
                    id: "docs-hyprland",
                    category: "Learn",
                    title: "Hyprland Wiki",
                    subtitle: "Open wiki.hypr.land in browser",
                    icon: "open_in_new",
                    keywords: "hyprland documentation wiki lua config"
                },
                {
                    kind: "action",
                    id: "docs-caelestia",
                    category: "Learn",
                    title: "Caelestia Shell Docs",
                    subtitle: "Open github.com/caelestia-dots/shell in browser",
                    icon: "open_in_new",
                    keywords: "caelestia quickshell documentation github"
                },
                {
                    kind: "action",
                    id: "docs-arch",
                    category: "Learn",
                    title: "Arch Wiki",
                    subtitle: "Open wiki.archlinux.org in browser",
                    icon: "open_in_new",
                    keywords: "arch cachyos linux documentation wiki"
                }
            ];
        }

        if (catId === "system") {
            return [
                {
                    kind: "action",
                    id: "toggle-gamemode",
                    category: "System",
                    title: "Game Mode",
                    subtitle: _gm ? "Restore Hyprland effects and resume Waywallen" : "Disable animations/blur and pause Waywallen",
                    icon: "gamepad",
                    badge: _gm ? "On" : "Off",
                    badgeActive: _gm,
                    keywords: "game mode performance fps pause animations waywallen"
                },
                {
                    kind: "action",
                    id: "toggle-dnd",
                    category: "System",
                    title: "Do Not Disturb",
                    subtitle: _dnd ? "Re-enable desktop notifications" : "Silence incoming notifications",
                    icon: "notifications_off",
                    badge: _dnd ? "On" : "Off",
                    badgeActive: _dnd,
                    keywords: "dnd notifications mute silence"
                },
                {
                    kind: "action",
                    id: "reload-shell",
                    category: "System",
                    title: "Reload Caelestia Shell",
                    subtitle: "Restart Quickshell cleanly in place",
                    icon: "refresh",
                    keywords: "restart reload caelestia quickshell"
                },
                {
                    kind: "action",
                    id: "sys-lock",
                    category: "System",
                    title: "Lock Screen",
                    subtitle: "Lock the current session immediately",
                    icon: "lock",
                    keywords: "lock screen security"
                },
                {
                    kind: "action",
                    id: "sys-suspend",
                    category: "System",
                    title: "Suspend / Sleep",
                    subtitle: "Put the computer to sleep",
                    icon: "bedtime",
                    keywords: "sleep suspend standby"
                },
                {
                    kind: "action",
                    id: "sys-logout",
                    category: "System",
                    title: "Log Out",
                    subtitle: "End the current Hyprland session (uwsm stop)",
                    icon: "logout",
                    keywords: "logout sign out exit session"
                },
                {
                    kind: "action",
                    id: "sys-reboot",
                    category: "System",
                    title: "Restart",
                    subtitle: "Reboot the system",
                    icon: "restart_alt",
                    keywords: "reboot restart power"
                },
                {
                    kind: "action",
                    id: "sys-shutdown",
                    category: "System",
                    title: "Shut Down",
                    subtitle: "Power off the system",
                    icon: "power_settings_new",
                    keywords: "shutdown poweroff turn off halt"
                }
            ];
        }

        return [];
    }

    function allFlatActions(): var {
        const cats = ["appearance", "capture", "setup", "install", "remove", "update", "learn", "system"];
        const out = [];
        for (const c of cats) {
            const list = actionsForCategory(c);
            for (const item of list)
                out.push(item);
        }
        return out;
    }

    function scoreText(query: string, primary: string, secondary: string): int {
        const q = query.toLowerCase();
        const p = (primary || "").toLowerCase();
        const s = (secondary || "").toLowerCase();
        if (!q)
            return 1;
        if (p === q)
            return 1000;
        if (p.startsWith(q))
            return 800 - Math.min(200, p.length);
        const words = p.split(/[\s\-_\/·&]+/);
        for (const w of words) {
            if (w.startsWith(q))
                return 650 - Math.min(150, p.length);
        }
        if (p.includes(q))
            return 500 - p.indexOf(q);
        if (s.includes(q))
            return 320;
        const combined = `${p} ${s}`;
        let qi = 0;
        let streak = 0;
        let bestStreak = 0;
        for (let i = 0; i < combined.length && qi < q.length; i++) {
            if (combined[i] === q[qi]) {
                qi++;
                streak++;
                if (streak > bestStreak)
                    bestStreak = streak;
            } else {
                streak = 0;
            }
        }
        if (qi === q.length)
            return 120 + bestStreak * 15;
        return 0;
    }

    function queryHub(rawSearch: string): var {
        const q = (rawSearch || "").trim();
        const view = currentView;

        if (view !== "root") {
            const base = actionsForCategory(view);
            if (!q)
                return base;
            const filtered = [];
            for (const item of base) {
                const sc = scoreText(q, item.title, `${item.subtitle || ""} ${item.keywords || ""}`);
                if (sc > 0)
                    filtered.push(Object.assign({}, item, { _score: sc }));
            }
            filtered.sort((a, b) => b._score - a._score);
            return filtered;
        }

        if (!q)
            return rootCategories;

        const merged = [];

        for (const item of allFlatActions()) {
            const sc = scoreText(q, item.title, `${item.subtitle || ""} ${item.keywords || ""} ${item.category || ""}`);
            if (sc > 0)
                merged.push(Object.assign({}, item, { _score: sc + 15 }));
        }

        for (const cat of rootCategories) {
            const sc = scoreText(q, cat.title, `${cat.subtitle || ""} ${cat.keywords || ""}`);
            if (sc >= 500)
                merged.push(Object.assign({}, cat, { _score: sc + 20 }));
        }

        const matchedApps = Apps.search(q) || [];
        for (let i = 0; i < Math.min(matchedApps.length, 25); i++) {
            const e = matchedApps[i];
            const baseScore = scoreText(q, e.name || "", `${e.comment || ""} ${e.genericName || ""} ${e.id || ""}`);
            const finalScore = Math.max(baseScore, 420 - i * 10);
            merged.push({
                kind: "app",
                entry: e,
                title: e.name || "",
                subtitle: e.comment || e.genericName || e.id || "",
                category: "App",
                _score: finalScore
            });
        }

        merged.sort((a, b) => b._score - a._score);
        return merged.slice(0, 40);
    }

    function runTui(mode: string, screenState: var): void {
        if (screenState)
            screenState.launcher = false;
        Quickshell.execDetached([`${scriptsDir}/pkg-tui.sh`, "--launch", mode]);
    }

    function activateItem(item: var, search: var, screenState: var): void {
        if (!item)
            return;

        if (item.kind === "category") {
            pushView(item.id, search);
            return;
        }

        if (item.kind === "app") {
            if (screenState)
                screenState.launcher = false;
            Apps.launch(item.entry);
            return;
        }

        const prefix = GlobalConfig.launcher.actionPrefix;

        switch (item.id) {
        case "open-wallpapers":
            if (search)
                search.text = `${prefix}wallpaper `;
            break;
        case "open-schemes":
            Schemes.reload();
            if (search)
                search.text = `${prefix}scheme `;
            break;
        case "open-variants":
            Schemes.reload();
            if (search)
                search.text = `${prefix}variant `;
            break;
        case "open-calc":
            if (search)
                search.text = `${prefix}calc `;
            break;
        case "waywallen-ui":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached([`${scriptsDir}/waywallen-theme-sync.py`, "open-ui"]);
            break;
        case "random-wallpaper":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["caelestia", "wallpaper", "-r"]);
            break;
        case "toggle-mode":
            Colours.setMode(Colours.currentLight ? "dark" : "light");
            stateTick++;
            break;
        case "toggle-pc-rgb":
            togglePcRgb();
            break;
        case "toggle-opacity":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached([`${scriptsDir}/aesthetic-toggles.sh`, "opacity"]);
            break;
        case "toggle-gaps":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached([`${scriptsDir}/aesthetic-toggles.sh`, "gaps"]);
            break;
        case "screenshot-freeze":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["qs", "-c", "caelestia", "ipc", "call", "picker", "openFreeze"]);
            break;
        case "screenshot-region":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["qs", "-c", "caelestia", "ipc", "call", "picker", "open"]);
            break;
        case "screenshot-full":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["caelestia", "screenshot"]);
            break;
        case "color-picker":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["hyprpicker", "-a"]);
            break;
        case "clipboard":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["sh", "-c", "pkill fuzzel || caelestia clipboard"]);
            break;
        case "record-region":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["caelestia", "record", "-r"]);
            break;
        case "record-screen":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["caelestia", "record", "-s"]);
            break;
        case "open-settings":
            if (screenState)
                screenState.launcher = false;
            WindowFactory.create();
            break;
        case "arrange-displays":
            if (screenState)
                screenState.launcher = false;
            DisplayArrange.open();
            break;
        case "audio-mixer":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["pwvucontrol"]);
            break;
        case "toggle-vpn":
            VPN.toggle();
            stateTick++;
            break;
        case "dotfiles-shell":
            runTui("dotfiles-shell", screenState);
            break;
        case "webapp-install":
            if (screenState)
                screenState.launcher = false;
            WebAppManager.open("install");
            break;
        case "webapp-remove":
            if (screenState)
                screenState.launcher = false;
            WebAppManager.open("installed");
            break;
        case "pkg-install":
            runTui("install", screenState);
            break;
        case "pkg-install-flatpak":
            runTui("install-flatpak", screenState);
            break;
        case "pkg-remove":
            runTui("remove", screenState);
            break;
        case "pkg-remove-flatpak":
            runTui("remove-flatpak", screenState);
            break;
        case "pkg-update":
            runTui("update", screenState);
            break;
        case "update-dotfiles":
            runTui("update-dotfiles", screenState);
            break;
        case "sync-waywallen":
            runTui("sync-waywallen", screenState);
            break;
        case "keybinds-cheatsheet":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached([`${scriptsDir}/keybinds-cheatsheet.py`]);
            break;
        case "docs-hyprland":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["xdg-open", "https://wiki.hypr.land"]);
            break;
        case "docs-caelestia":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["xdg-open", "https://github.com/caelestia-dots/shell"]);
            break;
        case "docs-arch":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["xdg-open", "https://wiki.archlinux.org"]);
            break;
        case "toggle-gamemode":
            RuntimeState.gameMode = !RuntimeState.gameMode;
            stateTick++;
            break;
        case "toggle-dnd":
            PersistentState.doNotDisturb = !PersistentState.doNotDisturb;
            stateTick++;
            break;
        case "reload-shell":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["caelestia", "shell", "-r", "-d"]);
            break;
        case "sys-lock":
            if (screenState)
                screenState.launcher = false;
            Quickshell.execDetached(["qs", "-c", "caelestia", "ipc", "call", "lock", "lock"]);
            break;
        case "sys-suspend":
            if (screenState)
                screenState.launcher = false;
            if (!SessionManager.exec(["systemctl", "suspend"]))
                Quickshell.execDetached(["systemctl", "suspend"]);
            break;
        case "sys-logout":
            if (screenState)
                screenState.launcher = false;
            if (!SessionManager.exec(Config.session.commands.logout))
                Quickshell.execDetached(Config.session.commands.logout);
            break;
        case "sys-reboot":
            if (screenState)
                screenState.launcher = false;
            if (!SessionManager.exec(Config.session.commands.reboot))
                Quickshell.execDetached(Config.session.commands.reboot);
            break;
        case "sys-shutdown":
            if (screenState)
                screenState.launcher = false;
            if (!SessionManager.exec(Config.session.commands.shutdown))
                Quickshell.execDetached(Config.session.commands.shutdown);
            break;
        }
    }
}
