import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.LocalStorage as Sql
import QtMultimedia

Item {
    id: root

    width: Screen.width
    height: Screen.height
    focus: isPrimaryMonitor

    // Config & dynamic state paths
    readonly property string stateDir: (typeof config !== "undefined" && config.StateDir) ? config.StateDir : "/var/lib/caelestia-sddm"
    readonly property string primaryConnector: (typeof config !== "undefined" && config.PrimaryConnector) ? config.PrimaryConnector : "DP-3"
    readonly property int primaryW: (typeof config !== "undefined" && parseInt(config.PrimaryWidth)) ? parseInt(config.PrimaryWidth) : 2560
    readonly property int primaryH: (typeof config !== "undefined" && parseInt(config.PrimaryHeight)) ? parseInt(config.PrimaryHeight) : 1440
    readonly property bool twelveHour: (typeof config !== "undefined" && String(config.TwelveHourClock).toLowerCase() === "true")
    readonly property string uiFont: (typeof config !== "undefined" && config.FontFamily) ? config.FontFamily : "Rubik"
    readonly property string iconFont: (typeof config !== "undefined" && config.IconFont) ? config.IconFont : "Material Symbols Rounded"
    readonly property string monoFont: (typeof config !== "undefined" && config.MonoFont) ? config.MonoFont : "JetBrainsMono Nerd Font"

    // Strict single-primary monitor detection using SDDM's C++ ScreenModel (NameRole = Qt.UserRole + 1):
    // - Unlike QtQuick's `Screen.name` (which can report QGuiApplication::primaryScreen() before show()),
    //   `screenModel` is bound directly to this view's QScreen* in C++ from microsecond zero.
    // - Checking `Qt.application.screens` instantaneously detects whether `primaryConnector` (e.g. eDP-1 / DP-3)
    //   is actually present, preventing secondary screens (like HDMI-A-1 on camael) from ever showing login UI
    //   while still allowing instant takeover when camael boots in external-only mode.
    readonly property string viewScreenName: {
        if (typeof screenModel !== "undefined" && screenModel && screenModel.rowCount() > 0) {
            var n = screenModel.data(screenModel.index(0, 0), Qt.UserRole + 1);
            if (n && String(n).length > 0) return String(n);
        }
        return (Screen.name && Screen.name.length > 0) ? Screen.name : "";
    }
    readonly property bool primaryConnectorPresent: {
        if (typeof Qt !== "undefined" && Qt.application && Qt.application.screens) {
            for (var i = 0; i < Qt.application.screens.length; i++) {
                if (Qt.application.screens[i].name === primaryConnector)
                    return true;
            }
        }
        return viewScreenName === primaryConnector;
    }
    readonly property bool isTargetPrimary: (viewScreenName.length > 0)
        ? (viewScreenName === primaryConnector)
        : (width === primaryW && height === primaryH)
    readonly property bool isTestWindow: (typeof sddm === "undefined") || (width === 800 && height === 800)
    readonly property bool isExternalOnlyFallback: !primaryConnectorPresent && (typeof primaryScreen !== "undefined" && primaryScreen === true)
    property bool fallbackPrimary: false
    readonly property bool isPrimaryMonitor: isTargetPrimary || isExternalOnlyFallback || isTestWindow || fallbackPrimary

    onIsTargetPrimaryChanged: {
        if (isTargetPrimary) {
            markPrimaryAlive();
            root.forceActiveFocus();
        }
    }

    // Dynamic Caelestia Material 3 palette loaded natively via QML Loader
    // (avoids Qt6's XMLHttpRequest file:// restriction in both SDDM and --test-mode)
    Loader {
        id: paletteLoader
        source: "file://" + root.stateDir + "/Colors.qml"
    }

    // Dynamic wallpaper media manifest written by sync-sddm.sh ("video" | "image" | "solid")
    Loader {
        id: mediaLoader
        source: "file://" + root.stateDir + "/Media.qml"
    }

    readonly property string sddmMediaType: (mediaLoader.item && mediaLoader.item.mediaType) ? mediaLoader.item.mediaType : "image"
    readonly property string sddmVideoFile: (mediaLoader.item && mediaLoader.item.videoFile) ? mediaLoader.item.videoFile : ""
    readonly property string sddmImageFile: (mediaLoader.item && mediaLoader.item.imageFile !== undefined) ? mediaLoader.item.imageFile : "wallpaper"
    readonly property bool videoPlaying: videoBgLoader.item ? videoBgLoader.item.videoReady : false
    readonly property bool imageReady: wallpaperImage.status === Image.Ready
    readonly property bool useSolidFallback: root.sddmMediaType === "solid" || (!root.videoPlaying && !root.imageReady)

    readonly property color cSurface: (paletteLoader.item && paletteLoader.item.m3surface) ? paletteLoader.item.m3surface : "#131317"
    readonly property color cSurfaceContainer: (paletteLoader.item && paletteLoader.item.m3surfaceContainer) ? paletteLoader.item.m3surfaceContainer : "#201f23"
    readonly property color cSurfaceContainerHigh: (paletteLoader.item && paletteLoader.item.m3surfaceContainerHigh) ? paletteLoader.item.m3surfaceContainerHigh : "#2a292e"
    readonly property color cSurfaceContainerHighest: (paletteLoader.item && paletteLoader.item.m3surfaceContainerHighest) ? paletteLoader.item.m3surfaceContainerHighest : "#353438"
    readonly property color cOnSurface: (paletteLoader.item && paletteLoader.item.m3onSurface) ? paletteLoader.item.m3onSurface : "#e5e1e7"
    readonly property color cOnSurfaceVariant: (paletteLoader.item && paletteLoader.item.m3onSurfaceVariant) ? paletteLoader.item.m3onSurfaceVariant : "#c8c5d1"
    readonly property color cPrimary: (paletteLoader.item && paletteLoader.item.m3primary) ? paletteLoader.item.m3primary : "#c2c1ff"
    readonly property color cOnPrimary: (paletteLoader.item && paletteLoader.item.m3onPrimary) ? paletteLoader.item.m3onPrimary : "#2a2a60"
    readonly property color cPrimaryContainer: (paletteLoader.item && paletteLoader.item.m3primaryContainer) ? paletteLoader.item.m3primaryContainer : "#414178"
    readonly property color cOnPrimaryContainer: (paletteLoader.item && paletteLoader.item.m3onPrimaryContainer) ? paletteLoader.item.m3onPrimaryContainer : "#e2dfff"
    readonly property color cSecondary: (paletteLoader.item && paletteLoader.item.m3secondary) ? paletteLoader.item.m3secondary : "#c6c4e0"
    readonly property color cOnSecondary: (paletteLoader.item && paletteLoader.item.m3onSecondary) ? paletteLoader.item.m3onSecondary : "#2e2e44"
    readonly property color cSecondaryContainer: (paletteLoader.item && paletteLoader.item.m3secondaryContainer) ? paletteLoader.item.m3secondaryContainer : "#45455c"
    readonly property color cTertiary: (paletteLoader.item && paletteLoader.item.m3tertiary) ? paletteLoader.item.m3tertiary : "#f5b2e0"
    readonly property color cOutline: (paletteLoader.item && paletteLoader.item.m3outline) ? paletteLoader.item.m3outline : "#918f9a"
    readonly property color cOutlineVariant: (paletteLoader.item && paletteLoader.item.m3outlineVariant) ? paletteLoader.item.m3outlineVariant : "#47464f"
    readonly property color cError: (paletteLoader.item && paletteLoader.item.m3error) ? paletteLoader.item.m3error : "#ffb4ab"
    readonly property color cOnError: (paletteLoader.item && paletteLoader.item.m3onError) ? paletteLoader.item.m3onError : "#690005"
    readonly property color cShadow: (paletteLoader.item && paletteLoader.item.m3shadow) ? paletteLoader.item.m3shadow : "#000000"
    readonly property string schemeMode: (paletteLoader.item && paletteLoader.item.m3mode) ? paletteLoader.item.m3mode : "dark"

    // Vibrant dynamic solid fill for secondary monitors: derived from the wallpaper's Material 3
    // primaryContainer hue with a saturation boost so each wallpaper yields a distinct, rich color
    // without being blinding in dark mode.
    readonly property color cSecondaryBg: {
        var base = root.cPrimaryContainer;
        if (base.hslHue < 0) return base;
        var sat = Math.min(0.75, base.hslSaturation * 1.45);
        var light = root.schemeMode === "light"
            ? Math.min(0.84, Math.max(0.70, base.hslLightness))
            : Math.min(0.40, Math.max(0.28, base.hslLightness));
        return Qt.hsla(base.hslHue, sat, light, 1.0);
    }

    property bool unlocked: false
    property bool showPassword: false
    property bool loginFailed: false
    property bool loggingIn: false
    property string statusText: ""
    property bool sessionMenuOpen: false

    property int currentUserIndex: (typeof userModel !== "undefined" && userModel.lastIndex >= 0) ? userModel.lastIndex : 0
    property string currentUsername: {
        if (typeof userModel !== "undefined") {
            if (userModel.lastUser && userModel.lastUser.length > 0) return userModel.lastUser;
            if (userModel.count > 0) return userModel.data(userModel.index(currentUserIndex, 0), Qt.UserRole + 1) || "xoviax";
        }
        return "xoviax";
    }
    property string currentUserIcon: {
        if (typeof userModel !== "undefined" && userModel.count > 0) {
            var icon = userModel.data(userModel.index(currentUserIndex, 0), Qt.UserRole + 4);
            if (icon && String(icon).length > 0) return String(icon);
        }
        return "";
    }
    property int currentSessionIndex: (typeof sessionModel !== "undefined" && sessionModel.lastIndex >= 0) ? sessionModel.lastIndex : 0
    property string currentSessionName: {
        if (typeof sessionModel !== "undefined" && sessionModel.count > 0) {
            var idx = sessionModel.index(currentSessionIndex, 0);
            var name = sessionModel.data(idx, Qt.DisplayRole);
            if (!name) name = sessionModel.data(idx, Qt.UserRole + 2);
            if (name) return String(name);
        }
        return "Hyprland";
    }

    // Live clock state
    property string hourText: Qt.formatDateTime(new Date(), twelveHour ? "hh" : "HH")
    property string minuteText: Qt.formatDateTime(new Date(), "mm")
    property string amPmText: Qt.formatDateTime(new Date(), "AP")
    property string dateText: Qt.formatDateTime(new Date(), "dddd • d MMM").toUpperCase()

    Timer {
        interval: 1000
        running: true
        repeat: true
        onTriggered: {
            var now = new Date();
            root.hourText = Qt.formatDateTime(now, root.twelveHour ? "hh" : "HH");
            root.minuteText = Qt.formatDateTime(now, "mm");
            root.amPmText = Qt.formatDateTime(now, "AP");
            root.dateText = Qt.formatDateTime(now, "dddd • d MMM").toUpperCase();
        }
    }

    // Cross-monitor unlock state sync (so blurring & unlocking stay synchronized across all 4 displays)
    function getDb() {
        return Sql.LocalStorage.openDatabaseSync("CaelestiaSDDM", "1.0", "Multi-monitor state", 10000);
    }

    function markPrimaryAlive() {
        try {
            getDb().transaction(function(tx) {
                tx.executeSql("CREATE TABLE IF NOT EXISTS State(key TEXT UNIQUE, value TEXT)");
                tx.executeSql("INSERT OR REPLACE INTO State VALUES('primary_alive', ?)", [String(Date.now())]);
            });
        } catch (e) {}
    }

    function initDb() {
        try {
            getDb().transaction(function(tx) {
                tx.executeSql("CREATE TABLE IF NOT EXISTS State(key TEXT UNIQUE, value TEXT)");
                tx.executeSql("INSERT OR REPLACE INTO State VALUES('unlocked', '0')");
                if (root.isTargetPrimary) {
                    tx.executeSql("INSERT OR REPLACE INTO State VALUES('primary_alive', ?)", [String(Date.now())]);
                }
            });
        } catch (e) {}
    }

    function primaryWasSeenRecently() {
        try {
            let seen = false;
            getDb().transaction(function(tx) {
                const res = tx.executeSql("SELECT value FROM State WHERE key = 'primary_alive'");
                if (res.rows.length > 0) {
                    const ts = Number(res.rows.item(0).value);
                    if (!isNaN(ts) && (Date.now() - ts) < 10000) {
                        seen = true;
                    }
                }
            });
            return seen;
        } catch (e) {
            return false;
        }
    }

    Timer {
        id: fallbackPrimaryTimer
        interval: 800
        running: !root.isTargetPrimary && !root.primaryConnectorPresent && !root.isExternalOnlyFallback && !root.isTestWindow
        repeat: false
        onTriggered: {
            if (!root.primaryConnectorPresent && !root.primaryWasSeenRecently()) {
                root.fallbackPrimary = true;
                root.markPrimaryAlive();
                root.forceActiveFocus();
            }
        }
    }

    function syncSetUnlocked(val) {
        try {
            getDb().transaction(function(tx) {
                tx.executeSql("INSERT OR REPLACE INTO State VALUES('unlocked', ?)", [val ? "1" : "0"]);
            });
        } catch (e) {}
    }

    function syncGetUnlocked() {
        try {
            var resVal = false;
            getDb().transaction(function(tx) {
                var res = tx.executeSql("SELECT value FROM State WHERE key = 'unlocked'");
                if (res.rows.length > 0) resVal = (res.rows.item(0).value === "1");
            });
            return resVal;
        } catch (e) {
            return unlocked;
        }
    }

    Timer {
        interval: 120
        running: true
        repeat: true
        onTriggered: {
            var remote = root.syncGetUnlocked();
            if (remote !== root.unlocked) {
                root.unlocked = remote;
                if (remote && root.isPrimaryMonitor) {
                    focusTimer.restart();
                } else if (!remote && root.isPrimaryMonitor) {
                    passwordInput.text = "";
                    root.sessionMenuOpen = false;
                    root.forceActiveFocus();
                }
            }
        }
    }

    Timer {
        id: focusTimer
        interval: 60
        repeat: false
        onTriggered: {
            if (root.isPrimaryMonitor && root.unlocked) {
                passwordInput.forceActiveFocus();
            }
        }
    }

    function unlockScreen(initialChar) {
        if (!unlocked) {
            unlocked = true;
            syncSetUnlocked(true);
            loginFailed = false;
            statusText = "";
            if (isPrimaryMonitor) {
                if (initialChar && initialChar.length > 0) {
                    passwordInput.text = initialChar;
                    passwordInput.cursorPosition = initialChar.length;
                }
                focusTimer.restart();
            }
        }
    }

    function lockScreen() {
        if (unlocked) {
            unlocked = false;
            sessionMenuOpen = false;
            loginFailed = false;
            statusText = "";
            syncSetUnlocked(false);
            if (isPrimaryMonitor) {
                passwordInput.text = "";
                root.forceActiveFocus();
            }
        }
    }

    function doLogin() {
        if (loggingIn || passwordInput.text.length === 0) return;
        loggingIn = true;
        loginFailed = false;
        statusText = "Authenticating...";
        if (typeof sddm !== "undefined") {
            sddm.login(currentUsername, passwordInput.text, currentSessionIndex);
        } else {
            // Test mode simulation
            testLoginTimer.restart();
        }
    }

    Timer {
        id: testLoginTimer
        interval: 700
        onTriggered: {
            root.loggingIn = false;
            root.loginFailed = true;
            root.statusText = "Test mode — login simulated";
            shakeAnim.restart();
            passwordInput.text = "";
            passwordInput.forceActiveFocus();
        }
    }

    Connections {
        target: typeof sddm !== "undefined" ? sddm : null
        function onLoginFailed() {
            root.loggingIn = false;
            root.loginFailed = true;
            root.statusText = "Incorrect password";
            passwordInput.text = "";
            shakeAnim.restart();
            if (root.isPrimaryMonitor) {
                passwordInput.forceActiveFocus();
            }
        }
        function onLoginSucceeded() {
            root.loggingIn = false;
            root.statusText = "";
        }
    }

    Component.onCompleted: {
        initDb();
        if (isPrimaryMonitor) {
            root.forceActiveFocus();
        }
    }

    // Any keypress on ANY screen triggers Step 1 -> Step 2 (and forwards typed chars to password!)
    Keys.onPressed: function(event) {
        if (!unlocked) {
            if (event.key === Qt.Key_Shift || event.key === Qt.Key_Control ||
                event.key === Qt.Key_Alt || event.key === Qt.Key_Meta ||
                event.key === Qt.Key_CapsLock || event.key === Qt.Key_NumLock) {
                return;
            }
            if (event.key === Qt.Key_Space || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                unlockScreen("");
            } else if (event.text && event.text.length > 0 && event.key !== Qt.Key_Escape && event.key !== Qt.Key_Tab) {
                unlockScreen(event.text);
            } else {
                unlockScreen("");
            }
            event.accepted = true;
        } else if (event.key === Qt.Key_Escape) {
            if (sessionMenuOpen) {
                sessionMenuOpen = false;
            } else {
                lockScreen();
            }
            event.accepted = true;
        }
    }

    // ==========================
    // 1. BACKGROUND + BLUR LAYER
    // ==========================
    // Main display gets the dynamic wallpaper/video (or vibrant cSecondaryBg solid fill fallback);
    // secondary displays get a rich, colorful solid fill derived from the wallpaper's primary hue
    Rectangle {
        anchors.fill: parent
        color: (root.isPrimaryMonitor && !root.useSolidFallback) ? root.cSurface : root.cSecondaryBg
    }

    Item {
        id: wallpaperLayer
        anchors.fill: parent
        visible: root.isPrimaryMonitor && root.sddmMediaType !== "solid"

        Image {
            id: wallpaperImage
            anchors.fill: parent
            source: (root.isPrimaryMonitor && root.sddmMediaType !== "solid" && root.sddmImageFile.length > 0)
                ? ("file://" + root.stateDir + "/" + root.sddmImageFile)
                : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            smooth: true
            visible: status === Image.Ready
        }

        Loader {
            id: videoBgLoader
            anchors.fill: parent
            active: root.isPrimaryMonitor && root.sddmMediaType === "video" && root.sddmVideoFile.length > 0
            sourceComponent: Item {
                id: videoContainer
                anchors.fill: parent

                readonly property bool videoReady: player.hasVideo
                    && player.error === MediaPlayer.NoError
                    && player.playbackState === MediaPlayer.PlayingState

                MediaPlayer {
                    id: player
                    source: "file://" + root.stateDir + "/" + root.sddmVideoFile
                    audioOutput: AudioOutput { muted: true }
                    videoOutput: videoOut
                    loops: MediaPlayer.Infinite
                    autoPlay: true
                }

                VideoOutput {
                    id: videoOut
                    anchors.fill: parent
                    fillMode: VideoOutput.PreserveAspectCrop
                    opacity: videoContainer.videoReady ? 1.0 : 0.0
                    Behavior on opacity {
                        NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
                    }
                }
            }
        }

        layer.enabled: root.isPrimaryMonitor && !root.useSolidFallback
        layer.effect: MultiEffect {
            autoPaddingEnabled: false
            blurEnabled: true
            blurMax: 64
            blur: root.unlocked ? 1.0 : 0.0
            brightness: root.unlocked ? (root.schemeMode === "light" ? -0.06 : -0.14) : 0.0

            Behavior on blur {
                NumberAnimation { duration: 420; easing.type: Easing.OutCubic }
            }
            Behavior on brightness {
                NumberAnimation { duration: 420; easing.type: Easing.OutCubic }
            }
        }
    }

    // Subtle readability scrim (main display only, so secondary displays remain pure solid primary color)
    Rectangle {
        anchors.fill: parent
        visible: root.isPrimaryMonitor
        color: root.unlocked ? Qt.alpha(root.cSurface, 0.42) : Qt.alpha(root.cShadow, 0.22)
        Behavior on color {
            ColorAnimation { duration: 380; easing.type: Easing.OutCubic }
        }
    }

    // Click anywhere on Step 1 to unlock; click outside card on Step 2 to return to Step 1
    MouseArea {
        anchors.fill: parent
        onClicked: {
            if (!root.unlocked) {
                root.unlockScreen("");
            } else if (root.sessionMenuOpen) {
                root.sessionMenuOpen = false;
            } else {
                root.lockScreen();
            }
        }
    }

    // ==========================
    // 2. STEP 1: LOCK CLOCK VIEW
    // ==========================
    Item {
        id: lockOverlay
        anchors.fill: parent
        visible: root.isPrimaryMonitor
        opacity: root.unlocked ? 0.0 : 1.0
        scale: root.unlocked ? 1.06 : 1.0
        enabled: !root.unlocked

        Behavior on opacity {
            NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
        }
        Behavior on scale {
            NumberAnimation { duration: 360; easing.type: Easing.OutCubic }
        }

        ColumnLayout {
            anchors.centerIn: parent
            anchors.verticalCenterOffset: -40
            spacing: 14

            // Signature Caelestia two-tone giant clock (primary hours + secondary minutes)
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: 8

                Text {
                    text: root.hourText
                    color: root.cPrimary
                    font.family: root.uiFont
                    font.pixelSize: Math.round(Math.min(180, root.height * 0.125))
                    font.weight: Font.Bold
                    style: Text.Raised
                    styleColor: Qt.alpha(root.cShadow, 0.35)
                }

                Text {
                    text: ":"
                    color: Qt.alpha(root.cOnSurface, 0.65)
                    font.family: root.uiFont
                    font.pixelSize: Math.round(Math.min(150, root.height * 0.105))
                    font.weight: Font.Medium
                    Layout.alignment: Qt.AlignVCenter
                }

                Text {
                    text: root.minuteText
                    color: root.cSecondary
                    font.family: root.uiFont
                    font.pixelSize: Math.round(Math.min(180, root.height * 0.125))
                    font.weight: Font.Bold
                    style: Text.Raised
                    styleColor: Qt.alpha(root.cShadow, 0.35)
                }

                Rectangle {
                    visible: root.twelveHour
                    Layout.alignment: Qt.AlignBottom
                    Layout.bottomMargin: 24
                    implicitWidth: amPmLbl.implicitWidth + 24
                    implicitHeight: amPmLbl.implicitHeight + 12
                    radius: 14
                    color: Qt.alpha(root.cSurfaceContainerHigh, 0.85)

                    Text {
                        id: amPmLbl
                        anchors.centerIn: parent
                        text: root.amPmText
                        color: root.cOnSurface
                        font.family: root.uiFont
                        font.pixelSize: 22
                        font.weight: Font.DemiBold
                    }
                }
            }

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: root.dateText
                color: root.cOnSurface
                font.family: root.uiFont
                font.pixelSize: 20
                font.weight: Font.DemiBold
                font.letterSpacing: 2.2
                style: Text.Raised
                styleColor: Qt.alpha(root.cShadow, 0.4)
            }
        }

        // Bottom unlock hint pill
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 56
            implicitWidth: hintRow.implicitWidth + 36
            implicitHeight: 42
            radius: 21
            color: Qt.alpha(root.cSurfaceContainer, 0.72)
            border.width: 1
            border.color: Qt.alpha(root.cOutlineVariant, 0.55)

            RowLayout {
                id: hintRow
                anchors.centerIn: parent
                spacing: 10

                Text {
                    text: "lock_open"
                    font.family: root.iconFont
                    font.pixelSize: 18
                    color: root.cPrimary
                }

                Text {
                    text: "Click or press any key to unlock"
                    font.family: root.uiFont
                    font.pixelSize: 13
                    font.weight: Font.Medium
                    color: root.cOnSurfaceVariant
                }
            }
        }
    }

    // ==========================
    // 3. STEP 2: CAELESTIA LOGIN CARD
    // ==========================
    Item {
        id: loginOverlay
        anchors.fill: parent
        visible: root.isPrimaryMonitor && (opacity > 0.01)
        opacity: root.unlocked ? 1.0 : 0.0
        scale: root.unlocked ? 1.0 : 0.94
        enabled: root.unlocked

        Behavior on opacity {
            NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
        }
        Behavior on scale {
            NumberAnimation { duration: 360; easing.type: Easing.OutCubic }
        }

        // Main Material 3 surface card
        Rectangle {
            id: loginCard
            anchors.centerIn: parent
            anchors.verticalCenterOffset: -24
            width: 440
            height: cardCol.implicitHeight + 64
            radius: 36
            color: Qt.alpha(root.cSurface, 0.88)
            border.width: 1
            border.color: Qt.alpha(root.cOutlineVariant, 0.65)

            // Prevent clicks inside card from dismissing Step 2
            MouseArea {
                anchors.fill: parent
                onClicked: {
                    root.sessionMenuOpen = false;
                    passwordInput.forceActiveFocus();
                }
            }

            SequentialAnimation {
                id: shakeAnim
                NumberAnimation { target: loginCard; property: "anchors.horizontalCenterOffset"; to: -12; duration: 45 }
                NumberAnimation { target: loginCard; property: "anchors.horizontalCenterOffset"; to: 12; duration: 55 }
                NumberAnimation { target: loginCard; property: "anchors.horizontalCenterOffset"; to: -8; duration: 50 }
                NumberAnimation { target: loginCard; property: "anchors.horizontalCenterOffset"; to: 8; duration: 50 }
                NumberAnimation { target: loginCard; property: "anchors.horizontalCenterOffset"; to: 0; duration: 45 }
            }

            ColumnLayout {
                id: cardCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: 36
                spacing: 18

                // Compact Caelestia two-tone clock header
                ColumnLayout {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: 2

                    RowLayout {
                        Layout.alignment: Qt.AlignHCenter
                        spacing: 4

                        Text {
                            text: root.hourText
                            color: root.cPrimary
                            font.family: root.uiFont
                            font.pixelSize: 58
                            font.weight: Font.Bold
                        }
                        Text {
                            text: ":"
                            color: Qt.alpha(root.cOnSurface, 0.5)
                            font.family: root.uiFont
                            font.pixelSize: 50
                            font.weight: Font.Medium
                        }
                        Text {
                            text: root.minuteText
                            color: root.cSecondary
                            font.family: root.uiFont
                            font.pixelSize: 58
                            font.weight: Font.Bold
                        }
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: root.dateText
                        color: root.cOnSurfaceVariant
                        font.family: root.uiFont
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        font.letterSpacing: 1.8
                    }
                }

                // Circular Material 3 User Avatar
                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: 6
                    width: 96
                    height: 96
                    radius: 48
                    color: root.cPrimaryContainer
                    border.width: 2
                    border.color: Qt.alpha(root.cPrimary, 0.7)

                    // Prefer synced Caelestia ~/.face avatar, falling back to SDDM user icon, then person icon
                    Image {
                        id: caelestiaAvatarImg
                        anchors.fill: parent
                        anchors.margins: 3
                        source: "file://" + root.stateDir + "/avatar"
                        fillMode: Image.PreserveAspectCrop
                        cache: false
                        asynchronous: true
                        visible: status === Image.Ready
                        layer.enabled: true
                        layer.effect: MultiEffect {
                            maskEnabled: true
                            maskSource: avatarMask
                        }
                    }

                    Image {
                        id: avatarImg
                        anchors.fill: parent
                        anchors.margins: 3
                        source: root.currentUserIcon
                        fillMode: Image.PreserveAspectCrop
                        visible: caelestiaAvatarImg.status !== Image.Ready && status === Image.Ready
                        layer.enabled: true
                        layer.effect: MultiEffect {
                            maskEnabled: true
                            maskSource: avatarMask
                        }
                    }

                    Rectangle {
                        id: avatarMask
                        anchors.fill: caelestiaAvatarImg
                        radius: width / 2
                        visible: false
                        layer.enabled: true
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: caelestiaAvatarImg.status !== Image.Ready && avatarImg.status !== Image.Ready
                        text: "person"
                        font.family: root.iconFont
                        font.pixelSize: 46
                        color: root.cOnPrimaryContainer
                    }
                }

                // Username
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: root.currentUsername
                    color: root.cOnSurface
                    font.family: root.uiFont
                    font.pixelSize: 18
                    font.weight: Font.DemiBold
                }

                // Signature Caelestia Pill Password Input
                Rectangle {
                    id: passwordPill
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    height: 54
                    radius: 27
                    color: root.cSurfaceContainer
                    border.width: 2
                    border.color: root.loginFailed
                                  ? root.cError
                                  : (passwordInput.activeFocus ? root.cPrimary : Qt.alpha(root.cOutlineVariant, 0.5))

                    Behavior on border.color {
                        ColorAnimation { duration: 180 }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 6
                        spacing: 8

                        // Lock / Show-password toggle button
                        Rectangle {
                            width: 40
                            height: 40
                            radius: 20
                            color: eyeMouse.containsMouse ? Qt.alpha(root.cOnSurface, 0.08) : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: root.showPassword ? "visibility" : "lock"
                                font.family: root.iconFont
                                font.pixelSize: 20
                                color: root.loginFailed ? root.cError : root.cOnSurfaceVariant
                            }

                            MouseArea {
                                id: eyeMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.showPassword = !root.showPassword;
                                    passwordInput.forceActiveFocus();
                                }
                            }
                        }

                        // Password TextInput
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                text: "Password"
                                color: Qt.alpha(root.cOnSurfaceVariant, 0.65)
                                font.family: root.uiFont
                                font.pixelSize: 15
                                visible: passwordInput.text.length === 0
                            }

                            TextInput {
                                id: passwordInput
                                anchors.fill: parent
                                verticalAlignment: TextInput.AlignVCenter
                                color: root.cOnSurface
                                selectionColor: root.cPrimary
                                selectedTextColor: root.cOnPrimary
                                font.family: root.showPassword ? root.monoFont : root.uiFont
                                font.pixelSize: 15
                                echoMode: root.showPassword ? TextInput.Normal : TextInput.Password
                                passwordCharacter: "•"
                                clip: true
                                enabled: root.unlocked && !root.loggingIn

                                onAccepted: root.doLogin()
                                onTextChanged: {
                                    if (root.loginFailed && text.length > 0) {
                                        root.loginFailed = false;
                                        root.statusText = "";
                                    }
                                }
                                Keys.onEscapePressed: {
                                    if (root.sessionMenuOpen) {
                                        root.sessionMenuOpen = false;
                                    } else {
                                        root.lockScreen();
                                    }
                                }
                            }
                        }

                        // Circular Submit Pill Button (lights up in m3primary when typing)
                        Rectangle {
                            width: 42
                            height: 42
                            radius: 21
                            readonly property bool ready: passwordInput.text.length > 0 && !root.loggingIn
                            color: ready
                                   ? (submitMouse.containsMouse ? Qt.lighter(root.cPrimary, 1.08) : root.cPrimary)
                                   : root.cSurfaceContainerHigh

                            Behavior on color {
                                ColorAnimation { duration: 180 }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: root.loggingIn ? "progress_activity" : "arrow_forward"
                                font.family: root.iconFont
                                font.pixelSize: 22
                                color: parent.ready ? root.cOnPrimary : root.cOnSurfaceVariant
                            }

                            MouseArea {
                                id: submitMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: parent.ready ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: root.doLogin()
                            }
                        }
                    }
                }

                // Error / status feedback line
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: root.statusText
                    visible: root.statusText.length > 0
                    color: root.loginFailed ? root.cError : root.cOnSurfaceVariant
                    font.family: root.uiFont
                    font.pixelSize: 13
                    font.weight: Font.Medium
                }
            }
        }

        // ==========================
        // 4. BOTTOM FLOATING PILL BAR (Session + Power)
        // ==========================
        RowLayout {
            id: bottomBar
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 44
            spacing: 12

            // Session Switcher Pill
            Rectangle {
                id: sessionPill
                implicitWidth: sessionRow.implicitWidth + 32
                height: 44
                radius: 22
                color: sessionMouse.containsMouse
                       ? Qt.alpha(root.cSurfaceContainerHigh, 0.94)
                       : Qt.alpha(root.cSurfaceContainer, 0.86)
                border.width: 1
                border.color: root.sessionMenuOpen ? root.cPrimary : Qt.alpha(root.cOutlineVariant, 0.55)

                RowLayout {
                    id: sessionRow
                    anchors.centerIn: parent
                    spacing: 8

                    Text {
                        text: "desktop_windows"
                        font.family: root.iconFont
                        font.pixelSize: 18
                        color: root.cPrimary
                    }
                    Text {
                        text: root.currentSessionName
                        font.family: root.uiFont
                        font.pixelSize: 13
                        font.weight: Font.Medium
                        color: root.cOnSurface
                    }
                    Text {
                        text: root.sessionMenuOpen ? "keyboard_arrow_up" : "keyboard_arrow_down"
                        font.family: root.iconFont
                        font.pixelSize: 18
                        color: root.cOnSurfaceVariant
                    }
                }

                MouseArea {
                    id: sessionMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.sessionMenuOpen = !root.sessionMenuOpen
                }
            }

            // Power Buttons Pill Group
            Rectangle {
                height: 44
                radius: 22
                implicitWidth: powerRow.implicitWidth + 16
                color: Qt.alpha(root.cSurfaceContainer, 0.86)
                border.width: 1
                border.color: Qt.alpha(root.cOutlineVariant, 0.55)

                RowLayout {
                    id: powerRow
                    anchors.centerIn: parent
                    spacing: 4

                    // Suspend
                    Rectangle {
                        width: 36; height: 36; radius: 18
                        color: sleepM.containsMouse ? Qt.alpha(root.cPrimary, 0.2) : "transparent"
                        Text {
                            anchors.centerIn: parent
                            text: "bedtime"
                            font.family: root.iconFont
                            font.pixelSize: 19
                            color: sleepM.containsMouse ? root.cPrimary : root.cOnSurfaceVariant
                        }
                        MouseArea {
                            id: sleepM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (typeof sddm !== "undefined") sddm.suspend()
                        }
                    }

                    // Reboot
                    Rectangle {
                        width: 36; height: 36; radius: 18
                        color: rebootM.containsMouse ? Qt.alpha(root.cPrimary, 0.2) : "transparent"
                        Text {
                            anchors.centerIn: parent
                            text: "restart_alt"
                            font.family: root.iconFont
                            font.pixelSize: 20
                            color: rebootM.containsMouse ? root.cPrimary : root.cOnSurfaceVariant
                        }
                        MouseArea {
                            id: rebootM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (typeof sddm !== "undefined") sddm.reboot()
                        }
                    }

                    // Shutdown
                    Rectangle {
                        width: 36; height: 36; radius: 18
                        color: powerM.containsMouse ? Qt.alpha(root.cError, 0.22) : "transparent"
                        Text {
                            anchors.centerIn: parent
                            text: "power_settings_new"
                            font.family: root.iconFont
                            font.pixelSize: 20
                            color: powerM.containsMouse ? root.cError : root.cOnSurfaceVariant
                        }
                        MouseArea {
                            id: powerM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (typeof sddm !== "undefined") sddm.powerOff()
                        }
                    }
                }
            }
        }

        // Session Selector Popup Menu (floats cleanly above bottomBar)
        Rectangle {
            id: sessionPopup
            visible: root.sessionMenuOpen && (typeof sessionModel !== "undefined") && sessionModel.count > 0
            anchors.horizontalCenter: bottomBar.horizontalCenter
            anchors.bottom: bottomBar.top
            anchors.bottomMargin: 12
            width: 280
            height: Math.min(260, sessionList.contentHeight + 16)
            radius: 20
            color: Qt.alpha(root.cSurfaceContainerHigh, 0.96)
            border.width: 1
            border.color: Qt.alpha(root.cOutlineVariant, 0.7)

            ListView {
                id: sessionList
                anchors.fill: parent
                anchors.margins: 8
                clip: true
                spacing: 4
                model: typeof sessionModel !== "undefined" ? sessionModel : 0

                delegate: Rectangle {
                    required property int index
                    required property string name
                    width: sessionList.width
                    height: 38
                    radius: 12
                    readonly property bool isSelected: index === root.currentSessionIndex
                    color: isSelected
                           ? root.cPrimaryContainer
                           : (itemM.containsMouse ? Qt.alpha(root.cOnSurface, 0.08) : "transparent")

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14

                        Text {
                            Layout.fillWidth: true
                            text: name
                            elide: Text.ElideRight
                            font.family: root.uiFont
                            font.pixelSize: 13
                            font.weight: isSelected ? Font.DemiBold : Font.Normal
                            color: isSelected ? root.cOnPrimaryContainer : root.cOnSurface
                        }

                        Text {
                            visible: isSelected
                            text: "check"
                            font.family: root.iconFont
                            font.pixelSize: 18
                            color: root.cPrimary
                        }
                    }

                    MouseArea {
                        id: itemM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.currentSessionIndex = index;
                            root.sessionMenuOpen = false;
                            passwordInput.forceActiveFocus();
                        }
                    }
                }
            }
        }
    }
}
