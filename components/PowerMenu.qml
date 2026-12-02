import QtQuick

Item {
    id: menu

    property color accentColor: "#e53945"
    property string pendingAction: ""

    signal closeRequested()
    signal settingsRequested()
    signal actionConfirmed(string action)

    onVisibleChanged: {
        if (!visible)
            pendingAction = ""
    }

    function confirmText(action: string): string {
        switch (action) {
            case "lock":
                return "Lock your session?"
            case "sleep":
                return "Suspend your laptop?"
            case "logout":
                return "Log out of your session?"
            case "restart":
                return "Restart your laptop?"
            case "shutdown":
                return "Shut down your laptop?"
        }

        return ""
    }

    Column {
        anchors.fill: parent
        anchors.margins: 14

        spacing: 8

        Item {
            width: parent.width
            height: 20

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter

                text: "POWER CENTER"

                color: "#f5f5f5"

                font.pixelSize: 12
                font.bold: true
            }

            Text {
                id: closeLabel

                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter

                text: "×"

                color: closeMouseArea.pressed
                       ? menu.accentColor
                       : closeMouseArea.containsMouse ? "#f5f5f5" : "#a0a0a0"

                font.pixelSize: 20

                MouseArea {
                    id: closeMouseArea

                    anchors.fill: parent
                    hoverEnabled: true

                    onClicked: menu.closeRequested()
                }
            }

            Rectangle {
                id: settingsButton

                anchors.right: closeLabel.left
                anchors.rightMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                width: 20
                height: 20
                radius: 8

                Accessible.name: "Open Orbyte settings"
                Accessible.role: Accessible.Button

                color: "transparent"
                border.width: 0

                Text {
                    anchors.centerIn: parent
                    text: "⚙"
                    color: settingsMouseArea.pressed
                           ? "#f5f5f5"
                           : settingsMouseArea.containsMouse ? menu.accentColor : "#a0a0a0"
                    font.pixelSize: 15
                }

                MouseArea {
                    id: settingsMouseArea

                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: menu.settingsRequested()
                }
            }
        }

        Item {
            visible: menu.pendingAction === ""

            width: parent.width
            height: 82

            Row {
                anchors.centerIn: parent

                spacing: 8

                Repeater {
                    model: [
                        { name: "Lock",     icon: "▣", action: "lock" },
                        { name: "Sleep",    icon: "☾", action: "sleep" },
                        { name: "Logout",   icon: "⇥", action: "logout" },
                        { name: "Restart",  icon: "⟳", action: "restart" },
                        { name: "Shutdown", icon: "⏻", action: "shutdown" }
                    ]

                    delegate: Rectangle {
                        required property var modelData

                        width: 76
                        height: 82

                        radius: 16

                        color:
                            actionMouseArea.pressed
                            ? "#45191e"
                            : actionMouseArea.containsMouse
                              ? (modelData.action === "shutdown" ? "#3a171b" : "#242424")
                              : (modelData.action === "shutdown" ? "#301216" : "#181818")

                        border.color:
                            actionMouseArea.pressed
                            ? menu.accentColor
                            : actionMouseArea.containsMouse
                              ? "#8f2028"
                              : (modelData.action === "shutdown" ? menu.accentColor : "#383838")

                        Column {
                            anchors.centerIn: parent

                            spacing: 8

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter

                                text: modelData.icon

                                color: menu.accentColor
                                font.pixelSize: 25
                            }

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter

                                text: modelData.name

                                color: "#eeeeee"
                                font.pixelSize: 10
                            }
                        }

                        MouseArea {
                            id: actionMouseArea

                            anchors.fill: parent
                            hoverEnabled: true

                            onClicked: menu.pendingAction = modelData.action
                        }
                    }
                }
            }
        }

        Column {
            visible: menu.pendingAction !== ""

            width: parent.width
            spacing: 12

            Text {
                width: parent.width

                text: menu.confirmText(menu.pendingAction)

                color: "#f5f5f5"
                font.pixelSize: 13

                horizontalAlignment: Text.AlignHCenter
            }

            Row {
                anchors.horizontalCenter: parent.horizontalCenter

                spacing: 12

                Rectangle {
                    width: 115
                    height: 36

                    radius: 12

                    color: cancelMouseArea.pressed
                           ? "#383838"
                           : cancelMouseArea.containsMouse ? "#2d2d2d" : "#222222"
                    border.color: cancelMouseArea.pressed
                                  ? "#8f2028"
                                  : cancelMouseArea.containsMouse ? "#666666" : "#444444"

                    Text {
                        anchors.centerIn: parent

                        text: "CANCEL"

                        color: "#eeeeee"
                        font.pixelSize: 11
                    }

                    MouseArea {
                        id: cancelMouseArea

                        anchors.fill: parent
                        hoverEnabled: true

                        onClicked: menu.pendingAction = ""
                    }
                }

                Rectangle {
                    width: 115
                    height: 36

                    radius: 12

                    color: confirmMouseArea.pressed
                           ? "#4a191f"
                           : confirmMouseArea.containsMouse ? "#42181d" : "#351316"
                    border.color: confirmMouseArea.pressed ? "#f05a64" : menu.accentColor

                    Text {
                        anchors.centerIn: parent

                        text: "CONFIRM"

                        color: confirmMouseArea.pressed ? "#f5f5f5" : menu.accentColor

                        font.pixelSize: 11
                        font.bold: true
                    }

                    MouseArea {
                        id: confirmMouseArea

                        anchors.fill: parent
                        hoverEnabled: true

                        onClicked: {
                            var action = menu.pendingAction
                            menu.pendingAction = ""
                            menu.actionConfirmed(action)
                        }
                    }
                }
            }
        }
    }
}
