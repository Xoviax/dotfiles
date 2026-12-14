import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Caelestia.State
import qs.utils

Scope {
    id: root

    property bool loaded: false

    function saveState(): void {
        if (!loaded)
            return;
        storage.setText(JSON.stringify({
            enabled: RuntimeState.inhibitIdle,
            enabledSince: RuntimeState.inhibitingIdleSince || 0
        }));
    }

    FileView {
        id: storage

        printErrors: false
        path: `${Paths.state}/idle-inhibitor.json`
        onLoaded: {
            try {
                const data = JSON.parse(text());
                if (data && typeof data.enabled === "boolean") {
                    if (data.enabled)
                        RuntimeState.inhibitingIdleSince = data.enabledSince > 0 ? data.enabledSince : new Date().getTime();
                    RuntimeState.inhibitIdle = data.enabled;
                }
            } catch (e) {}
            root.loaded = true;
        }
        onLoadFailed: err => {
            root.loaded = true;
        }
    }

    Connections {
        function onInhibitIdleChanged(): void {
            if (!root.loaded)
                return;
            if (RuntimeState.inhibitIdle)
                RuntimeState.inhibitingIdleSince = new Date().getTime();
            root.saveState();
        }

        target: RuntimeState
    }

    IdleInhibitor {
        enabled: RuntimeState.inhibitIdle
        window: PanelWindow {
            implicitWidth: 0
            implicitHeight: 0
            color: "transparent"
            mask: Region {}
        }
    }

    IpcHandler {
        function isEnabled(): bool {
            return RuntimeState.inhibitIdle;
        }

        function toggle(): void {
            RuntimeState.inhibitIdle = !RuntimeState.inhibitIdle;
        }

        function enable(): void {
            RuntimeState.inhibitIdle = true;
        }

        function disable(): void {
            RuntimeState.inhibitIdle = false;
        }

        target: "idleInhibitor"
    }
}
