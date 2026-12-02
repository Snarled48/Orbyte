import QtQuick

Item {
    id: view

    required property bool hasTrack
    required property var clockDate
    required property bool showWorkspaceToast
    required property string workspaceToastName
    required property string batteryLabel
    required property bool batteryLow
    required property bool islandHidden
    required property string trackTitle
    required property string trackArtist
    required property string artworkUrl
    required property bool isPlaying
    required property bool canTogglePlaying
    required property var visualizerLevels
    required property bool visualizerEnabled
    required property bool animationsEnabled
    required property color accentColor

    signal togglePlayingRequested()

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

        spacing: 0

        Text {
            anchors.horizontalCenter: parent.horizontalCenter

            text: Qt.formatDateTime(view.clockDate, "HH:mm")

            color: "#f5f5f5"

            font.pixelSize: 16
            font.bold: true
        }

        Text {
            objectName: "external-workspace-text"
            anchors.horizontalCenter: parent.horizontalCenter

            text:
                view.showWorkspaceToast
                ? "DESKTOP · " + view.workspaceToastName
                : Qt.formatDateTime(view.clockDate, "ddd, dd MMM") +
                  (view.batteryLabel ? " · " + view.batteryLabel : "")
            textFormat: Text.PlainText

            color: view.batteryLow ? view.accentColor : "#a0a0a0"

            font.pixelSize: 9
            elide: Text.ElideRight
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
        }
    }

    Row {
        visible: view.hasTrack

        anchors.centerIn: parent

        spacing: 8

        AlbumArt {
            side: 34
            artworkUrl: view.artworkUrl
            accentColor: view.accentColor

            anchors.verticalCenter: parent.verticalCenter
        }

        Column {
            width: 130

            spacing: 1

            anchors.verticalCenter: parent.verticalCenter

            MarqueeText {
                width: parent.width
                height: 15

                textValue: view.trackTitle

                textColor: "#f5f5f5"
                pixelSize: 10
                bold: true
                animationsEnabled: view.animationsEnabled

                active: view.hasTrack && view.visible
                paused: view.islandHidden
            }

            MarqueeText {
                width: parent.width
                height: 12

                textValue:
                    view.showWorkspaceToast
                    ? "DESKTOP · " + view.workspaceToastName
                    : view.trackArtist || "Unknown Artist"

                textColor: "#a0a0a0"
                pixelSize: 8
                animationsEnabled: view.animationsEnabled

                active: view.hasTrack && view.visible
                paused: view.islandHidden
            }
        }

        AudioBars {
            levels: view.visualizerLevels
            visible: view.visualizerEnabled
            width: view.visualizerEnabled ? 38 : 0
            height: view.visualizerEnabled ? 26 : 0
            animationsEnabled:
                view.animationsEnabled &&
                view.visible &&
                view.hasTrack &&
                view.visualizerEnabled
            accentColor: view.accentColor

            anchors.verticalCenter: parent.verticalCenter
        }

        Rectangle {
            width: 24
            height: 26

            radius: 9
            color: !view.canTogglePlaying
                   ? "#202020"
                   : playMouseArea.pressed
                     ? "#45191e"
                     : playMouseArea.containsMouse ? "#301216" : "#241013"

            anchors.verticalCenter: parent.verticalCenter

            Text {
                anchors.centerIn: parent

                text: view.isPlaying ? "Ⅱ" : "▶"

                color: view.canTogglePlaying ? view.accentColor : "#666666"
                font.pixelSize: 12
            }

            MouseArea {
                id: playMouseArea

                anchors.fill: parent
                enabled: view.canTogglePlaying
                hoverEnabled: true

                onClicked: view.togglePlayingRequested()
            }
        }
    }
}
