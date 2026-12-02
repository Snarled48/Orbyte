import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: cava

    property bool active: false
    property bool processWanted: false
    property var levels: [0, 0, 0, 0, 0, 0]
    property int restartAttempts: 0
    readonly property int maxRestartAttempts: 5

    width: 0
    height: 0
    visible: false

    function scheduleRestart() {
        if (!active || restartTimer.running)
            return

        if (restartAttempts >= maxRestartAttempts) {
            processWanted = false
            console.warn("Pocket Dots: CAVA restart limit reached")
            return
        }

        restartAttempts += 1
        var delayMs = Math.min(8000, 500 * Math.pow(2, restartAttempts - 1))
        processWanted = false
        restartTimer.interval = delayMs
        restartTimer.restart()
        console.warn(
            "Pocket Dots: restarting CAVA in",
            delayMs,
            "ms (attempt",
            restartAttempts,
            "of",
            maxRestartAttempts + ")"
        )
    }

    onActiveChanged: {
        restartTimer.stop()
        stableStartTimer.stop()
        restartAttempts = 0

        if (active) {
            processWanted = true
        } else {
            processWanted = false
            levels = [0, 0, 0, 0, 0, 0]
        }
    }

    Component.onCompleted: {
        if (active)
            processWanted = true
    }

    Timer {
        id: restartTimer

        interval: 500
        repeat: false

        onTriggered: {
            if (cava.active)
                cava.processWanted = true
        }
    }

    Timer {
        id: stableStartTimer

        interval: 10000
        repeat: false

        onTriggered: {
            if (cava.active && cavaProcess.running)
                cava.restartAttempts = 0
        }
    }

    Process {
        id: cavaProcess

        command: [
            "cava",
            "-p",
            Quickshell.shellDir + "/cava-pocketdots.conf"
        ]

        running: cava.processWanted

        stdout: SplitParser {
            splitMarker: "\n"

            onRead: data => {
                var parts = data.trim().split(";")

                if (parts.length < 6) {
                    cava.levels = [0, 0, 0, 0, 0, 0]
                    return
                }

                var nextLevels = []

                for (var i = 0; i < 6; i++) {
                    var value = Number(parts[i])

                    if (!isFinite(value))
                        value = 0

                    nextLevels.push(
                        Math.max(0, Math.min(100, value)) / 100
                    )
                }

                cava.levels = nextLevels
            }
        }

        stderr: SplitParser {
            onRead: data => {
                console.warn("Pocket Dots CAVA:", data)
            }
        }

        onRunningChanged: {
            if (!running) {
                cava.levels = [0, 0, 0, 0, 0, 0]

                if (cava.active && cava.processWanted && !restartTimer.running)
                    cava.scheduleRestart()
            }
        }

        onStarted: {
            if (cava.active)
                stableStartTimer.restart()
        }

        onExited: (exitCode, exitStatus) => {
            stableStartTimer.stop()

            if (cava.active) {
                console.warn("Pocket Dots: CAVA exited unexpectedly:", exitCode)
                cava.scheduleRestart()
            }
        }
    }
}
