#!/usr/bin/env python3
"""Data fetcher & cache manager for the Caelestia Antigravity/Gemini bar widget.

Subcommands:
  refresh                 Fetch live `agy usage --json` + `agy conversations list`, update cache, print JSON
  conversations           Fast local-only refresh of conversations + favorites (preserves cached quota)
  toggle-fav <id> [title] Toggle favorite star for a conversation ID, update cache immediately, print JSON
  toggle-daily            Toggle CLI daily-limit enforcement on/off, update state & cache, print JSON
  daily-check             Fast check for the `agy` CLI wrapper (refreshes usage if >60s old), print JSON
  read                    Print current cached JSON (or empty default skeleton)
"""

from __future__ import annotations

import datetime as dt
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

HOME = Path.home()
CONFIG_DIR = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config") / "caelestia"
CACHE_DIR = Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache") / "caelestia"
STATE_DIR = Path(os.environ.get("XDG_STATE_HOME") or HOME / ".local" / "state") / "caelestia"
CACHE_FILE = CACHE_DIR / "agy-widget.json"
FAV_FILE = CONFIG_DIR / "agy-favorites.json"
DAILY_BUDGET_FILE = STATE_DIR / "agy-daily-budget.json"
DAILY_WEEKLY_FRACTION = 1.0 / 7.0  # 14.2857% of Weekly Limit per day

CONV_ROW_RE = re.compile(
    r"^([0-9a-fA-F-]{36})\s+"
    r"([0-9.]+\s+\S+)\s+"
    r"(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})\s+"
    r"(\S+)"
    r"(?:\s+(.*))?$"
)


def find_agy() -> str | None:
    for cand in (
        HOME / ".local" / "bin" / "agy",
        HOME / ".gemini" / "antigravity-cli" / "bin" / "agy",
        Path("/usr/local/bin/agy"),
        Path("/usr/bin/agy"),
    ):
        if cand.is_file() and os.access(cand, os.X_OK):
            return str(cand)
    return shutil.which("agy")


def default_daily_budget() -> dict[str, Any]:
    return {
        "enabled": True,
        "date": "",
        "startRemaining": -1.0,
        "weeklyResetTime": "",
        "daysLeft": 7,
        "dailyFraction": DAILY_WEEKLY_FRACTION,
    }


def compute_days_left(reset_iso: str, today: dt.date) -> int:
    """Calendar days left until weekly reset (inclusive of today), clamped to 1..7."""
    if not reset_iso:
        return 7
    try:
        parsed = dt.datetime.fromisoformat(reset_iso.replace("Z", "+00:00"))
        reset_local = parsed.astimezone().date()
        return max(1, min(7, (reset_local - today).days + 1))
    except Exception:
        return 7


def load_daily_budget() -> dict[str, Any]:
    raw = load_json(DAILY_BUDGET_FILE, None)
    base = default_daily_budget()
    if isinstance(raw, dict):
        base["enabled"] = bool(raw.get("enabled", True))
        base["date"] = str(raw.get("date", "") or "")
        try:
            base["startRemaining"] = float(raw.get("startRemaining", -1.0))
        except Exception:
            base["startRemaining"] = -1.0
        base["weeklyResetTime"] = str(raw.get("weeklyResetTime", "") or "")
        try:
            base["daysLeft"] = max(1, min(7, int(raw.get("daysLeft", 7))))
        except Exception:
            base["daysLeft"] = 7
        try:
            df = float(raw.get("dailyFraction", DAILY_WEEKLY_FRACTION))
            base["dailyFraction"] = df if 0.0 < df <= 1.0 else DAILY_WEEKLY_FRACTION
        except Exception:
            base["dailyFraction"] = DAILY_WEEKLY_FRACTION
    return base


