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
    property bool wizRgbRunning: false
    property string wizRgbMode: "off"
    property int wizRgbBrightness: 60
    property int wizRgbInterval: 10
    property int wizRgbSelectedCount: 0
    property int wizRgbTotalCount: 0
    property var wizRgbRooms: []
    property var wizRgbBulbs: []
    property bool kbRgbConnected: false
    property string kbRgbMode: "off"
    property int kbRgbEffect: -1
    property string kbRgbEffectName: ""
    property int kbRgbBrightness: 255
    property int kbRgbSpeed: 128
    property var usageStats: ({})
    property var usageSnapshot: ({})
    property bool usageLoaded: false

    readonly property var frecencyViews: ["appearance", "capture", "setup", "install", "remove", "update", "learn", "system"]
    readonly property real frecencyHalfLifeSec: 14 * 86400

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
        refreshUsageSnapshot();
    }

    function frecencyScore(actionId: string, sourceMap: var, nowSec: real): real {
        if (!actionId)
            return 0;
        const map = sourceMap || usageSnapshot;
        const entry = map ? map[actionId] : null;
        if (!entry || !entry.score)
            return 0;
        const t = nowSec > 0 ? nowSec : Math.floor(Date.now() / 1000);
        const age = Math.max(0, t - (entry.last || 0));
        return entry.score * Math.pow(0.5, age / frecencyHalfLifeSec);
    }

    function refreshUsageSnapshot(): void {
        usageSnapshot = Object.assign({}, usageStats);
    }

    function recordUsage(actionId: string): void {
        if (!actionId)
            return;
        if (actionId.startsWith("kb-rgb-") || actionId.startsWith("open-keyboard-rgb-effects"))
            return;
        const nowSec = Math.floor(Date.now() / 1000);
        const decayed = frecencyScore(actionId, usageStats, nowSec);
        const next = Object.assign({}, usageStats);
        next[actionId] = {
            score: Math.round((decayed + 1.0) * 1000) / 1000,
            last: nowSec
        };
        usageStats = next;
        if (usageLoaded)
            usageStorage.setText(JSON.stringify(next, null, 2) + "\n");
    }

    function sortByFrecency(list: var): var {
        if (!list || list.length <= 1)
            return list;
        const nowSec = Math.floor(Date.now() / 1000);
        const tagged = list.map((item, idx) => ({
            item: item,
            idx: idx,
            frec: frecencyScore(item.id, usageSnapshot, nowSec)
        }));
        tagged.sort((a, b) => {
            const fa = a.frec >= 0.01 ? a.frec : 0;
            const fb = b.frec >= 0.01 ? b.frec : 0;
            if (Math.abs(fb - fa) > 0.0001)
                return fb - fa;
            return a.idx - b.idx;
        });
        return tagged.map(t => t.item);
    }

    FileView {
        id: usageStorage

        path: `${root.homeDir}/.local/state/caelestia/launcher-frecency.json`
        onLoaded: {
            try {
                const parsed = JSON.parse(text());
                if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                    root.usageStats = parsed;
                    root.usageSnapshot = Object.assign({}, parsed);
                }
            } catch (e) {}
            root.usageLoaded = true;
        }
        onLoadFailed: err => {
            if (err === FileViewError.FileNotFound) {
                root.usageLoaded = true;
                Qt.callLater(() => usageStorage.setText("{}\n"));
            }
        }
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

    function applyKbRgbJson(raw: string): var {
        try {
            const data = JSON.parse(raw);
            root.kbRgbConnected = !!(data.connected && data.permission);
            root.kbRgbMode = data.mode || "off";
            root.kbRgbEffect = (typeof data.effect === "number") ? data.effect : -1;
            root.kbRgbEffectName = data.effectName || "";
            root.kbRgbBrightness = (typeof data.brightness === "number") ? data.brightness : 255;
            root.kbRgbSpeed = (typeof data.speed === "number") ? data.speed : 128;
            root.stateTick++;
            return data;
        } catch (e) {
            return null;
        }
    }

    function applyWizRgbJson(raw: string): var {
        try {
            const data = JSON.parse(raw);
            root.wizRgbMode = data.mode || "off";
            root.wizRgbRunning = !!data.running;
            root.wizRgbBrightness = (typeof data.brightness === "number") ? data.brightness : 60;
            root.wizRgbInterval = (typeof data.interval === "number") ? data.interval : 10;
            root.wizRgbSelectedCount = (typeof data.selectedCount === "number") ? data.selectedCount : 0;
            root.wizRgbTotalCount = (typeof data.totalCount === "number") ? data.totalCount : 0;
            root.wizRgbRooms = Array.isArray(data.rooms) ? data.rooms : [];
            root.wizRgbBulbs = Array.isArray(data.bulbs) ? data.bulbs : [];
            root.stateTick++;
            return data;
        } catch (e) {
            return null;
        }
    }

    function refreshWizRgbStatus(): void {
        if (isLaptopHost || wizStatusProc.running)
            return;
        wizStatusProc.running = true;
    }

    property string pendingWizToastTitle: ""
    property string pendingWizToastBody: ""
    property int pendingWizBrightness: -1
    property int pendingWizInterval: -1

    function setWizRgbBrightnessLive(val: int): void {
        const clamped = Math.max(10, Math.min(100, val));
        wizRgbBrightness = clamped;
        pendingWizBrightness = clamped;
        if (!wizBrightnessTimer.running)
            wizBrightnessTimer.start();
    }

    function commitWizRgbBrightness(val: int): void {
        wizBrightnessTimer.stop();
        wizBrightnessCommitTimer.stop();
        const clamped = Math.max(10, Math.min(100, val));
        wizRgbBrightness = clamped;
        Quickshell.execDetached([`${root.scriptsDir}/wiz-rgb.py`, "brightness", String(clamped)]);
    }

    function stepWizRgbBrightness(delta: int): void {
        setWizRgbBrightnessLive(wizRgbBrightness + delta);
        wizBrightnessCommitTimer.restart();
    }

    function setWizRgbIntervalLive(val: int): void {
        const clamped = Math.max(5, Math.min(60, val));
        wizRgbInterval = clamped;
        pendingWizInterval = clamped;
        if (!wizIntervalTimer.running)
            wizIntervalTimer.start();
    }

    function commitWizRgbInterval(val: int): void {
        wizIntervalTimer.stop();
        wizIntervalCommitTimer.stop();
        const clamped = Math.max(5, Math.min(60, val));
        wizRgbInterval = clamped;
        Quickshell.execDetached([`${root.scriptsDir}/wiz-rgb.py`, "interval", String(clamped)]);
    }

    function stepWizRgbInterval(delta: int): void {
        setWizRgbIntervalLive(wizRgbInterval + delta);
        wizIntervalCommitTimer.restart();
    }

    function runWizRgbAction(args: var, toastTitle: string, toastBody: string): void {
        if (wizActionProc.running)
            return;
        pendingWizToastTitle = toastTitle || "";
        pendingWizToastBody = toastBody || "";
        wizActionProc.command = [`${root.scriptsDir}/wiz-rgb.py`].concat(args);
        wizActionProc.running = true;
    }

    Timer {
        id: wizBrightnessCommitTimer
        interval: 450
        repeat: false
        onTriggered: root.commitWizRgbBrightness(root.wizRgbBrightness)
    }

    Timer {
        id: wizBrightnessTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (root.pendingWizBrightness >= 0) {
                const v = root.pendingWizBrightness;
                root.pendingWizBrightness = -1;
                Quickshell.execDetached([`${root.scriptsDir}/wiz-rgb.py`, "brightness-live", String(v)]);
            }
        }
    }

    Timer {
        id: wizIntervalCommitTimer
        interval: 450
        repeat: false
        onTriggered: root.commitWizRgbInterval(root.wizRgbInterval)
    }

    Timer {
        id: wizIntervalTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (root.pendingWizInterval >= 0) {
                const v = root.pendingWizInterval;
                root.pendingWizInterval = -1;
                Quickshell.execDetached([`${root.scriptsDir}/wiz-rgb.py`, "interval-live", String(v)]);
            }
        }
    }

    Process {
        id: wizStatusProc
        command: [`${root.scriptsDir}/wiz-rgb.py`, "status"]
        stdout: StdioCollector {
            onStreamFinished: root.applyWizRgbJson(text)
        }
    }

    Process {
        id: wizActionProc
        stdout: StdioCollector {
            onStreamFinished: {
                const data = root.applyWizRgbJson(text);
                if (data && root.pendingWizToastTitle) {
                    Toaster.toast(root.pendingWizToastTitle, root.pendingWizToastBody, "lightbulb");
                }
                root.pendingWizToastTitle = "";
                root.pendingWizToastBody = "";
            }
        }
    }

    function refreshKbRgbStatus(): void {
        if (kbStatusProc.running)
            return;
        kbStatusProc.running = true;
    }

    property string pendingKbToastTitle: ""
    property string pendingKbToastBody: ""
    property int pendingKbBrightness: -1
    property int pendingKbSpeed: -1

    function setKbRgbBrightnessLive(val: int): void {
        const clamped = Math.max(0, Math.min(255, val));
        kbRgbBrightness = clamped;
        pendingKbBrightness = clamped;
        if (!kbBrightnessTimer.running)
            kbBrightnessTimer.start();
    }

    function commitKbRgbBrightness(val: int): void {
        kbBrightnessTimer.stop();
        kbBrightnessCommitTimer.stop();
        const clamped = Math.max(0, Math.min(255, val));
        kbRgbBrightness = clamped;
        Quickshell.execDetached([`${root.scriptsDir}/gmmk-pro-rgb.py`, "brightness", String(clamped)]);
    }

    function stepKbRgbBrightness(delta: int): void {
        setKbRgbBrightnessLive(kbRgbBrightness + delta);
        kbBrightnessCommitTimer.restart();
    }

    function setKbRgbSpeedLive(val: int): void {
        const clamped = Math.max(0, Math.min(255, val));
        kbRgbSpeed = clamped;
        pendingKbSpeed = clamped;
        if (!kbSpeedTimer.running)
            kbSpeedTimer.start();
    }

    function commitKbRgbSpeed(val: int): void {
        kbSpeedTimer.stop();
        kbSpeedCommitTimer.stop();
        const clamped = Math.max(0, Math.min(255, val));
        kbRgbSpeed = clamped;
        Quickshell.execDetached([`${root.scriptsDir}/gmmk-pro-rgb.py`, "speed", String(clamped)]);
    }

    function stepKbRgbSpeed(delta: int): void {
        setKbRgbSpeedLive(kbRgbSpeed + delta);
        kbSpeedCommitTimer.restart();
    }

    Timer {
        id: kbBrightnessCommitTimer
        interval: 450
        repeat: false
        onTriggered: root.commitKbRgbBrightness(root.kbRgbBrightness)
    }

    Timer {
        id: kbBrightnessTimer
        interval: 55
        repeat: false
        onTriggered: {
            if (root.pendingKbBrightness >= 0) {
                const v = root.pendingKbBrightness;
                root.pendingKbBrightness = -1;
                Quickshell.execDetached([`${root.scriptsDir}/gmmk-pro-rgb.py`, "brightness-live", String(v)]);
            }
        }
    }

    Timer {
        id: kbSpeedCommitTimer
        interval: 450
        repeat: false
        onTriggered: root.commitKbRgbSpeed(root.kbRgbSpeed)
    }

    Timer {
        id: kbSpeedTimer
        interval: 55
        repeat: false
        onTriggered: {
            if (root.pendingKbSpeed >= 0) {
                const v = root.pendingKbSpeed;
                root.pendingKbSpeed = -1;
                Quickshell.execDetached([`${root.scriptsDir}/gmmk-pro-rgb.py`, "speed-live", String(v)]);
            }
        }
    }

    function runKbRgbAction(args: var, toastTitle: string, toastBody: string): void {
        if (kbActionProc.running)
            return;
        pendingKbToastTitle = toastTitle || "";
        pendingKbToastBody = toastBody || "";
        kbActionProc.command = [`${root.scriptsDir}/gmmk-pro-rgb.py`].concat(args);
        kbActionProc.running = true;
    }

    Process {
        id: kbStatusProc
        command: [`${root.scriptsDir}/gmmk-pro-rgb.py`, "status"]
        stdout: StdioCollector {
            onStreamFinished: root.applyKbRgbJson(text)
        }
    }

    Process {
        id: kbActionProc
        stdout: StdioCollector {
            onStreamFinished: {
                const data = root.applyKbRgbJson(text);
                if (data && root.pendingKbToastTitle) {
                    Toaster.toast(root.pendingKbToastTitle, root.pendingKbToastBody, "keyboard");
                }
                root.pendingKbToastTitle = "";
                root.pendingKbToastBody = "";
            }
        }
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
                        root.pcRgbEnabled ? "Fans, AIO, RAM & motherboard now follow Caelestia's living palette" : "Restored OpenLinkHub & motherboard lighting",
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
        refreshUsageSnapshot();
        stateTick++;
        Schemes.reload();
        refreshPcRgbStatus();
        refreshKbRgbStatus();
        refreshWizRgbStatus();
        screenState.launcher = true;
    }

    function openHub(): void {
        const screenState = ShellState.forActive();
        if (!screenState)
            return;
        hubMode = true;
        navStack = [];
        refreshUsageSnapshot();
        stateTick++;
        Schemes.reload();
        refreshPcRgbStatus();
        refreshKbRgbStatus();
        refreshWizRgbStatus();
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
        if (id === "keyboard-rgb") return "Keyboard RGB";
        if (id === "keyboard-rgb-effects") return "Keyboard Effects";
        if (id === "keyboard-rgb-effects-synced") return "Synced Effects";
        if (id === "keyboard-rgb-effects-rainbow") return "Rainbow Effects";
        if (id === "wiz-rgb") return "WiZ Lights";
        if (id === "wiz-rgb-bulbs") return "WiZ Rooms & Bulbs";
        const found = rootCategories.find(c => c.id === id);
        return found ? found.title : id;
    }

    function pushView(viewId: string, search: var): void {
        refreshUsageSnapshot();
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
            refreshUsageSnapshot();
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
                    title: "PC RGB Sync (OpenLinkHub + Aura)",
                    subtitle: _rgb ? "Disable living Caelestia RGB & restore hardware profiles" : "Sync fans, AIO, RAM & motherboard with Caelestia's living palette",
                    icon: "flare",
                    badge: _rgb ? "On" : "Off",
                    badgeActive: _rgb,
                    keywords: "rgb icue openlinkhub corsair fans aio ram motherboard mobo asus aura strix lighting led sync"
                });
            }
            if (root.kbRgbConnected) {
                const modeLabel = root.kbRgbMode === "living" ? "Living" : (root.kbRgbMode === "scheme" ? "Scheme" : "Manual");
                const subParts = [modeLabel + (root.kbRgbMode === "off" ? "" : " Sync")];
                if (root.kbRgbEffectName)
                    subParts.push(root.kbRgbEffectName);
                items.push({
                    kind: "action",
                    id: "open-keyboard-rgb",
                    category: "Appearance",
                    title: "Keyboard RGB (GMMK Pro)",
                    subtitle: subParts.join("  •  "),
                    icon: "keyboard",
                    hasSubmenu: true,
                    badge: modeLabel,
                    badgeActive: root.kbRgbMode !== "off",
                    keywords: "keyboard gmmk pro via qmk rgb backlight lighting effect hue saturation sync"
                });
            }
            if (!isLaptopHost) {
                const wizModeLabel = root.wizRgbMode === "drift" ? "Drift" : (root.wizRgbMode === "static" ? "Static" : "Off");
                items.push({
                    kind: "action",
                    id: "open-wiz-rgb",
                    category: "Appearance",
                    title: "WiZ Lights (Room RGB)",
                    subtitle: `${wizModeLabel}  •  ${root.wizRgbSelectedCount}/${root.wizRgbTotalCount} bulbs  •  ${root.wizRgbBrightness}%`,
                    icon: "lightbulb",
                    hasSubmenu: true,
                    badge: wizModeLabel,
                    badgeActive: root.wizRgbMode !== "off" && root.wizRgbSelectedCount > 0,
                    keywords: "wiz light bulb bulbs lamp room rgb smart wifi drift static sync"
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

        if (catId === "wiz-rgb") {
            return [
                {
                    kind: "action",
                    id: "wiz-mode-static",
                    category: "WiZ Lights",
                    title: "Static Palette Sync",
                    subtitle: "Random distinct color per bulb on wallpaper change (zero idle traffic)",
                    icon: "palette",
                    checked: root.wizRgbMode === "static",
                    keywords: "static palette sync wallpaper wiz bulb"
                },
                {
                    kind: "action",
                    id: "wiz-mode-drift",
                    category: "WiZ Lights",
                    title: "Static + Slow Drift",
                    subtitle: `Each bulb shifts independently to random palette colors every ${root.wizRgbInterval}s`,
                    icon: "auto_awesome",
                    checked: root.wizRgbMode === "drift",
                    keywords: "drift slow ambient random shift wiz bulb"
                },
                {
                    kind: "action",
                    id: "wiz-mode-off",
                    category: "WiZ Lights",
                    title: "Manual (Sync Off)",
                    subtitle: "Stop syncing and leave bulbs in their current state",
                    icon: "do_not_disturb_on",
                    checked: root.wizRgbMode === "off",
                    keywords: "off manual stop disable wiz"
                },
                {
                    kind: "action",
                    id: "wiz-shuffle",
                    category: "WiZ Lights",
                    title: "Shuffle Colors Now",
                    subtitle: "Re-roll random distinct colors across selected bulbs",
                    icon: "shuffle",
                    keywords: "shuffle random colors apply now wiz"
                },
                {
                    kind: "slider",
                    id: "wiz-brightness-slider",
                    category: "WiZ Lights",
                    title: "Brightness",
                    icon: "brightness_6",
                    keywords: "brightness dim level wiz bulb"
                },
                {
                    kind: "slider",
                    id: "wiz-interval-slider",
                    category: "WiZ Lights",
                    title: "Drift Interval",
                    icon: "timer",
                    keywords: "interval speed seconds slow drift wiz"
                },
                {
                    kind: "action",
                    id: "open-wiz-rgb-bulbs",
                    category: "WiZ Lights",
                    title: "Rooms & Bulbs",
                    subtitle: `${root.wizRgbSelectedCount} of ${root.wizRgbTotalCount} bulbs selected across ${root.wizRgbRooms.length} room(s)`,
                    icon: "meeting_room",
                    hasSubmenu: true,
                    keywords: "rooms bulbs select enable ip mac wifi rssi wiz"
                }
            ];
        }

        if (catId === "wiz-rgb-bulbs") {
            const items = [
                {
                    kind: "action",
                    id: "wiz-discover",
                    category: "WiZ Rooms & Bulbs",
                    title: "Scan Network for Bulbs",
                    subtitle: "Re-discover WiZ bulbs & refresh IP / Wi-Fi signal strength",
                    icon: "wifi_find",
                    keywords: "scan discover refresh ip mac wiz"
                }
            ];
            for (const rm of root.wizRgbRooms) {
                const allOn = rm.total > 0 && rm.enabled === rm.total;
                items.push({
                    kind: "action",
                    id: `wiz-toggle-room:${rm.roomId}`,
                    category: "WiZ Rooms & Bulbs",
                    title: `Room ${rm.roomId}`,
                    subtitle: `${rm.enabled}/${rm.total} bulbs selected  •  Click to toggle entire room`,
                    icon: "meeting_room",
                    checked: allOn,
                    badge: `${rm.enabled}/${rm.total}`,
                    badgeActive: rm.enabled > 0,
                    keywords: `room ${rm.roomId} toggle all bulbs`
                });
            }
            for (const b of root.wizRgbBulbs) {
                const rssi = b.rssi || 0;
                const sigLabel = rssi !== 0 ? (rssi <= -70 ? `Weak ${rssi} dBm` : `${rssi} dBm`) : "Unknown signal";
                items.push({
                    kind: "action",
                    id: `wiz-toggle-bulb:${b.mac}`,
                    category: "WiZ Rooms & Bulbs",
                    title: `${b.ip}  (Room ${b.roomId})`,
                    subtitle: `${b.module || "WiZ Bulb"}  •  ${sigLabel}  •  MAC ${b.mac}`,
                    icon: "lightbulb",
                    checked: !!b.enabled,
                    keywords: `${b.ip} ${b.mac} ${b.roomId} ${b.module} bulb`
                });
            }
            return items;
        }

        if (catId === "keyboard-rgb") {
            const items = [
                {
                    kind: "action",
                    id: "kb-mode-scheme",
                    category: "Keyboard RGB",
                    title: "Scheme Palette Sync",
                    subtitle: "Sync Hue & Saturation to Caelestia's palette (keeps your QMK effect)",
                    icon: "palette",
                    checked: root.kbRgbMode === "scheme",
                    keywords: "scheme palette hue saturation static sync keyboard"
                }
            ];
            if (!isLaptopHost) {
                items.push({
                    kind: "action",
                    id: "kb-mode-living",
                    category: "Keyboard RGB",
                    title: "Living PC RGB Sync",
                    subtitle: "Glide smoothly with Caelestia's living PC RGB flow",
                    icon: "flare",
                    checked: root.kbRgbMode === "living",
                    keywords: "living pc rgb openlinkhub flow wave animated sync keyboard"
                });
            }
            items.push(
                {
                    kind: "action",
                    id: "kb-mode-off",
                    category: "Keyboard RGB",
                    title: "Manual (Sync Off)",
                    subtitle: "Pause automatic syncing and keep manual keyboard colors",
                    icon: "do_not_disturb_on",
                    checked: root.kbRgbMode === "off",
                    keywords: "off manual stop disable sync keyboard"
                },
                {
                    kind: "action",
                    id: "open-keyboard-rgb-effects",
                    category: "Keyboard RGB",
                    title: "Lighting Effect",
                    subtitle: root.kbRgbMode !== "off"
                        ? (root.kbRgbEffectName ? `Synced effects  •  Current: ${root.kbRgbEffectName}` : "Pick a Caelestia-synced QMK effect")
                        : (root.kbRgbEffectName ? `Synced & Rainbow  •  Current: ${root.kbRgbEffectName}` : "Pick a Synced or Rainbow QMK effect"),
                    icon: "auto_awesome",
                    hasSubmenu: true,
                    keywords: "effect animation solid breathing reactive splash cycle rainbow qmk"
                },
                {
                    kind: "slider",
                    id: "kb-brightness-slider",
                    category: "Keyboard RGB",
                    title: "Brightness",
                    icon: "brightness_6",
                    keywords: "brightness dim slider level backlight keyboard"
                },
                {
                    kind: "slider",
                    id: "kb-speed-slider",
                    category: "Keyboard RGB",
                    title: "Effect Speed",
                    icon: "speed",
                    keywords: "speed fast slow slider rate animation keyboard"
                }
            );
            return items;
        }

        const kbSyncedEffects = [
            [1, "Solid Color", "Uniform static Caelestia accent color", "static solid color"],
            [5, "Breathing", "Smooth pulsing brightness in Caelestia color", "breathing pulse fade"],
            [43, "Solid Splash", "Caelestia-colored ripple outward on keypress", "solid splash ripple reactive"],
            [44, "Solid Multisplash", "Multi-key Caelestia-colored ripples", "solid multisplash ripple reactive"],
            [34, "Solid Reactive", "Pressed keys flash and fade smoothly", "reactive keypress solid"],
            [35, "Solid Reactive Wide", "Wide soft glow around pressed keys", "reactive wide glow"],
            [36, "Solid Reactive Multiwide", "Multi-key overlapping soft glow", "reactive multiwide"],
            [39, "Solid Reactive Nexus", "Expanding diamond wave from keypress", "reactive nexus diamond"],
            [40, "Solid Reactive Multinexus", "Multi-key expanding diamond waves", "reactive multinexus"],
            [33, "Solid Reactive Simple", "Pressed keys light up in Caelestia color", "reactive simple"],
            [37, "Solid Reactive Cross", "Crosshair light pulse on keypress", "reactive cross"],
            [38, "Solid Reactive Multicross", "Multi-key crosshair pulses", "reactive multicross"],
            [2, "Alphas Mods", "Distinct accent tint for alphas and modifiers", "alphas mods two tone"],
            [3, "Gradient Up / Down", "Vertical gradient across key rows", "gradient vertical"],
            [4, "Gradient Left / Right", "Horizontal gradient across key columns", "gradient horizontal"],
            [7, "Band Val", "Sweeping brightness wave across the board", "band val brightness wave"],
            [6, "Band Sat", "Sweeping saturation band across the board", "band sat saturation"],
            [9, "Band Pinwheel Val", "Rotating brightness pinwheel", "band pinwheel"],
            [11, "Band Spiral Val", "Spinning brightness spiral", "band spiral"],
            [25, "Hue Breathing", "Gentle hue drift around Caelestia accent", "hue breathing"],
            [26, "Hue Pendulum", "Swinging hue wave around Caelestia accent", "hue pendulum"],
            [27, "Hue Wave", "Scrolling hue ripple around Caelestia accent", "hue wave"],
            [0, "All Off", "Turn off keyboard RGB backlight", "off dark none"]
        ];

        const kbRainbowEffects = [
            [42, "Multisplash", "Multi-key rainbow ripples on keypress", "multisplash rainbow"],
            [41, "Splash", "Rainbow ripple outward on keypress", "splash rainbow"],
            [13, "Cycle Left / Right", "Horizontal scrolling spectrum wave", "cycle wave"],
            [14, "Cycle Up / Down", "Vertical scrolling spectrum wave", "cycle vertical"],
            [12, "Cycle All", "Uniform full-spectrum color cycle", "cycle spectrum"],
            [15, "Rainbow Moving Chevron", "Flowing chevron rainbow wave", "rainbow chevron"],
            [19, "Cycle Spiral", "Spinning rainbow spiral", "cycle spiral"],
            [23, "Raindrops", "Random pastel raindrops", "raindrops"],
            [24, "Jellybean Raindrops", "Vibrant multicolored raindrops", "jellybean raindrops"],
            [28, "Pixel Rain", "Falling pixel raindrops", "pixel rain"],
            [29, "Pixel Flow", "Drifting pixel stream", "pixel flow"],
            [30, "Pixel Fractal", "Symmetric generative pixel fractal", "pixel fractal"],
            [31, "Typing Heatmap", "Keys glow warmer as you type faster", "typing heatmap"],
            [32, "Digital Rain", "Matrix-style cascading digital rain", "digital rain matrix"]
        ];

        if (catId === "keyboard-rgb-effects") {
            // When Sync (Scheme or Living) is active, hide rainbow-only effects so only
            // Caelestia-synced effects are shown. In Manual mode, split into Sync vs Rainbow submenus!
            if (root.kbRgbMode !== "off") {
                return kbSyncedEffects.map(e => ({
                    kind: "action",
                    id: `kb-effect:${e[0]}`,
                    category: "Synced Effects",
                    title: e[1],
                    subtitle: e[2],
                    icon: e[0] === 0 ? "lightbulb_outline" : "auto_awesome",
                    checked: root.kbRgbEffect === e[0],
                    keywords: `${e[3]} synced caelestia effect ${e[0]}`
                }));
            }
            return [
                {
                    kind: "action",
                    id: "open-keyboard-rgb-effects-synced",
                    category: "Keyboard Effects",
                    title: "Single-Color / Synced Effects",
                    subtitle: "Solid, Breathing, Reactive, Solid Splash & Hue waves",
                    icon: "palette",
                    hasSubmenu: true,
                    keywords: "sync solid breathing reactive splash hue single color"
                },
                {
                    kind: "action",
                    id: "open-keyboard-rgb-effects-rainbow",
                    category: "Keyboard Effects",
                    title: "Rainbow & Multicolor Effects",
                    subtitle: "Spectrum cycles, Multisplash, Raindrops, Heatmap & Digital Rain",
                    icon: "looks",
                    hasSubmenu: true,
                    keywords: "rainbow spectrum cycle multisplash raindrops heatmap digital rain"
                },
                {
                    kind: "action",
                    id: "kb-effect:0",
                    category: "Keyboard Effects",
                    title: "All Off",
                    subtitle: "Turn off keyboard RGB backlight",
                    icon: "lightbulb_outline",
                    checked: root.kbRgbEffect === 0,
                    keywords: "off dark none disable"
                }
            ];
        }

        if (catId === "keyboard-rgb-effects-synced") {
            return kbSyncedEffects.map(e => ({
                kind: "action",
                id: `kb-effect:${e[0]}`,
                category: "Synced Effects",
                title: e[1],
                subtitle: e[2],
                icon: e[0] === 0 ? "lightbulb_outline" : "auto_awesome",
                checked: root.kbRgbEffect === e[0],
                keywords: `${e[3]} synced effect ${e[0]}`
            }));
        }

        if (catId === "keyboard-rgb-effects-rainbow") {
            return kbRainbowEffects.map(e => ({
                kind: "action",
                id: `kb-effect:${e[0]}`,
                category: "Rainbow Effects",
                title: e[1],
                subtitle: e[2],
                icon: "looks",
                checked: root.kbRgbEffect === e[0],
                keywords: `${e[3]} rainbow effect ${e[0]}`
            }));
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
        const nowSec = Math.floor(Date.now() / 1000);

        if (view !== "root") {
            const base = actionsForCategory(view);
            const useFrec = frecencyViews.includes(view);
            if (!q)
                return useFrec ? sortByFrecency(base) : base;
            const filtered = [];
            for (const item of base) {
                const sc = scoreText(q, item.title, `${item.subtitle || ""} ${item.keywords || ""}`);
                if (sc > 0) {
                    const bonus = useFrec ? Math.min(45, Math.round(frecencyScore(item.id, usageSnapshot, nowSec) * 8)) : 0;
                    filtered.push(Object.assign({}, item, { _score: sc + bonus }));
                }
            }
            filtered.sort((a, b) => b._score - a._score);
            return filtered;
        }

        if (!q)
            return rootCategories;

        const merged = [];

        for (const item of allFlatActions()) {
            const sc = scoreText(q, item.title, `${item.subtitle || ""} ${item.keywords || ""} ${item.category || ""}`);
            if (sc > 0) {
                const bonus = Math.min(45, Math.round(frecencyScore(item.id, usageSnapshot, nowSec) * 8));
                merged.push(Object.assign({}, item, { _score: sc + 15 + bonus }));
            }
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

        recordUsage(item.id);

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
        case "open-keyboard-rgb":
            refreshKbRgbStatus();
            pushView("keyboard-rgb", search);
            break;
        case "open-wiz-rgb":
            refreshWizRgbStatus();
            pushView("wiz-rgb", search);
            break;
        case "open-wiz-rgb-bulbs":
            refreshWizRgbStatus();
            pushView("wiz-rgb-bulbs", search);
            break;
        case "wiz-mode-static":
            runWizRgbAction(["mode", "static"], "WiZ Lights: Static Sync", "Bulbs sync distinct random palette colors on wallpaper change");
            break;
        case "wiz-mode-drift":
            runWizRgbAction(["mode", "drift"], "WiZ Lights: Static + Slow Drift", `Bulbs shift independently every ${root.wizRgbInterval}s`);
            break;
        case "wiz-mode-off":
            runWizRgbAction(["mode", "off"], "WiZ Lights: Manual", "Stopped automatic syncing for WiZ bulbs");
            break;
        case "wiz-shuffle":
            runWizRgbAction(["shuffle"], "WiZ Lights shuffled", "Assigned fresh random palette colors");
            break;
        case "wiz-discover":
            runWizRgbAction(["discover"], "WiZ Scan Complete", "Updated bulb IPs and Wi-Fi signal strength");
            break;
        case "open-keyboard-rgb-effects":
            pushView("keyboard-rgb-effects", search);
            break;
        case "open-keyboard-rgb-effects-synced":
            pushView("keyboard-rgb-effects-synced", search);
            break;
        case "open-keyboard-rgb-effects-rainbow":
            pushView("keyboard-rgb-effects-rainbow", search);
            break;
        case "kb-mode-scheme":
            runKbRgbAction(["mode", "scheme"], "Keyboard RGB: Scheme Sync", "GMMK Pro now follows Caelestia's palette");
            break;
        case "kb-mode-living":
            runKbRgbAction(["mode", "living"], "Keyboard RGB: Living Sync", "GMMK Pro now flows with Caelestia's living PC RGB");
            break;
        case "kb-mode-off":
            runKbRgbAction(["mode", "off"], "Keyboard RGB: Manual", "Stopped automatic syncing for GMMK Pro");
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
        default:
            if (item.id && item.id.startsWith("kb-effect:")) {
                runKbRgbAction(["effect", item.id.slice(10)], "", "");
            } else if (item.id && item.id.startsWith("kb-brightness:")) {
                runKbRgbAction(["brightness", item.id.slice(14)], "", "");
            } else if (item.id && item.id.startsWith("kb-speed:")) {
                runKbRgbAction(["speed", item.id.slice(9)], "", "");
            } else if (item.id && item.id.startsWith("wiz-toggle-room:")) {
                runWizRgbAction(["toggle-room", item.id.slice(16)], "", "");
            } else if (item.id && item.id.startsWith("wiz-toggle-bulb:")) {
                runWizRgbAction(["toggle-bulb", item.id.slice(16)], "", "");
            }
            break;
        }
    }
}
