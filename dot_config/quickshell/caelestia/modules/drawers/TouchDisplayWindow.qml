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

        // Active shade: "", "notifications", "toggles", or "power"
        property string activePanel: ""
        property string draggingPanel: ""
        property bool isDragging: false

        // Explicit animated progress [0..1] per panel:
        // - During drag: animations stop and progress is updated directly 1:1 with finger.
        // - On release / programmatic open/close: animation starts from the EXACT current
        //   progress to target (0.0 or 1.0) — mathematically impossible to jump or flicker!
        property real notifProgress: 0
        property real togglesProgress: 0
        property real powerProgress: 0

        Anim {
            id: notifAnim
            target: root
            property: "notifProgress"
            type: Anim.StandardLarge
        }

        Anim {
            id: togglesAnim
            target: root
            property: "togglesProgress"
            type: Anim.StandardLarge
        }

        Anim {
            id: powerAnim
            target: root
            property: "powerProgress"
            type: Anim.StandardLarge
        }

        function setPanelDrag(name: string, value: real): void {
            const v = Math.max(0, Math.min(1, value));
            if (name === "notifications") {
                notifAnim.stop();
                notifProgress = v;
            } else if (name === "toggles") {
                togglesAnim.stop();
                togglesProgress = v;
            } else if (name === "power") {
                powerAnim.stop();
                powerProgress = v;
            }
        }

        function getPanelProgress(name: string): real {
            if (name === "notifications") return notifProgress;
            if (name === "toggles") return togglesProgress;
            if (name === "power") return powerProgress;
            return 0;
        }

        function animateToPanel(name: string): void {
            isDragging = false;
            draggingPanel = "";
            activePanel = name;

            notifAnim.stop();
            notifAnim.to = (name === "notifications") ? 1.0 : 0.0;
            if (Math.abs(notifProgress - notifAnim.to) > 0.001)
                notifAnim.restart();
            else
                notifProgress = notifAnim.to;

            togglesAnim.stop();
            togglesAnim.to = (name === "toggles") ? 1.0 : 0.0;
            if (Math.abs(togglesProgress - togglesAnim.to) > 0.001)
                togglesAnim.restart();
            else
                togglesProgress = togglesAnim.to;

            powerAnim.stop();
            powerAnim.to = (name === "power") ? 1.0 : 0.0;
            if (Math.abs(powerProgress - powerAnim.to) > 0.001)
                powerAnim.restart();
            else
                powerProgress = powerAnim.to;
        }

        readonly property bool anyPanelVisible: notifProgress > 0.005 || togglesProgress > 0.005 || powerProgress > 0.005
        readonly property real maxProgress: Math.max(notifProgress, togglesProgress, powerProgress)

        // Sync Caelestia's sidebar state so notification popups pause while viewing notifications on DP-1
        onActivePanelChanged: {
            if (screenState)
                screenState.sidebar = (activePanel === "notifications");
            if (activePanel === "notifications")
                Notifs.list.forEach(n => n.popup = false);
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

        // Open Nexus Settings cleanly on the main Samsung Odyssey G5 monitor (DP-3)
        function openSettingsOnMain(): void {
            closePanels();
            Hypr.dispatch('hl.dsp.focus({ monitor = "DP-3" })');
            openSettingsTimer.restart();
        }

        Timer {
            id: openSettingsTimer
            interval: 50
            repeat: false
            onTriggered: WindowFactory.create()
        }

        function closePanels(): void {
            animateToPanel("");
        }

        function openPanel(name: string): void {
            animateToPanel(name);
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
        // elevate to Overlay while any shade is open/dragging so it sits cleanly above the notch.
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
            x: 0
            y: 0
            width: root.width
            height: 96

            Region {
                x: 0
                y: Math.max(0, root.height - 96)
                width: root.width
                height: 96
            }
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

        // Standard Caelestia 10px rounded frame around DP-1
        Item {
            anchors.fill: parent
            opacity: root.surfaceColour.a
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

        // Dimmed backdrop behind sliding shades (Android / Samsung One UI style)
        // Tapping or dragging/swiping in this outside area closes the active panel!
        StyledRect {
            id: scrim
            anchors.fill: parent
            color: Colours.palette.m3scrim
            opacity: root.maxProgress * 0.58
            visible: opacity > 0.005

            CloseTouchArea {
                anchors.fill: parent
                enabled: root.activePanel !== ""
                panelName: root.activePanel
                panelTravel: root.activePanel === "notifications"
                    ? notifShade.height
                    : (root.activePanel === "toggles" ? togglesShade.height : Math.max(240, powerBar.height * 1.4))
                closeOnUp: root.activePanel === "notifications" || root.activePanel === "toggles" || root.activePanel === "power"
                closeOnDown: root.activePanel === "power"
                closeOnTap: true
            }
        }

        // =====================================================================
        // IDLE TOUCH GESTURE SENSOR (active when no shade is open)
        // - Top-left swipe/drag down    -> Notifications (slides down from top)
        // - Top-right swipe/drag down   -> Quick Toggles (slides down from top)
        // - Bottom-middle swipe/drag up -> Power Bar (pops up from bottom)
        // - Left / Right swipe          -> Switch DP-1 workspaces (10 <-> 11)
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

                if (mode === "" && Math.hypot(dx, dy) > 14) {
                    if (Math.abs(dy) >= Math.abs(dx) * 1.1) {
                        if (dy > 0 && startY <= 220) {
                            mode = "open_top";
                            root.draggingPanel = (startX < root.width * 0.5) ? "notifications" : "toggles";
                            root.isDragging = true;
                            root.setPanelDrag(root.draggingPanel, 0);
                        } else if (dy < 0 && startY >= root.height - 240 && startX >= root.width * 0.12 && startX <= root.width * 0.88) {
                            mode = "open_bottom";
                            root.draggingPanel = "power";
                            root.isDragging = true;
                            root.setPanelDrag("power", 0);
                        } else {
                            mode = "ignore";
                        }
                    } else if (Math.abs(dx) >= Math.abs(dy) * 1.1) {
                        mode = "workspace";
                    }
                }

                if (mode === "open_top") {
                    const denom = Math.max(300, root.draggingPanel === "notifications" ? notifShade.height : togglesShade.height);
                    root.setPanelDrag(root.draggingPanel, dy / denom);
                } else if (mode === "open_bottom") {
                    const denom = Math.max(180, powerBar.height);
                    root.setPanelDrag("power", -dy / denom);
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
                        const prog = root.getPanelProgress(target);
                        if (prog > 0.22 || dy > 70 || velY > 0.35)
                            root.animateToPanel(target);
                        else
                            root.animateToPanel("");
                    } else if (mode === "open_bottom") {
                        const prog = root.getPanelProgress("power");
                        if (prog > 0.28 || -dy > 55 || velY < -0.30)
                            root.animateToPanel("power");
                        else
                            root.animateToPanel("");
                    } else if (mode === "workspace") {
                        if (dx < -55)
                            root.switchWorkspace(1);
                        else if (dx > 55)
                            root.switchWorkspace(-1);
                    }
                } else if (root.isDragging) {
                    root.animateToPanel("");
                }
                activeId = -1;
                mode = "";
            }

            onCanceled: {
                if (root.isDragging)
                    root.animateToPanel("");
                activeId = -1;
                mode = "";
            }
        }

        // =====================================================================
        // ROCK-SOLID MultiPointTouchArea CLOSE / DRAG CONTROLLER
        // Uses root-level scene coordinates so moving the panel while dragging
        // tracks your finger 1:1 with zero jitter or feedback loops!
        // =====================================================================
        component CloseTouchArea: MultiPointTouchArea {
            id: closeArea

            required property string panelName
            property real panelTravel: 700
            property bool closeOnUp: true
            property bool closeOnDown: false
            property bool closeOnTap: false

            mouseEnabled: true
            minimumTouchPoints: 1
            maximumTouchPoints: 1

            property int activeId: -1
            property real startSceneX: 0
            property real startSceneY: 0
            property real lastSceneY: 0
            property double lastTime: 0
            property real velY: 0
            property bool moved: false
            property bool dragging: false
            property int swipeDir: 0 // -1 = up, +1 = down

            function toScene(p): point {
                return closeArea.mapToItem(root.contentItem, p.x, p.y);
            }

            onPressed: points => {
                if (points.length === 0 || closeArea.panelName === "") return;
                const p = points[0];
                const sp = toScene(p);
                activeId = p.pointId;
                startSceneX = sp.x;
                startSceneY = sp.y;
                lastSceneY = sp.y;
                lastTime = Date.now();
                velY = 0;
                moved = false;
                dragging = false;
                swipeDir = 0;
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

                const sp = toScene(p);
                const now = Date.now();
                const dt = Math.max(1, now - lastTime);
                velY = (sp.y - lastSceneY) / dt; // px/ms
                lastSceneY = sp.y;
                lastTime = now;

                const dx = sp.x - startSceneX;
                const dy = sp.y - startSceneY;
                if (Math.hypot(dx, dy) > 12)
                    moved = true;

                if (!dragging && Math.abs(dy) > 12 && Math.abs(dy) >= Math.abs(dx) * 0.9) {
                    if (dy < 0 && closeArea.closeOnUp) {
                        dragging = true;
                        swipeDir = -1;
                        root.draggingPanel = closeArea.panelName;
                        root.isDragging = true;
                    } else if (dy > 0 && closeArea.closeOnDown) {
                        dragging = true;
                        swipeDir = 1;
                        root.draggingPanel = closeArea.panelName;
                        root.isDragging = true;
                    }
                }

                if (dragging) {
                    const travel = swipeDir === -1 ? -dy : dy;
                    const denom = Math.max(180, closeArea.panelTravel);
                    root.setPanelDrag(closeArea.panelName, 1.0 - travel / denom);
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

                if (dragging) {
                    const sp = p ? toScene(p) : Qt.point(startSceneX, lastSceneY);
                    const dy = sp.y - startSceneY;
                    const travel = swipeDir === -1 ? -dy : dy;
                    const fast = swipeDir === -1 ? (velY < -0.32) : (velY > 0.32);
                    const prog = root.getPanelProgress(closeArea.panelName);
                    if (prog < 0.78 || travel > 65 || fast)
                        root.animateToPanel("");
                    else
                        root.animateToPanel(closeArea.panelName);
                } else if (!moved && closeArea.closeOnTap) {
                    root.closePanels();
                }

                activeId = -1;
                moved = false;
                dragging = false;
                swipeDir = 0;
            }

            onCanceled: {
                if (dragging)
                    root.animateToPanel(root.activePanel);
                activeId = -1;
                moved = false;
                dragging = false;
                swipeDir = 0;
            }
        }

        // Reusable Samsung / Android One UI top shade header
        component ShadeHeader: Item {
            id: header

            required property string title
            required property string switchLabel
            required property string switchIcon
            required property string switchTarget
            required property string panelName
            required property real panelTravel

            Layout.fillWidth: true
            implicitHeight: 102

            CloseTouchArea {
                anchors.fill: parent
                panelName: header.panelName
                panelTravel: header.panelTravel
                closeOnUp: true
                closeOnDown: false
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 24
                anchors.rightMargin: 24
                anchors.topMargin: 20
                anchors.bottomMargin: 6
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

        // Reusable bottom drag handle pill attached to top shades
        component ShadeDragHandle: Item {
            id: handleItem

            required property string panelName
            required property real panelTravel

            Layout.fillWidth: true
            implicitHeight: 56

            CloseTouchArea {
                anchors.fill: parent
                panelName: handleItem.panelName
                panelTravel: handleItem.panelTravel
                closeOnUp: true
                closeOnDown: false
            }

            StyledRect {
                anchors.centerIn: parent
                implicitWidth: 80
                implicitHeight: 5
                radius: Tokens.rounding.full
                color: Qt.alpha(Colours.palette.m3onSurfaceVariant, 0.55)
            }
        }

        // =====================================================================
        // PANEL 1: NOTIFICATIONS SHADE (Samsung/Android style from top-left)
        // - Does NOT force full screen; leaves dimmed swipe/tap-to-close zone below
        // - Removes cut-off art illustration for a crisp Material 3 empty state
        // - Supports live finger drag-up OR swipe-up OR tap outside to close
        // =====================================================================
        Item {
            id: notifShade

            readonly property Sidebar.Props notifProps: Sidebar.Props {}
            readonly property int notifCount: Notifs.list.reduce((acc, n) => n.closed ? acc : acc + 1, 0)

            x: 0
            width: root.width
            height: Math.round(root.height * 0.68)
            y: -height * (1 - root.notifProgress)
            visible: root.notifProgress > 0.005

            Timer {
                id: clearNotifsTimer
                repeat: true
                triggeredOnStart: true
                interval: Math.max(15, Math.min(80, 69.8 - 12.3 * Math.log(Math.max(1, Notifs.notClosed.length))))
                onTriggered: {
                    const first = Notifs.notClosed[0];
                    if (!first) {
                        stop();
                        return;
                    }
                    const appName = first.appName;
                    let cleared = 0;
                    for (const n of Notifs.notClosed.filter(n => n.appName === appName)) {
                        n.close();
                        cleared++;
                        if (cleared > 30) {
                            interval = 5;
                            return;
                        }
                    }
                }
            }

            // Rounded top-anchored shade card (flat top fused to bezel, rounded bottom corners)
            StyledRect {
                anchors.fill: parent
                color: Colours.palette.m3surface
                topLeftRadius: 0
                topRightRadius: 0
                bottomLeftRadius: 32
                bottomRightRadius: 32

                layer.enabled: true
                layer.effect: MultiEffect {
                    shadowEnabled: true
                    blurMax: 24
                    shadowVerticalOffset: 8
                    shadowColor: Qt.alpha(Colours.palette.m3shadow, 0.55)
                }
            }

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                ShadeHeader {
                    title: notifShade.notifCount > 0 ? `${notifShade.notifCount} Notifications` : "Notifications"
                    switchLabel: "Toggles"
                    switchIcon: "tune"
                    switchTarget: "toggles"
                    panelName: "notifications"
                    panelTravel: notifShade.height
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
                        clip: true

                        // Clean Material 3 empty state (no cut-off art!)
                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 16
                            visible: notifShade.notifCount === 0

                            StyledRect {
                                Layout.alignment: Qt.AlignHCenter
                                implicitWidth: 84
                                implicitHeight: 84
                                radius: Tokens.rounding.full
                                color: Colours.palette.m3surfaceContainerHigh

                                MaterialIcon {
                                    anchors.centerIn: parent
                                    text: "notifications_none"
                                    color: Colours.palette.m3primary
                                    font: Tokens.font.icon.large
                                }
                            }

                            StyledText {
                                Layout.alignment: Qt.AlignHCenter
                                text: Tr.tr("All up to date!")
                                color: Colours.palette.m3onSurface
                                font: Tokens.font.headline.small
                            }

                            StyledText {
                                Layout.alignment: Qt.AlignHCenter
                                text: "No new notifications"
                                color: Colours.palette.m3onSurfaceVariant
                                font: Tokens.font.body.medium
                            }
                        }

                        // Native Caelestia notifications list
                        StyledFlickable {
                            id: notifFlick

                            anchors.fill: parent
                            anchors.margins: Tokens.padding.medium
                            visible: notifShade.notifCount > 0

                            flickableDirection: Flickable.VerticalFlick
                            contentWidth: width
                            contentHeight: notifListLoader.item ? notifListLoader.item.implicitHeight : 0

                            StyledScrollBar.vertical: StyledScrollBar {
                                flickable: notifFlick
                            }

                            Loader {
                                id: notifListLoader
                                width: notifFlick.width
                                active: notifShade.visible && notifShade.notifCount > 0

                                sourceComponent: Sidebar.NotifDockList {
                                    props: notifShade.notifProps
                                    screenState: root.screenState
                                    container: notifFlick
                                }
                            }
                        }

                        // Clear-all FAB when notifications are present
                        IconButton {
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: Tokens.padding.medium
                            visible: notifShade.notifCount > 0
                            icon: "clear_all"
                            font: Tokens.font.icon.large
                            onClicked: clearNotifsTimer.start()
                        }

                        // When empty, dragging/swiping up anywhere inside the card closes it smoothly!
                        CloseTouchArea {
                            anchors.fill: parent
                            enabled: notifShade.notifCount === 0
                            panelName: "notifications"
                            panelTravel: notifShade.height
                            closeOnUp: true
                            closeOnDown: false
                        }
                    }
                }

                ShadeDragHandle {
                    panelName: "notifications"
                    panelTravel: notifShade.height
                }
            }
        }

        // =====================================================================
        // PANEL 2: QUICK TOGGLES SHADE (Samsung/Android style from top-right)
        // - Sizes cleanly to its content, leaving dimmed drag/tap-to-close zone below
        // - Supports live finger drag-up OR swipe-up OR tap outside to close
        // - Settings opens on Samsung main monitor (DP-3) by default
        // =====================================================================
        Item {
            id: togglesShade

            readonly property PersistentProperties recordProps: PersistentProperties {
                property bool recordingListExpanded: false
                property string recordingConfirmDelete: ""
                property string recordingMode: ""
                reloadableId: "touch-utilities"
            }

            readonly property real maxH: Math.round(root.height * 0.78)
            readonly property real naturalH: togglesHeader.implicitHeight + togglesContent.implicitHeight + togglesHandle.implicitHeight + 8

            x: 0
            width: root.width
            height: Math.min(maxH, Math.max(460, naturalH))
            y: -height * (1 - root.togglesProgress)
            visible: root.togglesProgress > 0.005

            StyledRect {
                anchors.fill: parent
                color: Colours.palette.m3surface
                topLeftRadius: 0
                topRightRadius: 0
                bottomLeftRadius: 32
                bottomRightRadius: 32

                layer.enabled: true
                layer.effect: MultiEffect {
                    shadowEnabled: true
                    blurMax: 24
                    shadowVerticalOffset: 8
                    shadowColor: Qt.alpha(Colours.palette.m3shadow, 0.55)
                }
            }

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                ShadeHeader {
                    id: togglesHeader
                    title: "Quick Toggles"
                    switchLabel: "Notifs"
                    switchIcon: "notifications"
                    switchTarget: "notifications"
                    panelName: "toggles"
                    panelTravel: togglesShade.height
                }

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
                        spacing: 14

                        // 2-column Material 3 Quick Toggle tiles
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
                                onClicked: root.openSettingsOnMain()
                            }
                        }

                        // Touch-friendly Audio Volume card
                        StyledRect {
                            Layout.fillWidth: true
                            implicitHeight: volCol.implicitHeight + 28
                            radius: Tokens.rounding.extraLarge
                            color: Colours.tPalette.m3surfaceContainer

                            ColumnLayout {
                                id: volCol

                                anchors.fill: parent
                                anchors.margins: 14
                                spacing: 10

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 12

                                    StyledRect {
                                        implicitWidth: 44
                                        implicitHeight: 44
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
                    }
                }

                ShadeDragHandle {
                    id: togglesHandle
                    panelName: "toggles"
                    panelTravel: togglesShade.height
                }
            }
        }

        // =====================================================================
        // PANEL 3: BOTTOM POWER BAR (pops up from bottom-middle, Caelestia bar style)
        // - Shutdown / Power Off removed (physical button is directly below DP-1)
        // - Animated GIF removed
        // - Drag down, swipe up/down outside, or tap outside to close
        // =====================================================================
        Item {
            id: powerBar

            width: Math.min(root.width - 28, powerBarRow.implicitWidth + 40)
            height: powerBarCol.implicitHeight + 28
            x: (root.width - width) / 2
            y: root.height - height * root.powerProgress
            visible: root.powerProgress > 0.005

            StyledRect {
                anchors.fill: parent
                color: Colours.palette.m3surface
                topLeftRadius: 32
                topRightRadius: 32
                bottomLeftRadius: 0
                bottomRightRadius: 0

                layer.enabled: true
                layer.effect: MultiEffect {
                    shadowEnabled: true
                    blurMax: 24
                    shadowVerticalOffset: -6
                    shadowColor: Qt.alpha(Colours.palette.m3shadow, 0.55)
                }
            }

            ColumnLayout {
                id: powerBarCol

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.topMargin: 10
                anchors.leftMargin: 20
                anchors.rightMargin: 20
                spacing: 12

                // Top drag handle bar (drag down to tuck bar back into bottom edge)
                Item {
                    Layout.fillWidth: true
                    implicitHeight: 24

                    CloseTouchArea {
                        anchors.fill: parent
                        panelName: "power"
                        panelTravel: Math.max(180, powerBar.height)
                        closeOnUp: false
                        closeOnDown: true
                    }

                    StyledRect {
                        anchors.centerIn: parent
                        implicitWidth: 64
                        implicitHeight: 5
                        radius: Tokens.rounding.full
                        color: Qt.alpha(Colours.palette.m3onSurfaceVariant, 0.5)
                    }
                }

                // Compact Caelestia-style session button row (NO Shutdown, NO GIF)
                RowLayout {
                    id: powerBarRow

                    Layout.alignment: Qt.AlignHCenter
                    spacing: 14

                    PowerBarButton {
                        icon: "lock"
                        label: "Lock"
                        bgColour: Colours.tPalette.m3surfaceContainer
                        fgColour: Colours.palette.m3onSurface
                        onClicked: {
                            root.closePanels();
                            SessionManager.lockRequested();
                        }
                    }

                    PowerBarButton {
                        icon: Config.session.icons.logout
                        label: "Logout"
                        bgColour: Colours.tPalette.m3surfaceContainer
                        fgColour: Colours.palette.m3onSurface
                        onClicked: root.runSessionCommand(Config.session.commands.logout)
                    }

                    PowerBarButton {
                        icon: Config.session.icons.hibernate
                        label: "Hibernate"
                        bgColour: Colours.tPalette.m3surfaceContainer
                        fgColour: Colours.palette.m3onSurface
                        onClicked: root.runSessionCommand(Config.session.commands.hibernate)
                    }

                    PowerBarButton {
                        icon: Config.session.icons.reboot
                        label: "Reboot"
                        bgColour: Colours.palette.m3errorContainer
                        fgColour: Colours.palette.m3onErrorContainer
                        onClicked: root.runSessionCommand(Config.session.commands.reboot)
                    }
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
            implicitHeight: 84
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
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                spacing: 12

                StyledRect {
                    implicitWidth: 44
                    implicitHeight: 44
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

        // Reusable compact Caelestia-style bottom Power Bar button
        component PowerBarButton: ColumnLayout {
            id: pbtn

            required property string icon
            required property string label
            property color bgColour: Colours.tPalette.m3surfaceContainer
            property color fgColour: Colours.palette.m3onSurface

            signal clicked

            spacing: 8

            StyledRect {
                Layout.alignment: Qt.AlignHCenter
                implicitWidth: 88
                implicitHeight: 88
                radius: Tokens.rounding.extraLarge
                color: pbtn.bgColour

                StateLayer {
                    radius: parent.radius
                    onClicked: pbtn.clicked()
                }

                MaterialIcon {
                    anchors.centerIn: parent
                    text: pbtn.icon
                    color: pbtn.fgColour
                    font: Tokens.font.icon.builders.large.scale(1.25).build()
                }
            }

            StyledText {
                Layout.alignment: Qt.AlignHCenter
                text: pbtn.label
                color: Colours.palette.m3onSurfaceVariant
                font: Tokens.font.label.medium
            }
        }
    }
}
