# Caelestia Fish user overrides (safe from `caelestia update`)

# Preserve ~/.local/bin in PATH
fish_add_path "$HOME/.local/bin"

# Antigravity CLI daily vibe-limit guard (14.29% Weekly Limit/day)
if test -x "$HOME/.config/caelestia/scripts/agy-guarded.sh"
    function agy --wraps agy --description "Antigravity CLI with 14.29%/day weekly budget guard"
        "$HOME/.config/caelestia/scripts/agy-guarded.sh" $argv
    end
end

# Apply Caelestia dynamic terminal sequences & btop theme ONLY under Hyprland
# (keeps KDE Plasma on Catppuccin Mocha)
if set -q HYPRLAND_INSTANCE_SIGNATURE
    set -l caelestia_seq (set -q XDG_STATE_HOME; and echo "$XDG_STATE_HOME/caelestia/sequences.txt"; or echo "$HOME/.local/state/caelestia/sequences.txt")
    if status is-interactive; and test -r "$caelestia_seq"
        cat "$caelestia_seq" >/dev/tty 2>/dev/null
    end
    if test -f "$HOME/.config/caelestia/btop.conf"
        alias btop="btop -c $HOME/.config/caelestia/btop.conf --themes-dir $HOME/.config/btop/themes"
    end
end
