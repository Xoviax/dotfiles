import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import Caelestia.State
import qs.services

Scope {
    id: root

    property bool pausedWaywallen: false
    readonly property string waywallenSwitch: `${Quickshell.env("HOME")}/.local/bin/waywallen-switch`
    readonly property string localLlmScript: `${Quickshell.env("HOME")}/.config/caelestia/scripts/local-llm.py`

    function applyGameMode(): void {
        Hypr.extras.applyOptions(GlobalConfig.utilities.gameMode.options);
    }

    function pauseWaywallenForGameMode(): void {
        if (Config.background.enabled || wwStatusProc.running)
            return;
        wwStatusProc.running = true;
    }

    function resumeWaywallenAfterGameMode(): void {
        if (!root.pausedWaywallen)
            return;
        root.pausedWaywallen = false;
        if (Config.background.enabled)
            return;
        wwActionProc.command = [root.waywallenSwitch, "resume"];
        wwActionProc.running = true;
    }

    function syncState(enableDisable: bool): void {
        if (RuntimeState.gameMode) {
            root.applyGameMode();
            root.pauseWaywallenForGameMode();
            Quickshell.execDetached(["python3", root.localLlmScript, "stop"]);
            if (GlobalConfig.utilities.toasts.gameModeChanged)
                Toaster.toast(Tr.tr("Game mode enabled"), Tr.tr("Disabled Hyprland animations, blur, gaps and shadows"), "gamepad");
        } else if (enableDisable) {
            Hypr.extras.message("reload");
            root.resumeWaywallenAfterGameMode();
            if (GlobalConfig.utilities.toasts.gameModeChanged)
                Toaster.toast(Tr.tr("Game mode disabled"), Tr.tr("Hyprland settings restored"), "gamepad");
        }
    }

    Component.onCompleted: syncState(false)

    Process {
        id: wwStatusProc

        command: [root.waywallenSwitch, "--json", "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (!RuntimeState.gameMode)
                    return;
                try {
                    const data = JSON.parse(text);
                    if (data && !data.paused && !data.stopped) {
                        root.pausedWaywallen = true;
                        wwActionProc.command = [root.waywallenSwitch, "pause"];
                        wwActionProc.running = true;
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: wwActionProc
    }

    Connections {
        function onGameModeChanged(): void {
            root.syncState(true);
        }

        target: RuntimeState
    }

    Connections {
        function onConfigReloaded(): void {
            if (RuntimeState.gameMode)
                root.applyGameMode();
        }

        target: Hypr
    }

    IpcHandler {
        function isEnabled(): bool {
            return RuntimeState.gameMode;
        }

        function toggle(): void {
            RuntimeState.gameMode = !RuntimeState.gameMode;
        }

        function enable(): void {
            RuntimeState.gameMode = true;
        }

        function disable(): void {
            RuntimeState.gameMode = false;
        }

        target: "gameMode"
    }
}
