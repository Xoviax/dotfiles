-- Caelestia User Hyprland Configuration
-- Loaded at the end of ~/.config/hypr/hyprland.lua (safe from `caelestia update`).

------------------
----   ENV    ----
------------------
hl.env("GDK_SCALE", "1")
-- Keep KDE Qt platform theme instead of qtengine so Plasma stays Catppuccin Mocha
hl.env("QT_QPA_PLATFORMTHEME", "kde")

------------------
---- MONITORS ----
------------------
-- LG 24GL600F (Secondary Landscape)
hl.monitor({
    output   = "DP-2",
    mode     = "1920x1080@144",
    position = "0x0",
    scale    = 1,
})

-- Samsung Odyssey G5 (Primary Display - Caelestia bar renders here only)
hl.monitor({
    output   = "DP-3",
    mode     = "2560x1440@164.83",
    position = "1920x0",
    scale    = 1,
})

-- BenQ GW2470 (Portrait Right / 90° clockwise)
hl.monitor({
    output    = "HDMI-A-1",
    mode      = "1920x1080@60",
    position  = "4480x0",
    scale     = 1,
    transform = 1,
})

-- HYTE Y70 Touch (Portrait Left / 270° counter-clockwise)
hl.monitor({
    output    = "DP-1",
    mode      = "3840x1100@60.02",
    position  = "5560x0",
    scale     = 2,
    transform = 3,
})

-- Persistent Workspace-to-Monitor Mapping
local workspaces = {
    { id = 1,  monitor = "DP-3" },
    { id = 2,  monitor = "DP-3" },
    { id = 3,  monitor = "DP-3" },
    { id = 4,  monitor = "DP-3" },
    { id = 5,  monitor = "DP-3" },
    { id = 6,  monitor = "DP-2" },
    { id = 7,  monitor = "DP-2" },
    { id = 8,  monitor = "HDMI-A-1" },
    { id = 9,  monitor = "HDMI-A-1" },
    { id = 10, monitor = "DP-1" },
}

for _, ws in ipairs(workspaces) do
    hl.workspace_rule({
        workspace  = ws.id,
        monitor    = ws.monitor,
        persistent = true,
    })
end

------------------
----   MISC   ----
------------------
-- NVIDIA + Quickshell stability safeguard (prevents VRR flicker on desktop)
hl.config({
    misc = {
        vrr = 0,
    },
    input = {
        kb_layout    = "us",
        follow_mouse = 1,
        sensitivity  = 0,
    },
})

------------------
----  OMARCHY ----
---- KEYBINDS ----
------------------
-- Interactive searchable keybind cheat sheet (press Return to trigger)
hl.bind("SUPER + K", hl.dsp.exec_cmd("~/.config/caelestia/scripts/keybinds-cheatsheet.py"))

-- Omarchy Dwindle split toggle & pseudo-tiling
hl.bind("SUPER + J", hl.dsp.layout("togglesplit"))
hl.bind("SUPER + P", hl.dsp.window.pseudo())

-- Active window screenshot (Omarchy Alt + Print)
hl.bind("ALT + Print", hl.dsp.exec_cmd("caelestia screenshot -r"))

------------------
----  DISCORD ----
------------------
-- Override Caelestia's default `special:communication` (non-silent) rule so Discord
-- opens quietly on Workspace 6 (LG 24GL600F) without stealing focus or hijacking DP-1 on boot.
hl.window_rule({
    name      = "discord-workspace",
    match     = { class = "^(discord|equibop|vesktop)$" },
    tag       = "-communication_app",
    workspace = "6 silent",
})
hl.window_rule({
    name      = "discord-updater-workspace",
    match     = { initial_title = "^Discord Updater$" },
    workspace = "6 silent",
})

------------------
----  HYTE Y70 ---
------------------
hl.window_rule({
    name      = "hyte-y70-sysmon",
    match     = { class = "^(sysmon-tclock|sysmon-weather|sysmon-btop)$" },
    workspace = "10 silent",
    float     = false,
})

hl.on("hyprland.start", function()
    -- Enable Caelestia dynamic GTK4 theme (Nautilus) for this Hyprland session
    hl.exec_cmd("~/.config/caelestia/scripts/switch-gtk4-theme.sh caelestia")
    -- Launch compact top-center workspace notches on LG (DP-2) and BenQ (HDMI-A-1)
    hl.exec_cmd("qs -n -d -p ~/.config/caelestia/widgets/mini-workspaces")
    -- Keep Caelestia's PIA VPN server region & protocol live-synced (event-driven, zero polling)
    hl.exec_cmd("~/.config/caelestia/scripts/pia-vpn.sh watch")
    -- Ensure swaync doesn't steal org.freedesktop.Notifications via D-Bus race on boot
    hl.exec_cmd("sleep 3 && pkill -x swaync")
    -- Wait briefly for Caelestia Shell & monitors to initialize, then tile tclock + btop on Workspace 10
    hl.exec_cmd("sleep 2 && ~/.config/caelestia/scripts/hyte_y70_display.sh")
end)
