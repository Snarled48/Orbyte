import QtQuick

Item {
    id: bars

    property var levels: [0, 0, 0, 0, 0, 0]
    property bool animationsEnabled: true
    property color accentColor: "#e53945"

    width: 38
    height: 26

    Row {
        anchors.centerIn: parent

        height: parent.height
        spacing: 2

        Repeater {
            model: bars.levels

            delegate: Rectangle {
                required property var modelData

                width: 4

                height: Math.max(
                    3,
                    Math.max(0, Math.min(1, Number(modelData))) *
                    (bars.height - 4)
                )

                radius: 2
                color: bars.accentColor

                anchors.verticalCenter: parent.verticalCenter

                Behavior on height {
                    enabled: bars.animationsEnabled

                    NumberAnimation {
                        duration: 75
                        easing.type: Easing.OutCubic
                    }
                }
            }
        }
    }
}
