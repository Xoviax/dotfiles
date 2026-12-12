#!/usr/bin/env python3
"""Interactive Caelestia theme & color scheme switcher in fuzzel."""

import json
import subprocess


def run(cmd: list[str]) -> str:
    return subprocess.run(cmd, capture_output=True, text=True).stdout.strip()


def main() -> None:
    if subprocess.run(["pkill", "-x", "fuzzel"]).returncode == 0:
        return

    cur_name = run(["caelestia", "scheme", "get", "-n"])
    cur_flavour = run(["caelestia", "scheme", "get", "-f"])
    cur_mode = run(["caelestia", "scheme", "get", "-m"]) or "dark"
    next_mode = "light" if cur_mode == "dark" else "dark"

    raw = run(["caelestia", "scheme", "list"])
    schemes = json.loads(raw) if raw else {}

    items: list[tuple[str, list[str]]] = [
        (f"▸ [Mode]    Switch to {next_mode} mode (current: {cur_mode})", ["caelestia", "scheme", "set", "-m", next_mode]),
        ("▸ [Random]  Switch to random scheme", ["caelestia", "scheme", "set", "-r"]),
        ("▸ [Wall]    Next / random wallpaper", ["caelestia", "wallpaper", "-r"]),
        ("▸ [GUI]     Open Caelestia Settings (Nexus)", ["caelestia", "shell", "nexus", "open"]),
    ]

    # Dynamic (wallpaper-derived) scheme
    dyn_mark = "●" if cur_name == "dynamic" else " "
    items.append((f"{dyn_mark} [Theme]   dynamic  (auto from wallpaper)", ["caelestia", "scheme", "set", "-n", "dynamic"]))

    for name in sorted(schemes.keys()):
        flavours = schemes[name]
        if isinstance(flavours, dict) and flavours:
            for flv in sorted(flavours.keys()):
                mark = "●" if (name == cur_name and flv == cur_flavour) else " "
                label = f"{name} / {flv}" if flv != "default" else name
                items.append((f"{mark} [Theme]   {label}", ["caelestia", "scheme", "set", "-n", name, "-f", flv]))
        else:
            mark = "●" if name == cur_name else " "
            items.append((f"{mark} [Theme]   {name}", ["caelestia", "scheme", "set", "-n", name]))

    lines = [label for label, _ in items]
    fuzzel = subprocess.run(
        [
            "fuzzel",
            "--dmenu",
            "--index",
            "--width=56",
            "--lines=16",
            "--prompt=Theme > ",
            f"--placeholder=Current: {cur_name}/{cur_flavour} ({cur_mode})",
        ],
        input="\n".join(lines) + "\n",
        capture_output=True,
        text=True,
    )

    if fuzzel.returncode != 0 or not fuzzel.stdout.strip():
        return

    _, cmd = items[int(fuzzel.stdout.strip())]
    subprocess.Popen(cmd, start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


if __name__ == "__main__":
    main()
