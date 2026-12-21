import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services
import qs.utils

Item {
    id: root

    required property var modelData
    required property var list

    readonly property bool isApp: modelData?.kind === "app"
    readonly property bool isCategory: modelData?.kind === "category"
    readonly property bool isSlider: modelData?.kind === "slider"
    readonly property bool isFavouriteApp: isApp && modelData?.entry && Strings.testRegexList(GlobalConfig.launcher.favouriteApps, modelData.entry.id)

    implicitHeight: Tokens.sizes.launcher.itemHeight

    anchors.left: parent?.left
    anchors.right: parent?.right

    StateLayer {
        visible: !root.isSlider
        radius: Tokens.rounding.large
        onClicked: CommandHub.activateItem(root.modelData, root.list.search, root.list.screenState)
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Tokens.padding.medium
        anchors.rightMargin: Tokens.padding.medium
        anchors.topMargin: Tokens.padding.small
        anchors.bottomMargin: Tokens.padding.small
        spacing: Tokens.spacing.medium

        // 1:1 with AppItem (IconImage) and ActionItem (MaterialIcon)
        Item {
            implicitWidth: Math.round((root.implicitHeight - Tokens.padding.small * 2) * 0.8)
            implicitHeight: implicitWidth

            IconImage {
                visible: root.isApp
                anchors.centerIn: parent
                asynchronous: true
                source: root.isApp ? Quickshell.iconPath(root.modelData?.entry?.icon, "image-missing") : ""
                implicitSize: parent.implicitWidth
            }

            MaterialIcon {
                visible: !root.isApp
                anchors.centerIn: parent
                text: root.modelData?.icon ?? ""
                color: Colours.palette.m3onSurfaceVariant
                fontStyle: Tokens.font.icon.builders.large.scale(1.3).build()
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            RowLayout {
                visible: root.isSlider && (root.modelData?.id === "kb-brightness-slider" || root.modelData?.id === "kb-speed-slider")
                Layout.fillWidth: true
                spacing: Tokens.spacing.medium

                readonly property bool isSpeed: root.modelData?.id === "kb-speed-slider"
                readonly property int curVal: isSpeed ? CommandHub.kbRgbSpeed : CommandHub.kbRgbBrightness

                StyledText {
                    Layout.minimumWidth: 96
                    text: root.modelData?.title ?? ""
                    font: Tokens.font.body.medium
                }

                StyledSlider {
                    Layout.fillWidth: true
                    Layout.leftMargin: Tokens.spacing.small
                    Layout.rightMargin: Tokens.spacing.small
                    implicitHeight: 14
                    value: parent.curVal / 255.0
                    onInteraction: v => {
                        const iv = Math.round(v * 255);
                        if (parent.isSpeed)
                            CommandHub.setKbRgbSpeedLive(iv);
                        else
                            CommandHub.setKbRgbBrightnessLive(iv);
                    }
                    onDraggingChanged: {
                        if (!dragging) {
                            if (parent.isSpeed)
                                CommandHub.commitKbRgbSpeed(CommandHub.kbRgbSpeed);
                            else
                                CommandHub.commitKbRgbBrightness(CommandHub.kbRgbBrightness);
                        }
                    }
                }

                StyledText {
                    Layout.minimumWidth: 44
                    horizontalAlignment: Text.AlignRight
                    text: `${Math.round(parent.curVal * 100 / 255)}%`
                    color: Colours.palette.m3primary
                    font: Tokens.font.label.large
                }
            }

            RowLayout {
                visible: root.isSlider && (root.modelData?.id === "wiz-brightness-slider" || root.modelData?.id === "wiz-interval-slider")
                Layout.fillWidth: true
                spacing: Tokens.spacing.medium

                readonly property bool isInterval: root.modelData?.id === "wiz-interval-slider"
                readonly property real minVal: isInterval ? 5 : 10
                readonly property real maxVal: isInterval ? 60 : 100
                readonly property int curVal: isInterval ? CommandHub.wizRgbInterval : CommandHub.wizRgbBrightness

                StyledText {
                    Layout.minimumWidth: 96
                    text: root.modelData?.title ?? ""
                    font: Tokens.font.body.medium
                }

                StyledSlider {
                    Layout.fillWidth: true
                    Layout.leftMargin: Tokens.spacing.small
                    Layout.rightMargin: Tokens.spacing.small
                    implicitHeight: 14
                    value: (parent.curVal - parent.minVal) / (parent.maxVal - parent.minVal)
                    onInteraction: v => {
                        const iv = Math.round(parent.minVal + v * (parent.maxVal - parent.minVal));
                        if (parent.isInterval)
                            CommandHub.setWizRgbIntervalLive(iv);
                        else
                            CommandHub.setWizRgbBrightnessLive(iv);
                    }
                    onDraggingChanged: {
                        if (!dragging) {
                            if (parent.isInterval)
                                CommandHub.commitWizRgbInterval(CommandHub.wizRgbInterval);
                            else
                                CommandHub.commitWizRgbBrightness(CommandHub.wizRgbBrightness);
                        }
                    }
                }

                StyledText {
                    Layout.minimumWidth: 44
                    horizontalAlignment: Text.AlignRight
                    text: parent.isInterval ? `${parent.curVal}s` : `${parent.curVal}%`
                    color: Colours.palette.m3primary
                    font: Tokens.font.label.large
                }
            }

            StyledText {
                Layout.fillWidth: true
                visible: !root.isSlider
                elide: Text.ElideRight
                text: root.modelData?.title ?? ""
                font: Tokens.font.body.medium
            }

            StyledText {
                Layout.fillWidth: true
                visible: !root.isSlider && !!(root.modelData?.subtitle)
                elide: Text.ElideRight
                text: root.modelData?.subtitle ?? ""
                color: Colours.palette.m3outline
                font: Tokens.font.body.small
            }
        }

        MaterialIcon {
            visible: root.isFavouriteApp
            text: "favorite"
            fill: 1
            color: Colours.palette.m3primary
        }

        MaterialIcon {
            visible: !!(root.modelData?.checked)
            text: "check"
            color: Colours.palette.m3primary
            fontStyle: Tokens.font.icon.medium
        }

        StyledRect {
            visible: !!(root.modelData?.badge)
            radius: Tokens.rounding.full
            color: root.modelData?.badgeActive
                ? Colours.palette.m3primaryContainer
                : Colours.tPalette.m3surfaceContainerHigh
            implicitWidth: badgeLabel.implicitWidth + Tokens.padding.small * 2
            implicitHeight: badgeLabel.implicitHeight + Tokens.padding.extraSmall

            StyledText {
                id: badgeLabel
                anchors.centerIn: parent
                text: root.modelData?.badge ?? ""
                color: root.modelData?.badgeActive
                    ? Colours.palette.m3onPrimaryContainer
                    : Colours.palette.m3onSurfaceVariant
                font: Tokens.font.label.small
            }
        }

        StyledRect {
            visible: CommandHub.navStack.length === 0 && (root.list?.search?.text?.trim()?.length ?? 0) > 0 && !!(root.modelData?.category)
            radius: Tokens.rounding.full
            color: Colours.tPalette.m3surfaceContainerHigh
            implicitWidth: catLabel.implicitWidth + Tokens.padding.small * 2
            implicitHeight: catLabel.implicitHeight + Tokens.padding.extraSmall

            StyledText {
                id: catLabel
                anchors.centerIn: parent
                text: root.modelData?.category ?? ""
                color: Colours.palette.m3onSurfaceVariant
                font: Tokens.font.label.small
            }
        }

        MaterialIcon {
            visible: root.isCategory || !!(root.modelData?.hasSubmenu)
            text: "chevron_right"
            color: Colours.palette.m3onSurfaceVariant
            fontStyle: Tokens.font.icon.medium
        }
    }
}