def compute_daily_status(state: dict[str, Any], save_baseline: bool = True) -> dict[str, Any]:
    """Track daily consumption against a dynamic rolling budget (startRemaining / daysLeft)."""
    budget = load_daily_budget()
    today = dt.date.today()
    today_str = today.isoformat()
    weekly = (state.get("gemini") or {}).get("weekly") or {}
    try:
        cur_rem = float(weekly.get("remaining", -1.0))
    except Exception:
        cur_rem = -1.0
    cur_reset = str(weekly.get("resetTime", "") or "")

    now_local = dt.datetime.now()
    next_midnight = (now_local + dt.timedelta(days=1)).replace(hour=0, minute=0, second=0, microsecond=0)
    reset_iso = next_midnight.astimezone().isoformat()

    if cur_rem < 0.0:
        return {
            "enabled": budget["enabled"],
            "date": today_str,
            "daysLeft": budget["daysLeft"],
            "budgetFraction": budget["dailyFraction"],
            "startRemaining": budget["startRemaining"],
            "usedFraction": 0.0,
            "remainingFraction": -1.0,
            "remainingWeeklyFraction": -1.0,
            "exceeded": False,
            "resetTime": reset_iso,
        }

    # Reset baseline at local midnight OR if the weekly quota itself refreshed upward
    start_rem = budget["startRemaining"]
    days_left = budget["daysLeft"]
    daily_budget = budget["dailyFraction"]
    need_reset = (
        budget["date"] != today_str
        or start_rem < 0.0
        or (cur_rem - start_rem) > 0.05
        or (budget["weeklyResetTime"] and cur_reset and budget["weeklyResetTime"] != cur_reset and cur_rem > start_rem)
    )
    # Upgrade older static budget files cleanly on first run after update
    migrated_missing_days = "daysLeft" not in (load_json(DAILY_BUDGET_FILE, {}) or {})
    if need_reset or migrated_missing_days:
        if need_reset:
            budget["date"] = today_str
            budget["startRemaining"] = cur_rem
            budget["weeklyResetTime"] = cur_reset
            start_rem = cur_rem
        days_left = compute_days_left(cur_reset or budget["weeklyResetTime"], today)
        daily_budget = max(0.0, min(1.0, start_rem / days_left)) if start_rem > 0 else 0.0
        budget["daysLeft"] = days_left
        budget["dailyFraction"] = daily_budget
        if save_baseline:
            atomic_write_json(DAILY_BUDGET_FILE, budget)

    eff_budget = daily_budget if daily_budget > 1e-9 else DAILY_WEEKLY_FRACTION
    used_weekly = max(0.0, start_rem - cur_rem)
    remaining_weekly = min(cur_rem, max(0.0, daily_budget - used_weekly))
    remaining_norm = max(0.0, min(1.0, remaining_weekly / eff_budget))
    exceeded = used_weekly >= daily_budget - 1e-6 or cur_rem <= 1e-6

    return {
        "enabled": budget["enabled"],
        "date": today_str,
        "daysLeft": days_left,
        "budgetFraction": daily_budget,
        "startRemaining": start_rem,
        "usedFraction": used_weekly,
        "remainingFraction": remaining_norm,
        "remainingWeeklyFraction": remaining_weekly,
        "exceeded": exceeded,
        "resetTime": reset_iso,
    }


def default_state() -> dict[str, Any]:
    return {
        "updatedAt": 0,
        "convUpdatedAt": 0,
        "error": "",
        "available": find_agy() is not None,
        "gemini": {
            "fiveHour": {"remaining": -1.0, "resetTime": ""},
            "weekly": {"remaining": -1.0, "resetTime": ""},
        },
        "thirdParty": {
            "fiveHour": {"remaining": -1.0, "resetTime": ""},
            "weekly": {"remaining": -1.0, "resetTime": ""},
        },
        "daily": compute_daily_status({}, save_baseline=False),
        "favorites": [],
        "recent": [],
        "allConversations": [],
    }


def load_json(path: Path, fallback: Any) -> Any:
    try:
        if path.is_file():
            return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        pass
    return fallback


def atomic_write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=str(path.parent), prefix=f".{path.name}.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
            f.write("\n")
        os.replace(tmp, path)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def load_favorites() -> dict[str, dict[str, str]]:
    """Return mapping of conversation_id -> {'title': ..., 'addedAt': ...}."""
    raw = load_json(FAV_FILE, {})
    if isinstance(raw, list):
        # Backwards-compat if someone hand-wrote a list of IDs
        return {str(cid): {"title": "", "addedAt": ""} for cid in raw if cid}
    if isinstance(raw, dict):
        out: dict[str, dict[str, str]] = {}
        for k, v in raw.items():
            if isinstance(v, dict):
                out[str(k)] = {
                    "title": str(v.get("title", "")),
                    "addedAt": str(v.get("addedAt", "")),
                }
            else:
                out[str(k)] = {"title": str(v or ""), "addedAt": ""}
        return out
    return {}


