pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.controls
import qs.services
import qs.modules.launcher.services

Item {
    id: root

    required property ScreenState screenState
    required property var panels
    required property real maxHeight

    readonly property int padding: Tokens.padding.large
    readonly property int rounding: Tokens.rounding.extraLarge
    readonly property string actionPrefix: GlobalConfig.launcher.actionPrefix
    readonly property bool inPrefixSubmenu: search.text.startsWith(actionPrefix)
    readonly property bool showBreadcrumb: CommandHub.hubMode && (CommandHub.navStack.length > 0 || inPrefixSubmenu)
    readonly property string breadcrumbLabel: {
        if (search.text.startsWith(`${actionPrefix}wallpaper `))
            return "Wallpaper Switcher";
        if (search.text.startsWith(`${actionPrefix}scheme `))
            return "Color Scheme";
        if (search.text.startsWith(`${actionPrefix}variant `))
            return "Material You Variant";
        if (search.text.startsWith(`${actionPrefix}calc `))
            return "Calculator";
        if (inPrefixSubmenu)
            return "Commands";
        return CommandHub.categoryTitle(CommandHub.currentView);
    }

    implicitWidth: listWrapper.width + padding * 2
    implicitHeight: search.height + listWrapper.height + (showBreadcrumb ? breadcrumbBar.implicitHeight + Tokens.spacing.small : 0) + padding + search.anchors.bottomMargin

    RowLayout {
        id: breadcrumbBar

        visible: root.showBreadcrumb
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: listWrapper.top
        anchors.leftMargin: root.padding
        anchors.rightMargin: root.padding
        anchors.bottomMargin: Tokens.spacing.extraSmall
        spacing: Tokens.spacing.small

        StyledRect {
            color: Colours.tPalette.m3surfaceContainerHigh
            radius: Tokens.rounding.full
            implicitWidth: backRow.implicitWidth + Tokens.padding.medium * 2
            implicitHeight: backRow.implicitHeight + Tokens.padding.extraSmall * 2

            StateLayer {
                radius: parent.radius
                onClicked: {
                    CommandHub.popView(search, root.screenState);
                    search.forceActiveFocus();
                }
            }

            Row {
                id: backRow

                anchors.centerIn: parent
                spacing: Tokens.spacing.extraSmall

                MaterialIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "arrow_back"
                    color: Colours.palette.m3primary
                    fontStyle: Tokens.font.icon.small
                }

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.breadcrumbLabel
                    color: Colours.palette.m3onSurface
                    font: Tokens.font.label.large
                }
            }
        }

        Item {
            Layout.fillWidth: true
        }

        StyledText {
            text: "Esc / Backspace to go back"
            color: Colours.palette.m3outline
            font: Tokens.font.label.small
        }
    }

    Item {
        id: listWrapper

        implicitWidth: list.width
        implicitHeight: list.height + root.padding

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: search.top
        anchors.bottomMargin: root.padding

        ContentList {
            id: list

            content: root
            screenState: root.screenState
            panels: root.panels
            maxHeight: root.maxHeight - search.implicitHeight - (root.showBreadcrumb ? breadcrumbBar.implicitHeight + Tokens.spacing.small : 0) - root.padding * 3
            search: search
            padding: root.padding
            rounding: root.rounding
        }
    }

    StyledRect {
        id: waywallenBtn

        visible: list.showWallpapers
        anchors.left: parent.left
        anchors.top: search.top
        anchors.bottom: search.bottom
        anchors.leftMargin: root.padding

        implicitWidth: waywallenRow.implicitWidth + Tokens.padding.large * 2
        radius: Tokens.rounding.full
        color: Colours.palette.m3secondaryContainer

        StateLayer {
            radius: parent.radius
            color: Colours.palette.m3onSecondaryContainer

            onClicked: {
                root.screenState.launcher = false;
                Quickshell.execDetached([
                    `${Quickshell.env("HOME")}/.config/caelestia/scripts/waywallen-theme-sync.py`,
                    "open-ui"
                ]);
            }
        }

        Row {
            id: waywallenRow

            anchors.centerIn: parent
            spacing: Tokens.spacing.small

            MaterialIcon {
                anchors.verticalCenter: parent.verticalCenter
                text: "wallpaper_slideshow"
                color: Colours.palette.m3onSecondaryContainer
                fontStyle: Tokens.font.icon.builders.medium.scale(0.9).build()
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                text: "Waywallen"
                color: Colours.palette.m3onSecondaryContainer
                font: Tokens.font.label.large
            }
        }
    }

    SearchBar {
        id: search

        objectName: "launcherSearch"

        anchors.left: list.showWallpapers ? waywallenBtn.right : parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: root.padding
        anchors.leftMargin: list.showWallpapers ? Tokens.spacing.small : root.padding
        anchors.bottomMargin: CUtils.clamp(root.padding - Config.border.thickness, 0, root.padding)

        topPadding: Math.round((Tokens.padding.medium + Tokens.padding.large) / 2)
        bottomPadding: Math.round((Tokens.padding.medium + Tokens.padding.large) / 2)

        placeholderText: {
            if (CommandHub.hubMode) {
                if (CommandHub.navStack.length > 0)
                    return `Search ${CommandHub.categoryTitle(CommandHub.currentView)}...`;
                return "Search apps, commands, settings, or pick a category...";
            }
            return Tr.tr("Type \"%1\" for commands").arg(GlobalConfig.launcher.actionPrefix);
        }

        onAccepted: {
            const currentItem = list.currentList?.currentItem;
            if (currentItem) {
                if (list.showWallpapers) {
                    if (Colours.scheme === "dynamic" && currentItem.modelData.path !== Wallpapers.actualCurrent)
                        Wallpapers.previewColourLock = true;
                    Wallpapers.setWallpaper(currentItem.modelData.path);
                    root.screenState.launcher = false;
                } else if (text.startsWith(GlobalConfig.launcher.actionPrefix)) {
                    if (text.startsWith(`${GlobalConfig.launcher.actionPrefix}calc `))
                        currentItem.onClicked();
                    else
                        currentItem.modelData.onClicked(list.currentList);
                } else if (CommandHub.hubMode && CommandHub.currentView !== "apps") {
                    CommandHub.activateItem(currentItem.modelData, search, root.screenState);
                } else {
                    Apps.launch(currentItem.modelData);
                    root.screenState.launcher = false;
                }
            }
        }

        Keys.onUpPressed: list.currentList?.decrementCurrentIndex()
        Keys.onDownPressed: list.currentList?.incrementCurrentIndex()

        Keys.onLeftPressed: event => {
            const curId = list.currentList?.currentItem?.modelData?.id ?? "";
            if (list.showWallpapers && text === `${root.actionPrefix}wallpaper `) {
                list.currentList?.decrementCurrentIndex();
                event.accepted = true;
            } else if (CommandHub.hubMode && text.length === 0 && curId === "kb-brightness-slider") {
                CommandHub.stepKbRgbBrightness(-13);
                event.accepted = true;
            } else if (CommandHub.hubMode && text.length === 0 && curId === "kb-speed-slider") {
                CommandHub.stepKbRgbSpeed(-13);
                event.accepted = true;
            } else if (CommandHub.hubMode && text.length === 0 && curId === "wiz-brightness-slider") {
                CommandHub.stepWizRgbBrightness(-5);
                event.accepted = true;
            } else if (CommandHub.hubMode && text.length === 0 && curId === "wiz-interval-slider") {
                CommandHub.stepWizRgbInterval(-5);
                event.accepted = true;
            }
        }

        Keys.onRightPressed: event => {
            const curId = list.currentList?.currentItem?.modelData?.id ?? "";
            if (list.showWallpapers && text === `${root.actionPrefix}wallpaper `) {
                list.currentList?.incrementCurrentIndex();
                event.accepted = true;
            } else if (CommandHub.hubMode && text.length === 0 && curId === "kb-brightness-slider") {
                CommandHub.stepKbRgbBrightness(13);
                event.accepted = true;
            } else if (CommandHub.hubMode && text.length === 0 && curId === "kb-speed-slider") {
                CommandHub.stepKbRgbSpeed(13);
                event.accepted = true;
            } else if (CommandHub.hubMode && text.length === 0 && curId === "wiz-brightness-slider") {
                CommandHub.stepWizRgbBrightness(5);
                event.accepted = true;
            } else if (CommandHub.hubMode && text.length === 0 && curId === "wiz-interval-slider") {
                CommandHub.stepWizRgbInterval(5);
                event.accepted = true;
            }
        }

        Keys.onEscapePressed: {
            if (CommandHub.hubMode && (root.inPrefixSubmenu || CommandHub.navStack.length > 0))
                CommandHub.popView(search, root.screenState);
            else
                root.screenState.launcher = false;
        }

        Keys.onPressed: event => {
            if (CommandHub.hubMode && event.key === Qt.Key_Backspace) {
                const exactPrefixes = [
                    `${root.actionPrefix}wallpaper `,
                    `${root.actionPrefix}scheme `,
                    `${root.actionPrefix}variant `,
                    `${root.actionPrefix}calc `
                ];
                if (exactPrefixes.includes(search.text)) {
                    search.text = "";
                    event.accepted = true;
                    return;
                }
                if (search.text.length === 0 && CommandHub.navStack.length > 0) {
                    CommandHub.popView(search, root.screenState);
                    event.accepted = true;
                    return;
                }
            }

            if (!GlobalConfig.launcher.vimKeybinds)
                return;

            if (event.modifiers & Qt.ControlModifier) {
                if (event.key === Qt.Key_J || event.key === Qt.Key_N) {
                    list.currentList?.incrementCurrentIndex();
                    event.accepted = true;
                } else if (event.key === Qt.Key_K || event.key === Qt.Key_P) {
                    list.currentList?.decrementCurrentIndex();
                    event.accepted = true;
                }
            } else if (event.key === Qt.Key_Tab) {
                list.currentList?.incrementCurrentIndex();
                event.accepted = true;
            } else if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) {
                list.currentList?.decrementCurrentIndex();
                event.accepted = true;
            }
        }

        Component.onCompleted: forceActiveFocus()

        Connections {
            function onLauncherChanged(): void {
                if (root.screenState.launcher)
                    search.forceActiveFocus();
            }

            target: root.screenState
        }
    }
}
