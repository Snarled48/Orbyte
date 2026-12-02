import QtQuick
import Quickshell
import "../services"

PanelWindow {
    id: island

    required property var settings
    required property var modelData
    required property bool islandHidden
    required property int panelOffset
    required property var clockDate
    required property string batteryLabel
    required property bool batteryLow
    required property int cpuUsagePercent
    required property int memoryUsagePercent
    required property bool workspaceToastVisible
    required property string workspaceToastScreen
    required property string workspaceToastName
    required property bool notificationPeekVisible
    required property string notificationAppName
    required property string notificationSummary
    required property Spotify spotifyService
    required property var visualizerLevels

    signal powerActionRequested(string action)
    signal settingsRequested()
    signal progressRowVisibilityChanged(string screenName, bool visible)
    signal systemInfoVisibilityChanged(string screenName, bool needed)

    readonly property color accentColor:
        settings.useWallpaperAccent
        ? wallpaperAccent.accentColor
        : settings.accentColor
    readonly property string screenName: modelData.name
    readonly property bool showWorkspaceToast:
        settings.workspaceEnabled &&
        workspaceToastVisible &&
        workspaceToastScreen === modelData.name
    readonly property bool progressRowVisible:
        !island.islandHidden &&
        island.expanded &&
        !island.powerMode &&
        island.spotifyService.positionSupported &&
        island.spotifyService.trackLength > 0

    readonly property bool systemInfoNeeded:
        island.visible &&
        !island.islandHidden &&
        island.expanded &&
        !island.powerMode &&
        !(island.settings.spotifyEnabled && island.spotifyService.hasTrack)

    readonly property bool showNotificationPeek:
        settings.notificationsEnabled &&
        notificationPeekVisible &&
        !islandHidden &&
        !expanded &&
        !powerMode

    property bool expanded: false
    property bool powerMode: false

    screen: modelData

    // Stay below Plasma panels, popups, and the desktop shell.
    aboveWindows: false
    focusable: false

    exclusionMode: ExclusionMode.Ignore

    mask: Region {
        item: pill
    }

    anchors {
        top: true
    }

    implicitWidth: 500
    implicitHeight: 220

    color: "transparent"

    onIslandHiddenChanged: {
        if (islandHidden) {
            expanded = false
            powerMode = false
        }
    }

    onProgressRowVisibleChanged:
        progressRowVisibilityChanged(screenName, progressRowVisible)

    onSystemInfoNeededChanged:
        systemInfoVisibilityChanged(screenName, systemInfoNeeded)

    Component.onCompleted: {
        progressRowVisibilityChanged(screenName, progressRowVisible)
        systemInfoVisibilityChanged(screenName, systemInfoNeeded)
    }

    Component.onDestruction: {
        progressRowVisibilityChanged(screenName, false)
        systemInfoVisibilityChanged(screenName, false)
    }

    Connections {
        target: island.settings

        function onPowerMenuEnabledChanged(): void {
            if (!island.settings.powerMenuEnabled)
                island.powerMode = false
        }
    }

    WallpaperAccent {
        id: wallpaperAccent

        anchors.centerIn: parent
        z: -1

        screenName:
            island.settings.useWallpaperAccent
            ? island.modelData.name : ""
        fallbackColor: island.settings.accentColor
    }

    Rectangle {
        id: pill

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top

        // Slides up off the screen + fades when hidden.
        anchors.topMargin:
            island.islandHidden
            ? -(height + 12)
            : island.settings.topMargin + island.panelOffset
        opacity: island.islandHidden ? 0 : 1

        Behavior on anchors.topMargin {
            enabled: island.settings.animationsEnabled

            NumberAnimation {
                duration: 300
                easing.type: Easing.OutCubic
            }
        }

        Behavior on opacity {
            enabled: island.settings.animationsEnabled

            NumberAnimation {
                duration: 200
            }
        }

        width: island.powerMode ? 460 :
            island.showNotificationPeek ? 300 :
            island.settings.spotifyEnabled && island.spotifyService.hasTrack
            ? (island.expanded ? 440 : 370)
            : (island.expanded ? 260 : 164)

        height: island.powerMode ? 150 :
            island.showNotificationPeek ? 64 :
            island.settings.spotifyEnabled && island.spotifyService.hasTrack
            ? (island.expanded ? 176 : 58)
            : (island.expanded ? 100 : 46)

        radius: island.powerMode ? 28 :
            island.expanded ? 28 : 23

        color: island.settings.pillColor

        border.color: "#8f2028"
        border.width: 1

        Behavior on width {
            enabled: island.settings.animationsEnabled

            NumberAnimation {
                duration: 350
                easing.type: Easing.OutCubic
            }
        }

        Behavior on height {
            enabled: island.settings.animationsEnabled

            NumberAnimation {
                duration: 350
                easing.type: Easing.OutCubic
            }
        }

        Behavior on radius {
            enabled: island.settings.animationsEnabled

            NumberAnimation {
                duration: 250
            }
        }

        MouseArea {
            anchors.fill: parent

            enabled: !island.powerMode

            onClicked: {
                island.expanded = !island.expanded
            }
        }

        Column {
            visible: island.showNotificationPeek

            width: parent.width - 28
            anchors.centerIn: parent

            spacing: 2

            Text {
                width: parent.width

                text: island.notificationAppName
                textFormat: Text.PlainText
                color: island.accentColor
                font.pixelSize: 8
                font.bold: true
                elide: Text.ElideRight
            }

            Text {
                width: parent.width

                text: island.notificationSummary
                textFormat: Text.PlainText
                color: "#f5f5f5"
                font.pixelSize: 10
                elide: Text.ElideRight
            }
        }

        CompactView {
            anchors.fill: parent

            visible:
                !island.islandHidden &&
                !island.powerMode &&
                !island.expanded &&
                !island.showNotificationPeek

            hasTrack:
                island.settings.spotifyEnabled &&
                island.spotifyService.hasTrack
            clockDate: island.clockDate
            showWorkspaceToast: island.showWorkspaceToast
            workspaceToastName: island.workspaceToastName
            batteryLabel:
                island.settings.batteryEnabled
                ? island.batteryLabel : ""
            batteryLow:
                island.settings.batteryEnabled &&
                island.batteryLow
            islandHidden: island.islandHidden
            trackTitle: island.spotifyService.trackTitle
            trackArtist: island.spotifyService.trackArtist
            artworkUrl: island.spotifyService.artworkUrl
            isPlaying: island.spotifyService.isPlaying
            canTogglePlaying: island.spotifyService.canTogglePlaying
            visualizerLevels: island.visualizerLevels
            visualizerEnabled: island.settings.visualizerEnabled
            animationsEnabled: island.settings.animationsEnabled
            accentColor: island.accentColor

            onTogglePlayingRequested: island.spotifyService.togglePlaying()
        }

        ExpandedView {
            anchors.fill: parent

            visible:
                !island.islandHidden &&
                !island.powerMode &&
                island.expanded

            hasTrack:
                island.settings.spotifyEnabled &&
                island.spotifyService.hasTrack
            clockDate: island.clockDate
            showWorkspaceToast: island.showWorkspaceToast
            workspaceToastName: island.workspaceToastName
            batteryLabel:
                island.settings.batteryEnabled
                ? island.batteryLabel : ""
            batteryLow:
                island.settings.batteryEnabled &&
                island.batteryLow
            cpuUsagePercent: island.cpuUsagePercent
            memoryUsagePercent: island.memoryUsagePercent
            islandHidden: island.islandHidden
            trackTitle: island.spotifyService.trackTitle
            trackArtist: island.spotifyService.trackArtist
            artworkUrl: island.spotifyService.artworkUrl
            isPlaying: island.spotifyService.isPlaying
            canGoPrevious: island.spotifyService.canGoPrevious
            canTogglePlaying: island.spotifyService.canTogglePlaying
            canGoNext: island.spotifyService.canGoNext
            canSeek: island.spotifyService.canSeek
            positionSupported: island.spotifyService.positionSupported
            visualizerLevels: island.visualizerLevels
            trackLength: island.spotifyService.trackLength
            position: island.spotifyService.position
            progress: island.spotifyService.progress
            elapsedText: island.spotifyService.formatTime(
                island.spotifyService.position
            )
            durationText: island.spotifyService.formatTime(
                island.spotifyService.trackLength
            )
            visualizerEnabled: island.settings.visualizerEnabled
            animationsEnabled: island.settings.animationsEnabled
            accentColor: island.accentColor

            onPreviousRequested: island.spotifyService.previous()
            onTogglePlayingRequested: island.spotifyService.togglePlaying()
            onNextRequested: island.spotifyService.next()
            onSeekRequested: positionSeconds =>
                island.spotifyService.seekTo(positionSeconds)
        }

        // --------------------------------------------------
        // POWER BUTTON
        // --------------------------------------------------

        Rectangle {
            visible: !island.powerMode && island.settings.powerMenuEnabled

            width: 28
            height: 28

            radius: 14

            anchors.right: parent.right
            anchors.rightMargin: 7

            anchors.verticalCenter: parent.verticalCenter

            color: "#301216"
            border.color: "#8f2028"

            Text {
                anchors.centerIn: parent

                anchors.horizontalCenterOffset: -0.5
                anchors.verticalCenterOffset: 3

                text: "⏻"

                color: island.accentColor
                font.pixelSize: 19
            }

            MouseArea {
                anchors.fill: parent

                onClicked: {
                    island.powerMode = true
                }
            }
        }

        PowerMenu {
            anchors.fill: parent
            visible:
                island.powerMode &&
                island.settings.powerMenuEnabled
            accentColor: island.accentColor

            onCloseRequested: island.powerMode = false
            onSettingsRequested: {
                island.powerMode = false
                island.settingsRequested()
            }
            onActionConfirmed: action => {
                island.powerMode = false
                island.powerActionRequested(action)
            }
        }
    }
}
