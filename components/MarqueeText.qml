import QtQuick

Item {
    id: marquee

    property string textValue: ""
    property color textColor: "#f5f5f5"
    property int pixelSize: 11
    property bool bold: false
    property bool active: true
    property bool paused: false
    property bool animationsEnabled: true

    readonly property bool overflow:
        measure.implicitWidth > width

    clip: true

    Text {
        id: measure
        objectName: "external-text-measure"
        visible: false

        text: marquee.textValue
        textFormat: Text.PlainText

        font.pixelSize: marquee.pixelSize
        font.bold: marquee.bold

        wrapMode: Text.NoWrap
    }

    Text {
        objectName: "external-text-display"
        visible: !marquee.overflow || !marquee.animationsEnabled

        anchors.fill: parent

        text: marquee.textValue
        textFormat: Text.PlainText
        color: marquee.textColor

        font.pixelSize: marquee.pixelSize
        font.bold: marquee.bold

        horizontalAlignment: Text.AlignLeft
        verticalAlignment: Text.AlignVCenter

        elide: Text.ElideRight
    }

    Item {
        visible: marquee.overflow && marquee.animationsEnabled

        anchors.fill: parent
        clip: true

        Row {
            id: ticker

            spacing: 30

            Text {
                id: tickerText
                objectName: "external-text-ticker"

                text: marquee.textValue
                textFormat: Text.PlainText
                color: marquee.textColor

                font.pixelSize: marquee.pixelSize
                font.bold: marquee.bold

                wrapMode: Text.NoWrap
            }

            Text {
                objectName: "external-text-ticker-copy"

                text: marquee.textValue
                textFormat: Text.PlainText
                color: marquee.textColor

                font.pixelSize: marquee.pixelSize
                font.bold: marquee.bold

                wrapMode: Text.NoWrap
            }
        }

        SequentialAnimation {
            running:
                marquee.animationsEnabled &&
                marquee.active &&
                marquee.overflow &&
                !marquee.paused
            loops: Animation.Infinite

            PauseAnimation {
                duration: 700
            }

            NumberAnimation {
                target: ticker
                property: "x"

                from: 0
                to: -(tickerText.implicitWidth + ticker.spacing)

                duration: Math.max(
                    3000,
                    (tickerText.implicitWidth + ticker.spacing) * 35
                )

                easing.type: Easing.Linear
            }

            PauseAnimation {
                duration: 700
            }
        }
    }
}
