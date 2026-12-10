pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import M3Shapes

ShellRoot {
    id: root

    // Live Caelestia Material 3 colors (auto-reloaded whenever wallpaper or scheme changes)
    property color m3surface: "#131317"
    property color m3surfaceContainer: "#201f23"
    property color m3surfaceContainerHigh: "#2a292e"
    property color m3onSurface: "#e5e1e7"
    property color m3onSurfaceVariant: "#c8c5d1"
    property color m3primary: "#c2c1ff"
    property color m3onPrimary: "#2a2a60"
    property color m3secondaryContainer: "#45455c"
    property color m3outlineVariant: "#47464f"

    FileView {
        id: schemeFile
        path: `${Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`}/caelestia/scheme.json`
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const data = JSON.parse(text());
                const c = data.colours || data.colors || {};
                if (c.surface) root.m3surface = "#" + c.surface.replace(/^#/, "");
                if (c.surfaceContainer) root.m3surfaceContainer = "#" + c.surfaceContainer.replace(/^#/, "");
                if (c.surfaceContainerHigh) root.m3surfaceContainerHigh = "#" + c.surfaceContainerHigh.replace(/^#/, "");
                if (c.onSurface) root.m3onSurface = "#" + c.onSurface.replace(/^#/, "");
                if (c.onSurfaceVariant) root.m3onSurfaceVariant = "#" + c.onSurfaceVariant.replace(/^#/, "");
                if (c.primary) root.m3primary = "#" + c.primary.replace(/^#/, "");
                if (c.onPrimary) root.m3onPrimary = "#" + c.onPrimary.replace(/^#/, "");
                if (c.secondaryContainer) root.m3secondaryContainer = "#" + c.secondaryContainer.replace(/^#/, "");
                if (c.outlineVariant) root.m3outlineVariant = "#" + c.outlineVariant.replace(/^#/, "");
            } catch (e) {}
        }
    }

    // 1:1 Caelestia Icons.qml categoryIcons map
    readonly property var categoryIcons: ({
        WebBrowser: "web",
        Printing: "print",
        Security: "security",
        Network: "chat",
        Archiving: "archive",
        Compression: "archive",
        Development: "code",
        IDE: "code",
        TextEditor: "edit_note",
        Audio: "music_note",
        Music: "music_note",
        Player: "music_note",
        Recorder: "mic",
        Game: "sports_esports",
        FileTools: "files",
        FileManager: "files",
        Filesystem: "files",
        FileTransfer: "files",
        Settings: "settings",
        DesktopSettings: "settings",
        HardwareSettings: "settings",
        TerminalEmulator: "terminal",
        ConsoleOnly: "terminal",
        Utility: "build",
        Monitor: "monitor_heart",
        Midi: "graphic_eq",
        Mixer: "graphic_eq",
        AudioVideoEditing: "video_settings",
        AudioVideo: "music_video",
        Video: "videocam",
        Building: "construction",
        Graphics: "photo_library",
        "2DGraphics": "photo_library",
        RasterGraphics: "photo_library",
        TV: "tv",
        System: "host",
        Office: "content_paste"
    })

    // Common app class overrides matching Caelestia's defaults
    readonly property var appClassHints: [
        [["discord", "vesktop", "equibop", "telegram", "signal", "slack"], "chat"],
        [["firefox", "zen", "chromium", "brave", "chrome", "librewolf", "vivaldi"], "web"],
        [["kitty", "foot", "alacritty", "wezterm", "ghostty", "konsole"], "terminal"],
        [["code", "codium", "cursor", "antigravity", "zed", "nvim", "neovim"], "code"],
        [["nautilus", "dolphin", "thunar", "nemo"], "files"],
        [["spotify", "tidal", "elisa", "mpv", "vlc"], "music_note"],
        [["steam", "lutris", "prismlauncher", "osu", "gamescope"], "sports_esports"],
        [["obsidian", "notion", "libreoffice"], "edit_note"],
        [["btop", "htop", "nvtop", "plasma-systemmonitor"], "monitor_heart"]
    ]

    function getAppIcon(cls) {
        const name = String(cls || "").trim();
        if (!name) return "terminal";
        const low = name.toLowerCase();

        for (let i = 0; i < appClassHints.length; i++) {
            const needles = appClassHints[i][0];
            for (let j = 0; j < needles.length; j++) {
                if (low.indexOf(needles[j]) !== -1)
                    return appClassHints[i][1];
            }
        }

        const entry = DesktopEntries.heuristicLookup(name);
        const categories = entry?.categories;
        if (categories) {
            const keys = Object.keys(categoryIcons);
            for (let i = 0; i < keys.length; i++) {
                if (categories.includes(keys[i]))
                    return categoryIcons[keys[i]];
            }
        }
        return "terminal";
    }

    // Persistent workspace IDs per secondary display
    readonly property var monitorWorkspaces: ({
        "DP-2": [6, 7],
        "HDMI-A-1": [8, 9]
    })

    // Caelestia's exact expressive shape pool from Workspace.qml
    readonly property list<int> focusedShapeList: [
        MaterialShape.Slanted, MaterialShape.Oval, MaterialShape.Pill,
        MaterialShape.Triangle, MaterialShape.Arrow, MaterialShape.Diamond,
        MaterialShape.Pentagon, MaterialShape.Gem, MaterialShape.VerySunny,
        MaterialShape.Sunny, MaterialShape.Cookie4Sided, MaterialShape.Cookie6Sided,
        MaterialShape.Cookie7Sided, MaterialShape.Cookie9Sided, MaterialShape.Cookie12Sided,
        MaterialShape.Clover4Leaf, MaterialShape.SoftBurst, MaterialShape.Ghostish
    ]

    Variants {
        model: Quickshell.screens.filter(s => s.name === "DP-2" || s.name === "HDMI-A-1")

        PanelWindow {
            id: win
            required property ShellScreen modelData

            screen: modelData
            color: "transparent"

            // Zero exclusive zone so windows keep 100% of screen area (notch overlaps cleanly at top-center)
            WlrLayershell.namespace: "caelestia-mini-notch"
            WlrLayershell.layer: WlrLayer.Top
            exclusionMode: ExclusionMode.Ignore

            anchors {
                top: true
            }

            function getWsNum(ws) {
                if (!ws) return -1;
                if (typeof ws.id === "number" && ws.id > 0) return ws.id;
                const addrNum = Number(ws.address);
                if (Number.isInteger(addrNum) && addrNum > 0) return addrNum;
                const nameNum = Number(ws.name);
                return (Number.isInteger(nameNum) && nameNum > 0) ? nameNum : -1;
            }

            readonly property HyprlandMonitor hyprMon: Hyprland.monitorFor(modelData)
            readonly property int activeWsId: getWsNum(hyprMon?.activeWorkspace)
            readonly property bool hasFullscreen: {
                const ws = hyprMon?.activeWorkspace;
                if (!ws || !ws.toplevels) return false;
                return ws.toplevels.values.some(t => (t.lastIpcObject?.fullscreen ?? 0) > 0);
            }

            readonly property var wsList: {
                const base = root.monitorWorkspaces[modelData.name] || [];
                const ids = base.slice();
                for (let i = 0; i < Hyprland.workspaces.values.length; i++) {
                    const w = Hyprland.workspaces.values[i];
                    const wid = getWsNum(w);
                    if (w.monitor === hyprMon && wid > 0 && ids.indexOf(wid) === -1) {
                        ids.push(wid);
                    }
                }
                ids.sort((a, b) => a - b);
                return ids;
            }

            function getWindowIcons(wsId) {
                const icons = [];
                for (let i = 0; i < Hyprland.toplevels.values.length; i++) {
                    const t = Hyprland.toplevels.values[i];
                    if (getWsNum(t.workspace) === wsId) {
                        const cls = t.lastIpcObject?.class ?? t.appId ?? "";
                        icons.push(root.getAppIcon(cls));
                        if (icons.length >= 4) break;
                    }
                }
                return icons;
            }

            function focusWs(wsId) {
                Hyprland.dispatch(`hl.dsp.focus({ workspace = ${wsId} })`);
            }

            // 1:1 Caelestia bar innerWidth (~36-40px) sizing
            readonly property int innerHeight: 36
            readonly property int outerPadding: 5
            readonly property int flareSize: 16

            implicitWidth: notchBody.implicitWidth + flareSize * 2
            implicitHeight: innerHeight + outerPadding * 2

            visible: !hasFullscreen

            // Concave left top-bezel flare (seamless Caelestia notch curve)
            Canvas {
                id: leftFlare
                anchors.top: parent.top
                anchors.right: notchBody.left
                width: win.flareSize
                height: win.flareSize
                property color fillColor: root.m3surface
                onFillColorChanged: requestPaint()
                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    ctx.fillStyle = fillColor;
                    ctx.beginPath();
                    ctx.moveTo(width, 0);
                    ctx.lineTo(0, 0);
                    ctx.quadraticCurveTo(width, 0, width, height);
                    ctx.closePath();
                    ctx.fill();
                }
            }

            // Concave right top-bezel flare
            Canvas {
                id: rightFlare
                anchors.top: parent.top
                anchors.left: notchBody.right
                width: win.flareSize
                height: win.flareSize
                property color fillColor: root.m3surface
                onFillColorChanged: requestPaint()
                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    ctx.fillStyle = fillColor;
                    ctx.beginPath();
                    ctx.moveTo(0, 0);
                    ctx.lineTo(width, 0);
                    ctx.quadraticCurveTo(0, 0, 0, height);
                    ctx.closePath();
                    ctx.fill();
                }
            }

            // Outer bezel notch shell (m3surface)
            Rectangle {
                id: notchBody
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                implicitWidth: pillContainer.implicitWidth + win.outerPadding * 2
                height: win.implicitHeight

                topLeftRadius: 0
                topRightRadius: 0
                bottomLeftRadius: 20
                bottomRightRadius: 20
                color: root.m3surface

                Behavior on color {
                    ColorAnimation { duration: 250 }
                }

                // Scroll wheel over notch cycles between this monitor's workspaces
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.NoButton
                    onWheel: function(wheel) {
                        const list = win.wsList;
                        if (list.length < 2) return;
                        const idx = list.indexOf(win.activeWsId);
                        const step = wheel.angleDelta.y > 0 ? -1 : 1;
                        const nextIdx = (idx + step + list.length) % list.length;
                        win.focusWs(list[nextIdx]);
                    }
                }

                // Inner Caelestia workspace capsule (matches Workspaces.qml m3surfaceContainer + full pill radius)
                Rectangle {
                    id: pillContainer
                    anchors.centerIn: parent
                    implicitWidth: wsRow.implicitWidth + 8
                    height: win.innerHeight
                    radius: height / 2
                    color: root.m3surfaceContainer

                    Behavior on color {
                        ColorAnimation { duration: 250 }
                    }

                    RowLayout {
                        id: wsRow
                        anchors.centerIn: parent
                        spacing: 4

                        Repeater {
                            model: win.wsList

                            delegate: Rectangle {
                                id: wsItem
                                required property int modelData

                                readonly property bool focused: win.activeWsId === modelData
                                readonly property var icons: win.getWindowIcons(modelData)
                                readonly property bool isOccupied: icons.length > 0

                                implicitWidth: itemRow.implicitWidth + (focused || isOccupied ? 14 : 6)
                                implicitHeight: win.innerHeight - 6
                                radius: implicitHeight / 2

                                color: focused
                                       ? root.m3primary
                                       : (isOccupied
                                          ? root.m3surfaceContainerHigh
                                          : (wsMouse.containsMouse ? Qt.alpha(root.m3onSurface, 0.08) : "transparent"))

                                Behavior on implicitWidth {
                                    NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                                }
                                Behavior on color {
                                    ColorAnimation { duration: 200 }
                                }

                                RowLayout {
                                    id: itemRow
                                    anchors.centerIn: parent
                                    spacing: 4

                                    // 1:1 Caelestia MaterialShape indicator (morphs on focus just like Workspace.qml)
                                    Item {
                                        implicitWidth: 24
                                        implicitHeight: 24

                                        MaterialShape {
                                            id: m3shape
                                            anchors.centerIn: parent
                                            implicitSize: 22
                                            color: wsItem.focused
                                                   ? root.m3onPrimary
                                                   : (wsItem.isOccupied
                                                      ? root.m3onSurface
                                                      : Qt.alpha(root.m3outlineVariant, 0.9))
                                            scale: wsItem.focused ? 0.65 : (wsItem.isOccupied ? 0.36 : 0.28)
                                            shape: MaterialShape.Circle

                                            animationDuration: 300

                                            function updateShape() {
                                                if (wsItem.focused) {
                                                    shape = root.focusedShapeList[Math.floor(Math.random() * root.focusedShapeList.length)];
                                                } else {
                                                    shape = wsItem.isOccupied ? MaterialShape.Square : MaterialShape.Circle;
                                                }
                                            }

                                            Component.onCompleted: updateShape()

                                            Connections {
                                                target: wsItem
                                                function onFocusedChanged() { m3shape.updateShape(); }
                                                function onIsOccupiedChanged() { m3shape.updateShape(); }
                                            }

                                            Behavior on scale {
                                                NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                                            }
                                            Behavior on color {
                                                ColorAnimation { duration: 200 }
                                            }
                                        }
                                    }

                                    // 1:1 Caelestia Material Symbols app icons for open windows in this workspace
                                    Repeater {
                                        model: wsItem.icons

                                        delegate: Text {
                                            required property string modelData
                                            text: modelData
                                            font.family: "Material Symbols Rounded"
                                            font.pixelSize: 16
                                            color: wsItem.focused ? root.m3onPrimary : root.m3onSurfaceVariant
                                            verticalAlignment: Text.AlignVCenter

                                            Behavior on color {
                                                ColorAnimation { duration: 200 }
                                            }
                                        }
                                    }
                                }

                                MouseArea {
                                    id: wsMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: win.focusWs(wsItem.modelData)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
