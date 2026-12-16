pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import Caelestia
import Caelestia.Config
import qs.components
import qs.components.containers
import qs.components.controls
import qs.services

Singleton {
    id: root

    property var activeWin: null

    function open(initialTab: string): void {
        const tab = initialTab || "install";
        if (activeWin) {
            activeWin.activeTab = tab;
            activeWin.pickingIcon = false;
            return;
        }
        const focusedName = Hypr.focusedMonitor?.name ?? "";
        const targetScreen = Quickshell.screens.find(s => s.name === focusedName) ?? Quickshell.screens[0] ?? null;
        if (!targetScreen)
            return;
        activeWin = modalComp.createObject(dummy, {
            screen: targetScreen,
            activeTab: tab
        });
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
        id: modalComp

        PanelWindow {
            id: win

            property string activeTab: "install" // "install" | "installed"
            property string editingDesktopPath: ""
            readonly property bool isEditing: editingDesktopPath.length > 0
            property bool pickingIcon: false
            property bool promptedForIcon: false
            property bool manualIconSelected: false

            property var browsers: []
            property string selectedBrowser: "chromium"
            property bool isolatedProfile: false

            property string iconUrl: ""
            property string iconSource: "none" // "none" | "dashboardicons" | "website" | "manual" | "existing"
            property string iconLabel: ""
            readonly property string previewIconSource: {
                if (!iconUrl)
                    return "";
                if (iconUrl.startsWith("http://") || iconUrl.startsWith("https://") || iconUrl.startsWith("file://"))
                    return iconUrl;
                if (iconUrl.startsWith("/"))
                    return `file://${iconUrl}`;
                return Quickshell.iconPath(iconUrl, "applications-internet");
            }
            property bool resolvingIcon: false
            property bool resolveAttempted: false
            property bool pendingInstallAfterResolve: false

            property var iconResults: []
            property int totalCatalogIcons: 0
            property bool searchingIcons: false

            property var installedApps: []
            property bool installing: false
            property string statusError: ""

            readonly property string backendScript: `${Quickshell.env("HOME")}/.config/caelestia/scripts/webapp-manager.py`

            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "caelestia-webapp-manager"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            function loadBrowsers(): void {
                browsersProc.running = true;
            }

            function loadInstalled(): void {
                listProc.running = true;
            }

            function triggerResolveIcon(): void {
                const name = nameField.text.trim();
                const url = urlField.text.trim();
                if (!name && !url) {
                    iconUrl = "";
                    iconSource = "none";
                    iconLabel = "";
                    resolveAttempted = false;
                    return;
                }
                resolvingIcon = true;
                resolveAttempted = false;
                resolveProc.command = [backendScript, "resolve-icon", name, url];
                resolveProc.running = true;
            }

            function openIconPicker(fromMissingPrompt: bool): void {
                promptedForIcon = fromMissingPrompt;
                pickingIcon = true;
                iconSearchBar.text = nameField.text.trim();
                runIconSearch(iconSearchBar.text);
                Qt.callLater(() => iconSearchBar.forceActiveFocus());
            }

            function runIconSearch(query: string): void {
                searchingIcons = true;
                iconSearchProc.command = [backendScript, "search-icons", query.trim()];
                iconSearchProc.running = true;
            }

            function resetForm(): void {
                editingDesktopPath = "";
                nameField.text = "";
                urlField.text = "";
                nameField.isError = false;
                urlField.isError = false;
                iconUrl = "";
                iconSource = "none";
                iconLabel = "";
                manualIconSelected = false;
                resolveAttempted = false;
                resolvingIcon = false;
                pendingInstallAfterResolve = false;
                isolatedProfile = false;
                statusError = "";
            }

            function startEdit(app: var): void {
                if (!app)
                    return;
                editingDesktopPath = app.desktop_path || "";
                nameField.text = app.name || "";
                urlField.text = app.url || "";
                nameField.isError = false;
                urlField.isError = false;
                if (app.browser_id && browsers.some(b => b.id === app.browser_id))
                    selectedBrowser = app.browser_id;
                isolatedProfile = !!app.isolated;
                iconUrl = app.icon || "";
                iconSource = iconUrl ? "existing" : "none";
                iconLabel = iconUrl ? "Current icon" : "";
                manualIconSelected = !!iconUrl;
                resolveAttempted = true;
                statusError = "";
                activeTab = "install";
                pickingIcon = false;
                Qt.callLater(() => nameField.forceActiveFocus());
            }

            function performInstall(allowNoIcon: bool): void {
                statusError = "";
                const name = nameField.text.trim();
                const url = urlField.text.trim();
                if (!name) {
                    nameField.isError = true;
                    statusError = "Enter an app name first.";
                    nameField.forceActiveFocus();
                    return;
                }
                if (!url) {
                    urlField.isError = true;
                    statusError = "Enter the website URL.";
                    urlField.forceActiveFocus();
                    return;
                }

                if (!allowNoIcon && !manualIconSelected && !iconUrl) {
                    if (resolvingIcon) {
                        pendingInstallAfterResolve = true;
                        return;
                    }
                    if (!resolveAttempted) {
                        pendingInstallAfterResolve = true;
                        triggerResolveIcon();
                        return;
                    }
                    // No icon found automatically: prompt user with dashboardicons.com picker
                    openIconPicker(true);
                    return;
                }

                installing = true;
                const payload = JSON.stringify({
                    name: name,
                    url: url,
                    browser: selectedBrowser,
                    icon_url: iconUrl,
                    isolated: isolatedProfile,
                    existing_desktop_path: editingDesktopPath
                });
                installProc.command = [backendScript, "install", payload];
                installProc.running = true;
            }

            function removeWebApp(desktopPath: string, appName: string): void {
                removeProc.targetName = appName;
                removeProc.command = [backendScript, "remove", desktopPath];
                removeProc.running = true;
            }

            Component.onCompleted: {
                loadBrowsers();
                loadInstalled();
                Qt.callLater(() => {
                    if (activeTab === "install")
                        nameField.forceActiveFocus();
                });
            }

            Timer {
                id: resolveDebounce
                interval: 500
                onTriggered: {
                    if (!win.manualIconSelected)
                        win.triggerResolveIcon();
                }
            }

            Timer {
                id: iconSearchDebounce
                interval: 220
                onTriggered: win.runIconSearch(iconSearchBar.text)
            }

            Process {
                id: browsersProc
                command: [win.backendScript, "browsers"]
                stdout: StdioCollector {
                    onStreamFinished: {
                        try {
                            const data = JSON.parse(text);
                            if (Array.isArray(data.browsers) && data.browsers.length > 0) {
                                win.browsers = data.browsers;
                                if (!data.browsers.some(b => b.id === win.selectedBrowser))
                                    win.selectedBrowser = data.browsers[0].id;
                            }
                        } catch (e) {}
                    }
                }
            }

            Process {
                id: resolveProc
                stdout: StdioCollector {
                    onStreamFinished: {
                        win.resolvingIcon = false;
                        win.resolveAttempted = true;
                        try {
                            const data = JSON.parse(text);
                            if (!win.manualIconSelected) {
                                if (data.found && data.icon_url) {
                                    win.iconUrl = data.icon_url;
                                    win.iconSource = data.source || "website";
                                    win.iconLabel = data.label || data.slug || "Auto-detected";
                                } else {
                                    win.iconUrl = "";
                                    win.iconSource = "none";
                                    win.iconLabel = "";
                                }
                            }
                        } catch (e) {}

                        if (win.pendingInstallAfterResolve) {
                            win.pendingInstallAfterResolve = false;
                            win.performInstall(false);
                        }
                    }
                }
            }

            Process {
                id: iconSearchProc
                stdout: StdioCollector {
                    onStreamFinished: {
                        win.searchingIcons = false;
                        try {
                            const data = JSON.parse(text);
                            win.iconResults = Array.isArray(data.icons) ? data.icons : [];
                            win.totalCatalogIcons = data.total || win.iconResults.length;
                        } catch (e) {
                            win.iconResults = [];
                        }
                    }
                }
            }

            Process {
                id: installProc
                stdout: StdioCollector {
                    onStreamFinished: {
                        win.installing = false;
                        try {
                            const data = JSON.parse(text);
                            if (data.ok) {
                                if (data.edited) {
                                    Toaster.toast("Web app updated", `${data.name} changes saved`, "edit");
                                    win.resetForm();
                                    win.loadInstalled();
                                    win.activeTab = "installed";
                                    return;
                                }
                                Toaster.toast("Web app installed", `${data.name} is ready in your launcher`, "web");
                                root.close();
                                return;
                            }
                            win.statusError = data.error || "Failed to save web app.";
                        } catch (e) {
                            win.statusError = "Unexpected error while saving web app.";
                        }
                    }
                }
            }

            Process {
                id: listProc
                command: [win.backendScript, "list"]
                stdout: StdioCollector {
                    onStreamFinished: {
                        try {
                            const data = JSON.parse(text);
                            win.installedApps = Array.isArray(data.apps) ? data.apps : [];
                        } catch (e) {
                            win.installedApps = [];
                        }
                    }
                }
            }

            Process {
                id: removeProc
                property string targetName: ""
                stdout: StdioCollector {
                    onStreamFinished: {
                        try {
                            const data = JSON.parse(text);
                            if (data.ok) {
                                Toaster.toast("Web app removed", `${removeProc.targetName} was uninstalled`, "delete_outline");
                                win.loadInstalled();
                            }
                        } catch (e) {}
                    }
                }
            }

            // Dimmed Material 3 scrim
            StyledRect {
                anchors.fill: parent
                color: Qt.alpha(Colours.palette.m3scrim, 0.55)

                MouseArea {
                    anchors.fill: parent
                    onClicked: root.close()
                }
            }

            // Centered Caelestia Material 3 Modal Card
            StyledRect {
                id: card

                anchors.centerIn: parent
                width: Math.min(parent.width - 80, win.pickingIcon ? 780 : 660)
                height: Math.min(parent.height - 80, win.pickingIcon ? 620 : 590)
                radius: Tokens.rounding.extraLarge
                color: Colours.tPalette.m3surface
                border.width: 1
                border.color: Colours.palette.m3outlineVariant
                clip: true

                Behavior on width {
                    Anim {}
                }

                Behavior on height {
                    Anim {}
                }

                Keys.onEscapePressed: {
                    if (win.pickingIcon) {
                        win.pickingIcon = false;
                        win.promptedForIcon = false;
                    } else if (win.isEditing) {
                        win.resetForm();
                        win.activeTab = "installed";
                    } else {
                        root.close();
                    }
                }

                MouseArea {
                    anchors.fill: parent
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: Tokens.padding.large
                    spacing: Tokens.spacing.medium

                    // Modal Header
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spacing.small

                        IconButton {
                            visible: win.pickingIcon || win.isEditing
                            icon: "arrow_back"
                            type: IconButton.Tonal
                            isRound: true
                            inactiveColour: Colours.tPalette.m3surfaceContainerHigh
                            inactiveOnColour: Colours.palette.m3onSurface
                            onClicked: {
                                if (win.pickingIcon) {
                                    win.pickingIcon = false;
                                    win.promptedForIcon = false;
                                } else {
                                    win.resetForm();
                                    win.activeTab = "installed";
                                }
                            }
                        }

                        MaterialIcon {
                            visible: !win.pickingIcon && !win.isEditing
                            text: "web"
                            color: Colours.palette.m3primary
                            fontStyle: Tokens.font.icon.large
                            fill: 1
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            StyledText {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: win.pickingIcon
                                    ? "Choose Icon · dashboardicons.com"
                                    : (win.isEditing ? "Edit Web App" : "Web Apps")
                                font: Tokens.font.title.small
                            }

                            StyledText {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: win.pickingIcon
                                    ? (win.promptedForIcon
                                        ? "Couldn't detect an icon automatically — pick one below or skip"
                                        : `Search ${win.totalCatalogIcons > 0 ? win.totalCatalogIcons + "+" : "2,000+"} icons or paste a custom URL / file path`)
                                    : (win.isEditing
                                        ? "Update name, URL, browser, profile, or icon"
                                        : "Create standalone web apps with automatic icon lookup")
                                color: win.pickingIcon && win.promptedForIcon ? Colours.palette.m3tertiary : Colours.palette.m3onSurfaceVariant
                                font: Tokens.font.label.small
                            }
                        }

                        // Install / Installed segmented toggle (hidden while in icon picker or editing)
                        RowLayout {
                            visible: !win.pickingIcon && !win.isEditing
                            spacing: Tokens.spacing.extraSmall

                            IconTextButton {
                                icon: "add_circle"
                                text: "Install"
                                inactiveColour: win.activeTab === "install" ? Colours.palette.m3primary : Colours.tPalette.m3surfaceContainerHigh
                                inactiveOnColour: win.activeTab === "install" ? Colours.palette.m3onPrimary : Colours.palette.m3onSurface
                                verticalPadding: Tokens.padding.extraSmall
                                horizontalPadding: Tokens.padding.medium
                                onClicked: {
                                    win.resetForm();
                                    win.activeTab = "install";
                                    Qt.callLater(() => nameField.forceActiveFocus());
                                }
                            }

                            IconTextButton {
                                icon: "apps"
                                text: `Installed (${win.installedApps.length})`
                                inactiveColour: win.activeTab === "installed" ? Colours.palette.m3primary : Colours.tPalette.m3surfaceContainerHigh
                                inactiveOnColour: win.activeTab === "installed" ? Colours.palette.m3onPrimary : Colours.palette.m3onSurface
                                verticalPadding: Tokens.padding.extraSmall
                                horizontalPadding: Tokens.padding.medium
                                onClicked: {
                                    win.activeTab = "installed";
                                    win.loadInstalled();
                                }
                            }
                        }

                        IconButton {
                            icon: "close"
                            type: IconButton.Text
                            padding: Tokens.padding.extraSmall
                            onClicked: root.close()
                        }
                    }

                    // ======================================================
                    // VIEW 1: INSTALL FORM
                    // ======================================================
                    ColumnLayout {
                        visible: !win.pickingIcon && win.activeTab === "install"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: Tokens.spacing.medium

                        StyledTextField {
                            id: nameField

                            Layout.fillWidth: true
                            type: StyledTextField.Outlined
                            placeholderText: "App name (e.g. YouTube, Jellyfin, ChatGPT)"
                            leadingIcon: "badge"
                            errorText: "Please enter an app name"
                            onTextEdited: {
                                win.statusError = "";
                                if (!win.manualIconSelected)
                                    resolveDebounce.restart();
                            }
                            Keys.onReturnPressed: urlField.forceActiveFocus()
                            Keys.onEnterPressed: urlField.forceActiveFocus()
                        }

                        StyledTextField {
                            id: urlField

                            Layout.fillWidth: true
                            type: StyledTextField.Outlined
                            placeholderText: "Website URL (e.g. https://youtube.com)"
                            leadingIcon: "link"
                            errorText: "Please enter a website URL"
                            onTextEdited: {
                                win.statusError = "";
                                if (!win.manualIconSelected)
                                    resolveDebounce.restart();
                            }
                            Keys.onReturnPressed: win.performInstall(false)
                            Keys.onEnterPressed: win.performInstall(false)
                        }

                        // Icon Auto-Detection & Preview Card
                        StyledRect {
                            Layout.fillWidth: true
                            implicitHeight: iconCardRow.implicitHeight + Tokens.padding.medium * 2
                            radius: Tokens.rounding.large
                            color: Colours.tPalette.m3surfaceContainer
                            border.width: win.resolveAttempted && !win.iconUrl ? 1 : 0
                            border.color: Colours.palette.m3tertiary

                            RowLayout {
                                id: iconCardRow

                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.margins: Tokens.padding.medium
                                spacing: Tokens.spacing.medium

                                StyledRect {
                                    implicitWidth: 56
                                    implicitHeight: 56
                                    radius: Tokens.rounding.medium
                                    color: Colours.tPalette.m3surfaceContainerHighest

                                    Image {
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        source: win.previewIconSource
                                        visible: win.previewIconSource.length > 0 && status === Image.Ready
                                        asynchronous: true
                                        mipmap: true
                                        fillMode: Image.PreserveAspectFit
                                    }

                                    MaterialIcon {
                                        anchors.centerIn: parent
                                        visible: win.previewIconSource.length === 0
                                        text: win.resolvingIcon ? "sync" : "language"
                                        color: win.resolveAttempted && !win.iconUrl ? Colours.palette.m3tertiary : Colours.palette.m3onSurfaceVariant
                                        fontStyle: Tokens.font.icon.large
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2

                                    StyledText {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: {
                                            if (win.resolvingIcon)
                                                return "Looking up app icon...";
                                            if (win.iconSource === "existing")
                                                return "Current web app icon";
                                            if (win.iconSource === "dashboardicons")
                                                return `Icon matched · ${win.iconLabel}`;
                                            if (win.iconSource === "website")
                                                return "Icon fetched from website";
                                            if (win.iconSource === "manual")
                                                return `Selected · ${win.iconLabel}`;
                                            if (win.resolveAttempted)
                                                return "No icon found automatically";
                                            return "App Icon (auto-detected)";
                                        }
                                        font: Tokens.font.body.builders.medium.weight(Font.Medium).build()
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: {
                                            if (win.iconSource === "existing")
                                                return win.iconUrl;
                                            if (win.iconSource === "dashboardicons")
                                                return "Auto-matched from dashboardicons.com";
                                            if (win.iconSource === "website")
                                                return win.iconUrl;
                                            if (win.iconSource === "manual")
                                                return "Custom / dashboardicons.com selection";
                                            if (win.resolveAttempted)
                                                return "Pick one from dashboardicons.com (or click Install to pick)";
                                            return "Checks dashboardicons.com first, then the website's favicon";
                                        }
                                        color: Colours.palette.m3onSurfaceVariant
                                        font: Tokens.font.label.small
                                    }
                                }

                                IconButton {
                                    visible: win.manualIconSelected || (win.resolveAttempted && !win.resolvingIcon)
                                    icon: "refresh"
                                    type: IconButton.Tonal
                                    inactiveColour: Colours.tPalette.m3surfaceContainerHigh
                                    inactiveOnColour: Colours.palette.m3onSurfaceVariant
                                    onClicked: {
                                        win.manualIconSelected = false;
                                        win.triggerResolveIcon();
                                    }
                                }

                                IconTextButton {
                                    icon: "grid_view"
                                    text: "Pick Icon"
                                    inactiveColour: win.resolveAttempted && !win.iconUrl ? Colours.palette.m3tertiaryContainer : Colours.tPalette.m3surfaceContainerHigh
                                    inactiveOnColour: win.resolveAttempted && !win.iconUrl ? Colours.palette.m3onTertiaryContainer : Colours.palette.m3onSurface
                                    verticalPadding: Tokens.padding.small
                                    horizontalPadding: Tokens.padding.medium
                                    onClicked: win.openIconPicker(false)
                                }
                            }
                        }

                        // Browser & Isolation Settings Card
                        StyledRect {
                            Layout.fillWidth: true
                            implicitHeight: browserCol.implicitHeight + Tokens.padding.medium * 2
                            radius: Tokens.rounding.large
                            color: Colours.tPalette.m3surfaceContainer

                            ColumnLayout {
                                id: browserCol

                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.margins: Tokens.padding.medium
                                spacing: Tokens.spacing.medium

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spacing.extraSmall

                                    StyledText {
                                        text: "Browser engine"
                                        color: Colours.palette.m3onSurfaceVariant
                                        font: Tokens.font.label.medium
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: Tokens.spacing.small

                                        Repeater {
                                            model: win.browsers

                                            TextButton {
                                                required property var modelData
                                                readonly property bool isSel: win.selectedBrowser === modelData.id

                                                Layout.fillWidth: true
                                                text: modelData.name
                                                inactiveColour: isSel ? Colours.palette.m3primary : Colours.tPalette.m3surfaceContainerHigh
                                                inactiveOnColour: isSel ? Colours.palette.m3onPrimary : Colours.palette.m3onSurface
                                                verticalPadding: Tokens.padding.extraSmall
                                                horizontalPadding: Tokens.padding.small
                                                onClicked: win.selectedBrowser = modelData.id
                                            }
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Tokens.spacing.small

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 0

                                        StyledText {
                                            text: "Isolated profile"
                                            font: Tokens.font.body.small
                                        }

                                        StyledText {
                                            text: "Use a separate browser profile & cookies for this web app"
                                            color: Colours.palette.m3outline
                                            font: Tokens.font.label.small
                                        }
                                    }

                                    StyledSwitch {
                                        checked: win.isolatedProfile
                                        onToggled: win.isolatedProfile = checked
                                    }
                                }
                            }
                        }

                        Item {
                            Layout.fillHeight: true
                        }

                        // Footer Actions
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spacing.small

                            StyledText {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: win.statusError
                                color: Colours.palette.m3error
                                font: Tokens.font.label.medium
                            }

                            TextButton {
                                text: win.isEditing ? "Cancel" : "Close"
                                inactiveColour: Colours.tPalette.m3surfaceContainerHigh
                                inactiveOnColour: Colours.palette.m3onSurface
                                verticalPadding: Tokens.padding.small
                                horizontalPadding: Tokens.padding.large
                                onClicked: {
                                    if (win.isEditing) {
                                        win.resetForm();
                                        win.activeTab = "installed";
                                    } else {
                                        root.close();
                                    }
                                }
                            }

                            IconTextButton {
                                icon: win.installing ? "sync" : (win.isEditing ? "save" : "download")
                                text: win.installing ? (win.isEditing ? "Saving..." : "Installing...") : (win.isEditing ? "Save Changes" : "Install Web App")
                                enabled: !win.installing
                                inactiveColour: Colours.palette.m3primary
                                inactiveOnColour: Colours.palette.m3onPrimary
                                verticalPadding: Tokens.padding.small
                                horizontalPadding: Tokens.padding.large
                                onClicked: win.performInstall(false)
                            }
                        }
                    }

                    // ======================================================
                    // VIEW 2: DASHBOARDICONS.COM ICON PICKER
                    // ======================================================
                    ColumnLayout {
                        visible: win.pickingIcon
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: Tokens.spacing.medium

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spacing.small

                            SearchBar {
                                id: iconSearchBar

                                Layout.fillWidth: true
                                placeholderText: "Search dashboardicons.com (or paste an image URL / path)..."
                                onTextChanged: iconSearchDebounce.restart()
                                Keys.onEscapePressed: {
                                    win.pickingIcon = false;
                                    win.promptedForIcon = false;
                                }
                            }

                            IconTextButton {
                                visible: iconSearchBar.text.trim().startsWith("http://")
                                    || iconSearchBar.text.trim().startsWith("https://")
                                    || iconSearchBar.text.trim().startsWith("/")
                                    || iconSearchBar.text.trim().startsWith("~/")
                                icon: "check"
                                text: "Use URL"
                                inactiveColour: Colours.palette.m3primary
                                inactiveOnColour: Colours.palette.m3onPrimary
                                verticalPadding: Tokens.padding.small
                                horizontalPadding: Tokens.padding.medium
                                onClicked: {
                                    win.iconUrl = iconSearchBar.text.trim();
                                    win.iconSource = "manual";
                                    win.iconLabel = "Custom icon";
                                    win.manualIconSelected = true;
                                    win.pickingIcon = false;
                                    win.promptedForIcon = false;
                                }
                            }
                        }

                        StyledRect {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: Tokens.rounding.large
                            color: Colours.tPalette.m3surfaceContainer
                            clip: true

                            GridView {
                                id: iconGrid

                                anchors.fill: parent
                                anchors.margins: Tokens.padding.small
                                clip: true
                                cacheBuffer: 600
                                cellWidth: Math.floor(width / 4)
                                cellHeight: 108
                                model: win.iconResults

                                delegate: Item {
                                    id: iconTile

                                    required property var modelData
                                    readonly property bool isSelected: win.iconUrl === modelData.url

                                    width: iconGrid.cellWidth
                                    height: iconGrid.cellHeight

                                    StyledRect {
                                        anchors.fill: parent
                                        anchors.margins: 4
                                        radius: Tokens.rounding.medium
                                        color: iconTile.isSelected ? Colours.palette.m3primaryContainer : Colours.tPalette.m3surfaceContainerHigh
                                        border.width: iconTile.isSelected ? 2 : 0
                                        border.color: Colours.palette.m3primary

                                        StateLayer {
                                            radius: parent.radius
                                            color: iconTile.isSelected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurface
                                            onClicked: {
                                                win.iconUrl = iconTile.modelData.url;
                                                win.iconSource = "manual";
                                                win.iconLabel = iconTile.modelData.label;
                                                win.manualIconSelected = true;
                                                win.pickingIcon = false;
                                                win.promptedForIcon = false;
                                            }
                                        }

                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: Tokens.padding.small
                                            spacing: Tokens.spacing.extraSmall

                                            Image {
                                                Layout.alignment: Qt.AlignHCenter
                                                Layout.preferredWidth: 48
                                                Layout.preferredHeight: 48
                                                source: iconTile.modelData.url
                                                asynchronous: true
                                                mipmap: true
                                                fillMode: Image.PreserveAspectFit
                                            }

                                            StyledText {
                                                Layout.fillWidth: true
                                                horizontalAlignment: Text.AlignHCenter
                                                elide: Text.ElideRight
                                                text: iconTile.modelData.label
                                                color: iconTile.isSelected ? Colours.palette.m3onPrimaryContainer : Colours.palette.m3onSurface
                                                font: Tokens.font.label.small
                                            }
                                        }
                                    }
                                }
                            }

                            StyledText {
                                visible: !win.searchingIcons && win.iconResults.length === 0
                                anchors.centerIn: parent
                                text: "No matching icons on dashboardicons.com"
                                color: Colours.palette.m3onSurfaceVariant
                                font: Tokens.font.body.medium
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Tokens.spacing.small

                            StyledText {
                                Layout.fillWidth: true
                                text: win.searchingIcons ? "Searching dashboardicons.com..." : `Showing ${win.iconResults.length} icons from dashboardicons.com`
                                color: Colours.palette.m3onSurfaceVariant
                                font: Tokens.font.label.small
                            }

                            TextButton {
                                visible: win.promptedForIcon
                                text: "Skip & install with default icon"
                                inactiveColour: Colours.tPalette.m3surfaceContainerHigh
                                inactiveOnColour: Colours.palette.m3onSurface
                                verticalPadding: Tokens.padding.small
                                horizontalPadding: Tokens.padding.medium
                                onClicked: {
                                    win.pickingIcon = false;
                                    win.promptedForIcon = false;
                                    win.performInstall(true);
                                }
                            }
                        }
                    }

                    // ======================================================
                    // VIEW 3: INSTALLED WEB APPS
                    // ======================================================
                    ColumnLayout {
                        visible: !win.pickingIcon && win.activeTab === "installed"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: Tokens.spacing.medium

                        StyledRect {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: Tokens.rounding.large
                            color: Colours.tPalette.m3surfaceContainer
                            clip: true

                            StyledListView {
                                id: installedList

                                anchors.fill: parent
                                anchors.margins: Tokens.padding.small
                                spacing: Tokens.spacing.extraSmall
                                clip: true
                                model: win.installedApps

                                delegate: StyledRect {
                                    id: appRow

                                    required property var modelData

                                    width: installedList.width
                                    implicitHeight: 62
                                    radius: Tokens.rounding.medium
                                    color: Colours.tPalette.m3surfaceContainerHigh

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: Tokens.padding.medium
                                        anchors.rightMargin: Tokens.padding.small
                                        spacing: Tokens.spacing.medium

                                        IconImage {
                                            implicitSize: 38
                                            asynchronous: true
                                            source: Quickshell.iconPath(appRow.modelData.icon, "applications-internet")
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1

                                            StyledText {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                text: appRow.modelData.name
                                                font: Tokens.font.body.builders.medium.weight(Font.Medium).build()
                                            }

                                            StyledText {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                text: appRow.modelData.url
                                                    ? `${appRow.modelData.browser} · ${appRow.modelData.url}`
                                                    : appRow.modelData.browser
                                                color: Colours.palette.m3onSurfaceVariant
                                                font: Tokens.font.label.small
                                            }
                                        }

                                        IconButton {
                                            icon: "open_in_new"
                                            type: IconButton.Text
                                            onClicked: {
                                                if (appRow.modelData.exec) {
                                                    Quickshell.execDetached(["sh", "-c", appRow.modelData.exec]);
                                                    root.close();
                                                }
                                            }
                                        }

                                        IconButton {
                                            icon: "edit"
                                            type: IconButton.Text
                                            onClicked: win.startEdit(appRow.modelData)
                                        }

                                        IconButton {
                                            icon: "delete_outline"
                                            type: IconButton.Text
                                            inactiveOnColour: Colours.palette.m3error
                                            onClicked: win.removeWebApp(appRow.modelData.desktop_path, appRow.modelData.name)
                                        }
                                    }
                                }
                            }

                            StyledText {
                                visible: win.installedApps.length === 0
                                anchors.centerIn: parent
                                text: "No web apps installed yet"
                                color: Colours.palette.m3onSurfaceVariant
                                font: Tokens.font.body.medium
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true

                            Item {
                                Layout.fillWidth: true
                            }

                            IconTextButton {
                                icon: "add"
                                text: "New Web App"
                                inactiveColour: Colours.palette.m3primary
                                inactiveOnColour: Colours.palette.m3onPrimary
                                verticalPadding: Tokens.padding.small
                                horizontalPadding: Tokens.padding.large
                                onClicked: {
                                    win.resetForm();
                                    win.activeTab = "install";
                                    Qt.callLater(() => nameField.forceActiveFocus());
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