def save_favorites(favs: dict[str, dict[str, str]]) -> None:
    atomic_write_json(FAV_FILE, favs)


def parse_modified_epoch(modified_str: str) -> int:
    try:
        parsed = dt.datetime.strptime(modified_str, "%Y-%m-%d %H:%M")
        return int(parsed.timestamp())
    except Exception:
        return 0


def fetch_usage(agy_bin: str) -> tuple[dict[str, Any] | None, str]:
    try:
        proc = subprocess.run(
            [agy_bin, "usage", "--json"],
            capture_output=True,
            text=True,
            timeout=25,
        )
    except subprocess.TimeoutExpired:
        return None, "Usage check timed out"
    except Exception as exc:
        return None, f"Usage error: {exc}"

    stdout = (proc.stdout or "").strip()
    if proc.returncode != 0 or not stdout:
        err = (proc.stderr or "").strip().splitlines()
        msg = err[-1] if err else f"agy usage exited {proc.returncode}"
        return None, msg[:120]

    # Find JSON object in stdout (skip any non-JSON preamble if present)
    json_start = stdout.find("{")
    if json_start < 0:
        return None, "Invalid usage output"

    try:
        payload = json.loads(stdout[json_start:])
    except Exception:
        return None, "Failed to parse usage JSON"

    groups = payload.get("command", {}).get("data", {}).get("groups", [])
    gemini = {
        "fiveHour": {"remaining": -1.0, "resetTime": ""},
        "weekly": {"remaining": -1.0, "resetTime": ""},
    }
    third_party = {
        "fiveHour": {"remaining": -1.0, "resetTime": ""},
        "weekly": {"remaining": -1.0, "resetTime": ""},
    }

    for group in groups:
        gname = str(group.get("name", "")).lower()
        target = gemini if "gemini" in gname else third_party
        for bucket in group.get("buckets", []):
            window = str(bucket.get("window", "")).lower()
            rem = bucket.get("remaining_fraction", -1.0)
            reset = str(bucket.get("reset_time", "") or "")
            try:
                rem_f = max(0.0, min(1.0, float(rem)))
            except Exception:
                rem_f = -1.0
            if window == "5h":
                target["fiveHour"] = {"remaining": rem_f, "resetTime": reset}
            elif window == "weekly":
                target["weekly"] = {"remaining": rem_f, "resetTime": reset}

    return {"gemini": gemini, "thirdParty": third_party}, ""


def fetch_conversations(agy_bin: str) -> list[dict[str, Any]] | None:
    try:
        proc = subprocess.run(
            [agy_bin, "conversations", "list", "--sort", "age", "--limit", "0"],
            capture_output=True,
            text=True,
            timeout=15,
        )
    except Exception:
        return None

    if proc.returncode != 0:
        return None

    rows: list[dict[str, Any]] = []
    for raw_line in (proc.stdout or "").splitlines():
        line = raw_line.strip()
        m = CONV_ROW_RE.match(line)
        if not m:
            continue
        cid, size_str, mod_str, status, title = m.groups()
        title = (title or "").strip() or "Untitled chat"
        rows.append(
            {
                "id": cid,
                "size": size_str,
                "modified": mod_str,
                "modifiedEpoch": parse_modified_epoch(mod_str),
                "status": status.lower(),
                "title": title,
            }
        )

    # Newest first (agy --sort age lists oldest first)
    rows.sort(key=lambda r: (r["status"] == "active", r["modifiedEpoch"]), reverse=True)
    return rows


def apply_favorites_split(state: dict[str, Any], favs: dict[str, dict[str, str]]) -> None:
    all_convs: list[dict[str, Any]] = state.get("allConversations", [])
    by_id = {c["id"]: c for c in all_convs if isinstance(c, dict) and "id" in c}

    favorites_list: list[dict[str, Any]] = []
    for cid, meta in favs.items():
        if cid in by_id:
            item = dict(by_id[cid])
            item["favorite"] = True
            favorites_list.append(item)
        else:
            favorites_list.append(
                {
                    "id": cid,
                    "size": "",
                    "modified": "",
                    "modifiedEpoch": 0,
                    "status": "idle",
                    "title": meta.get("title") or cid[:8],
                    "favorite": True,
                }
            )
    favorites_list.sort(
        key=lambda r: (r["status"] == "active", r["modifiedEpoch"]), reverse=True
    )

    recent_list: list[dict[str, Any]] = []
    for c in all_convs:
        cid = c.get("id", "")
        if cid in favs:
            continue
        item = dict(c)
        item["favorite"] = False
        recent_list.append(item)
        if len(recent_list) >= 25:
            break

    state["favorites"] = favorites_list[:25]
    state["recent"] = recent_list


