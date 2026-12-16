pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Wayland
import Caelestia
import Caelestia.Blobs
import Caelestia.Config
import Caelestia.I18n
import Caelestia.Services
import Caelestia.State
import qs.components
import qs.components.containers
import qs.components.controls
import qs.services
import qs.modules.nexus
import qs.modules.sidebar as Sidebar
import qs.modules.utilities as Utilities
import qs.modules.utilities.cards as UtilitiesCards

Scope {
    id: scope

    required property ShellScreen screen

    // Keep Caelestia's standard 4-edge 10px border exclusion on DP-1 so tiled widgets
    // sit seamlessly inside the rounded Caelestia frame.
    BorderExclusion { anchors.left: true }
    BorderExclusion { anchors.top: true }
    BorderExclusion { anchors.right: true }
    BorderExclusion { anchors.bottom: true }

    component BorderExclusion: StyledWindow {
        screen: scope.screen
        name: "border-exclusion"
        exclusiveZone: contentItem.Config.border.thickness
        mask: Region {}
        implicitWidth: 1
        implicitHeight: 1
    }

    StyledWindow {
        id: root

        screen: scope.screen

        readonly property ScreenState screenState: ShellState.forScreen(screen)
        readonly property HyprlandMonitor monitor: Hypr.monitorFor(screen)
        readonly property bool hasFullscreen: Hypr.hasFullscreenWindow(monitor)

        // Active fullscreen shade: "", "notifications", "toggles", or "power"
        property string activePanel: ""
        property string draggingPanel: ""
        property real dragProgress: 0
        property bool isDragging: false

        // Live progress [0..1] for each panel (tracks finger 1:1 while dragging, springs on release)
        property real notifProgress: (isDragging && draggingPanel === "notifications")
            ? dragProgress
            : (activePanel === "notifications" ? 1.0 : 0.0)
        property real togglesProgress: (isDragging && draggingPanel === "toggles")
            ? dragProgress
            : (activePanel === "toggles" ? 1.0 : 0.0)
        property real powerProgress: (isDragging && draggingPanel === "power")
            ? dragProgress
            : (activePanel === "power" ? 1.0 : 0.0)

        Behavior on notifProgress {
            enabled: !(root.isDragging && root.draggingPanel === "notifications")
            Anim { type: Anim.StandardLarge }
        }
        Behavior on togglesProgress {
            enabled: !(root.isDragging && root.draggingPanel === "toggles")
            Anim { type: Anim.StandardLarge }
        }
        Behavior on powerProgress {
            enabled: !(root.isDragging && root.draggingPanel === "power")
            Anim { type: Anim.StandardLarge }
        }

        readonly property bool anyPanelVisible: notifProgress > 0.005 || togglesProgress > 0.005 || powerProgress > 0.005
        readonly property real maxProgress: Math.max(notifProgress, togglesProgress, powerProgress)

        // Sync Caelestia's sidebar state so notification popups pause while viewing notifications on DP-1
        onActivePanelChanged: {
            if (screenState)
                screenState.sidebar = (activePanel === "notifications");
            if (activePanel === "toggles")
                CommandHub.refreshPcRgbStatus();
        }

        // Helper: resolve Hyprland workspace integer ID safely
        function getWsNum(ws): int {
            if (!ws) return -1;
            if (typeof ws.id === "number" && ws.id > 0) return ws.id;
            const addrNum = Number(ws.address);
            if (Number.isInteger(addrNum) && addrNum > 0) return addrNum;
            const nameNum = Number(ws.name);
            return (Number.isInteger(nameNum) && nameNum > 0) ? nameNum : -1;
        }

        readonly property int activeWsId: getWsNum(monitor?.activeWorkspace)

        readonly property var dp1Workspaces: {
            const ids = [10, 11];
            for (const w of Hyprland.workspaces.values) {
                const wid = getWsNum(w);
                if (w.monitor === monitor && wid > 0 && ids.indexOf(wid) === -1)
                    ids.push(wid);
            }
            ids.sort((a, b) => a - b);
            return ids;
        }

        // Detect if DP-1's active workspace contains any interactive (non-sysmon) window
        readonly property bool hasInteractiveWindow: {
            if (activeWsId <= 0) return false;
            for (const t of Hyprland.toplevels.values) {
                if (getWsNum(t.workspace) === activeWsId) {
                    const cls = String(t.lastIpcObject?.class ?? t.appId ?? "");
                    if (!cls.startsWith("sysmon-"))
                        return true;
                }
            }
            return false;
        }

        function switchWorkspace(step: int): void {
            const list = dp1Workspaces;
            if (list.length < 2) return;
            const cur = list.indexOf(activeWsId);
            const idx = cur >= 0 ? cur : 0;
            const nextIdx = Math.max(0, Math.min(list.length - 1, idx + step));
            if (nextIdx === idx) return;

            const targetWs = list[nextIdx];
            const prevMon = Hypr.focusedMonitor?.name ?? "";
            Hypr.dispatch(`hl.dsp.focus({ workspace = ${targetWs} })`);
            if (prevMon !== "" && prevMon !== screen.name) {
                restoreFocusMon = prevMon;
                restoreFocusTimer.restart();
            }
        }

        property string restoreFocusMon: ""
        Timer {
            id: restoreFocusTimer
            interval: 30
            repeat: false
            onTriggered: {
                if (root.restoreFocusMon !== "") {
                    Hypr.dispatch(`hl.dsp.focus({ monitor = "${root.restoreFocusMon}" })`);
                    root.restoreFocusMon = "";
                }
            }
        }

        function closePanels(): void {
            isDragging = false;
            draggingPanel = "";
            dragProgress = 0;
            activePanel = "";
        }

        function openPanel(name: string): void {
            isDragging = false;
            draggingPanel = "";
            dragProgress = 0;
            activePanel = name;
        }

        function runSessionCommand(cmd): void {
            closePanels();
            if (!SessionManager.exec(cmd))
                Quickshell.execDetached(cmd);
        }

        // Border styling matching ContentWindow.qml
        property real fsTransitionProg: hasFullscreen ? 1 : 0
        readonly property real sdfBorderOffset: 2 * fsTransitionProg
        readonly property real borderThickness: contentItem.Config.border.thickness * (1 - fsTransitionProg)
        readonly property real roundingScale: (RuntimeState.gameMode && GlobalConfig.utilities.gameMode.options["decoration:rounding"] === 0 ? 0 : 1) * (1 - fsTransitionProg)
        readonly property real shadowOpacity: 0.7 * (1 - fsTransitionProg)
        property color surfaceColour: Colours.tPalette.m3surface

        Behavior on fsTransitionProg { Anim {} }
        Behavior on surfaceColour { CAnim {} }

        name: "touch-display"
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        // Sit on Top when idle (so mini-workspaces notch peeks cleanly on Overlay),
        // elevate to Overlay when any shade is visible so it covers 100% of DP-1.
        WlrLayershell.layer: (anyPanelVisible || isDragging) ? WlrLayer.Overlay : WlrLayer.Top
        WlrLayershell.keyboardFocus: activePanel !== "" ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

        anchors.top: true
        anchors.bottom: true
        anchors.left: true
        anchors.right: true

        // Input mask:
        // - Fullscreen when a shade is open/dragging OR when DP-1 has no interactive app (normal Workspace 10/11)
        // - Edge-only strips if an interactive non-sysmon app is open on DP-1
        mask: (anyPanelVisible || isDragging || !hasInteractiveWindow) ? fullRegion : edgeRegions

        Region {
            id: fullRegion
            x: 0
            y: 0
            width: root.width
            height: root.height
        }

        Region {
            id: edgeRegions
            // Top swipe strip (Notifications top-left / Quick Toggles top-right)
            x: 0
            y: 0
            width: root.width
            height: 96

            // Bottom swipe strip (Power menu bottom-middle)
            Region {
                x: 0
                y: Math.max(0, root.height - 96)
                width: root.width
                height: 96
            }
            // Left & right edge strips for workspace swipes
            Region {
                x: 0
                y: 96
                width: 44
                height: Math.max(0, root.height - 192)
            }
            Region {
                x: Math.max(0, root.width - 44)
                y: 96
                width: 44
                height: Math.max(0, root.height - 192)
            }
        }

        // Standard Caelestia 10px rounded frame around DP-1 when idle
        Item {
            anchors.fill: parent
            opacity: root.surfaceColour.a * (1 - Math.min(1, root.maxProgress * 1.4))
            visible: opacity > 0.01
            layer.enabled: true
            layer.effect: MultiEffect {
                shadowEnabled: true
                blurMax: 15
                shadowColor: Qt.alpha(Colours.palette.m3shadow, Math.max(0, root.shadowOpacity))
            }

            BlobGroup {
                id: blobGroup
                color: root.surfaceColour
                smoothing: root.contentItem.Config.border.smoothing
            }

            BlobInvertedRect {
                anchors.fill: parent
                anchors.margins: -50
                group: blobGroup
                radius: Config.border.rounding * root.roundingScale
                borderLeft: root.borderThickness - anchors.margins - root.sdfBorderOffset
                borderRight: root.borderThickness - anchors.margins - root.sdfBorderOffset
                borderTop: root.borderThickness - anchors.margins - root.sdfBorderOffset
                borderBottom: root.borderThickness - anchors.margins - root.sdfBorderOffset
            }
        }

        // Dimmed backdrop behind sliding shades
        StyledRect {
            anchors.fill: parent
            color: Colours.palette.m3scrim
            opacity: root.maxProgress * 0.55
            visible: opacity > 0.005
        }

        // =====================================================================
        // IDLE TOUCH GESTURE SENSOR (active when no shade is open)
        // - Top-left swipe down    -> Notifications (slides down from top)
        // - Top-right swipe down   -> Quick Toggles (slides down from top)
        // - Bottom-middle swipe up -> Power Menu (slides up from bottom)
        // - Left / Right swipe     -> Switch DP-1 workspaces (10 <-> 11)
        // =====================================================================
        MultiPointTouchArea {
            id: idleTouchArea

            anchors.fill: parent
            enabled: root.activePanel === ""
            mouseEnabled: true
            minimumTouchPoints: 1
            maximumTouchPoints: 1

            property int activeId: -1
            property real startX: 0
            property real startY: 0
            property real lastY: 0
            property double lastTime: 0
            property real velY: 0
            property string mode: "" // "", "open_top", "open_bottom", "workspace", "ignore"

            onPressed: points => {
                if (points.length === 0) return;
                const p = points[0];
                activeId = p.pointId;
                startX = p.x;
                startY = p.y;
                lastY = p.y;
                lastTime = Date.now();
                velY = 0;
                mode = "";
            }

            onUpdated: points => {
                let p = null;
                for (let i = 0; i < points.length; i++) {
                    if (points[i].pointId === activeId) {
                        p = points[i];
                        break;
                    }
                }
                if (!p) return;

                const now = Date.now();
                const dt = Math.max(1, now - lastTime);
                velY = (p.y - lastY) / dt; // px/ms
                lastY = p.y;
                lastTime = now;

                const dx = p.x - startX;
                const dy = p.y - startY;

                if (mode === "" && Math.hypot(dx, dy) > 16) {
                    if (Math.abs(dy) >= Math.abs(dx) * 1.1) {
                        // Top-left / top-right pull-down zone
                        if (dy > 0 && startY <= 220) {
                            mode = "open_top";
                            root.draggingPanel = (startX < root.width * 0.5) ? "notifications" : "toggles";
                            root.dragProgress = 0;
                            root.isDragging = true;
                        } else if (dy < 0 && startY >= root.height - 240 && startX >= root.width * 0.12 && startX <= root.width * 0.88) {
                            // Bottom-middle swipe-up zone -> Power buttons
                            mode = "open_bottom";
                            root.draggingPanel = "power";
                            root.dragProgress = 0;
                            root.isDragging = true;
                        } else {
                            mode = "ignore";
                        }
                    } else if (Math.abs(dx) >= Math.abs(dy) * 1.1) {
                        mode = "workspace";
                    }
                }

                if (mode === "open_top") {
                    root.dragProgress = Math.max(0, Math.min(1, dy / (root.height * 0.42)));
                } else if (mode === "open_bottom") {
                    root.dragProgress = Math.max(0, Math.min(1, -dy / (root.height * 0.35)));
                }
            }

            onReleased: points => {
                let p = null;
                for (let i = 0; i < points.length; i++) {
                    if (points[i].pointId === activeId) {
                        p = points[i];
                        break;
                    }
                }
                if (p) {
                    const dx = p.x - startX;
                    const dy = p.y - startY;

                    if (mode === "open_top") {
                        const target = root.draggingPanel;
                        root.isDragging = false;
                        root.draggingPanel = "";
                        if (dy > 70 || velY > 0.35)
                            root.activePanel = target;
                        else
                            root.activePanel = "";
                    } else if (mode === "open_bottom") {
                        root.isDragging = false;
                        root.draggingPanel = "";
                        if (-dy > 70 || velY < -0.35)
                            root.activePanel = "power";
                        else
                            root.activePanel = "";
                    } else if (mode === "workspace") {
                        if (dx < -55)
                            root.switchWorkspace(1);
                        else if (dx > 55)
                            root.switchWorkspace(-1);
                    }
                } else {
                    root.isDragging = false;
                    root.draggingPanel = "";
                }
                activeId = -1;
                mode = "";
            }

            onCanceled: {
                root.isDragging = false;
                root.draggingPanel = "";
                activeId = -1;
                mode = "";
            }
        }

        // Reusable DragHandler for swipe-to-close (takes over cleanly from buttons on vertical drag,
        // without interfering with taps or horizontal sliders!)
        component CloseDragHandler: DragHandler {
            id: closeDrag

            required property string panelName
            property bool allowSwipeUp: true
            property bool allowSwipeDown: false

            target: null
            xAxis.enabled: false
            yAxis.enabled: true
            dragThreshold: 18
            grabPermissions: PointerHandler.CanTakeOverFromItems | PointerHandler.CanTakeOverFromHandlersOfDifferentType

            property int swipeDir: 0 // -1 = up, +1 = down

            onActiveChanged: {
                if (active) {
                    const dy = translation.y;
                    if (dy < 0 && closeDrag.allowSwipeUp) {
                        swipeDir = -1;
                        root.draggingPanel = closeDrag.panelName;
                        root.dragProgress = 1.0;
                        root.isDragging = true;
                    } else if (dy > 0 && closeDrag.allowSwipeDown) {
                        swipeDir = 1;
                        root.draggingPanel = closeDrag.panelName;
                        root.dragProgress = 1.0;
                        root.isDragging = true;
                    } else {
                        swipeDir = 0;
                    }
                } else if (swipeDir !== 0) {
                    const travel = swipeDir === -1 ? -translation.y : translation.y;
                    const vel = swipeDir === -1 ? -centroid.velocity.y : centroid.velocity.y;
                    root.isDragging = false;
                    root.draggingPanel = "";
                    if (travel > 60 || vel > 350)
                        root.activePanel = "";
                    swipeDir = 0;
                }
            }

            onActiveTranslationChanged: {
                if (active && swipeDir !== 0) {
                    const travel = swipeDir === -1 ? -translation.y : translation.y;
                    root.dragProgress = Math.max(0, Math.min(1, 1.0 - travel / (root.height * 0.35)));
                }
            }
        }

        // Reusable Material 3 shade top header (Samsung/Android One UI style)
        component ShadeHeader: Item {
            id: header

            required property string title
            required property string switchLabel
            required property string switchIcon
            required property string switchTarget
            required property string panelName

            Layout.fillWidth: true
            implicitHeight: 112

            CloseDragHandler {
                panelName: header.panelName
                allowSwipeUp: true
                allowSwipeDown: false
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 24
                anchors.rightMargin: 24
                anchors.topMargin: 20
                anchors.bottomMargin: 8
                spacing: 12

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    StyledText {
                        text: Time.format(Units.twelveHourClock ? "h:mm A" : "HH:mm")
                        color: Colours.palette.m3onSurface
                        font: Tokens.font.headline.large
                    }

                    StyledText {
                        text: `${Time.format("ddd, MMM d")}  •  ${header.title}`
                        color: Colours.palette.m3onSurfaceVariant
                        font: Tokens.font.label.large
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                }

                // Quick switch chip between Notifications <-> Quick Toggles
                StyledRect {
                    implicitWidth: switchRow.implicitWidth + 24
                    implicitHeight: 44
                    radius: Tokens.rounding.full
                    color: Colours.palette.m3surfaceContainerHigh

                    StateLayer {
                        radius: parent.radius
                        onClicked: root.openPanel(header.switchTarget)
                    }

                    RowLayout {
                        id: switchRow
                        anchors.centerIn: parent
                        spacing: 6

                        MaterialIcon {
                            text: header.switchIcon
                            color: Colours.palette.m3primary
                            font: Tokens.font.icon.small
                        }

                        StyledText {
                            text: header.switchLabel
                            color: Colours.palette.m3onSurface
                            font: Tokens.font.label.medium
                        }
                    }
                }
            }
        }

        // Reusable bottom swipe-up handle bar
        component BottomHandle: Item {
            id: handleItem

            required property string panelName
            property bool allowSwipeUp: true
            property bool allowSwipeDown: false
            property string hintText: "Swipe up to close"

            Layout.fillWidth: true
            implicitHeight: 88

            CloseDragHandler {
                panelName: handleItem.panelName
                allowSwipeUp: handleItem.allowSwipeUp
                allowSwipeDown: handleItem.allowSwipeDown
            }

            ColumnLayout {
                anchors.centerIn: parent
                spacing: 8

                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    text: handleItem.hintText
                    color: Qt.alpha(Colours.palette.m3onSurfaceVariant, 0.7)
                    font: Tokens.font.label.small
                }

                StyledRect {
                    Layout.alignment: Qt.AlignHCenter
                    implicitWidth: 88
                    implicitHeight: 5
                    radius: Tokens.rounding.full
                    color: Qt.alpha(Colours.palette.m3onSurfaceVariant, 0.5)
                }
            }
        }

        // =====================================================================
        // PANEL 1: FULL-SCREEN NOTIFICATIONS SHADE (slides down from top-left)
        // =====================================================================
        Item {
            id: notifShade

            x: 0
            y: -root.height * (1 - root.notifProgress)
            width: root.width
            height: root.height
            visible: root.notifProgress > 0.005
            opacity: Math.min(1, root.notifProgress * 1.5)

            StyledRect {
                anchors.fill: parent
                color: Colours.palette.m3surface
            }

            readonly property Sidebar.Props notifProps: Sidebar.Props {}

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                ShadeHeader {
                    title: "Notifications"
                    switchLabel: "Toggles"
                    switchIcon: "tune"
                    switchTarget: "toggles"
                    panelName: "notifications"
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.leftMargin: 18
                    Layout.rightMargin: 18

                    StyledRect {
                        anchors.fill: parent
                        radius: Tokens.rounding.extraLarge
                        color: Colours.tPalette.m3surfaceContainerLow

                        Loader {
                            anchors.fill: parent
                            active: notifShade.visible

                            sourceComponent: Sidebar.NotifDock {
                                props: notifShade.notifProps
                                screenState: root.screenState
                            }
                        }
                    }

                    // When there are no notifications, allow swipe-up anywhere in the empty area too
                    CloseDragHandler {
                        enabled: Notifs.list.reduce((acc, n) => n.closed ? acc : acc + 1, 0) === 0
                        panelName: "notifications"
                        allowSwipeUp: true
                        allowSwipeDown: false
                    }
                }

                BottomHandle {
                    panelName: "notifications"
                    allowSwipeUp: true
                    allowSwipeDown: false
                    hintText: "Swipe up to close"
                }
            }
        }

        // =====================================================================
        // PANEL 2: FULL-SCREEN QUICK TOGGLES SHADE (slides down from top-right)
        // =====================================================================
        Item {
            id: togglesShade

            x: 0
            y: -root.height * (1 - root.togglesProgress)
            width: root.width
            height: root.height
            visible: root.togglesProgress > 0.005
            opacity: Math.min(1, root.togglesProgress * 1.5)

            readonly property PersistentProperties recordProps: PersistentProperties {
                property bool recordingListExpanded: false
                property string recordingConfirmDelete: ""
                property string recordingMode: ""
                reloadableId: "touch-utilities"
            }

            StyledRect {
                anchors.fill: parent
                color: Colours.palette.m3surface
            }

            // Swipe up anywhere on Quick Toggles (even over toggle tiles!) to close smoothly
            CloseDragHandler {
                panelName: "toggles"
                allowSwipeUp: true
                allowSwipeDown: false
            }

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                ShadeHeader {
                    title: "Quick Toggles"
                    switchLabel: "Notifs"
                    switchIcon: "notifications"
                    switchTarget: "notifications"
                    panelName: "toggles"
                }

                // Touch-friendly scrollable body covering the full screen
                Flickable {
                    id: togglesFlick

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.leftMargin: 18
                    Layout.rightMargin: 18
                    clip: true
                    contentWidth: width
                    contentHeight: togglesContent.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    interactive: contentHeight > height

                    ColumnLayout {
                        id: togglesContent

                        width: togglesFlick.width
                        spacing: 16

                        // 2-column Material 3 Quick Toggle tiles (generous touch targets)
                        GridLayout {
                            Layout.fillWidth: true
                            columns: 2
                            columnSpacing: 12
                            rowSpacing: 12

                            TouchToggleTile {
                                icon: "wifi"
                                label: "Wi-Fi"
                                subtitle: Nmcli.wifiEnabled ? (Nmcli.active?.ssid || "On") : "Off"
                                checked: Nmcli.wifiEnabled
                                onClicked: Nmcli.toggleWifi()
                            }

                            TouchToggleTile {
                                icon: "bluetooth"
                                label: "Bluetooth"
                                subtitle: (Bluetooth.defaultAdapter?.enabled ?? false) ? "On" : "Off"
                                checked: Bluetooth.defaultAdapter?.enabled ?? false
                                onClicked: {
                                    const adapter = Bluetooth.defaultAdapter;
                                    if (adapter)
                                        adapter.enabled = !adapter.enabled;
                                }
                            }

                            TouchToggleTile {
                                icon: Audio.sourceMuted ? "mic_off" : "mic"
                                label: "Microphone"
                                subtitle: Audio.sourceMuted ? "Muted" : "Live"
                                checked: !Audio.sourceMuted
                                onClicked: {
                                    const audio = Audio.source?.audio;
                                    if (audio)
                                        audio.muted = !audio.muted;
                                }
                            }

                            TouchToggleTile {
                                icon: "notifications_off"
                                label: "Do Not Disturb"
                                subtitle: PersistentState.doNotDisturb ? "On" : "Off"
                                checked: PersistentState.doNotDisturb
                                onClicked: PersistentState.doNotDisturb = !PersistentState.doNotDisturb
                            }

                            TouchToggleTile {
                                icon: "gamepad"
                                label: "Game Mode"
                                subtitle: RuntimeState.gameMode ? "Active" : "Off"
                                checked: RuntimeState.gameMode
                                onClicked: RuntimeState.gameMode = !RuntimeState.gameMode
                            }

                            TouchToggleTile {
                                visible: GlobalConfig.utilities.vpn.selectedProvider.length > 0
                                icon: "vpn_key"
                                label: "PIA VPN"
                                subtitle: VPN.connecting ? "Connecting…" : (VPN.connected ? "Connected" : "Off")
                                checked: VPN.connected && VPN.status.state !== "needs-auth" && VPN.status.state !== "error"
                                enabled: !VPN.connecting && !VPN.disconnecting
                                onClicked: VPN.toggle()
                            }

                            TouchToggleTile {
                                icon: "flare"
                                label: "PC RGB Sync"
                                subtitle: CommandHub.pcRgbEnabled ? "Living Palette" : "OpenLinkHub"
                                checked: CommandHub.pcRgbEnabled
                                onClicked: CommandHub.togglePcRgb()
                            }

                            TouchToggleTile {
                                icon: "settings"
                                label: "Settings"
                                subtitle: "Caelestia Nexus"
                                checked: false
                                onClicked: {
                                    root.closePanels();
                                    WindowFactory.create();
                                }
                            }
                        }

                        // Touch-friendly Audio Volume card
                        StyledRect {
                            Layout.fillWidth: true
                            implicitHeight: volCol.implicitHeight + 32
                            radius: Tokens.rounding.extraLarge
                            color: Colours.tPalette.m3surfaceContainer

                            ColumnLayout {
                                id: volCol

                                anchors.fill: parent
                                anchors.margins: 16
                                spacing: 12

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 12

                                    StyledRect {
                                        implicitWidth: 48
                                        implicitHeight: 48
                                        radius: Tokens.rounding.full
                                        color: Audio.muted ? Colours.palette.m3surfaceContainerHighest : Colours.palette.m3primaryContainer

                                        StateLayer {
                                            radius: parent.radius
                                            onClicked: {
                                                if (Audio.sink?.audio)
                                                    Audio.sink.audio.muted = !Audio.sink.audio.muted;
                                            }
                                        }

                                        MaterialIcon {
                                            anchors.centerIn: parent
                                            text: Audio.muted ? "volume_off" : (Audio.volume > 0.5 ? "volume_up" : "volume_down")
                                            color: Audio.muted ? Colours.palette.m3onSurfaceVariant : Colours.palette.m3onPrimaryContainer
                                            font: Tokens.font.icon.medium
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2

                                        StyledText {
                                            text: "Volume"
                                            color: Colours.palette.m3onSurface
                                            font: Tokens.font.title.small
                                        }

                                        StyledText {
                                            Layout.fillWidth: true
                                            text: Audio.sink?.description || Audio.sink?.nickname || "Default output"
                                            color: Colours.palette.m3onSurfaceVariant
                                            font: Tokens.font.label.medium
                                            elide: Text.ElideRight
                                        }
                                    }

                                    StyledText {
                                        text: Audio.muted ? "Muted" : `${Math.round(Audio.volume * 100)}%`
                                        color: Colours.palette.m3primary
                                        font: Tokens.font.title.small
                                    }
                                }

                                StyledSlider {
                                    Layout.fillWidth: true
                                    implicitHeight: 28
                                    value: Audio.volume
                                    onInteraction: v => Audio.setVolume(v)
                                }
                            }
                        }

                        // Native Caelestia Keep Awake card
                        Loader {
                            Layout.fillWidth: true
                            active: togglesShade.visible && Config.utilities.cards.keepAwake
                            visible: active

                            sourceComponent: UtilitiesCards.IdleInhibit {}
                        }

                        // Native Caelestia Screen Recorder card
                        Loader {
                            Layout.fillWidth: true
                            active: togglesShade.visible && Config.utilities.cards.recorder
                            visible: active

                            sourceComponent: UtilitiesCards.Record {
                                props: togglesShade.recordProps
                                screenState: root.screenState
                            }
                        }

                        // Breathing room below cards
                        Item {
                            Layout.fillWidth: true
                            implicitHeight: Math.max(80, togglesFlick.height - 760)
                        }
                    }
                }

                BottomHandle {
                    panelName: "toggles"
                    allowSwipeUp: true
                    allowSwipeDown: false
                    hintText: "Swipe up to close"
                }
            }
        }

        // =====================================================================
        // PANEL 3: FULL-SCREEN POWER MENU (slides UP from bottom-middle)
        // - Shutdown / Power Off removed (physical power button is below DP-1)
        // - Animated GIF removed
        // =====================================================================
        Item {
            id: powerShade

            x: 0
            y: root.height * (1 - root.powerProgress)
            width: root.width
            height: root.height
            visible: root.powerProgress > 0.005
            opacity: Math.min(1, root.powerProgress * 1.5)

            StyledRect {
                anchors.fill: parent
                color: Colours.palette.m3surface
            }

            // Swipe UP or DOWN anywhere on the Power shade (even over buttons) to close it
            CloseDragHandler {
                panelName: "power"
                allowSwipeUp: true
                allowSwipeDown: true
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 28
                anchors.rightMargin: 28
                anchors.topMargin: 56
                anchors.bottomMargin: 20
                spacing: 0

                // Top header
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    StyledText {
                        Layout.alignment: Qt.AlignHCenter
                        text: "Session"
                        color: Colours.palette.m3onSurface
                        font: Tokens.font.headline.large
                    }

                    StyledText {
                        Layout.alignment: Qt.AlignHCenter
                        text: Time.format(Units.twelveHourClock ? "h:mm A  •  ddd, MMM d" : "HH:mm  •  ddd, MMM d")
                        color: Colours.palette.m3onSurfaceVariant
                        font: Tokens.font.body.medium
                    }
                }

                Item { Layout.fillHeight: true }

                // Centered big touch-friendly session buttons (NO Shutdown, NO GIF)
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 18

                    TouchPowerButton {
                        icon: "lock"
                        label: "Lock"
                        subtitle: "Lock current session"
                        accentContainer: Colours.palette.m3surfaceContainerHigh
                        accentOnContainer: Colours.palette.m3onSurface
                        iconBg: Colours.palette.m3primaryContainer
                        iconFg: Colours.palette.m3onPrimaryContainer
                        onClicked: {
                            root.closePanels();
                            SessionManager.lockRequested();
                        }
                    }

                    TouchPowerButton {
                        icon: Config.session.icons.logout
                        label: "Log Out"
                        subtitle: "End Hyprland session"
                        accentContainer: Colours.palette.m3surfaceContainerHigh
                        accentOnContainer: Colours.palette.m3onSurface
                        iconBg: Colours.palette.m3secondaryContainer
                        iconFg: Colours.palette.m3onSecondaryContainer
                        onClicked: root.runSessionCommand(Config.session.commands.logout)
                    }

                    TouchPowerButton {
                        icon: Config.session.icons.hibernate
                        label: "Hibernate"
                        subtitle: "Save session to disk and power down"
                        accentContainer: Colours.palette.m3surfaceContainerHigh
                        accentOnContainer: Colours.palette.m3onSurface
                        iconBg: Colours.palette.m3tertiaryContainer
                        iconFg: Colours.palette.m3onTertiaryContainer
                        onClicked: root.runSessionCommand(Config.session.commands.hibernate)
                    }

                    TouchPowerButton {
                        icon: Config.session.icons.reboot
                        label: "Reboot"
                        subtitle: "Restart computer"
                        accentContainer: Colours.palette.m3errorContainer
                        accentOnContainer: Colours.palette.m3onErrorContainer
                        iconBg: Colours.palette.m3error
                        iconFg: Colours.palette.m3onError
                        onClicked: root.runSessionCommand(Config.session.commands.reboot)
                    }
                }

                Item { Layout.fillHeight: true }

                // Cancel pill button
                StyledRect {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.bottomMargin: 12
                    implicitWidth: 164
                    implicitHeight: 54
                    radius: Tokens.rounding.full
                    color: Colours.palette.m3surfaceContainerHigh

                    StateLayer {
                        radius: parent.radius
                        onClicked: root.closePanels()
                    }

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 8

                        MaterialIcon {
                            text: "close"
                            color: Colours.palette.m3onSurface
                            font: Tokens.font.icon.small
                        }

                        StyledText {
                            text: "Cancel"
                            color: Colours.palette.m3onSurface
                            font: Tokens.font.label.large
                        }
                    }
                }

                BottomHandle {
                    panelName: "power"
                    allowSwipeUp: true
                    allowSwipeDown: true
                    hintText: "Swipe to close"
                }
            }
        }

        // Rounded outer screen corners (always matches Caelestia desktop)
        Loader {
            anchors.fill: parent
            asynchronous: true
            active: Config.border.screenRounding * root.roundingScale > 0

            sourceComponent: ScreenCorners {
                radius: Config.border.screenRounding * root.roundingScale
            }
        }

        // Escape closes any open panel
        Item {
            focus: root.activePanel !== ""
            Keys.onEscapePressed: root.closePanels()
        }

        // Reusable Material 3 Quick Toggle tile (large touch target)
        component TouchToggleTile: StyledRect {
            id: tile

            required property string icon
            required property string label
            property string subtitle: ""
            property bool checked: false

            signal clicked

            Layout.fillWidth: true
            implicitHeight: 92
            radius: checked ? Tokens.rounding.extraLarge : Tokens.rounding.large
            color: checked ? Colours.palette.m3primaryContainer : Colours.tPalette.m3surfaceContainer

            Behavior on color { CAnim {} }
            Behavior on radius { Anim {} }

            StateLayer {
                radius: parent.radius
                onClicked: tile.clicked()
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                spacing: 14

                StyledRect {
                    implicitWidth: 46
                    implicitHeight: 46
                    radius: Tokens.rounding.full
                    color: tile.checked ? Colours.palette.m3primary : Colours.palette.m3surfaceContainerHighest

                    Behavior on color { CAnim {} }

                    MaterialIcon {
                        anchors.centerIn: parent
                        text: tile.icon
                        color: tile.checked ? Colours.palette.m3onPrimary : Colours.palette.m3onSurfaceVariant
                        font: Tokens.font.icon.medium
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    StyledText {
                        Layout.fillWidth: true
                        text: tile.label
                        color: tile.checked ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurface
                        font: Tokens.font.title.small
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        visible: tile.subtitle !== ""
                        text: tile.subtitle
                        color: tile.checked
                            ? Qt.alpha(Colours.palette.m3onPrimaryContainer, 0.8)
                            : Colours.palette.m3onSurfaceVariant
                        font: Tokens.font.label.medium
                        elide: Text.ElideRight
                    }
                }
            }
        }

        // Reusable Material 3 Power/Session card button
        component TouchPowerButton: StyledRect {
            id: pbtn

            required property string icon
            required property string label
            property string subtitle: ""
            property color accentContainer: Colours.palette.m3surfaceContainerHigh
            property color accentOnContainer: Colours.palette.m3onSurface
            property color iconBg: Colours.palette.m3primaryContainer
            property color iconFg: Colours.palette.m3onPrimaryContainer

            signal clicked

            Layout.fillWidth: true
            implicitHeight: 108
            radius: Tokens.rounding.extraLarge
            color: accentContainer

            StateLayer {
                radius: parent.radius
                onClicked: pbtn.clicked()
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 24
                anchors.rightMargin: 24
                spacing: 20

                StyledRect {
                    implicitWidth: 64
                    implicitHeight: 64
                    radius: Tokens.rounding.full
                    color: pbtn.iconBg

                    MaterialIcon {
                        anchors.centerIn: parent
                        text: pbtn.icon
                        color: pbtn.iconFg
                        font: Tokens.font.icon.large
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    StyledText {
                        Layout.fillWidth: true
                        text: pbtn.label
                        color: pbtn.accentOnContainer
                        font: Tokens.font.headline.small
                    }

                    StyledText {
                        Layout.fillWidth: true
                        visible: pbtn.subtitle !== ""
                        text: pbtn.subtitle
                        color: Qt.alpha(pbtn.accentOnContainer, 0.78)
                        font: Tokens.font.body.medium
                        elide: Text.ElideRight
                    }
                }

                MaterialIcon {
                    text: "chevron_right"
                    color: Qt.alpha(pbtn.accentOnContainer, 0.6)
                    font: Tokens.font.icon.medium
                }
            }
        }
    }
}
