import QtQuick
import QtQuick.Effects

Item {
    id: artBox

    property int side: 42
    property string artworkUrl: ""
    property color accentColor: "#e53945"

    width: side
    height: side

    Rectangle {
        anchors.fill: parent
        radius: 10
        color: "#301216"
    }

    Image {
        id: artSource

        anchors.fill: parent

        source: artBox.artworkUrl

        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: true
        visible: false

        sourceSize.width: 192
        sourceSize.height: 192

        onStatusChanged: {
            if (status === Image.Error)
                console.warn("Album artwork failed to load")
        }
    }

    Item {
        id: maskItem

        anchors.fill: parent
        visible: false
        layer.enabled: true

        Rectangle {
            anchors.fill: parent
            radius: 10
            color: "black"
        }
    }

    MultiEffect {
        id: artEffect

        anchors.fill: parent

        source: artSource

        maskEnabled: true
        maskSource: maskItem
        autoPaddingEnabled: false

        visible: artSource.status === Image.Ready
    }

    Text {
        anchors.centerIn: parent

        visible: artSource.status !== Image.Ready

        text: "♫"
        color: artBox.accentColor
        font.pixelSize: artBox.side * 0.55
    }

    Rectangle {
        anchors.fill: parent

        radius: 10
        color: "transparent"

        border.color: "#593034"
        border.width: 1
    }
}
