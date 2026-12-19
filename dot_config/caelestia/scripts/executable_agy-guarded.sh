#!/usr/bin/env bash
# Antigravity CLI wrapper enforcing a daily 14.29% (1/7) Weekly Limit budget
# so you can vibe code sustainably across the entire week.
# Bypass for one session with: AGY_BYPASS_DAILY=1 agy ...  or  agy --bypass-daily ...

set -u

SELF_PATH="$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")"
REAL_AGY=""
for _cand in "$HOME/.local/bin/agy" "$HOME/.gemini/antigravity-cli/bin/agy" "/usr/local/bin/agy" "/usr/bin/agy"; do
    if [[ -x "$_cand" ]]; then
        REAL_AGY="$_cand"
        break
    fi
done
if [[ -z "$REAL_AGY" ]]; then
    REAL_AGY="$(command -v agy 2>/dev/null || true)"
fi

if [[ -z "$REAL_AGY" ]]; then
    echo "agy: Antigravity CLI binary not found" >&2
    exit 127
fi

BYPASS="${AGY_BYPASS_DAILY:-0}"
PASSTHROUGH=0
FORWARD_ARGS=()

for arg in "$@"; do
    case "$arg" in
        --bypass-daily|--force-daily)
            BYPASS=1
            continue
            ;;
    esac
    FORWARD_ARGS+=("$arg")
done

if [[ ${#FORWARD_ARGS[@]} -gt 0 ]]; then
    case "${FORWARD_ARGS[0]}" in
        usage|conversations|help|version|--help|-h|--version|login|logout|models|agent|agents|mcp|plugin|plugins|changelog|install|acp|mic-serve)
            PASSTHROUGH=1
            ;;
    esac
fi

DATA_SCRIPT="$HOME/.config/caelestia/scripts/agy-widget-data.py"

if [[ "$PASSTHROUGH" -eq 0 && "$BYPASS" != "1" && -f "$DATA_SCRIPT" ]]; then
    CHECK_JSON="$(python3 "$DATA_SCRIPT" daily-check 2>/dev/null || true)"
    if [[ -n "$CHECK_JSON" ]]; then
        BLOCKED_MSG="$(printf '%s' "$CHECK_JSON" | python3 -c '
import datetime as dt, json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
daily = d.get("daily") or {}
if not daily.get("enabled", True) or not daily.get("exceeded", False):
    sys.exit(0)
used = float(daily.get("usedFraction", 0.0)) * 100.0
budget = float(daily.get("budgetFraction", 1.0 / 7.0)) * 100.0
wk_rem = float(((d.get("gemini") or {}).get("weekly") or {}).get("remaining", -1.0)) * 100.0
now = dt.datetime.now()
midnight = (now + dt.timedelta(days=1)).replace(hour=0, minute=0, second=0, microsecond=0)
mins_left = max(1, int((midnight - now).total_seconds() // 60))
hrs, mins = divmod(mins_left, 60)
reset_str = f"{hrs}h {mins}m" if hrs > 0 else f"{mins}m"
print(f"Daily vibe limit reached ({used:.2f}% / {budget:.2f}% weekly quota used today).")
if wk_rem >= 0:
    print(f"Weekly remaining: {wk_rem:.1f}%  |  Daily budget resets in {reset_str} (00:00).")
print("To override once: AGY_BYPASS_DAILY=1 agy   (or toggle off in the Antigravity bar widget)")
' 2>/dev/null || true)"

        if [[ -n "$BLOCKED_MSG" ]]; then
            printf '\033[1;33m%s\033[0m\n' "$BLOCKED_MSG" >&2
            if [[ "${AGY_INTERACTIVE_HOLD:-0}" == "1" ]]; then
                printf '\nPress Enter to close...' >&2
                read -r _ || true
            fi
            exit 1
        fi
    fi
fi

"$REAL_AGY" "${FORWARD_ARGS[@]}"
RC=$?

# Refresh widget quota in background right after an interactive/print session ends
if [[ "$PASSTHROUGH" -eq 0 && -f "$DATA_SCRIPT" ]]; then
    nohup python3 "$DATA_SCRIPT" refresh >/dev/null 2>&1 &
fi

exit "$RC"
