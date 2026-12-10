-- Caelestia Hyprland Variable Overrides (Omarchy-prioritized + Kitty/Nautilus)
-- Safe from `caelestia update`. See ~/.config/hypr/variables.lua for all defaults.

return {
    ------------------
    ----   APPS   ----
    ------------------
    terminal                   = "~/.config/caelestia/scripts/launch-kitty.sh",
    browser                    = "firefox",
    editor                     = "code",
    fileExplorer               = "nautilus",
    audioSettings              = "pwvucontrol",

    -- Cursor (matches KDE Plasma / installed theme)
    cursorTheme                = "breeze_cursors",
    cursorSize                 = 24,

    ------------------
    ---- KEYBINDS ----
    ------------------

    -- Launcher: Omarchy Super + Space ONLY (disables bare Super tap)
    kbLauncher                 = "SUPER + Space",

    -- Core Omarchy Window & App Binds
    kbTerminal                 = "SUPER + Return",
    kbCloseWindow              = "SUPER + W",
    kbBrowser                  = "SUPER + SHIFT + B",
    kbFileExplorer             = "SUPER + SHIFT + F",
    kbEditor                   = "SUPER + SHIFT + E",
    kbToggleWindowFloating     = "SUPER + V",
    kbWindowFullscreen         = "SUPER + F",
    kbWindowBorderedFullscreen = "SUPER + ALT + F",
    kbPinWindow                = "SUPER + SHIFT + P", -- frees Super + P for pseudo-tiling

    -- Session / Power / Lock / Panels
    kbSession                  = { "SUPER + Escape", "SUPER + Backspace", "XF86PowerOff" },
    kbLock                     = { "SUPER + CTRL + L", "SUPER + SHIFT + L" },
    kbSleep                    = "CTRL + ALT + L",
    kbShowSidebar              = "SUPER + N",
    kbShowPanels               = "SUPER + SHIFT + K", -- frees Super + K for interactive keybind cheat sheet

    -- Workspaces (Omarchy: Super+1..0 focus, Super+Shift+1..0 move & follow)
    kbGoToWs                   = "SUPER",
    kbMoveWinToWs              = "SUPER + SHIFT",
    kbMoveWinToWsSilent        = "SUPER + ALT",

    -- Special Workspace (scratchpad)
    kbSpecialWs                = { "SUPER + Tab", "SUPER + S" },
    kbMoveWinToWsSpecial       = { "SUPER + SHIFT + Tab", "SUPER + ALT + S" },

    -- Clipboard (moved off Super + V so Super + V toggles floating)
    kbClipboard                = "SUPER + CTRL + V",
    kbClipboardDel             = "SUPER + CTRL + ALT + V",

    -- Screenshots (Omarchy Print combos + Caelestia defaults)
    kbScreenshot               = "CTRL + Print",
    kbScreenshotFreeze         = { "Print", "SUPER + SHIFT + S" },
    kbScreenshotRegion         = { "SHIFT + Print", "SUPER + SHIFT + ALT + S" },
}
