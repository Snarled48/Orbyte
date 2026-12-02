import QtQuick
import Quickshell.Io
import Quickshell.Services.UPower

Item {
    id: monitor

    required property bool metricsNeeded

    property int cpuUsagePercent: -1
    property int memoryUsagePercent: -1
    property var previousCpuSample: null
    property real previousCpuSampleAt: 0
    property bool cpuReadFailureReported: false
    property bool memoryReadFailureReported: false

    readonly property int sampleIntervalMs: 1000
    readonly property int maxCpuSampleGapMs: 5000
    readonly property bool samplerRunning: sampleTimer.running

    readonly property var battery: UPower.displayDevice
    readonly property string batteryLabel:
        battery && battery.isPresent
        ? Math.round(battery.percentage * 100) + "%" : ""
    readonly property bool batteryLow:
        battery && battery.isPresent && UPower.onBattery
        ? battery.percentage <= 0.2 : false

    width: 0
    height: 0
    visible: false

    function parseCpuCounters(text: string): var {
        if (typeof text !== "string" || text.length === 0)
            return null

        var newline = text.indexOf("\n")
        var line = (newline < 0 ? text : text.slice(0, newline)).trim()
        var fields = line.split(/\s+/)

        if (fields.length < 5 || fields[0] !== "cpu")
            return null

        var total = 0
        var idle = 0
        var lastField = Math.min(fields.length - 1, 8)

        for (var index = 1; index <= lastField; ++index) {
            var value = Number(fields[index])

            if (!isFinite(value) || value < 0 ||
                    Math.floor(value) !== value ||
                    value > 9007199254740991 - total)
                return null

            total += value

            if (index === 4 || index === 5)
                idle += value
        }

        if (total <= 0 || idle < 0 || idle > total)
            return null

        return { total: total, idle: idle }
    }

    function calculateCpuUsage(previous: var, current: var): int {
        if (!previous || !current)
            return -1

        var totalDelta = current.total - previous.total
        var idleDelta = current.idle - previous.idle

        if (!isFinite(totalDelta) || !isFinite(idleDelta) ||
                totalDelta <= 0 || idleDelta < 0 || idleDelta > totalDelta)
            return -1

        return Math.max(
            0,
            Math.min(
                100,
                Math.round((totalDelta - idleDelta) * 100 / totalDelta)
            )
        )
    }

    function parseMemoryUsage(text: string): int {
        if (typeof text !== "string" || text.length === 0)
            return -1

        var total = -1
        var available = -1
        var lines = text.split(/\r?\n/)

        for (var index = 0; index < lines.length; ++index) {
            var line = lines[index]
            var isTotal = line.indexOf("MemTotal:") === 0
            var isAvailable = line.indexOf("MemAvailable:") === 0

            if (!isTotal && !isAvailable)
                continue

            var fields = line.trim().split(/\s+/)

            if (fields.length !== 3 || fields[2] !== "kB")
                return -1

            var value = Number(fields[1])

            if (!isFinite(value) || value < 0 ||
                    Math.floor(value) !== value ||
                    value > 9007199254740991)
                return -1

            if (isTotal) {
                if (total !== -1)
                    return -1
                total = value
            } else {
                if (available !== -1)
                    return -1
                available = value
            }

            if (total !== -1 && available !== -1)
                break
        }

        if (total <= 0 || available < 0 || available > total)
            return -1

        return Math.round((total - available) * 100 / total)
    }

    function resetCpuSample(): void {
        previousCpuSample = null
        previousCpuSampleAt = 0
        cpuUsagePercent = -1
    }

    function invalidateCpuSample(reason: string): void {
        resetCpuSample()

        if (!cpuReadFailureReported) {
            console.warn("Pocket Dots system monitor: CPU sample unavailable:", reason)
            cpuReadFailureReported = true
        }
    }

    function invalidateMemorySample(reason: string): void {
        memoryUsagePercent = -1

        if (!memoryReadFailureReported) {
            console.warn("Pocket Dots system monitor: memory sample unavailable:", reason)
            memoryReadFailureReported = true
        }
    }

    function updateCpuSample(text: string): void {
        if (!metricsNeeded)
            return

        var current = parseCpuCounters(text)

        if (current === null) {
            invalidateCpuSample("invalid /proc/stat data")
            return
        }

        cpuReadFailureReported = false
        var now = Date.now()

        if (previousCpuSample === null ||
                now <= previousCpuSampleAt ||
                now - previousCpuSampleAt > maxCpuSampleGapMs) {
            previousCpuSample = current
            previousCpuSampleAt = now
            cpuUsagePercent = -1
            return
        }

        var usage = calculateCpuUsage(previousCpuSample, current)
        previousCpuSample = current
        previousCpuSampleAt = now
        cpuUsagePercent = usage
    }

    function updateMemorySample(text: string): void {
        if (!metricsNeeded)
            return

        var usage = parseMemoryUsage(text)

        if (usage < 0) {
            invalidateMemorySample("invalid /proc/meminfo data")
            return
        }

        memoryReadFailureReported = false
        memoryUsagePercent = usage
    }

    function handleCpuReadFailure(error: var): void {
        if (metricsNeeded)
            invalidateCpuSample(String(error))
    }

    function handleMemoryReadFailure(error: var): void {
        if (metricsNeeded)
            invalidateMemorySample(String(error))
    }

    onMetricsNeededChanged: {
        if (!metricsNeeded) {
            resetCpuSample()
            memoryUsagePercent = -1
            cpuReadFailureReported = false
            memoryReadFailureReported = false
        }
    }

    FileView {
        id: cpuFile

        path: "/proc/stat"
        watchChanges: false
        printErrors: false

        onLoaded: monitor.updateCpuSample(cpuFile.text())
        onLoadFailed: error => monitor.handleCpuReadFailure(error)
    }

    FileView {
        id: memoryFile

        path: "/proc/meminfo"
        watchChanges: false
        printErrors: false

        onLoaded: monitor.updateMemorySample(memoryFile.text())
        onLoadFailed: error => monitor.handleMemoryReadFailure(error)
    }

    Timer {
        id: sampleTimer
        interval: monitor.sampleIntervalMs
        repeat: true
        running: monitor.metricsNeeded
        triggeredOnStart: true

        onTriggered: {
            cpuFile.reload()
            memoryFile.reload()
        }
    }
}
