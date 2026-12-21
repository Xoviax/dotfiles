pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Caelestia.Config
import qs.components
import qs.components.controls
import qs.services

Item {
    id: root

    required property PopoutState popouts

    property bool showAllFavorites: false
    property bool showAllRecent: false

    readonly property int defaultFavLimit: 4
    readonly property int defaultRecentLimit: 5

    implicitWidth: 344
    implicitHeight: layout.implicitHeight + Tokens.padding.small * 2

    Component.onCompleted: {
        Antigravity.nowEpoch = Math.floor(Date.now() / 1000);
        // Fast local refresh of recent chats if older than 20s
        if (Antigravity.nowEpoch - Antigravity.convUpdatedAt > 20)
            Antigravity.refreshConversations();
        Antigravity.refreshLocalLlm();
    }

    ColumnLayout {
        id: layout

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Tokens.spacing.medium

        // ── Header ──────────────────────────────────────────────────────────
        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.small

            StyledRect {
                implicitWidth: 34
                implicitHeight: 34
                radius: Tokens.rounding.full
                color: Colours.palette.m3primaryContainer

                MaterialIcon {
                    anchors.centerIn: parent
                    text: "auto_awesome"
                    fill: 1
                    color: Colours.palette.m3onPrimaryContainer
                    fontStyle: Tokens.font.icon.medium
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0

                StyledText {
                    text: "Antigravity"
                    font: Tokens.font.body.builders.medium.weight(Font.DemiBold).build()
                    color: Colours.palette.m3onSurface
                }

                StyledText {
                    text: Antigravity.hasActiveChat ? "Gemini · Session active" : "Gemini & Agent Quota"
                    font: Tokens.font.label.small
                    color: Antigravity.hasActiveChat ? Colours.palette.m3primary : Colours.palette.m3onSurfaceVariant
                }
            }

            // Refresh button with live spinner while fetching `agy usage`
            StyledRect {
                implicitWidth: 32
                implicitHeight: 32
                radius: Tokens.rounding.full
                color: Colours.tPalette.m3surfaceContainerHigh

                StateLayer {
                    disabled: Antigravity.loading
                    radius: Tokens.rounding.full
                    color: Colours.palette.m3onSurface
                    onClicked: Antigravity.refresh()
                }

                MaterialIcon {
                    anchors.centerIn: parent
                    text: "refresh"
                    color: Colours.palette.m3onSurfaceVariant
                    fontStyle: Tokens.font.icon.small
                    opacity: Antigravity.loading ? 0 : 1

                    Behavior on opacity {
                        Anim {
                            type: Anim.DefaultEffects
                        }
                    }
                }

                CircularIndicator {
                    anchors.centerIn: parent
                    implicitSize: 18
                    strokeWidth: 2
                    bgColour: "transparent"
                    running: Antigravity.loading
                }
            }
        }

        // ── Quota Card ──────────────────────────────────────────────────────
        StyledRect {
            Layout.fillWidth: true
            implicitHeight: quotaCol.implicitHeight + Tokens.padding.medium * 2
            radius: Tokens.rounding.large
            color: Colours.tPalette.m3surfaceContainer

            ColumnLayout {
                id: quotaCol

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.medium
                anchors.rightMargin: Tokens.padding.medium
                spacing: Tokens.spacing.small

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.small

                    StyledText {
                        text: "GEMINI MODELS"
                        font: Tokens.font.label.small
                        color: Colours.palette.m3onSurfaceVariant
                    }

                    Item {
                        Layout.fillWidth: true
                    }

                    StyledRect {
                        implicitWidth: capLabel.implicitWidth + 14
                        implicitHeight: 20
                        radius: Tokens.rounding.full
                        color: Antigravity.dailyEnabled
                               ? (Antigravity.dailyExceeded ? Qt.alpha(Colours.palette.m3error, 0.2) : Qt.alpha(Colours.palette.m3primary, 0.16))
                               : Colours.tPalette.m3surfaceContainerHighest

                        StateLayer {
                            radius: Tokens.rounding.full
                            color: Antigravity.dailyEnabled ? Colours.palette.m3primary : Colours.palette.m3onSurface
                            onClicked: Antigravity.toggleDailyLimit()
                        }

                        StyledText {
                            id: capLabel
                            anchors.centerIn: parent
                            text: Antigravity.dailyEnabled
                                  ? (Antigravity.dailyExceeded ? "Daily Cap: Hit" : `Daily Cap: ${(Antigravity.dailyBudgetWeekly * 100).toFixed(1)}%`)
                                  : "Daily Cap: Off"
                            font: Tokens.font.label.small
                            color: Antigravity.dailyEnabled
                                   ? (Antigravity.dailyExceeded ? Colours.palette.m3error : Colours.palette.m3primary)
                                   : Colours.palette.m3onSurfaceVariant
                        }
                    }
                }

                QuotaRow {
                    label: "5-Hour Limit"
                    fraction: Antigravity.gemini5h
                    resetIso: Antigravity.gemini5hReset
                }

                QuotaRow {
                    label: "Daily Limit"
                    fraction: Antigravity.dailyRemaining
                    resetIso: Antigravity.dailyReset
                    valueText: Antigravity.dailyRemainingWeekly < 0
                               ? "--"
                               : `${(Antigravity.dailyRemainingWeekly * 100).toFixed(1)}% / ${(Antigravity.dailyBudgetWeekly * 100).toFixed(1)}%`
                }

                QuotaRow {
                    label: "Weekly Limit"
                    fraction: Antigravity.geminiWeekly
                    resetIso: Antigravity.geminiWeeklyReset
                }

                // Subtle divider
                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    Layout.bottomMargin: 2
                    implicitHeight: 1
                    color: Qt.alpha(Colours.palette.m3outlineVariant, 0.35)
                }

                // Compact Claude & GPT row
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.medium

                    StyledText {
                        text: "Claude & GPT"
                        font: Tokens.font.label.small
                        color: Colours.palette.m3onSurfaceVariant
                    }

                    CompactQuotaChip {
                        Layout.fillWidth: true
                        tag: "5h"
                        fraction: Antigravity.thirdParty5h
                    }

                    CompactQuotaChip {
                        Layout.fillWidth: true
                        tag: "Wk"
                        fraction: Antigravity.thirdPartyWeekly
                    }
                }

                StyledText {
                    visible: Antigravity.error.length > 0
                    Layout.fillWidth: true
                    text: Antigravity.error
                    font: Tokens.font.label.small
                    color: Colours.palette.m3error
                    elide: Text.ElideRight
                }
            }
        }

        // ── Favourites Section (auto-shown when ≥1 chat is starred) ─────────
        ColumnLayout {
            visible: Antigravity.favorites.length > 0
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 4
                spacing: 4

                MaterialIcon {
                    text: "star"
                    fill: 1
                    fontStyle: Tokens.font.icon.small
                    color: Colours.palette.m3primary
                }

                StyledText {
                    text: "FAVOURITES"
                    font: Tokens.font.label.small
                    color: Colours.palette.m3primary
                }
            }

            StyledRect {
                Layout.fillWidth: true
                implicitHeight: favCardCol.implicitHeight + Tokens.padding.extraSmall * 2
                radius: Tokens.rounding.large
                color: Colours.tPalette.m3surfaceContainer

                ColumnLayout {
                    id: favCardCol

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Tokens.padding.extraSmall
                    anchors.rightMargin: Tokens.padding.extraSmall
                    spacing: 2

                    Flickable {
                        Layout.fillWidth: true
                        implicitHeight: Math.min(favListCol.implicitHeight, root.showAllFavorites ? 204 : favListCol.implicitHeight)
                        contentWidth: width
                        contentHeight: favListCol.implicitHeight
                        clip: true
                        interactive: contentHeight > height
                        boundsBehavior: Flickable.StopAtBounds

                        ColumnLayout {
                            id: favListCol
                            width: parent.width
                            spacing: 2

                            Repeater {
                                model: root.showAllFavorites
                                       ? Antigravity.favorites
                                       : Antigravity.favorites.slice(0, root.defaultFavLimit)

                                delegate: ChatRow {
                                    required property var modelData
                                    chat: modelData
                                }
                            }
                        }
                    }

                    ExpandToggleRow {
                        visible: Antigravity.favorites.length > root.defaultFavLimit
                        expanded: root.showAllFavorites
                        hiddenCount: Math.max(0, Antigravity.favorites.length - root.defaultFavLimit)
                        onToggled: root.showAllFavorites = !root.showAllFavorites
                    }
                }
            }
        }

        // ── Recent Chats Section ────────────────────────────────────────────
        ColumnLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 4
                spacing: 4

                MaterialIcon {
                    text: "forum"
                    fontStyle: Tokens.font.icon.small
                    color: Colours.palette.m3onSurfaceVariant
                }

                StyledText {
                    text: "RECENT CHATS"
                    font: Tokens.font.label.small
                    color: Colours.palette.m3onSurfaceVariant
                }
            }

            StyledRect {
                Layout.fillWidth: true
                implicitHeight: recentCardCol.implicitHeight + Tokens.padding.extraSmall * 2
                radius: Tokens.rounding.large
                color: Colours.tPalette.m3surfaceContainer

                ColumnLayout {
                    id: recentCardCol

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Tokens.padding.extraSmall
                    anchors.rightMargin: Tokens.padding.extraSmall
                    spacing: 2

                    StyledText {
                        visible: Antigravity.recent.length === 0
                        Layout.fillWidth: true
                        Layout.margins: Tokens.padding.small
                        text: Antigravity.available ? "No recent conversations" : "agy CLI not installed"
                        font: Tokens.font.body.small
                        color: Colours.palette.m3onSurfaceVariant
                        horizontalAlignment: Text.AlignHCenter
                    }

                    Flickable {
                        visible: Antigravity.recent.length > 0
                        Layout.fillWidth: true
                        implicitHeight: Math.min(recentListCol.implicitHeight, root.showAllRecent ? 248 : recentListCol.implicitHeight)
                        contentWidth: width
                        contentHeight: recentListCol.implicitHeight
                        clip: true
                        interactive: contentHeight > height
                        boundsBehavior: Flickable.StopAtBounds

                        ColumnLayout {
                            id: recentListCol
                            width: parent.width
                            spacing: 2

                            Repeater {
                                model: root.showAllRecent
                                       ? Antigravity.recent
                                       : Antigravity.recent.slice(0, root.defaultRecentLimit)

                                delegate: ChatRow {
                                    required property var modelData
                                    chat: modelData
                                }
                            }
                        }
                    }

                    ExpandToggleRow {
                        visible: Antigravity.recent.length > root.defaultRecentLimit
                        expanded: root.showAllRecent
                        hiddenCount: Math.max(0, Antigravity.recent.length - root.defaultRecentLimit)
                        onToggled: root.showAllRecent = !root.showAllRecent
                    }
                }
            }
        }

        // ── Launch Actions + Footer ─────────────────────────────────────────
        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.small

            IconTextButton {
                Layout.fillWidth: true
                isRound: true
                inactiveColour: Colours.palette.m3primaryContainer
                inactiveOnColour: Colours.palette.m3onPrimaryContainer
                verticalPadding: Tokens.padding.extraSmall
                icon: "add_comment"
                text: "New agy"
                onClicked: {
                    root.popouts.hasCurrent = false;
                    Antigravity.launchNew();
                }
            }

            IconTextButton {
                Layout.fillWidth: true
                isRound: true
                inactiveColour: Colours.palette.m3secondaryContainer
                inactiveOnColour: Colours.palette.m3onSecondaryContainer
                verticalPadding: Tokens.padding.extraSmall
                icon: "history"
                text: "Continue"
                onClicked: {
                    root.popouts.hasCurrent = false;
                    Antigravity.launchContinue();
                }
            }
        }

        // ── On-Demand Local LLM Card (Ollama + Claude Local + AnythingLLM) ──
        StyledRect {
            visible: Antigravity.ollamaInstalled || Antigravity.anythingLlmAvailable
            Layout.fillWidth: true
            implicitHeight: localCol.implicitHeight + Tokens.padding.small * 2
            radius: Tokens.rounding.large
            color: Colours.tPalette.m3surfaceContainer

            ColumnLayout {
                id: localCol

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Tokens.padding.medium
                anchors.rightMargin: Tokens.padding.medium
                spacing: Tokens.spacing.small

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.small

                    StyledText {
                        text: "LOCAL LLM"
                        font: Tokens.font.label.small
                        color: Colours.palette.m3onSurfaceVariant
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: {
                            if (Antigravity.localBusy)
                                return Antigravity.ollamaRunning ? "Stopping..." : "Starting Ollama...";
                            if (!Antigravity.ollamaRunning)
                                return "On-demand · Stopped";
                            if (Antigravity.loadedModel.length > 0) {
                                const gb = (Antigravity.localVramMb / 1024).toFixed(1);
                                return Antigravity.localVramMb > 0 ? `${Antigravity.loadedModel} · ${gb}G` : Antigravity.loadedModel;
                            }
                            return `Ready · ${Antigravity.localDefaultModel}`;
                        }
                        font: Tokens.font.label.small
                        color: Antigravity.ollamaRunning ? Colours.palette.m3primary : Colours.palette.m3outline
                        elide: Text.ElideRight
                    }

                    StyledRect {
                        visible: Antigravity.ollamaInstalled
                        implicitWidth: ollamaBtnLabel.implicitWidth + 14
                        implicitHeight: 20
                        radius: Tokens.rounding.full
                        color: Antigravity.ollamaRunning
                               ? Qt.alpha(Colours.palette.m3primary, 0.18)
                               : Colours.tPalette.m3surfaceContainerHighest

                        StateLayer {
                            disabled: Antigravity.localBusy
                            radius: Tokens.rounding.full
                            color: Antigravity.ollamaRunning ? Colours.palette.m3primary : Colours.palette.m3onSurface
                            onClicked: Antigravity.toggleOllama()
                        }

                        StyledText {
                            id: ollamaBtnLabel
                            anchors.centerIn: parent
                            text: Antigravity.ollamaRunning ? "Stop" : "Start"
                            font: Tokens.font.label.small
                            color: Antigravity.ollamaRunning ? Colours.palette.m3primary : Colours.palette.m3onSurfaceVariant
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spacing.small

                    IconTextButton {
                        visible: Antigravity.claudeAvailable && Antigravity.ollamaInstalled
                        Layout.fillWidth: true
                        isRound: true
                        inactiveColour: Colours.tPalette.m3surfaceContainerHigh
                        inactiveOnColour: Colours.palette.m3onSurface
                        verticalPadding: Tokens.padding.extraSmall
                        icon: "terminal"
                        text: "Claude Local"
                        onClicked: {
                            root.popouts.hasCurrent = false;
                            Antigravity.launchLocalClaude();
                        }
                    }

                    IconTextButton {
                        visible: Antigravity.anythingLlmAvailable
                        Layout.fillWidth: true
                        isRound: true
                        inactiveColour: Colours.tPalette.m3surfaceContainerHigh
                        inactiveOnColour: Colours.palette.m3onSurface
                        verticalPadding: Tokens.padding.extraSmall
                        icon: "forum"
                        text: "AnythingLLM"
                        onClicked: {
                            root.popouts.hasCurrent = false;
                            Antigravity.launchAnythingLlm();
                        }
                    }
                }

                StyledText {
                    visible: Antigravity.localLlmError.length > 0
                    Layout.fillWidth: true
                    text: Antigravity.localLlmError
                    font: Tokens.font.label.small
                    color: Colours.palette.m3error
                    elide: Text.ElideRight
                }
            }
        }

        StyledText {
            Layout.fillWidth: true
            Layout.rightMargin: 2
            text: Antigravity.formatUpdatedAgo()
            font: Tokens.font.label.small
            color: Colours.palette.m3outline
            horizontalAlignment: Text.AlignRight
        }
    }

    // ── Reusable Subcomponents ──────────────────────────────────────────────
    component QuotaRow: ColumnLayout {
        id: qRow

        required property string label
        required property real fraction
        required property string resetIso
        property string valueText: ""

        readonly property real clamped: Math.max(0, Math.min(1, fraction))
        readonly property color fillColour: Antigravity.quotaColour(fraction)
        readonly property string countdown: Antigravity.formatCountdown(resetIso)

        Layout.fillWidth: true
        spacing: 4

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.small

            StyledText {
                Layout.fillWidth: true
                text: qRow.label
                font: Tokens.font.body.small
                color: Colours.palette.m3onSurface
                elide: Text.ElideRight
            }

            StyledText {
                visible: qRow.countdown.length > 0
                text: `resets ${qRow.countdown}`
                font: Tokens.font.label.small
                color: Colours.palette.m3outline
            }

            StyledText {
                text: qRow.valueText.length > 0 ? qRow.valueText : Antigravity.formatPct(qRow.fraction)
                font: Tokens.font.body.builders.small.weight(Font.DemiBold).build()
                color: qRow.fillColour
            }
        }

        StyledRect {
            Layout.fillWidth: true
            implicitHeight: 7
            radius: Tokens.rounding.full
            color: Colours.tPalette.m3surfaceContainerHighest
            clip: true

            StyledRect {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: qRow.fraction < 0 ? 0 : Math.round(parent.width * qRow.clamped)
                radius: Tokens.rounding.full
                color: qRow.fillColour

                Behavior on width {
                    Anim {}
                }
            }
        }
    }

    component CompactQuotaChip: RowLayout {
        id: chip

        required property string tag
        required property real fraction

        readonly property real clamped: Math.max(0, Math.min(1, fraction))
        readonly property color fillColour: Antigravity.quotaColour(fraction)

        spacing: 5

        StyledText {
            text: chip.tag
            font: Tokens.font.label.small
            color: Colours.palette.m3outline
        }

        StyledRect {
            Layout.fillWidth: true
            implicitHeight: 5
            radius: Tokens.rounding.full
            color: Colours.tPalette.m3surfaceContainerHighest
            clip: true

            StyledRect {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: chip.fraction < 0 ? 0 : Math.round(parent.width * chip.clamped)
                radius: Tokens.rounding.full
                color: chip.fillColour

                Behavior on width {
                    Anim {}
                }
            }
        }

        StyledText {
            text: Antigravity.formatPct(chip.fraction)
            font: Tokens.font.label.small
            color: Colours.palette.m3onSurfaceVariant
        }
    }

    component ExpandToggleRow: Item {
        id: expandRow

        required property bool expanded
        required property int hiddenCount
        signal toggled

        Layout.fillWidth: true
        implicitHeight: 28

        StateLayer {
            radius: Tokens.rounding.small
            color: Colours.palette.m3primary
            onClicked: expandRow.toggled()
        }

        RowLayout {
            anchors.centerIn: parent
            spacing: 4

            MaterialIcon {
                text: expandRow.expanded ? "expand_less" : "expand_more"
                fontStyle: Tokens.font.icon.small
                color: Colours.palette.m3primary
            }

            StyledText {
                text: expandRow.expanded ? "Show less" : `Show more (${expandRow.hiddenCount})`
                font: Tokens.font.label.small
                color: Colours.palette.m3primary
            }
        }
    }

    component ChatRow: Item {
        id: rowItem

        required property var chat

        readonly property string cid: String(chat?.id || "")
        readonly property string title: String(chat?.title || "Untitled chat")
        readonly property bool isFav: Boolean(chat?.favorite)
        readonly property bool isActive: String(chat?.status || "") === "active"
        readonly property string ageText: Antigravity.formatAge(Number(chat?.modifiedEpoch || 0))

        Layout.fillWidth: true
        implicitHeight: 34

        RowLayout {
            anchors.fill: parent
            spacing: 2

            // Clickable chat launcher area
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                StateLayer {
                    radius: Tokens.rounding.small
                    color: Colours.palette.m3onSurface
                    onClicked: {
                        root.popouts.hasCurrent = false;
                        Antigravity.launchChat(rowItem.cid);
                    }
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 6
                    spacing: 6

                    // Active session dot
                    Rectangle {
                        visible: rowItem.isActive
                        implicitWidth: 7
                        implicitHeight: 7
                        radius: 4
                        color: Colours.palette.m3primary
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: rowItem.title
                        font: Tokens.font.body.small
                        color: rowItem.isActive ? Colours.palette.m3primary : Colours.palette.m3onSurface
                        elide: Text.ElideRight
                    }

                    StyledText {
                        visible: rowItem.ageText.length > 0
                        text: rowItem.ageText
                        font: Tokens.font.label.small
                        color: Colours.palette.m3outline
                    }
                }
            }

            // Star / unstar toggle (keeps popout open!)
            Item {
                implicitWidth: 28
                implicitHeight: 28

                StateLayer {
                    radius: Tokens.rounding.full
                    color: rowItem.isFav ? Colours.palette.m3primary : Colours.palette.m3onSurface
                    onClicked: Antigravity.toggleFavorite(rowItem.cid, rowItem.title)
                }

                MaterialIcon {
                    anchors.centerIn: parent
                    text: "star"
                    fill: rowItem.isFav ? 1 : 0
                    fontStyle: Tokens.font.icon.small
                    color: rowItem.isFav ? Colours.palette.m3primary : Colours.palette.m3outline

                    Behavior on fill {
                        Anim {
                            type: Anim.DefaultEffects
                        }
                    }
                }
            }
        }
    }
}
