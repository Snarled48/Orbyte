import QtQuick
import Quickshell
import "components"
import "config"
import "services"

ShellRoot {
    id: root

    property var progressRowVisibilityByScreen: ({})
    property var systemInfoVisibilityByScreen: ({})

    readonly property bool anyProgressRowVisible: {
        for (var screenName in root.progressRowVisibilityByScreen) {
            if (root.progressRowVisibilityByScreen[screenName])
                return true
        }

        return false
    }

    readonly property bool anySystemInfoNeeded: {
        for (var screenName in root.systemInfoVisibilityByScreen) {
            if (root.systemInfoVisibilityByScreen[screenName])
                return true
        }

        return false
    }

    function setProgressRowVisibility(screenName: string, visible: bool): void {
        if (visible && root.progressRowVisibilityByScreen[screenName])
            return

        if (!visible && !root.progressRowVisibilityByScreen[screenName])
            return

        var nextVisibility = {}

        for (var name in root.progressRowVisibilityByScreen)
            nextVisibility[name] = root.progressRowVisibilityByScreen[name]

        if (visible)
            nextVisibility[screenName] = true
        else
            delete nextVisibility[screenName]

        root.progressRowVisibilityByScreen = nextVisibility
    }

    function setSystemInfoVisibility(screenName: string, needed: bool): void {
        if (needed && root.systemInfoVisibilityByScreen[screenName])
            return

        if (!needed && !root.systemInfoVisibilityByScreen[screenName])
            return

        var nextVisibility = Object.assign(
            {}, root.systemInfoVisibilityByScreen
        )

        if (needed)
            nextVisibility[screenName] = true
        else
            delete nextVisibility[screenName]

        root.systemInfoVisibilityByScreen = nextVisibility
    }

    PanelWatcher {
        id: panelWatcher
    }

    Settings {
        id: appSettings
    }

    SettingsWindow {
        id: settingsWindow
        settings: appSettings
    }

    SystemMonitor {
        id: systemMonitor
        metricsNeeded: root.anySystemInfoNeeded
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    // --------------------------------------------------
    // SERVICES
    // --------------------------------------------------

    Spotify {
        id: spotify
        islandVisible:
            appSettings.spotifyEnabled &&
            !panelWatcher.islandHidden
        positionViewVisible: root.anyProgressRowVisible
    }

    Cava {
        id: cava
        active:
            appSettings.visualizerEnabled &&
            appSettings.spotifyEnabled &&
            spotify.isPlaying &&
            !panelWatcher.islandHidden
    }

    // --------------------------------------------------
    // POWER ACTIONS
    // --------------------------------------------------

    function executePowerAction(action) {
        switch (action) {
            case "lock":
                Quickshell.execDetached(["loginctl", "lock-session"])
                break

            case "sleep":
                Quickshell.execDetached(["systemctl", "suspend"])
                break

            case "logout":
                Quickshell.execDetached([
                    "busctl", "--user", "call",
                    "org.kde.Shutdown",
                    "/Shutdown",
                    "org.kde.Shutdown",
                    "logout"
                ])
                break

            case "restart":
                Quickshell.execDetached(["systemctl", "reboot"])
                break

            case "shutdown":
                Quickshell.execDetached(["systemctl", "poweroff"])
                break
        }
    }

    // --------------------------------------------------
    // ONE ISLAND PER CONNECTED DISPLAY
    // --------------------------------------------------

    Variants {
        model: Quickshell.screens

        Island {
            settings: appSettings
            islandHidden: panelWatcher.islandHidden
            panelOffset:
                appSettings.followPanel
                ? (panelWatcher.panelOffsets[modelData.name] || 0)
                : 0
            clockDate: clock.date
            batteryLabel:
                appSettings.batteryEnabled
                ? systemMonitor.batteryLabel : ""
            batteryLow:
                appSettings.batteryEnabled &&
                (!appSettings.workspaceEnabled ||
                 !panelWatcher.workspaceToastVisible) &&
                systemMonitor.batteryLow
            cpuUsagePercent: systemMonitor.cpuUsagePercent
            memoryUsagePercent: systemMonitor.memoryUsagePercent
            workspaceToastVisible: panelWatcher.workspaceToastVisible
            workspaceToastScreen: panelWatcher.workspaceToastScreen
            workspaceToastName: panelWatcher.workspaceToastName
            notificationPeekVisible: panelWatcher.notificationPeekVisible
            notificationAppName: panelWatcher.notificationAppName
            notificationSummary: panelWatcher.notificationSummary
            spotifyService: spotify
            visualizerLevels: cava.levels

            onPowerActionRequested: action =>
                root.executePowerAction(action)

            onSettingsRequested: {
                Qt.callLater(function() {
                    settingsWindow.visible = true
                })
            }

            onProgressRowVisibilityChanged: (screenName, visible) =>
                root.setProgressRowVisibility(screenName, visible)

            onSystemInfoVisibilityChanged: (screenName, needed) =>
                root.setSystemInfoVisibility(screenName, needed)
        }
    }
}
