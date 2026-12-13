pragma Singleton

import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.utils

Singleton {
    id: root

    property alias enabled: props.enabled
    readonly property alias enabledSince: props.enabledSince
    property bool loaded: false

    function saveState(): void {
        if (!loaded)
            return;
        storage.setText(JSON.stringify({
            enabled: props.enabled,
            enabledSince: props.enabledSince ? props.enabledSince.getTime() : 0
        }));
    }

    onEnabledChanged: {
        if (!loaded)
            return;
        if (enabled)
            props.enabledSince = new Date();
        saveState();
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
                        props.enabledSince = data.enabledSince > 0 ? new Date(data.enabledSince) : new Date();
                    props.enabled = data.enabled;
                }
            } catch (e) {}
            root.loaded = true;
        }
        onLoadFailed: err => {
            root.loaded = true;
        }
    }

    PersistentProperties {
        id: props

        property bool enabled
        property date enabledSince

        reloadableId: "idleInhibitor"
    }

    IdleInhibitor {
        enabled: props.enabled
        window: PanelWindow {
            implicitWidth: 0
            implicitHeight: 0
            color: "transparent"
            mask: Region {}
        }
    }

    IpcHandler {
        function isEnabled(): bool {
            return props.enabled;
        }

        function toggle(): void {
            props.enabled = !props.enabled;
        }

        function enable(): void {
            props.enabled = true;
        }

        function disable(): void {
            props.enabled = false;
        }

        target: "idleInhibitor"
    }
}
