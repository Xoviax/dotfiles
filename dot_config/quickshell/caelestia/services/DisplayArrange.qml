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
            property var draftTransforms: ({})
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
            readonly property var selectedMonitor: enabledMonitors.find(m => m.name === selectedName) ?? enabledMonitors[0] ?? null
            readonly property var rotationPresets: [
                { transform: 0, chin: "bottom" },
                { transform: 1, chin: "left" },
                { transform: 2, chin: "top" },
                { transform: 3, chin: "right" }
            ]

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

            function monitorDraftTransform(m: var): int {
                if (!m)
                    return 0;
                if (draftTransforms && draftTransforms[m.name] !== undefined)
                    return draftTransforms[m.name];
                return m.transform || 0;
            }

            function logicalWidth(m: var): real {
                if (!m)
                    return 1920;
                const swapped = (monitorDraftTransform(m) % 2) === 1;
                const raw = swapped ? m.height : m.width;
                return Math.max(1, raw / (m.scale || 1));
            }

            function logicalHeight(m: var): real {
                if (!m)
                    return 1080;
                const swapped = (monitorDraftTransform(m) % 2) === 1;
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
                const spanW = Math.max(1, (maxX - minX) + maxW * 0.5);
                const spanH = Math.max(1, (maxY - minY) + maxH * 0.5);
                const canvasW = Math.max(400, canvas.width - 36);
                const canvasH = Math.max(260, canvas.height - 36);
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
                const transforms = {};
                for (const m of parsed) {
                    if (!m.disabled) {
                        drafts[m.name] = { x: Math.round(m.x), y: Math.round(m.y) };
                        transforms[m.name] = m.transform || 0;
                    }
                }
                draftPositions = drafts;
                draftTransforms = transforms;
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

            function setSelectedTransform(newTransform: int): void {
                const sel = selectedMonitor;
                if (!sel)
                    return;
                if (monitorDraftTransform(sel) === newTransform)
                    return;

                const oldW = Math.round(logicalWidth(sel));
                const oldH = Math.round(logicalHeight(sel));
                const selPos = monitorDraftPos(sel);

                const nextT = Object.assign({}, draftTransforms);
                nextT[sel.name] = newTransform;
                draftTransforms = nextT;
                hasChanges = true;

                const newW = Math.round(logicalWidth(sel));
                const newH = Math.round(logicalHeight(sel));
                const deltaW = newW - oldW;
                const deltaH = newH - oldH;

                if (deltaW !== 0 || deltaH !== 0) {
                    const nextPos = Object.assign({}, draftPositions);
                    const others = enabledMonitors.filter(m => m.name !== sel.name);

                    // Shift monitors to the right of the rotated display to keep rows flush
                    if (deltaW !== 0) {
                        for (const o of others) {
                            const op = monitorDraftPos(o);
                            const oh = Math.round(logicalHeight(o));
                            const vertOverlap = op.y < selPos.y + Math.max(oldH, newH) - 10 && op.y + oh > selPos.y + 10;
                            if (vertOverlap && op.x >= selPos.x + oldW - 4)
                                nextPos[o.name] = { x: op.x + deltaW, y: op.y };
                        }
                    }

                    // Shift monitors stacked below the rotated display to keep columns flush
                    if (deltaH !== 0) {
                        for (const o of others) {
                            const op = nextPos[o.name] ?? monitorDraftPos(o);
                            const ow = Math.round(logicalWidth(o));
                            const horizOverlap = op.x < selPos.x + Math.max(oldW, newW) - 10 && op.x + ow > selPos.x + 10;
                            if (horizOverlap && op.y >= selPos.y + oldH - 4)
                                nextPos[o.name] = { x: op.x, y: op.y + deltaH };
                        }
                    }

                    draftPositions = nextPos;

                    // Final guard: if any overlap remains with the rotated display, snap it flush
                    let stillOverlaps = false;
                    for (const o of others) {
                        const op = monitorDraftPos(o);
                        if (boxesOverlap(selPos.x, selPos.y, newW, newH, op.x, op.y, logicalWidth(o), logicalHeight(o))) {
                            stillOverlaps = true;
                            break;
                        }
                    }
                    if (stillOverlaps) {
                        const snapped = snapMonitorPosition(sel.name, selPos.x, selPos.y, true);
                        updateDraftPosition(sel.name, snapped.x, snapped.y);
                    }
                }

                recomputeFrame();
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
                const transform = monitorDraftTransform(m);
                const vrr = m.vrr ? 1 : 0;
                const isDesktop = !(monitors || []).some(x => x.name && x.name.startsWith("eDP"));
                const extra = (isDesktop && (m.name === "DP-3" || m.name === "HDMI-A-1")) ? ', bitdepth = 8, cm = "srgb"' : "";
                return `hl.monitor({ output = "${m.name}", disabled = false, mode = "${mode}", position = "${nx}x${ny}", scale = ${scale}, transform = ${transform}, vrr = ${vrr}${extra} })`;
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
                width: Math.min(parent.width - 80, 1080)
                height: Math.min(parent.height - 80, 680)
                radius: Tokens.rounding.extraLarge
                color: Colours.tPalette.m3surface
                border.width: 1
                border.color: Colours.palette.m3outlineVariant
                clip: true

                focus: true
                Keys.onEscapePressed: root.close()
                Keys.onReturnPressed: {
                    if (win.hasChanges)
                        win.applyAndClose();
                    else
                        root.close();
                }
                Keys.onPressed: e => {
                    if (e.key === Qt.Key_R && win.selectedMonitor) {
                        win.setSelectedTransform((win.monitorDraftTransform(win.selectedMonitor) + 1) % 4);
                        e.accepted = true;
                    }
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
                        Layout.minimumWidth: 0
                        spacing: Tokens.spacing.small

                        MaterialIcon {
                            text: "open_with"
                            color: Colours.palette.m3primary
                            fill: 1
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 0

                            StyledText {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: "Arrange Displays"
                                font: Tokens.font.title.small
                            }

                            StyledText {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: "Drag to snap edges & corners · click a display to rotate"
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
                        Layout.minimumWidth: 0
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
                                readonly property int curTransform: win.monitorDraftTransform(modelData)
                                readonly property string chinSide: {
                                    const t = curTransform;
                                    if (t === 1) return "left";
                                    if (t === 2) return "top";
                                    if (t === 3) return "right";
                                    return "bottom";
                                }

                                x: Math.round(win.arrangeOriginX + (pos.x - win.arrangeBoundsMinX) * win.arrangeScale) + 1
                                y: Math.round(win.arrangeOriginY + (pos.y - win.arrangeBoundsMinY) * win.arrangeScale) + 1
                                z: isDragging ? 20 : (isSelected ? 10 : 1)
                                width: Math.max(16, Math.round(win.logicalWidth(modelData) * win.arrangeScale) - 2)
                                height: Math.max(16, Math.round(win.logicalHeight(modelData) * win.arrangeScale) - 2)

                                radius: Tokens.rounding.medium
                                color: isDragging ? Colours.palette.m3primary : (isSelected ? Colours.palette.m3primaryContainer : Colours.tPalette.m3surfaceContainerHighest)
                                border.width: isDragging || isSelected ? 2 : 1
                                border.color: isDragging || isSelected ? Colours.palette.m3primary : Colours.palette.m3outlineVariant
                                clip: true

                                Behavior on x {
                                    enabled: !monBox.isDragging
                                    Anim { type: Anim.FastSpatial }
                                }
                                Behavior on y {
                                    enabled: !monBox.isDragging
                                    Anim { type: Anim.FastSpatial }
                                }
                                Behavior on width {
                                    enabled: !monBox.isDragging
                                    Anim { type: Anim.FastSpatial }
                                }
                                Behavior on height {
                                    enabled: !monBox.isDragging
                                    Anim { type: Anim.FastSpatial }
                                }

                                // Subtle bezel chin indicator matching monitor orientation
                                StyledRect {
                                    color: monBox.isDragging ? Colours.palette.m3onPrimary : Colours.palette.m3primary
                                    opacity: 0.65
                                    radius: 2
                                    x: monBox.chinSide === "right" ? parent.width - 8 : 4
                                    y: monBox.chinSide === "bottom" ? parent.height - 8 : 4
                                    width: (monBox.chinSide === "left" || monBox.chinSide === "right") ? 4 : Math.max(4, parent.width - 8)
                                    height: (monBox.chinSide === "left" || monBox.chinSide === "right") ? Math.max(4, parent.height - 8) : 4
                                }

                                MouseArea {
                                    property real pressSceneX
                                    property real pressSceneY
                                    property real startLogicalX
                                    property real startLogicalY
                                    property bool didDrag: false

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
                                        didDrag = false;
                                    }

                                    onPositionChanged: e => {
                                        if (!pressed)
                                            return;
                                        const pt = mapToItem(canvas, e.x, e.y);
                                        const clampedX = Math.max(8, Math.min(canvas.width - 8, pt.x));
                                        const clampedY = Math.max(8, Math.min(canvas.height - 8, pt.y));
                                        if (!didDrag) {
                                            if (Math.hypot(clampedX - pressSceneX, clampedY - pressSceneY) < 3)
                                                return;
                                            didDrag = true;
                                            win.draggingMonitor = monBox.modelData.name;
                                        }
                                        const dx = (clampedX - pressSceneX) / Math.max(0.01, win.arrangeScale);
                                        const dy = (clampedY - pressSceneY) / Math.max(0.01, win.arrangeScale);
                                        const snapped = win.snapMonitorPosition(monBox.modelData.name, startLogicalX + dx, startLogicalY + dy, false);
                                        win.updateDraftPosition(monBox.modelData.name, snapped.x, snapped.y);
                                    }

                                    onReleased: {
                                        if (didDrag && win.draggingMonitor === monBox.modelData.name) {
                                            const snapped = win.snapMonitorPosition(monBox.modelData.name, monBox.pos.x, monBox.pos.y, true);
                                            win.updateDraftPosition(monBox.modelData.name, snapped.x, snapped.y);
                                        }
                                        didDrag = false;
                                        if (win.draggingMonitor === monBox.modelData.name)
                                            win.draggingMonitor = "";
                                    }

                                    onCanceled: {
                                        didDrag = false;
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
                                        visible: monBox.width >= 68 && monBox.height >= 54
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        text: (monBox.curTransform % 2) === 1
                                            ? `${monBox.modelData.height}×${monBox.modelData.width}`
                                            : `${monBox.modelData.width}×${monBox.modelData.height}`
                                        color: monBox.isDragging ? Colours.palette.m3onPrimary : (monBox.isSelected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurfaceVariant)
                                        font: Tokens.font.label.small
                                    }

                                    StyledText {
                                        visible: monBox.width >= 58 && monBox.height >= 74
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

                    // Footer: Selected monitor rotation + Cancel + Apply
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: Tokens.spacing.small

                        RowLayout {
                            visible: win.selectedMonitor !== null
                            spacing: Tokens.spacing.extraSmall

                            StyledText {
                                Layout.maximumWidth: 110
                                elide: Text.ElideRight
                                text: win.selectedMonitor?.name ?? ""
                                color: Colours.palette.m3onSurface
                                font: Tokens.font.label.builders.medium.weight(Font.DemiBold).build()
                            }

                            Repeater {
                                model: win.rotationPresets

                                StyledRect {
                                    id: rotBtn

                                    required property var modelData
                                    readonly property bool isActive: win.monitorDraftTransform(win.selectedMonitor) === modelData.transform
                                    readonly property bool isPortrait: modelData.chin === "left" || modelData.chin === "right"
                                    readonly property color fg: isActive ? Colours.palette.m3onPrimary : Colours.palette.m3onSurface

                                    implicitWidth: 38
                                    implicitHeight: 32
                                    radius: Tokens.rounding.medium
                                    color: isActive ? Colours.palette.m3primary : Colours.tPalette.m3surfaceContainerHigh

                                    StateLayer {
                                        radius: parent.radius
                                        color: rotBtn.fg
                                        onClicked: win.setSelectedTransform(rotBtn.modelData.transform)
                                    }

                                    Item {
                                        anchors.centerIn: parent
                                        width: rotBtn.isPortrait ? 14 : 22
                                        height: rotBtn.isPortrait ? 22 : 14

                                        StyledRect {
                                            anchors.fill: parent
                                            radius: 3
                                            color: "transparent"
                                            border.width: 1.5
                                            border.color: rotBtn.fg
                                        }

                                        StyledRect {
                                            color: rotBtn.fg
                                            radius: 2
                                            anchors.left: rotBtn.modelData.chin === "right" ? undefined : parent.left
                                            anchors.right: rotBtn.modelData.chin === "left" ? undefined : parent.right
                                            anchors.top: rotBtn.modelData.chin === "bottom" ? undefined : parent.top
                                            anchors.bottom: rotBtn.modelData.chin === "top" ? undefined : parent.bottom
                                            width: rotBtn.isPortrait ? 5 : parent.width
                                            height: rotBtn.isPortrait ? parent.height : 5
                                        }
                                    }
                                }
                            }
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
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
