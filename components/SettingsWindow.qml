import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

FloatingWindow {
    id: window

    required property var settings
    property bool pillColorInvalid: false
    property bool accentColorInvalid: false
    readonly property string persistenceState: settings.persistenceState
    readonly property string persistenceMessage: settings.persistenceMessage
    readonly property bool persistenceNoticeVisible:
        persistenceMessage !== ""

    title: "ORBYTE SETTINGS"
    visible: false
    implicitWidth: 420
    implicitHeight: 520
    minimumSize: Qt.size(380, 480)
    color: "#101010"

    Component {
        id: booleanSettingDelegate

        RowLayout {
            id: settingRow

            required property var modelData
            Layout.fillWidth: true
            Layout.preferredHeight: 32

            Text {
                Layout.fillWidth: true
                text: settingRow.modelData.label
                color: "#e5e5e5"
                font.pixelSize: 12
            }

            Switch {
                id: settingSwitch

                implicitWidth: 42
                implicitHeight: 24
                focusPolicy: Qt.StrongFocus
                Accessible.name: settingRow.modelData.label

                onToggled:
                    window.settings[settingRow.modelData.setter](checked)

                Binding {
                    target: settingSwitch
                    property: "checked"
                    value: window.settings[settingRow.modelData.key]
                }

                indicator: Rectangle {
                    x: (settingSwitch.width - width) / 2
                    y: (settingSwitch.height - height) / 2
                    width: 40
                    height: 22
                    radius: 11
                    color: settingSwitch.checked
                           ? window.settings.accentColor : "#282828"
                    border.color: settingSwitch.checked
                                  ? window.settings.accentColor : "#484848"

                    Rectangle {
                        x: settingSwitch.checked ? parent.width - width - 3 : 3
                        y: 3
                        width: 16
                        height: 16
                        radius: 8
                        color: "#f5f5f5"
                    }
                }

                contentItem: Item {}
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        color: "#101010"
        border.color: "#383838"
        border.width: 1
        radius: 14
        clip: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 34

                Text {
                    Layout.fillWidth: true
                    text: "Settings"
                    color: "#f5f5f5"
                    font.pixelSize: 16
                    font.bold: true
                    verticalAlignment: Text.AlignVCenter
                }

                Button {
                    id: closeButton

                    text: "×"
                    implicitWidth: 30
                    implicitHeight: 30
                    onClicked: window.visible = false

                    background: Rectangle {
                        radius: 9
                        color: closeButton.hovered ? "#301216" : "transparent"
                        border.color: closeButton.hovered ? "#8f2028" : "transparent"
                    }

                    contentItem: Text {
                        text: closeButton.text
                        color: "#b8b8b8"
                        font.pixelSize: 20
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }
            }

            Rectangle {
                id: persistenceNotice

                visible: window.persistenceNoticeVisible
                Layout.fillWidth: true
                Layout.preferredHeight:
                    visible ? persistenceNoticeText.implicitHeight + 14 : 0
                radius: 8
                color: window.persistenceState === "writable" ||
                       window.persistenceState === "loading"
                       ? "#282313" : "#301719"
                border.color: window.persistenceState === "writable" ||
                              window.persistenceState === "loading"
                              ? "#665122" : "#71343a"

                Text {
                    id: persistenceNoticeText

                    anchors.fill: parent
                    anchors.margins: 7
                    text: window.persistenceMessage
                    color: window.persistenceState === "writable" ||
                           window.persistenceState === "loading"
                           ? "#e5c779" : "#efb0b4"
                    font.pixelSize: 10
                    wrapMode: Text.Wrap
                }
            }

            TabBar {
                id: categories

                Layout.fillWidth: true
                implicitHeight: 38
                implicitWidth: 360
                spacing: 0

                background: Item {
                    Rectangle {
                        width: categories.width / 3
                        height: 2
                        x: categories.currentIndex * width
                        y: parent.height - height
                        radius: 1
                        color: window.settings.accentColor

                        Behavior on x {
                            NumberAnimation {
                                duration: 220
                                easing.type: Easing.OutCubic
                            }
                        }
                    }
                }

                TabButton {
                    id: appearanceTab
                    text: "Appearance"
                    width: categories.width / 3

                    background: Rectangle {
                        color: "transparent"
                    }

                    contentItem: Text {
                        text: appearanceTab.text
                        color: appearanceTab.checked
                               ? window.settings.accentColor
                               : appearanceTab.hovered ? "#d0d0d0" : "#929292"
                        font.pixelSize: 11
                        font.bold: appearanceTab.checked
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                TabButton {
                    id: playbackTab
                    text: "Playback"
                    width: categories.width / 3

                    background: Rectangle {
                        color: "transparent"
                    }

                    contentItem: Text {
                        text: playbackTab.text
                        color: playbackTab.checked
                               ? window.settings.accentColor
                               : playbackTab.hovered ? "#d0d0d0" : "#929292"
                        font.pixelSize: 11
                        font.bold: playbackTab.checked
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                TabButton {
                    id: desktopTab
                    text: "Desktop"
                    width: categories.width / 3

                    background: Rectangle {
                        color: "transparent"
                    }

                    contentItem: Text {
                        text: desktopTab.text
                        color: desktopTab.checked
                               ? window.settings.accentColor
                               : desktopTab.hovered ? "#d0d0d0" : "#929292"
                        font.pixelSize: 11
                        font.bold: desktopTab.checked
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }
            }

            StackLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                currentIndex: categories.currentIndex

                ScrollView {
                    clip: true
                    ScrollBar.vertical.policy: ScrollBar.AsNeeded

                    ColumnLayout {
                        width: parent.width
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            spacing: 8

                            Text {
                                Layout.fillWidth: true
                                text: "Pill background"
                                color: "#e5e5e5"
                                font.pixelSize: 12
                            }

                            Rectangle {
                                width: 18
                                height: 18
                                radius: 5
                                color: window.settings.pillColor
                                border.color: "#555555"
                            }

                            TextField {
                                id: pillColorInput

                                Layout.preferredWidth: 132
                                Layout.preferredHeight: 32
                                text: window.settings.pillColor
                                placeholderText: "#101010"
                                color: "#f5f5f5"
                                font.pixelSize: 11
                                selectByMouse: true
                                leftPadding: 9
                                rightPadding: 9

                                background: Rectangle {
                                    radius: 8
                                    color: "#181818"
                                    border.width: 1
                                    border.color: pillColorInput.activeFocus
                                                   ? window.settings.accentColor
                                                   : window.pillColorInvalid
                                                     ? "#dc6b72" : "#383838"
                                }

                                onEditingFinished: {
                                    window.pillColorInvalid =
                                        !window.settings.setPillColor(text)
                                    text = window.settings.pillColor
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            spacing: 8

                            Text {
                                Layout.fillWidth: true
                                text: "Accent color"
                                color: "#e5e5e5"
                                font.pixelSize: 12
                            }

                            Rectangle {
                                width: 18
                                height: 18
                                radius: 5
                                color: window.settings.accentColor
                                border.color: "#555555"
                            }

                            TextField {
                                id: accentColorInput

                                Layout.preferredWidth: 132
                                Layout.preferredHeight: 32
                                text: String(window.settings.accentColor)
                                placeholderText: "#e53945"
                                color: "#f5f5f5"
                                font.pixelSize: 11
                                selectByMouse: true
                                leftPadding: 9
                                rightPadding: 9

                                background: Rectangle {
                                    radius: 8
                                    color: "#181818"
                                    border.width: 1
                                    border.color: accentColorInput.activeFocus
                                                   ? window.settings.accentColor
                                                   : window.accentColorInvalid
                                                     ? "#dc6b72" : "#383838"
                                }

                                onEditingFinished: {
                                    window.accentColorInvalid =
                                        !window.settings.setAccentColor(text)
                                    text = String(window.settings.accentColor)
                                }
                            }
                        }

                        Repeater {
                            model: [
                                {
                                    label: "Use wallpaper accent",
                                    key: "useWallpaperAccent",
                                    setter: "setUseWallpaperAccent"
                                },
                                {
                                    label: "Follow panel position",
                                    key: "followPanel",
                                    setter: "setFollowPanel"
                                },
                                {
                                    label: "Animations",
                                    key: "animationsEnabled",
                                    setter: "setAnimationsEnabled"
                                }
                            ]

                            delegate: booleanSettingDelegate
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 20

                            Text {
                                Layout.fillWidth: true
                                text: "Top margin"
                                color: "#e5e5e5"
                                font.pixelSize: 12
                            }

                            Text {
                                text: Math.round(marginSlider.value) + " px"
                                color: "#a0a0a0"
                                font.pixelSize: 11
                            }
                        }

                        Slider {
                            id: marginSlider

                            Layout.fillWidth: true
                            implicitHeight: 28
                            from: 0
                            to: 200
                            stepSize: 1

                            onMoved: {
                                if (!pressed)
                                    window.settings.setTopMargin(Math.round(value))
                            }

                            onPressedChanged: {
                                if (!pressed)
                                    window.settings.setTopMargin(Math.round(value))
                            }

                            Binding {
                                target: marginSlider
                                property: "value"
                                value: window.settings.topMargin
                            }

                            background: Rectangle {
                                x: marginSlider.leftPadding
                                y: marginSlider.topPadding +
                                   (marginSlider.availableHeight - height) / 2
                                width: marginSlider.availableWidth
                                height: 4
                                radius: 2
                                color: "#383838"

                                Rectangle {
                                    width: marginSlider.visualPosition * parent.width
                                    height: parent.height
                                    radius: parent.radius
                                    color: window.settings.accentColor
                                }
                            }

                            handle: Rectangle {
                                x: marginSlider.leftPadding +
                                   marginSlider.visualPosition *
                                   (marginSlider.availableWidth - width)
                                y: marginSlider.topPadding +
                                   (marginSlider.availableHeight - height) / 2
                                width: 16
                                height: 16
                                radius: 8
                                color: "#f5f5f5"
                                border.color: window.settings.accentColor
                            }
                        }
                    }
                }

                ScrollView {
                    clip: true
                    ScrollBar.vertical.policy: ScrollBar.AsNeeded

                    ColumnLayout {
                        width: parent.width
                        spacing: 10

                        Repeater {
                            model: [
                                {
                                    label: "Spotify integration",
                                    key: "spotifyEnabled",
                                    setter: "setSpotifyEnabled"
                                },
                                {
                                    label: "Audio visualizer",
                                    key: "visualizerEnabled",
                                    setter: "setVisualizerEnabled"
                                }
                            ]

                            delegate: booleanSettingDelegate
                        }
                    }
                }

                ScrollView {
                    clip: true
                    ScrollBar.vertical.policy: ScrollBar.AsNeeded

                    ColumnLayout {
                        width: parent.width
                        spacing: 10

                        Repeater {
                            model: [
                                {
                                    label: "Battery indicator",
                                    key: "batteryEnabled",
                                    setter: "setBatteryEnabled"
                                },
                                {
                                    label: "Workspace notifications",
                                    key: "workspaceEnabled",
                                    setter: "setWorkspaceEnabled"
                                },
                                {
                                    label: "Notification previews",
                                    key: "notificationsEnabled",
                                    setter: "setNotificationsEnabled"
                                },
                                {
                                    label: "Power menu",
                                    key: "powerMenuEnabled",
                                    setter: "setPowerMenuEnabled"
                                }
                            ]

                            delegate: booleanSettingDelegate
                        }
                    }
                }
            }
        }
    }

    Connections {
        target: window.settings

        function onPillColorChanged(): void {
            pillColorInput.text = window.settings.pillColor
            window.pillColorInvalid = false
        }

        function onAccentColorChanged(): void {
            accentColorInput.text = String(window.settings.accentColor)
            window.accentColorInvalid = false
        }
    }
}