def cmd_read() -> dict[str, Any]:
    state = load_json(CACHE_FILE, None)
    if not isinstance(state, dict):
        state = default_state()
    state["available"] = find_agy() is not None
    state["daily"] = compute_daily_status(state, save_baseline=True)
    favs = load_favorites()
    apply_favorites_split(state, favs)
    return state


def cmd_conversations() -> dict[str, Any]:
    state = cmd_read()
    agy_bin = find_agy()
    state["available"] = agy_bin is not None
    if not agy_bin:
        state["error"] = "agy CLI not found"
        atomic_write_json(CACHE_FILE, state)
        return state

    rows = fetch_conversations(agy_bin)
    if rows is not None:
        state["allConversations"] = rows[:40]
        state["convUpdatedAt"] = int(time.time())
    favs = load_favorites()
    apply_favorites_split(state, favs)
    state["daily"] = compute_daily_status(state, save_baseline=True)
    atomic_write_json(CACHE_FILE, state)
    return state


def cmd_refresh() -> dict[str, Any]:
    state = cmd_read()
    agy_bin = find_agy()
    state["available"] = agy_bin is not None
    if not agy_bin:
        state["error"] = "agy CLI not found"
        atomic_write_json(CACHE_FILE, state)
        return state

    usage, err = fetch_usage(agy_bin)
    if usage is not None:
        state["gemini"] = usage["gemini"]
        state["thirdParty"] = usage["thirdParty"]
        state["updatedAt"] = int(time.time())
        state["error"] = ""
    else:
        state["error"] = err

    rows = fetch_conversations(agy_bin)
    if rows is not None:
        state["allConversations"] = rows[:40]
        state["convUpdatedAt"] = int(time.time())

    favs = load_favorites()
    apply_favorites_split(state, favs)
    state["daily"] = compute_daily_status(state, save_baseline=True)
    atomic_write_json(CACHE_FILE, state)
    return state


def cmd_toggle_fav(cid: str, title: str = "") -> dict[str, Any]:
    favs = load_favorites()
    if cid in favs:
        del favs[cid]
    else:
        favs[cid] = {
            "title": title.strip(),
            "addedAt": dt.datetime.now(dt.timezone.utc).isoformat(),
        }
    save_favorites(favs)

    state = cmd_read()
    apply_favorites_split(state, favs)
    atomic_write_json(CACHE_FILE, state)
    return state


def cmd_toggle_daily() -> dict[str, Any]:
    budget = load_daily_budget()
    budget["enabled"] = not budget["enabled"]
    atomic_write_json(DAILY_BUDGET_FILE, budget)
    state = cmd_read()
    atomic_write_json(CACHE_FILE, state)
    return state


def cmd_daily_check() -> dict[str, Any]:
    state = cmd_read()
    now = int(time.time())
    if now - int(state.get("updatedAt") or 0) > 60:
        state = cmd_refresh()
    return state


def main() -> int:
    action = sys.argv[1] if len(sys.argv) > 1 else "refresh"
    if action == "read":
        data = cmd_read()
    elif action == "conversations":
        data = cmd_conversations()
    elif action == "refresh":
        data = cmd_refresh()
    elif action == "toggle-daily":
        data = cmd_toggle_daily()
    elif action == "daily-check":
        data = cmd_daily_check()
    elif action == "toggle-fav":
        if len(sys.argv) < 3 or not sys.argv[2].strip():
            print("Usage: agy-widget-data.py toggle-fav <conversation-id> [title]", file=sys.stderr)
            return 2
        cid = sys.argv[2].strip()
        title = " ".join(sys.argv[3:]).strip() if len(sys.argv) > 3 else ""
        data = cmd_toggle_fav(cid, title)
    else:
        print(f"Unknown action: {action}", file=sys.stderr)
        return 2

    # Omit internal allConversations array from stdout to keep QML JSON parsing tiny
    out = {k: v for k, v in data.items() if k != "allConversations"}
    print(json.dumps(out, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
