pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import Caelestia
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

Singleton {
    id: root

    property var activeWin: null

    function open(): void {
        if (activeWin)
            return;
        const focusedName = Hypr.focusedMonitor?.name ?? "";
        const targetScreen = Quickshell.screens.find(s => s.name === focusedName) ?? Quickshell.screens[0] ?? null;
        if (!targetScreen)
            return;
        activeWin = arrangeComp.createObject(dummy, { screen: targetScreen });
    }

    function close(): void {
        if (activeWin) {
            activeWin.destroy();
            activeWin = null;
        }
    }

    QtObject {
        id: dummy
    }

    Component {
        id: arrangeComp

        PanelWindow {
            id: win

            property var monitors: []
            property var draftPositions: ({})
            property string selectedName: ""
            property string draggingMonitor: ""
            property bool hasChanges: false
            property list<string> deferredLuaCalls: []
            property real arrangeScale: 0.1
            property real arrangeOriginX: 0
            property real arrangeOriginY: 0
            property real arrangeBoundsMinX: 0
            property real arrangeBoundsMinY: 0
            property bool ready: false

            readonly property string profileScript: `${Quickshell.env("HOME")}/.config/caelestia/scripts/display-profiles.py`
            readonly property var enabledMonitors: (monitors || []).filter(m => !m.disabled)

            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "caelestia-display-arrange"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            function logicalWidth(m: var): real {
                if (!m)
                    return 1920;
                const swapped = (m.transform % 2) === 1;
                const raw = swapped ? m.height : m.width;
                return Math.max(1, raw / (m.scale || 1));
            }

            function logicalHeight(m: var): real {
                if (!m)
                    return 1080;
                const swapped = (m.transform % 2) === 1;
                const raw = swapped ? m.width : m.height;
                return Math.max(1, raw / (m.scale || 1));
            }

            function monitorDraftPos(m: var): var {
                if (draftPositions && draftPositions[m.name])
                    return draftPositions[m.name];
                return { x: Math.round(m.x), y: Math.round(m.y) };
            }

            function boxesOverlap(ax: real, ay: real, aw: real, ah: real, bx: real, by: real, bw: real, bh: real): bool {
                return ax < bx + bw - 1 && ax + aw > bx + 1 && ay < by + bh - 1 && ay + ah > by + 1;
            }

            function recomputeFrame(): void {
                const list = enabledMonitors;
                if (list.length === 0)
                    return;
                let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
                let maxW = 0, maxH = 0;
                for (const m of list) {
                    const p = monitorDraftPos(m);
                    const w = logicalWidth(m);
                    const h = logicalHeight(m);
                    minX = Math.min(minX, p.x);
                    minY = Math.min(minY, p.y);
                    maxX = Math.max(maxX, p.x + w);
                    maxY = Math.max(maxY, p.y + h);
                    maxW = Math.max(maxW, w);
                    maxH = Math.max(maxH, h);
                }
                const spanW = Math.max(1, (maxX - minX) + maxW * 1.15);
                const spanH = Math.max(1, (maxY - minY) + maxH * 1.35);
                const canvasW = Math.max(400, canvas.width - 36);
                const canvasH = Math.max(220, canvas.height - 36);
                arrangeScale = Math.min(canvasW / spanW, canvasH / spanH);

                const contentW = (maxX - minX) * arrangeScale;
                const contentH = (maxY - minY) * arrangeScale;
                arrangeBoundsMinX = minX;
                arrangeBoundsMinY = minY;
                arrangeOriginX = (canvas.width - contentW) / 2;
                arrangeOriginY = (canvas.height - contentH) / 2;
            }

            function initDrafts(parsed: var): void {
                monitors = parsed;
                const drafts = {};
                for (const m of parsed) {
                    if (!m.disabled)
                        drafts[m.name] = { x: Math.round(m.x), y: Math.round(m.y) };
                }
                draftPositions = drafts;
                const focused = parsed.find(m => m.focused && !m.disabled) ?? parsed.find(m => !m.disabled);
                selectedName = focused ? focused.name : "";
                hasChanges = false;
                recomputeFrame();
                ready = true;
            }

            function snapMonitorPosition(monName: string, candX: real, candY: real, enforceFlush: bool): var {
                const mon = enabledMonitors.find(m => m.name === monName);
                if (!mon)
                    return { x: Math.round(candX), y: Math.round(candY) };
                const wA = logicalWidth(mon);
                const hA = logicalHeight(mon);
                const others = enabledMonitors.filter(m => m.name !== monName).map(m => {
                    const p = monitorDraftPos(m);
                    return { name: m.name, x: p.x, y: p.y, w: logicalWidth(m), h: logicalHeight(m) };
                });
                if (others.length === 0)
                    return { x: Math.round(candX), y: Math.round(candY) };

                const snapDist = Math.max(110, Math.round(16 / Math.max(0.01, arrangeScale)));

                let bestX = candX;
                let bestXDist = snapDist;
                let bestY = candY;
                let bestYDist = snapDist;

                for (const b of others) {
                    for (const cx of [b.x + b.w, b.x - wA, b.x, b.x + b.w - wA, b.x + (b.w - wA) / 2]) {
                        const d = Math.abs(candX - cx);
                        if (d < bestXDist) {
                            bestXDist = d;
                            bestX = cx;
                        }
                    }
                    for (const cy of [b.y + b.h, b.y - hA, b.y, b.y + b.h - hA, b.y + (b.h - hA) / 2]) {
                        const d = Math.abs(candY - cy);
                        if (d < bestYDist) {
                            bestYDist = d;
                            bestY = cy;
                        }
                    }
                }

                let rx = Math.round(bestX);
                let ry = Math.round(bestY);
                if (!enforceFlush)
                    return { x: rx, y: ry };

                let overlapping = false;
                let touching = false;
                for (const b of others) {
                    if (boxesOverlap(rx, ry, wA, hA, b.x, b.y, b.w, b.h))
                        overlapping = true;
                    const touchX = (Math.abs(rx - (b.x + b.w)) <= 2 || Math.abs((rx + wA) - b.x) <= 2) && (ry < b.y + b.h - 10 && ry + hA > b.y + 10);
                    const touchY = (Math.abs(ry - (b.y + b.h)) <= 2 || Math.abs((ry + hA) - b.y) <= 2) && (rx < b.x + b.w - 10 && rx + wA > b.x + 10);
                    if (touchX || touchY)
                        touching = true;
                }
                if (!overlapping && touching)
                    return { x: rx, y: ry };

                let bestPos = null;
                let bestScore = Infinity;
                for (const b of others) {
                    const minOverlapY = Math.min(hA, b.h) * 0.25;
                    const minOverlapX = Math.min(wA, b.w) * 0.25;
                    const clampedY = Math.max(b.y - hA + minOverlapY, Math.min(b.y + b.h - minOverlapY, ry));
                    const clampedX = Math.max(b.x - wA + minOverlapX, Math.min(b.x + b.w - minOverlapX, rx));

                    const sides = [
                        { x: Math.round(b.x + b.w), y: Math.round(clampedY) },
                        { x: Math.round(b.x - wA),  y: Math.round(clampedY) },
                        { x: Math.round(clampedX),  y: Math.round(b.y - hA) },
                        { x: Math.round(clampedX),  y: Math.round(b.y + b.h) }
                    ];
                    for (const c of sides) {
                        let sx = c.x;
                        let sy = c.y;
                        if (sx === Math.round(b.x + b.w) || sx === Math.round(b.x - wA)) {
                            for (const ay of [b.y, b.y + b.h - hA, b.y + (b.h - hA) / 2]) {
                                if (Math.abs(sy - ay) < snapDist) {
                                    sy = Math.round(ay);
                                    break;
                                }
                            }
                        } else {
                            for (const ax of [b.x, b.x + b.w - wA, b.x + (b.w - wA) / 2]) {
                                if (Math.abs(sx - ax) < snapDist) {
                                    sx = Math.round(ax);
                                    break;
                                }
                            }
                        }
                        let collides = false;
                        for (const other of others) {
                            if (boxesOverlap(sx, sy, wA, hA, other.x, other.y, other.w, other.h)) {
                                collides = true;
                                break;
                            }
                        }
                        if (collides)
                            continue;
                        const dist = Math.hypot(sx - candX, sy - candY);
                        if (dist < bestScore) {
                            bestScore = dist;
                            bestPos = { x: sx, y: sy };
                        }
                    }
                }
                return bestPos ?? { x: rx, y: ry };
            }

            function updateDraftPosition(monName: string, nx: int, ny: int): void {
                const next = Object.assign({}, draftPositions);
                next[monName] = { x: nx, y: ny };
                draftPositions = next;
                hasChanges = true;
            }

            function alignHorizontalRow(): void {
                const list = [...enabledMonitors].sort((a, b) => monitorDraftPos(a).x - monitorDraftPos(b).x);
                const next = {};
                let curX = 0;
                for (const m of list) {
                    next[m.name] = { x: curX, y: 0 };
                    curX += Math.round(logicalWidth(m));
                }
                draftPositions = next;
                hasChanges = true;
                recomputeFrame();
            }

            function formatLua(m: var, nx: int, ny: int): string {
                const mode = (m.width > 0 && m.height > 0) ? `${m.width}x${m.height}@${(m.refreshRate || 60).toFixed(2)}` : "preferred";
                const scale = m.scale || 1;
                const transform = m.transform || 0;
                const vrr = m.vrr ? 1 : 0;
                return `hl.monitor({ output = "${m.name}", disabled = false, mode = "${mode}", position = "${nx}x${ny}", scale = ${scale}, transform = ${transform}, vrr = ${vrr} })`;
            }

            function applyAndClose(): void {
                const list = enabledMonitors;
                if (list.length === 0) {
                    root.close();
                    return;
                }
                let minX = Infinity, minY = Infinity;
                for (const m of list) {
                    const p = monitorDraftPos(m);
                    minX = Math.min(minX, p.x);
                    minY = Math.min(minY, p.y);
                }
                const calls = [];
                const mirrored = [];
                for (const m of list) {
                    const p = monitorDraftPos(m);
                    calls.push(formatLua(m, Math.round(p.x - minX), Math.round(p.y - minY)));
                    if (m.mirrorOf && m.mirrorOf !== "none")
                        mirrored.push(m.name);
                }
                if (mirrored.length > 0) {
                    deferredLuaCalls = calls;
                    const disableCalls = mirrored.map(name => `hl.monitor({ output = "${name}", disabled = true })`);
                    applyProc.command = ["hyprctl", "eval", disableCalls.join("; ")];
                    applyProc.running = true;
                } else {
                    deferredLuaCalls = [];
                    applyProc.command = ["hyprctl", "eval", calls.join("; ")];
                    applyProc.running = true;
                }
            }

            HyprlandFocusGrab {
                active: true
                windows: [win]
                onCleared: root.close()
            }

            Process {
                id: queryProc
                running: true
                command: ["hyprctl", "monitors", "all", "-j"]
                stdout: StdioCollector {
                    onStreamFinished: {
                        try {
                            const parsed = JSON.parse(text);
                            if (Array.isArray(parsed))
                                win.initDrafts(parsed);
                        } catch (e) {}
                    }
                }
            }

            Timer {
                id: deferredTimer
                interval: 300
                onTriggered: {
                    if (win.deferredLuaCalls.length > 0) {
                        const calls = win.deferredLuaCalls;
                        win.deferredLuaCalls = [];
                        applyProc.command = ["hyprctl", "eval", calls.join("; ")];
                        applyProc.running = true;
                    }
                }
            }

            Process {
                id: applyProc
                onExited: {
                    if (win.deferredLuaCalls.length > 0) {
                        deferredTimer.restart();
                        return;
                    }
                    saveTimer.restart();
                }
            }

            Timer {
                id: saveTimer
                interval: 350
                onTriggered: {
                    Quickshell.execDetached([win.profileScript, "save"]);
                    Toaster.toast("Arrangement applied", "Remembered automatically for this display setup", "open_with");
                    root.close();
                }
            }

            // Dimmed backdrop (click outside card to cancel)
            Rectangle {
                anchors.fill: parent
                color: Qt.alpha(Colours.palette.m3scrim, 0.45)

                MouseArea {
                    anchors.fill: parent
                    onClicked: root.close()
                }
            }

            // Centered Material 3 Dialog Card
            StyledRect {
                id: card

                anchors.centerIn: parent
                width: Math.min(parent.width - 80, 680)
                height: Math.min(parent.height - 80, 440)
                radius: Tokens.rounding.extraLarge
                color: Colours.tPalette.m3surface
                border.width: 1
                border.color: Colours.palette.m3outlineVariant

                focus: true
                Keys.onEscapePressed: root.close()
                Keys.onReturnPressed: {
                    if (win.hasChanges)
                        win.applyAndClose();
                    else
                        root.close();
                }

                // Swallow clicks inside the card so they don't hit the scrim
                MouseArea {
                    anchors.fill: parent
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: Tokens.padding.large
                    spacing: Tokens.spacing.medium

                    // Header
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spacing.small

                        MaterialIcon {
                            text: "open_with"
                            color: Colours.palette.m3primary
                            fill: 1
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            StyledText {
                                text: "Arrange Displays"
                                font: Tokens.font.title.small
                            }

                            StyledText {
                                text: "Drag displays to match your physical layout — snaps cleanly to edges & corners"
                                color: Colours.palette.m3onSurfaceVariant
                                font: Tokens.font.label.small
                            }
                        }

                        IconTextButton {
                            icon: "view_column"
                            text: "Align row"
                            inactiveColour: Colours.tPalette.m3surfaceContainerHigh
                            inactiveOnColour: Colours.palette.m3onSurface
                            verticalPadding: Tokens.padding.extraSmall
                            horizontalPadding: Tokens.padding.small
                            onClicked: win.alignHorizontalRow()
                        }

                        IconButton {
                            icon: "close"
                            type: IconButton.Text
                            padding: Tokens.padding.extraSmall
                            onClicked: root.close()
                        }
                    }

                    // Spacious Drag-and-Snap Canvas
                    StyledRect {
                        id: canvas

                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Tokens.rounding.large
                        color: Colours.tPalette.m3surfaceContainer
                        border.width: 1
                        border.color: Colours.palette.m3outlineVariant
                        clip: true

                        onWidthChanged: if (win.ready) win.recomputeFrame()
                        onHeightChanged: if (win.ready) win.recomputeFrame()

                        Repeater {
                            model: win.enabledMonitors

                            StyledRect {
                                id: monBox

                                required property var modelData
                                readonly property bool isSelected: win.selectedName === modelData.name
                                readonly property bool isDragging: win.draggingMonitor === modelData.name
                                readonly property var pos: win.monitorDraftPos(modelData)
                                readonly property string chinSide: {
                                    const t = modelData.transform || 0;
                                    if (t === 1) return "left";
                                    if (t === 2) return "top";
                                    if (t === 3) return "right";
                                    return "bottom";
                                }

                                x: Math.round(win.arrangeOriginX + (pos.x - win.arrangeBoundsMinX) * win.arrangeScale) + 1
                                y: Math.round(win.arrangeOriginY + (pos.y - win.arrangeBoundsMinY) * win.arrangeScale) + 1
                                z: isDragging ? 20 : (isSelected ? 10 : 1)
                                width: Math.max(40, Math.round(win.logicalWidth(modelData) * win.arrangeScale) - 2)
                                height: Math.max(40, Math.round(win.logicalHeight(modelData) * win.arrangeScale) - 2)

                                radius: Tokens.rounding.medium
                                color: isDragging ? Colours.palette.m3primary : (isSelected ? Colours.palette.m3primaryContainer : Colours.tPalette.m3surfaceContainerHighest)
                                border.width: isDragging || isSelected ? 2 : 1
                                border.color: isDragging || isSelected ? Colours.palette.m3primary : Colours.palette.m3outlineVariant

                                Behavior on x {
                                    enabled: !monBox.isDragging
                                    Anim { type: Anim.FastSpatial }
                                }
                                Behavior on y {
                                    enabled: !monBox.isDragging
                                    Anim { type: Anim.FastSpatial }
                                }

                                // Subtle bezel chin indicator matching monitor orientation
                                StyledRect {
                                    color: monBox.isDragging ? Colours.palette.m3onPrimary : Colours.palette.m3primary
                                    opacity: 0.55
                                    radius: 2
                                    anchors.left: monBox.chinSide === "right" ? undefined : parent.left
                                    anchors.right: monBox.chinSide === "left" ? undefined : parent.right
                                    anchors.top: monBox.chinSide === "bottom" ? undefined : parent.top
                                    anchors.bottom: monBox.chinSide === "top" ? undefined : parent.bottom
                                    anchors.margins: 4
                                    width: (monBox.chinSide === "left" || monBox.chinSide === "right") ? 4 : parent.width - 8
                                    height: (monBox.chinSide === "left" || monBox.chinSide === "right") ? parent.height - 8 : 4
                                }

                                MouseArea {
                                    property real pressSceneX
                                    property real pressSceneY
                                    property real startLogicalX
                                    property real startLogicalY

                                    anchors.fill: parent
                                    preventStealing: true
                                    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor

                                    onPressed: e => {
                                        win.selectedName = monBox.modelData.name;
                                        const pt = mapToItem(canvas, e.x, e.y);
                                        pressSceneX = pt.x;
                                        pressSceneY = pt.y;
                                        startLogicalX = monBox.pos.x;
                                        startLogicalY = monBox.pos.y;
                                        win.draggingMonitor = monBox.modelData.name;
                                    }

                                    onPositionChanged: e => {
                                        if (!pressed || win.draggingMonitor !== monBox.modelData.name)
                                            return;
                                        const pt = mapToItem(canvas, e.x, e.y);
                                        const clampedX = Math.max(8, Math.min(canvas.width - 8, pt.x));
                                        const clampedY = Math.max(8, Math.min(canvas.height - 8, pt.y));
                                        const dx = (clampedX - pressSceneX) / Math.max(0.01, win.arrangeScale);
                                        const dy = (clampedY - pressSceneY) / Math.max(0.01, win.arrangeScale);
                                        const snapped = win.snapMonitorPosition(monBox.modelData.name, startLogicalX + dx, startLogicalY + dy, false);
                                        win.updateDraftPosition(monBox.modelData.name, snapped.x, snapped.y);
                                    }

                                    onReleased: {
                                        if (win.draggingMonitor !== monBox.modelData.name)
                                            return;
                                        const snapped = win.snapMonitorPosition(monBox.modelData.name, monBox.pos.x, monBox.pos.y, true);
                                        win.updateDraftPosition(monBox.modelData.name, snapped.x, snapped.y);
                                        win.draggingMonitor = "";
                                    }

                                    onCanceled: {
                                        if (win.draggingMonitor === monBox.modelData.name)
                                            win.draggingMonitor = "";
                                    }
                                }

                                Column {
                                    anchors.centerIn: parent
                                    width: parent.width - 14
                                    spacing: 1

                                    StyledText {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        text: monBox.modelData.name
                                        color: monBox.isDragging ? Colours.palette.m3onPrimary : (monBox.isSelected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurface)
                                        font: Tokens.font.body.builders.small.weight(Font.DemiBold).build()
                                    }

                                    StyledText {
                                        visible: monBox.width >= 68
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        text: `${monBox.modelData.width}×${monBox.modelData.height}`
                                        color: monBox.isDragging ? Colours.palette.m3onPrimary : (monBox.isSelected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurfaceVariant)
                                        font: Tokens.font.label.small
                                    }

                                    StyledText {
                                        visible: monBox.width >= 58
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        text: `${monBox.pos.x}, ${monBox.pos.y}`
                                        color: monBox.isDragging ? Colours.palette.m3onPrimary : Colours.palette.m3onSurfaceVariant
                                        font: Tokens.font.label.small
                                    }
                                }
                            }
                        }
                    }

                    // Footer: Cancel + Apply
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spacing.small

                        StyledText {
                            Layout.fillWidth: true
                            text: win.hasChanges ? "Press Enter or click Apply to update layout" : "Drag any monitor to reposition"
                            color: Colours.palette.m3onSurfaceVariant
                            font: Tokens.font.label.small
                        }

                        TextButton {
                            text: "Cancel"
                            inactiveColour: Colours.tPalette.m3surfaceContainerHigh
                            inactiveOnColour: Colours.palette.m3onSurface
                            verticalPadding: Tokens.padding.small
                            horizontalPadding: Tokens.padding.medium
                            onClicked: root.close()
                        }

                        IconTextButton {
                            icon: "check"
                            text: "Apply layout"
                            disabled: !win.hasChanges
                            inactiveColour: Colours.palette.m3primary
                            inactiveOnColour: Colours.palette.m3onPrimary
                            verticalPadding: Tokens.padding.small
                            horizontalPadding: Tokens.padding.medium
                            onClicked: win.applyAndClose()
                        }
                    }
                }
            }
        }
    }
}
