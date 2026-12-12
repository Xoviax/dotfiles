#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
  mode)
    cur="$(caelestia scheme get -m 2>/dev/null || echo dark)"
    if [[ "$cur" == "dark" ]]; then
      caelestia scheme set -m light
    else
      caelestia scheme set -m dark
    fi
    ;;
  gaps)
    cur="$(hyprctl getoption general:gaps_in -j | jq -r '.custom' | awk '{print $1}')"
    if [[ "${cur:-0}" == "0" ]]; then
      hyprctl --batch "keyword general:gaps_in 5 ; keyword general:gaps_out 10"
    else
      hyprctl --batch "keyword general:gaps_in 0 ; keyword general:gaps_out 0"
    fi
    ;;
  opacity)
    hyprctl dispatch setprop active opaque toggle
    ;;
  zoom-in)
    cur="$(hyprctl getoption cursor:zoom_factor -j | jq -r '.float')"
    next="$(awk -v c="${cur:-1}" 'BEGIN { printf "%.2f", c + 0.5 }')"
    hyprctl keyword cursor:zoom_factor "$next"
    ;;
  zoom-reset)
    hyprctl keyword cursor:zoom_factor 1.0
    ;;
esac
