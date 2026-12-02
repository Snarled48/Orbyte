import QtQuick
import Quickshell.Io
import "../utils/TextUtils.js" as TextUtils

Item {
    id: watcher

    property bool islandHidden: false
    property var panelOffsets: ({})
    property var workspaceNames: ({})
    property string workspaceToastScreen: ""
    property string workspaceToastName: ""
    property bool workspaceToastVisible: false
    property string notificationAppName: ""
    property string notificationSummary: ""
    property bool notificationPeekVisible: false

    readonly property int maxRawNotificationGraphemes: 4096

    width: 0
    height: 0
    visible: false

    IpcHandler {
        target: "island"

        function setHidden(hidden: bool): void {
            watcher.islandHidden = hidden
        }

        function setPanelOffset(screenName: string, offset: int): void {
            if (!screenName) {
                console.warn("Pocket Dots: received panel offset without a screen name")
                return
            }

            var offsets = Object.assign({}, watcher.panelOffsets)
            offsets[screenName] = Math.max(0, offset)
            watcher.panelOffsets = offsets
        }

        function setWorkspace(screenName: string, workspaceName: string): void {
            if (!screenName) {
                console.warn("Pocket Dots: received workspace without a screen name")
                return
            }

            var nextName = TextUtils.truncateGraphemes(workspaceName, 40)
            var previousName = watcher.workspaceNames[screenName]
            var names = Object.assign({}, watcher.workspaceNames)
            names[screenName] = nextName
            watcher.workspaceNames = names

            if (previousName !== undefined && previousName !== nextName) {
                watcher.workspaceToastScreen = screenName
                watcher.workspaceToastName = names[screenName]
                watcher.workspaceToastVisible = true
                workspaceToastTimer.restart()
            }
        }

        function setNotification(appName: string, summary: string): void {
            var boundedAppName = TextUtils.truncateGraphemes(
                appName, watcher.maxRawNotificationGraphemes
            )
            var boundedSummary = TextUtils.truncateGraphemes(
                summary, watcher.maxRawNotificationGraphemes
            )
            var normalizedAppName = boundedAppName.replace(/\s+/g, " ").trim()
            var normalizedSummary = boundedSummary.replace(/\s+/g, " ").trim()

            watcher.notificationAppName =
                TextUtils.truncateGraphemes(normalizedAppName, 40) ||
                "Notification"
            watcher.notificationSummary =
                TextUtils.truncateGraphemes(normalizedSummary, 160) ||
                "New notification"
            watcher.notificationPeekVisible = true
            notificationPeekTimer.restart()
        }
    }

    Timer {
        id: workspaceToastTimer
        interval: 2200
        onTriggered: watcher.workspaceToastVisible = false
    }

    Timer {
        id: notificationPeekTimer
        interval: 3000
        onTriggered: watcher.notificationPeekVisible = false
    }
}
