import QtQuick

Item {
    id: view

    clip: true

    required property bool hasTrack
    required property var clockDate
    required property bool showWorkspaceToast
    required property string workspaceToastName
    required property string batteryLabel
    required property bool batteryLow
    required property bool islandHidden
    required property int cpuUsagePercent
    required property int memoryUsagePercent
    required property string trackTitle
    required property string trackArtist
    required property string artworkUrl
    required property bool isPlaying
    required property bool canGoPrevious
    required property bool canTogglePlaying
    required property bool canGoNext
    required property bool canSeek
    required property bool positionSupported
    required property var visualizerLevels
    required property real trackLength
    required property real position
    required property real progress
    required property string elapsedText
    required property string durationText
    required property bool visualizerEnabled
    required property bool animationsEnabled
    required property color accentColor

    signal previousRequested()
    signal togglePlayingRequested()
    signal nextRequested()
    signal seekRequested(positionSeconds: real)

    readonly property string systemInfoLabel: {
        var label = ""

        if (cpuUsagePercent >= 0)
            label = "CPU " + cpuUsagePercent + "%"

        if (memoryUsagePercent >= 0)
            label += (label ? " · " : "") + "RAM " + memoryUsagePercent + "%"

        return label
    }

    opacity: view.visible ? 1 : 0

    Behavior on opacity {
        enabled: view.animationsEnabled && view.visible

        NumberAnimation {
            duration: 160
            easing.type: Easing.OutCubic
        }
    }

    Column {
        visible: !view.hasTrack

        anchors.centerIn: parent

        spacing: 5

        Text {
            anchors.horizontalCenter: parent.horizontalCenter

            text: Qt.formatDateTime(view.clockDate, "HH:mm")

            color: "#f5f5f5"

            font.pixelSize: 24
            font.bold: true
        }

        Text {
            objectName: "external-workspace-text"
            anchors.horizontalCenter: parent.horizontalCenter

            text:
                view.showWorkspaceToast
                ? "Workspace · " + view.workspaceToastName
                : view.batteryLabel
                ? "Battery · " + view.batteryLabel
                : "Your desktop. Your control."
            textFormat: Text.PlainText

            color:
                view.batteryLow && view.batteryLabel
                ? view.accentColor : "#a0a0a0"
            font.pixelSize: 11
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter

            visible: view.systemInfoLabel.length > 0
            text: view.systemInfoLabel

            color: "#777777"
            font.pixelSize: 8
        }
    }

    Column {
        visible: view.hasTrack

        anchors.fill: parent
        anchors.margins: 14

        spacing: 8

        Item {
            width: parent.width
            height: 58

            Row {
                anchors.centerIn: parent

                spacing: 10

                AlbumArt {
                    side: 52
                    artworkUrl: view.artworkUrl
                    accentColor: view.accentColor

                    anchors.verticalCenter: parent.verticalCenter
                }

                Column {
                    width: 190

                    spacing: 5

                    anchors.verticalCenter: parent.verticalCenter

                    MarqueeText {
                        width: parent.width
                        height: 17

                        textValue: view.trackTitle

                        textColor: "#f5f5f5"

                        pixelSize: 12
                        bold: true
                        animationsEnabled: view.animationsEnabled

                        active: view.hasTrack && view.visible
                        paused: view.islandHidden
                    }

                    MarqueeText {
                        width: parent.width
                        height: 14

                        textValue: view.trackArtist || "Unknown Artist"

                        textColor: "#a0a0a0"

                        pixelSize: 10
                        animationsEnabled: view.animationsEnabled

                        active: view.hasTrack && view.visible
                        paused: view.islandHidden
                    }
                }

                AudioBars {
                    levels: view.visualizerLevels
                    visible: view.visualizerEnabled
                    width: view.visualizerEnabled ? 38 : 0
                    height: view.visualizerEnabled ? 38 : 0
                    animationsEnabled:
                        view.animationsEnabled &&
                        view.visible &&
                        view.hasTrack &&
                        view.visualizerEnabled
                    accentColor: view.accentColor

                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter

            spacing: 20

            Item {
                width: 38
                height: 34

                Rectangle {
                    anchors.fill: parent
                    radius: 10
                    color: previousMouseArea.pressed
                           ? "#45191e"
                           : previousMouseArea.containsMouse ? "#301216" : "transparent"
                    border.color: previousMouseArea.pressed
                                  ? view.accentColor
                                  : previousMouseArea.containsMouse ? "#8f2028" : "transparent"
                    border.width: previousMouseArea.containsMouse ? 1 : 0
                }

                Text {
                    anchors.centerIn: parent

                    text: "‹"

                    color: view.canGoPrevious ? view.accentColor : "#555555"

                    font.pixelSize: 27
                }

                MouseArea {
                    id: previousMouseArea

                    anchors.fill: parent

                    enabled: view.canGoPrevious
                    hoverEnabled: true

                    onClicked: view.previousRequested()
                }
            }

            Item {
                width: 38
                height: 34

                Rectangle {
                    anchors.fill: parent
                    radius: 10
                    color: !view.canTogglePlaying
                           ? "transparent"
                           : playMouseArea.pressed
                             ? "#45191e"
                             : playMouseArea.containsMouse ? "#301216" : "transparent"
                    border.color: playMouseArea.pressed
                                  ? view.accentColor
                                  : playMouseArea.containsMouse ? "#8f2028" : "transparent"
                    border.width: playMouseArea.containsMouse ? 1 : 0
                }

                Text {
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: 2

                    text: view.isPlaying ? "Ⅱ" : "▶"

                    color: view.canTogglePlaying ? "#f5f5f5" : "#666666"
                    font.pixelSize: 19
                }

                MouseArea {
                    id: playMouseArea

                    anchors.fill: parent

                    enabled: view.canTogglePlaying
                    hoverEnabled: true

                    onClicked: view.togglePlayingRequested()
                }
            }

            Item {
                width: 38
                height: 34

                Rectangle {
                    anchors.fill: parent
                    radius: 10
                    color: nextMouseArea.pressed
                           ? "#45191e"
                           : nextMouseArea.containsMouse ? "#301216" : "transparent"
                    border.color: nextMouseArea.pressed
                                  ? view.accentColor
                                  : nextMouseArea.containsMouse ? "#8f2028" : "transparent"
                    border.width: nextMouseArea.containsMouse ? 1 : 0
                }

                Text {
                    anchors.centerIn: parent

                    text: "›"

                    color: view.canGoNext ? view.accentColor : "#555555"

                    font.pixelSize: 27
                }

                MouseArea {
                    id: nextMouseArea

                    anchors.fill: parent

                    enabled: view.canGoNext
                    hoverEnabled: true

                    onClicked: view.nextRequested()
                }
            }
        }

        Item {
            width: parent.width
            height: 18

            visible: view.trackLength > 0 && view.positionSupported

            Row {
                anchors.fill: parent
                spacing: 6

                Text {
                    width: 36
                    height: parent.height

                    text: view.elapsedText
                    color: "#a0a0a0"
                    font.pixelSize: 8
                    verticalAlignment: Text.AlignVCenter
                }

                Item {
                    id: progressTrack

                    width: parent.width - 84
                    height: parent.height

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: 3
                        radius: 2
                        color: "#383838"
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width * view.progress
                        height: 3
                        radius: 2
                        color: view.accentColor
                    }

                    MouseArea {
                        anchors.fill: parent

                        function seekAt(x: real): void {
                            if (view.canSeek) {
                                view.seekRequested(
                                    view.trackLength *
                                    Math.max(0, Math.min(1, x / width))
                                )
                            }
                        }

                        onPressed: mouse => seekAt(mouse.x)
                        onPositionChanged: mouse => {
                            if (pressed)
                                seekAt(mouse.x)
                        }
                    }
                }

                Text {
                    width: 36
                    height: parent.height

                    text: view.durationText
                    color: "#a0a0a0"
                    font.pixelSize: 8
                    horizontalAlignment: Text.AlignRight
                    verticalAlignment: Text.AlignVCenter
                }
            }
        }

        Text {
            objectName: "external-workspace-text"
            width: parent.width
            anchors.horizontalCenter: parent.horizontalCenter

            text:
                view.showWorkspaceToast
                ? "DESKTOP · " + view.workspaceToastName
                : view.isPlaying ? "NOW PLAYING" : "PAUSED"
            textFormat: Text.PlainText

            color: view.accentColor

            font.pixelSize: 8
            font.bold: true
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }
    }
}
