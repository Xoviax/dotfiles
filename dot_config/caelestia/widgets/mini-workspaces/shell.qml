pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import Caelestia.Config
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
    property color m3shadow: "#000000"

    // Match Caelestia's screen border thickness (auto-synced from shell.json, default 10px)
    property int borderThickness: 10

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
                if (c.shadow) root.m3shadow = "#" + c.shadow.replace(/^#/, "");
            } catch (e) {}
        }
    }

    FileView {
        id: shellConfigFile
        path: `${Quickshell.env("XDG_CONFIG_HOME") || `${Quickshell.env("HOME")}/.config`}/caelestia/shell.json`
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const data = JSON.parse(text());
                const t = data?.border?.thickness;
                if (typeof t === "number" && t >= 0) {
                    root.borderThickness = Math.round(t);
                } else {
                    root.borderThickness = 10;
                }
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
            contentItem.Tokens.screen: modelData.name

            readonly property var expressiveCurve: contentItem.Tokens.anim.expressiveDefaultSpatial
            readonly property int expressiveDuration: Math.round(contentItem.Tokens.anim.durations.expressiveDefaultSpatial * contentItem.Tokens.anim.durations.scale)

            // Render on Overlay layer so Caelestia's top-layer border never slices across the notch.
            // Zero exclusive zone; input mask covers ONLY the top-center border hover strip and the
            // currently visible notch body so app windows below are never blocked.
            WlrLayershell.namespace: "caelestia-mini-notch"
            WlrLayershell.layer: WlrLayer.Overlay
            exclusionMode: ExclusionMode.Ignore
            mask: Region {
                item: topSensor
                Region { item: notchBody }
            }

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
            // Matches Caelestia ContentWindow.qml's exact fullscreen > 1 check (when Caelestia retracts its 10px frame)
            readonly property bool hasFullscreen: {
                const swName = hyprMon?.lastIpcObject?.specialWorkspace?.name ?? "";
                if (swName.length > 0) {
                    for (let i = 0; i < Hyprland.toplevels.values.length; i++) {
                        const t = Hyprland.toplevels.values[i];
                        if ((t.workspace?.name ?? "") === swName && (t.lastIpcObject?.fullscreen ?? 0) > 1) {
                            return true;
                        }
                    }
                    return false;
                }
                if (activeWsId <= 0) return false;
                for (let i = 0; i < Hyprland.toplevels.values.length; i++) {
                    const t = Hyprland.toplevels.values[i];
                    if (getWsNum(t.workspace) === activeWsId && (t.lastIpcObject?.fullscreen ?? 0) > 1) {
                        return true;
                    }
                }
                return false;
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
                if (!pointerInside) triggerPeek();
            }

            // Dashboard-replacement hover + workspace-switch peek state:
            // - Hovering the top-center border immediately slides the notch down (just like Caelestia's Dashboard)
            //   and keeps it open until the pointer moves away.
            // - Switching workspaces or opening/closing/moving windows briefly peeks the notch (~2.2s).
            property bool revealed: false
            property bool peekActive: false
            property bool ready: false
            property real revealProgress: revealed ? 1.0 : 0.0
            readonly property bool pointerInside: topHover.hovered || notchHover.hovered

            Behavior on revealProgress {
                NumberAnimation {
                    duration: win.expressiveDuration
                    easing: win.expressiveCurve
                }
            }

            onPointerInsideChanged: {
                if (pointerInside) {
                    hoverCloseTimer.stop();
                    hideTimer.stop();
                    peekActive = false;
                    revealed = true;
                } else if (revealed) {
                    if (peekActive) {
                        hideTimer.interval = 900;
                        hideTimer.restart();
                    } else {
                        hoverCloseTimer.restart();
                    }
                }
            }

            function triggerPeek(durationMs) {
                const holdMs = durationMs || (hasFullscreen ? 1700 : 2200);
                revealed = true;
                if (pointerInside) {
                    peekActive = false;
                    hideTimer.stop();
                    hoverCloseTimer.stop();
                } else {
                    peekActive = true;
                    hoverCloseTimer.stop();
                    hideTimer.interval = holdMs;
                    hideTimer.restart();
                }
            }

            Timer {
                id: hideTimer
                interval: 2200
                repeat: false
                onTriggered: {
                    win.peekActive = false;
                    if (!win.pointerInside) {
                        win.revealed = false;
                    }
                }
            }

            Timer {
                id: hoverCloseTimer
                interval: 140
                repeat: false
                onTriggered: {
                    if (!win.pointerInside && !win.peekActive) {
                        win.revealed = false;
                    }
                }
            }

            Timer {
                id: startupGraceTimer
                interval: 350
                running: true
                repeat: false
                onTriggered: {
                    win.ready = true;
                    // Brief initial peek to confirm load, then retract into the top border
                    win.triggerPeek(1600);
                }
            }

            // Track open/closed/moved windows on this monitor's workspaces
            readonly property string wsWindowsSignature: {
                const parts = [];
                const list = wsList;
                for (let i = 0; i < list.length; i++) {
                    parts.push(list[i] + ":" + getWindowIcons(list[i]).join(","));
                }
                return parts.join("|");
            }

            onActiveWsIdChanged: {
                if (ready && activeWsId > 0) triggerPeek();
            }

            onWsWindowsSignatureChanged: {
                if (ready && !hasFullscreen) triggerPeek();
            }

            onHasFullscreenChanged: {
                if (hasFullscreen) {
                    hideTimer.stop();
                    hoverCloseTimer.stop();
                    peekActive = false;
                    revealed = false;
                }
            }

            // Refresh Hyprland state on fullscreen/window/workspace events and peek on explicit switches
            Connections {
                target: Hyprland
                function onRawEvent(event) {
                    const n = event.name;
                    if (n.endsWith("v2")) return;

                    if (n === "fullscreen" || n === "openwindow" || n === "closewindow" || n === "movewindow" || n === "changefloatingmode" || n === "activewindow") {
                        Hyprland.refreshToplevels();
                        Hyprland.refreshWorkspaces();
                    } else if (n === "workspace" || n === "focusedmon" || n === "activespecial") {
                        Hyprland.refreshMonitors();
                        Hyprland.refreshWorkspaces();
                        Hyprland.refreshToplevels();
                    }

                    if (!win.ready) return;
                    if (n === "workspace") {
                        const wid = Number(event.data);
                        if (Number.isInteger(wid) && win.wsList.indexOf(wid) !== -1) {
                            win.triggerPeek();
                        }
                    }
                }
            }

            // 1:1 Caelestia bar innerWidth (36px) sizing + seamless top-border integration
            // When hasFullscreen is true (Caelestia's 10px frame retracts), morphs into a sleek
            // floating Dynamic Island pill with no squared-off top bridge or orphaned ears.
            readonly property int borderH: root.borderThickness
            readonly property int innerHeight: 36
            readonly property int topPadding: 2
            readonly property int outerPadding: 6
            readonly property int flareRadius: 18
            readonly property int bottomRadius: 20
            readonly property int floatTopMargin: 10
            readonly property int floatPad: 5
            readonly property int shadowPad: 24
            readonly property int minHoverWidth: 280

            readonly property real bodyWidth: pillContainer.implicitWidth + outerPadding * 2
            readonly property real notchWidth: bodyWidth + flareRadius * 2
            readonly property real fullProtrusion: topPadding + innerHeight + outerPadding
            readonly property real notchHeight: borderH + fullProtrusion

            readonly property real floatWidth: pillContainer.implicitWidth + floatPad * 2
            readonly property real floatHeight: innerHeight + floatPad * 2

            // Live animated protrusion & corner radii (supports Material 3 spring overshoot past 1.0
            // while keeping concave flares anchored tangentially at y = borderH)
            readonly property real posProgress: Math.max(0, revealProgress)
            readonly property real overshoot: Math.max(0, revealProgress - 1.0)
            readonly property real curProtrusion: fullProtrusion * posProgress
            readonly property real curHeight: borderH + curProtrusion
            readonly property real curFlare: Math.min(flareRadius, flareRadius * posProgress)
            readonly property real curBottomR: Math.min(bottomRadius, bottomRadius * posProgress)
            readonly property real squashX: 1.0 - overshoot * 0.28
            readonly property real stretchY: 1.0 + overshoot * 0.55

            // Floating Dynamic Island Y position in fullscreen mode (slides smoothly from above top edge to floatTopMargin)
            readonly property real floatY: -floatHeight + (floatTopMargin + floatHeight) * posProgress

            implicitWidth: Math.max(notchWidth, minHoverWidth)
            implicitHeight: Math.max(notchHeight, floatTopMargin + floatHeight) + shadowPad

            // Always mapped; 0px visible visuals when retracted, 4px top-edge hover strip during fullscreen
            visible: true

            // Top-center border hover sensor (thin 4px strip in fullscreen so it never blocks video controls)
            Item {
                id: topSensor
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: win.hasFullscreen ? 4 : (win.borderH + 2)

                HoverHandler {
                    id: topHover
                }
            }

            // Mode A: Fused top-border notch visuals (only when Caelestia's 10px frame is present)
            Item {
                id: notchVisuals
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                width: win.notchWidth
                height: win.implicitHeight
                visible: !win.hasFullscreen && win.revealProgress > 0.005

                // Subtle volume-preserving spring squash-and-stretch anchored at the y=borderH seam
                transform: Scale {
                    origin.x: notchVisuals.width / 2
                    origin.y: win.borderH
                    xScale: win.squashX
                    yScale: win.stretchY
                }

                // Soft drop shadow on the protruding notch body only (fades cleanly with revealProgress)
                Item {
                    anchors.fill: parent
                    opacity: Math.min(1.0, win.posProgress)
                    layer.enabled: true
                    layer.effect: MultiEffect {
                        shadowEnabled: true
                        blurMax: 15
                        shadowColor: Qt.alpha(root.m3shadow, 0.7)
                    }

                    Rectangle {
                        x: win.flareRadius
                        y: win.borderH
                        width: win.bodyWidth
                        height: Math.max(0, win.curProtrusion)
                        topLeftRadius: 0
                        topRightRadius: 0
                        bottomLeftRadius: win.curBottomR
                        bottomRightRadius: win.curBottomR
                        color: root.m3surface
                    }
                }

                // Unified GPU-rendered notch silhouette (top border bridge + tangential concave flares + rounded body)
                Shape {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    width: win.notchWidth
                    height: win.implicitHeight
                    preferredRendererType: Shape.CurveRenderer

                    ShapePath {
                        id: notchPath
                        strokeWidth: 0
                        strokeColor: "transparent"
                        fillColor: root.m3surface

                        Behavior on fillColor {
                            ColorAnimation { duration: 250 }
                        }

                        readonly property real b: win.borderH
                        readonly property real w: win.notchWidth
                        readonly property real h: win.curHeight
                        readonly property real f: win.curFlare
                        readonly property real r: win.curBottomR
                        readonly property real bodyLeft: win.flareRadius
                        readonly property real bodyRight: win.notchWidth - win.flareRadius

                        startX: 0
                        startY: 0
                        // Top border bridge spanning notchWidth
                        PathLine { x: notchPath.w; y: 0 }
                        PathLine { x: notchPath.w; y: notchPath.b }
                        PathLine { x: notchPath.bodyRight + notchPath.f; y: notchPath.b }
                        // Right concave flare (tangential from horizontal border edge into right notch wall)
                        PathArc {
                            x: notchPath.bodyRight
                            y: notchPath.b + notchPath.f
                            radiusX: notchPath.f
                            radiusY: notchPath.f
                            direction: PathArc.Counterclockwise
                        }
                        // Right vertical side
                        PathLine {
                            x: notchPath.bodyRight
                            y: notchPath.h - notchPath.r
                        }
                        // Bottom-right convex corner
                        PathArc {
                            x: notchPath.bodyRight - notchPath.r
                            y: notchPath.h
                            radiusX: notchPath.r
                            radiusY: notchPath.r
                            direction: PathArc.Clockwise
                        }
                        // Bottom edge
                        PathLine {
                            x: notchPath.bodyLeft + notchPath.r
                            y: notchPath.h
                        }
                        // Bottom-left convex corner
                        PathArc {
                            x: notchPath.bodyLeft
                            y: notchPath.h - notchPath.r
                            radiusX: notchPath.r
                            radiusY: notchPath.r
                            direction: PathArc.Clockwise
                        }
                        // Left vertical side
                        PathLine {
                            x: notchPath.bodyLeft
                            y: notchPath.b + notchPath.f
                        }
                        // Left concave flare (tangential from left notch wall into horizontal border edge)
                        PathArc {
                            x: notchPath.bodyLeft - notchPath.f
                            y: notchPath.b
                            radiusX: notchPath.f
                            radiusY: notchPath.f
                            direction: PathArc.Counterclockwise
                        }
                        // Close back to top-left
                        PathLine { x: 0; y: notchPath.b }
                        PathLine { x: 0; y: 0 }
                    }
                }
            }

            // Mode B: Sleek floating Dynamic Island pill (used when a fullscreen app/video hides Caelestia's top border)
            Item {
                id: fullscreenIsland
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                width: win.floatWidth + win.shadowPad * 2
                height: win.implicitHeight
                visible: win.hasFullscreen && win.revealProgress > 0.005
                opacity: Math.min(1.0, win.posProgress * 1.35)

                Item {
                    anchors.fill: parent
                    layer.enabled: true
                    layer.effect: MultiEffect {
                        shadowEnabled: true
                        blurMax: 22
                        shadowVerticalOffset: 4
                        shadowColor: Qt.alpha(root.m3shadow, 0.65)
                    }

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: win.floatY
                        width: win.floatWidth
                        height: win.floatHeight
                        radius: height / 2
                        color: Qt.alpha(root.m3surface, 0.92)
                        border.width: 1
                        border.color: Qt.alpha(root.m3outlineVariant, 0.45)

                        Behavior on color {
                            ColorAnimation { duration: 250 }
                        }
                        Behavior on border.color {
                            ColorAnimation { duration: 250 }
                        }
                    }
                }
            }

            // Interactive notch container (adapts cleanly between fused top-border notch and floating Dynamic Island)
            Item {
                id: notchBody
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                width: win.hasFullscreen ? win.floatWidth : win.bodyWidth
                height: win.hasFullscreen
                        ? (win.revealProgress > 0.005 ? Math.max(0, win.floatY + win.floatHeight) : 0)
                        : win.curHeight

                HoverHandler {
                    id: notchHover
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

                // Clip capsule cleanly against the top edge (y = borderH in normal mode, y = 0 in fullscreen floating mode)
                Item {
                    x: 0
                    y: win.hasFullscreen ? 0 : win.borderH
                    width: parent.width
                    height: win.hasFullscreen
                            ? Math.max(0, win.floatY + win.floatHeight)
                            : Math.max(0, win.curProtrusion)
                    clip: true
                    visible: win.revealProgress > 0.005

                    transform: Scale {
                        origin.x: width / 2
                        origin.y: win.hasFullscreen ? (win.floatY + win.floatHeight / 2) : 0
                        xScale: win.hasFullscreen ? 1.0 : win.squashX
                        yScale: win.hasFullscreen ? 1.0 : win.stretchY
                    }

                    // Inner Caelestia workspace capsule (rides smoothly with the emerging notch or floating island)
                    Rectangle {
                        id: pillContainer
                        y: win.hasFullscreen
                           ? (win.floatY + win.floatPad)
                           : (win.curProtrusion - win.outerPadding - win.innerHeight)
                        anchors.horizontalCenter: parent.horizontalCenter
                        implicitWidth: wsRow.implicitWidth + 8
                        height: win.innerHeight
                        radius: height / 2
                        color: root.m3surfaceContainer
                        opacity: Math.min(1.0, win.posProgress * 1.4)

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
                                    NumberAnimation {
                                        duration: win.expressiveDuration
                                        easing: win.expressiveCurve
                                    }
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

                                            animationEasing: win.expressiveCurve
                                            animationDuration: win.expressiveDuration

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
                                                NumberAnimation {
                                                    duration: win.expressiveDuration
                                                    easing: win.expressiveCurve
                                                }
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
}
