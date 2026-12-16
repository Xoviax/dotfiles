#!/usr/bin/env bash
# Interactive Caelestia TUI helper for package management & maintenance.
# Uses --color=16 in fzf so it automatically inherits Kitty's live Caelestia theme.

set -uo pipefail

case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) export PATH="$HOME/.local/bin:$PATH" ;;
esac

SELF="$(readlink -f "$0")"

if [[ "${1:-}" == "--launch" ]]; then
    shift
    MODE="${1:-update}"
    case "$MODE" in
        install)         TITLE="Install Package (Arch / AUR)" ;;
        install-flatpak) TITLE="Install Flatpak" ;;
        remove)          TITLE="Remove Package" ;;
        remove-flatpak)  TITLE="Remove Flatpak" ;;
        update)          TITLE="CachyOS System Update" ;;
        update-dotfiles) TITLE="Update Dotfiles (Chezmoi)" ;;
        sync-waywallen)  TITLE="Sync Waywallen Steam Dates" ;;
        dotfiles-shell)  TITLE="Dotfiles (Chezmoi)" ;;
        *)               TITLE="Caelestia TUI" ;;
    esac
    exec kitty --class caelestia-tui --title "$TITLE" -e "$SELF" "$MODE"
fi

MODE="${1:-}"

FZF_BASE=(
    fzf
    --multi
    --height=100%
    --layout=reverse
    --border=rounded
    --color=16
    --info=inline-right
    --preview-window="right:55%:wrap:border-left"
    --bind="ctrl-d:preview-half-page-down,ctrl-u:preview-half-page-up,tab:toggle+down,btab:toggle+up"
)

pause_exit() {
    echo
    printf '\033[2mPress any key to close...\033[0m'
    read -rn1 -s || true
    echo
}

header() {
    printf '\033[1;34m==> %s\033[0m\n\n' "$1"
}

case "$MODE" in
    install)
        if ! command -v paru >/dev/null 2>&1; then
            echo "paru is not installed."
            pause_exit
            exit 1
        fi
        # Combine sync repo packages + cached AUR list if available; also allow typing a raw AUR name
        mapfile -t PKGS < <(
            paru -Slq 2>/dev/null | sort -u | "${FZF_BASE[@]}" \
                --prompt="Install > " \
                --header="Tab: multi-select · Enter: install · Esc: cancel (official + AUR via paru)" \
                --preview='paru -Si --color=always {1} 2>/dev/null || echo "Package info unavailable"'
        )
        if [[ ${#PKGS[@]} -eq 0 ]]; then
            exit 0
        fi
        clear
        header "Installing: ${PKGS[*]}"
        paru -S --needed "${PKGS[@]}"
        pause_exit
        ;;

    install-flatpak)
        if ! command -v flatpak >/dev/null 2>&1; then
            echo "flatpak is not installed."
            pause_exit
            exit 1
        fi
        mapfile -t APPS < <(
            flatpak remote-ls --app --columns=application,name,description 2>/dev/null \
                | "${FZF_BASE[@]}" \
                    --delimiter=$'\t' \
                    --with-nth=2,1 \
                    --prompt="Flatpak > " \
                    --header="Tab: multi-select · Enter: install · Esc: cancel" \
                    --preview='printf "\033[1m%s\033[0m\nID: %s\n\n%s\n" {2} {1} {3}' \
                | cut -f1
        )
        if [[ ${#APPS[@]} -eq 0 ]]; then
            exit 0
        fi
        clear
        header "Installing Flatpak: ${APPS[*]}"
        flatpak install -y "${APPS[@]}"
        pause_exit
        ;;

    remove)
        if ! command -v paru >/dev/null 2>&1; then
            echo "paru is not installed."
            pause_exit
            exit 1
        fi
        mapfile -t PKGS < <(
            paru -Qqe 2>/dev/null | sort | "${FZF_BASE[@]}" \
                --prompt="Remove > " \
                --header="Tab: multi-select · Enter: uninstall (-Rns) · Esc: cancel" \
                --preview='paru -Qi --color=always {1} 2>/dev/null'
        )
        if [[ ${#PKGS[@]} -eq 0 ]]; then
            exit 0
        fi
        clear
        header "Removing: ${PKGS[*]}"
        paru -Rns "${PKGS[@]}"
        pause_exit
        ;;

    remove-flatpak)
        if ! command -v flatpak >/dev/null 2>&1; then
            echo "flatpak is not installed."
            pause_exit
            exit 1
        fi
        mapfile -t APPS < <(
            flatpak list --app --columns=application,name,version 2>/dev/null \
                | "${FZF_BASE[@]}" \
                    --delimiter=$'\t' \
                    --with-nth=2,1 \
                    --prompt="Remove Flatpak > " \
                    --header="Tab: multi-select · Enter: uninstall · Esc: cancel" \
                    --preview='flatpak info {1} 2>/dev/null' \
                | cut -f1
        )
        if [[ ${#APPS[@]} -eq 0 ]]; then
            exit 0
        fi
        clear
        header "Removing Flatpak: ${APPS[*]}"
        flatpak uninstall "${APPS[@]}"
        pause_exit
        ;;

    update)
        if command -v cachy-update >/dev/null 2>&1; then
            cachy-update
            rc=$?
            if [[ $rc -ne 0 ]]; then
                pause_exit
            fi
        elif command -v arch-update >/dev/null 2>&1; then
            arch-update
            rc=$?
            if [[ $rc -ne 0 ]]; then
                pause_exit
            fi
        else
            header "Updating Arch & AUR packages (paru -Syu)"
            paru -Syu
            if command -v flatpak >/dev/null 2>&1; then
                echo
                header "Updating Flatpak apps"
                flatpak update
            fi
            pause_exit
        fi
        ;;

    update-dotfiles)
        header "Updating dotfiles (chezmoi update)"
        chezmoi update --verbose
        pause_exit
        ;;

    sync-waywallen)
        header "Syncing Waywallen Steam subscription dates"
        "$HOME/.config/caelestia/scripts/waywallen-theme-sync.py" backfill-dates
        pause_exit
        ;;

    dotfiles-shell)
        cd "$HOME/.local/share/chezmoi" || exit 1
        header "Chezmoi Dotfiles ($(pwd))"
        git status -sb
        echo
        exec "${SHELL:-/usr/bin/zsh}"
        ;;

    *)
        echo "Usage: $0 [--launch] <install|install-flatpak|remove|remove-flatpak|update|update-dotfiles|sync-waywallen|dotfiles-shell>"
        exit 2
        ;;
esac
