import QtQuick
import Quickshell
import Quickshell.Io
import "components"
import "config"
import "services"
import "utils/TextUtils.js" as TextUtils

ShellRoot {
    id: root

    property bool coveredExpanded: false
    property bool coveredPowerMenu: false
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

    SystemMonitor {
        id: monitor
        metricsNeeded: root.anySystemInfoNeeded
    }

    Settings {
        id: settings
    }

    SettingsWindow {
        id: settingsWindow
        settings: settings
    }

    PanelWatcher {
        id: watcher
    }

    Cava {
        id: cava
        active: false
    }

    Spotify {
        id: spotify
        islandVisible: true
        positionViewVisible: root.anyProgressRowVisible
    }

    MarqueeText {
        id: externalTextProbe
        visible: false
        width: 80
        height: 14
        active: false
        textValue: "<img src='http://127.0.0.1:9/no-image'>"
    }

    PanelWindow {
        id: wallpaperTestWindow
        screen: Quickshell.screens[0]
        anchors {
            top: true
        }
        implicitWidth: 36
        implicitHeight: 36
        color: "transparent"
        focusable: false
        aboveWindows: false

        WallpaperAccent {
            id: wallpaperAccent
            anchors.centerIn: parent
            screenName: "Pocket Dots Test Screen"
            fallbackColor: "#123456"
        }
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

    function runWallpaperParserTests(): void {
        var imageConfig =
            "[Containments][1]\n" +
            "wallpaperplugin=org.kde.image\n" +
            "[Containments][1][Wallpaper][org.kde.image][General]\n" +
            "Image=/tmp/wallpaper.png\n"
        var assignmentsConfig =
            "[Containments][2]\n" +
            "wallpaperplugin=org.kde.image\n" +
            "[Containments][2][Wallpaper][org.kde.image][General]\n" +
            "Assignments={\"Pocket Dots Test Screen\":{\"wallpaper\":{\"path\":\"/tmp/assigned.png\"}}}\n"
        var nestedAssignmentsConfig =
            "[Containments][3]\n" +
            "wallpaperplugin=org.kde.image\n" +
            "[Containments][3][Wallpaper][org.kde.image][General]\n" +
            "Assignments={\"Pocket Dots Test Screen\":{\"assignment\":{\"source\":{\"path\":\"/tmp/source.png\"}}}}\n"
        var malformedAssignmentsConfig =
            "[Containments][4]\n" +
            "wallpaperplugin=org.kde.image\n" +
            "[Containments][4][Wallpaper][org.kde.image][General]\n" +
            "Assignments={not-json}\n"
        var missingPluginConfig =
            "[Containments][5]\n" +
            "[Containments][5][Wallpaper][org.kde.image][General]\n" +
            "Image=/tmp/orphan.png\n"
        var unsupportedPluginConfig =
            "[Containments][6]\n" +
            "wallpaperplugin=org.kde.color\n" +
            "[Containments][6][Wallpaper][org.kde.image][General]\n" +
            "Image=/tmp/unsupported.png\n"
        var missingScreenConfig =
            "[Containments][7]\n" +
            "wallpaperplugin=org.kde.image\n" +
            "[Containments][7][Wallpaper][org.kde.image][General]\n" +
            "Assignments={\"Other Screen\":{\"wallpaper\":{\"path\":\"/tmp/other.png\"}}}\n"

        check(
            "wallpaper-parser-image-path",
            wallpaperAccent.findWallpaperPath(
                imageConfig, "Pocket Dots Test Screen"
            ) === "/tmp/wallpaper.png"
        )
        check(
            "wallpaper-parser-assigned-path",
            wallpaperAccent.findWallpaperPath(
                assignmentsConfig, "Pocket Dots Test Screen"
            ) === "/tmp/assigned.png"
        )
        check(
            "wallpaper-parser-nested-assignment-path",
            wallpaperAccent.findWallpaperPath(
                nestedAssignmentsConfig, "Pocket Dots Test Screen"
            ) === "/tmp/source.png"
        )
        check(
            "wallpaper-parser-empty-and-missing-values",
            wallpaperAccent.findWallpaperPath(
                "", "Pocket Dots Test Screen"
            ) === "" &&
                wallpaperAccent.findWallpaperPath(
                    imageConfig, ""
                ) === "" &&
                wallpaperAccent.findWallpaperPath(
                    missingPluginConfig, "Pocket Dots Test Screen"
                ) === "" &&
                wallpaperAccent.findWallpaperPath(
                    missingScreenConfig, "Pocket Dots Test Screen"
                ) === ""
        )
        check(
            "wallpaper-parser-malformed-and-unsupported-config",
            wallpaperAccent.findWallpaperPath(
                malformedAssignmentsConfig, "Pocket Dots Test Screen"
            ) === "" &&
                wallpaperAccent.findWallpaperPath(
                    unsupportedPluginConfig, "Pocket Dots Test Screen"
                ) === ""
        )
    }

    function reportWallpaperState(label: string): void {
        console.info(
            "TEST_WALLPAPER_STATE " + label + " " +
                JSON.stringify({
                    path: wallpaperAccent.wallpaperPath,
                    hasAccent: wallpaperAccent.hasWallpaperAccent,
                    fallbackMatches: Qt.colorEqual(
                        wallpaperAccent.accentColor, "#123456"
                    ),
                    color: [
                        Math.round(wallpaperAccent.accentColor.r * 255),
                        Math.round(wallpaperAccent.accentColor.g * 255),
                        Math.round(wallpaperAccent.accentColor.b * 255)
                    ]
                })
        )
    }

    function reportSpotifyState(label: string): void {
        var playerName = spotify.player
            ? String(spotify.player.dbusName || "")
            : ""
        console.info(
            "TEST_SPOTIFY_STATE " + label + " " +
                JSON.stringify({
                    playerName: playerName,
                    identity: spotify.player
                        ? String(spotify.player.identity || "") : "",
                    trackTitle: spotify.trackTitle,
                    trackArtist: spotify.trackArtist,
                    artworkUrl: spotify.artworkUrl,
                    mprisArtworkUrl: spotify.mprisArtworkUrl,
                    hasTrack: spotify.hasTrack,
                    isPlaying: spotify.isPlaying,
                    canTogglePlaying: spotify.canTogglePlaying,
                    canGoPrevious: spotify.canGoPrevious,
                    canGoNext: spotify.canGoNext,
                    canSeek: spotify.canSeek,
                    positionSupported: spotify.positionSupported,
                    trackLength: spotify.trackLength,
                    position: spotify.position,
                    progress: spotify.progress,
                    positionViewVisible: spotify.positionViewVisible,
                    islandVisible: spotify.islandVisible,
                    anyProgressRowVisible: root.anyProgressRowVisible,
                    progressRows: root.progressRowVisibilityByScreen
                })
        )
    }

    function check(name: string, passed: bool): void {
        console.info(
            "TEST_RESULT " + name + " " + (passed ? "PASS" : "FAIL")
        )
    }

    function inspectExternalText(item: var, result: var): void {
        if (String(item.objectName || "").indexOf("external-text-") === 0) {
            result.count += 1
            result.plain = result.plain &&
                item.textFormat === Text.PlainText
            result.literal = result.literal &&
                item.text === externalTextProbe.textValue
        }

        for (var index = 0; index < item.children.length; ++index)
            inspectExternalText(item.children[index], result)
    }

    function runExternalTextTests(): void {
        var textResult = { count: 0, plain: true, literal: true }
        inspectExternalText(externalTextProbe, textResult)
        check(
            "external-metadata-renders-as-literal-plain-text",
            textResult.count === 4 &&
                textResult.plain &&
                textResult.literal
        )

        check(
            "external-text-truncation-preserves-surrogate-pairs",
            TextUtils.truncateGraphemes("A\ud83d\ude00B", 2) ===
                "A\ud83d\ude00"
        )
        check(
            "external-text-truncation-preserves-combining-marks",
            TextUtils.truncateGraphemes(
                "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxe\u0301tail", 40
            ) ===
                "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" + "e\u0301"
        )
        check(
            "external-text-truncation-preserves-joined-emoji",
            TextUtils.truncateGraphemes(
                "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" +
                    "\ud83d\udc68\u200d\ud83d\udc69\u200d" +
                    "\ud83d\udc67\u200d\ud83d\udc66tail",
                40
            ) ===
                "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" +
                    "\ud83d\udc68\u200d\ud83d\udc69\u200d" +
                    "\ud83d\udc67\u200d\ud83d\udc66"
        )
        var unusualText = "line\r\n\u0001 <b>&"
        check(
            "external-text-preserves-unusual-literal-content",
            TextUtils.truncateGraphemes(unusualText, 40) === unusualText
        )

        var oversizedGrapheme = "e"
        for (var index = 0; index < 17000; ++index)
            oversizedGrapheme += "\u0301"
        check(
            "external-text-bounds-oversized-grapheme-input",
            TextUtils.truncateGraphemes(oversizedGrapheme, 1) === ""
        )
    }

    function settingsState(): var {
        return {
            pillColor: settings.pillColor,
            accentColor: String(settings.accentColor),
            accentColorMatches: Qt.colorEqual(
                settings.accentColor, "#123456"
            ),
            useWallpaperAccent: settings.useWallpaperAccent,
            topMargin: settings.topMargin,
            followPanel: settings.followPanel,
            animationsEnabled: settings.animationsEnabled,
            spotifyEnabled: settings.spotifyEnabled,
            visualizerEnabled: settings.visualizerEnabled,
            batteryEnabled: settings.batteryEnabled,
            workspaceEnabled: settings.workspaceEnabled,
            notificationsEnabled: settings.notificationsEnabled,
            powerMenuEnabled: settings.powerMenuEnabled,
            persistenceReady: settings.writeReady,
            writePending: settings.writePending,
            migrationPhase: settings.migrationPhase,
            persistenceState: settings.persistenceState,
            persistenceMessage: settings.persistenceMessage,
            persistenceUiVisible: settingsWindow.persistenceNoticeVisible,
            persistenceUiMessage: settingsWindow.persistenceMessage,
            configHome: settings.configHome,
            destinationPath: settings.destinationPath,
            legacyPath: settings.legacyPath
        }
    }

    function runSystemTests(): void {
        var firstSample = "cpu 100 0 20 80 0 0 0 0 0\n"
        var secondSample = "cpu 120 0 40 100 0 0 0 0 0\n"
        var resetSample = "cpu 10 0 5 5 0 0 0 0 0\n"
        var counters = monitor.parseCpuCounters(firstSample)

        check(
            "cpu-initial-sample-parsed",
            counters !== null && counters.total === 200 && counters.idle === 80
        )
        check(
            "cpu-missing-stat-rejected",
            monitor.parseCpuCounters("") === null &&
                monitor.parseCpuCounters("processor 1 2 3 4") === null &&
                monitor.parseCpuCounters("cpu 1 2") === null
        )
        check(
            "cpu-invalid-counter-rejected",
            monitor.parseCpuCounters("cpu 1 -1 2 3") === null &&
                monitor.parseCpuCounters("cpu 9007199254740991 1 0 0") === null
        )
        check(
            "cpu-consecutive-sample-calculation",
            monitor.calculateCpuUsage(
                { total: 200, idle: 80 },
                { total: 260, idle: 100 }
            ) === 67
        )
        check(
            "cpu-reset-and-invalid-deltas-rejected",
            monitor.calculateCpuUsage(
                { total: 260, idle: 100 },
                { total: 20, idle: 5 }
            ) === -1 &&
                monitor.calculateCpuUsage(
                    { total: 10, idle: 5 },
                    { total: 20, idle: 4 }
                ) === -1
        )
        check(
            "cpu-usage-bounded",
            monitor.calculateCpuUsage(
                { total: 0, idle: 0 },
                { total: 100, idle: 0 }
            ) === 100 &&
                monitor.calculateCpuUsage(
                    { total: 0, idle: 0 },
                    { total: 100, idle: 100 }
                ) === 0
        )

        root.setSystemInfoVisibility("system-tests", true)
        check(
            "system-info-demand-starts-single-sampler",
            monitor.metricsNeeded && monitor.samplerRunning
        )
        monitor.resetCpuSample()
        monitor.updateCpuSample(firstSample)
        check(
            "cpu-first-update-establishes-baseline",
            monitor.cpuUsagePercent === -1 &&
                monitor.previousCpuSample !== null &&
                monitor.previousCpuSample.total === 200
        )

        monitor.previousCpuSampleAt = Date.now() - 20
        monitor.updateCpuSample(secondSample)
        check(
            "cpu-second-update-produces-percentage",
            monitor.cpuUsagePercent === 67
        )

        monitor.updateCpuSample("invalid /proc/stat")
        check(
            "cpu-invalid-update-clears-value-and-baseline",
            monitor.cpuUsagePercent === -1 &&
                monitor.previousCpuSample === null
        )

        monitor.updateCpuSample(firstSample)
        monitor.previousCpuSampleAt = Date.now() - 20
        monitor.updateCpuSample(resetSample)
        check(
            "cpu-counter-reset-reestablishes-baseline",
            monitor.cpuUsagePercent === -1 &&
                monitor.previousCpuSample !== null &&
                monitor.previousCpuSample.total === 20
        )

        monitor.updateCpuSample(firstSample)
        monitor.previousCpuSampleAt = Date.now() - monitor.maxCpuSampleGapMs - 1
        monitor.updateCpuSample(secondSample)
        check(
            "cpu-discontinuous-sample-reestablishes-baseline",
            monitor.cpuUsagePercent === -1 &&
                monitor.previousCpuSample !== null &&
                monitor.previousCpuSample.total === 260
        )

        var realisticMemory =
            "MemTotal:       16384000 kB\n" +
            "MemFree:         1024000 kB\n" +
            "MemAvailable:    4096000 kB\n"
        check(
            "memory-available-calculation",
            monitor.parseMemoryUsage(realisticMemory) === 75
        )
        check(
            "memory-invalid-input-rejected",
            monitor.parseMemoryUsage("") === -1 &&
                monitor.parseMemoryUsage("MemTotal: 1000 kB") === -1 &&
            monitor.parseMemoryUsage("MemAvailable: 100 kB") === -1 &&
                monitor.parseMemoryUsage(
                    "MemTotal: nope kB\nMemAvailable: 100 kB\n"
                ) === -1 &&
                monitor.parseMemoryUsage(
                    "MemTotal: 1000 MB\nMemAvailable: 100 kB\n"
                ) === -1 &&
                monitor.parseMemoryUsage(
                    "MemTotal: 1000 kB\nMemAvailable: 1001 kB\n"
                ) === -1 &&
                monitor.parseMemoryUsage(
                    "MemTotal: -1 kB\nMemAvailable: 0 kB\n"
                ) === -1
        )
        check(
            "memory-usage-bounded",
            monitor.parseMemoryUsage(
                "MemTotal: 1000 kB\nMemAvailable: 0 kB\n"
            ) === 100 &&
                monitor.parseMemoryUsage(
                    "MemTotal: 1000 kB\nMemAvailable: 1000 kB\n"
                ) === 0
        )

        monitor.memoryUsagePercent = 42
        monitor.updateMemorySample("invalid /proc/meminfo data")
        check(
            "memory-invalid-update-clears-value",
            monitor.memoryUsagePercent === -1
        )
        monitor.memoryUsagePercent = 42
        monitor.handleMemoryReadFailure("test unreadable")
        check(
            "memory-read-failure-clears-value",
            monitor.memoryUsagePercent === -1
        )
        monitor.updateCpuSample(firstSample)
        monitor.handleCpuReadFailure("test unreadable")
        check(
            "cpu-read-failure-clears-value-and-baseline",
            monitor.cpuUsagePercent === -1 &&
                monitor.previousCpuSample === null
        )

        root.setSystemInfoVisibility("system-tests", false)
        check(
            "system-info-no-demand-stops-sampler",
            !monitor.metricsNeeded && !monitor.samplerRunning
        )
        monitor.cpuUsagePercent = 42
        monitor.memoryUsagePercent = 43
        monitor.updateCpuSample(secondSample)
        monitor.updateMemorySample(realisticMemory)
        check(
            "hidden-monitor-ignores-manual-samples",
            monitor.cpuUsagePercent === 42 &&
                monitor.memoryUsagePercent === 43
        )
        root.setSystemInfoVisibility("system-tests", true)
        monitor.updateCpuSample(firstSample)
        check(
            "visible-monitor-resumes-with-baseline",
            monitor.cpuUsagePercent === -1 &&
                monitor.previousCpuSample !== null
        )
        root.setSystemInfoVisibility("system-tests", false)
    }

    function runSettingsDefaultTests(): void {
        check("settings-default-pill-color", settings.pillColor === "#101010")
        check(
            "settings-default-accent-color",
            Qt.colorEqual(settings.accentColor, "#e53945")
        )
        check("settings-default-top-margin", settings.topMargin === 8)
        check(
            "settings-default-booleans",
            settings.useWallpaperAccent &&
                settings.followPanel &&
                settings.animationsEnabled &&
                settings.spotifyEnabled &&
                settings.visualizerEnabled &&
                settings.batteryEnabled &&
                settings.workspaceEnabled &&
                settings.notificationsEnabled &&
                settings.powerMenuEnabled
        )
    }

    function setTestBoolean(name: string, value: bool): void {
        var accepted = false
        switch (name) {
            case "useWallpaperAccent":
                accepted = settings.setUseWallpaperAccent(value)
                break
            case "followPanel":
                accepted = settings.setFollowPanel(value)
                break
            case "animationsEnabled":
                accepted = settings.setAnimationsEnabled(value)
                break
            case "spotifyEnabled":
                accepted = settings.setSpotifyEnabled(value)
                break
            case "visualizerEnabled":
                accepted = settings.setVisualizerEnabled(value)
                break
            case "batteryEnabled":
                accepted = settings.setBatteryEnabled(value)
                break
            case "workspaceEnabled":
                accepted = settings.setWorkspaceEnabled(value)
                break
            case "notificationsEnabled":
                accepted = settings.setNotificationsEnabled(value)
                break
            case "powerMenuEnabled":
                accepted = settings.setPowerMenuEnabled(value)
                break
        }
        check("settings-set-" + name, accepted && settings[name] === value)
    }

    function setTestColor(name: string, value: string): void {
        var accepted = name === "pillColor"
            ? settings.setPillColor(value)
            : settings.setAccentColor(value)
        var matches = name === "pillColor"
            ? settings.pillColor === value
            : Qt.colorEqual(settings.accentColor, value)
        check("settings-set-" + name, accepted && matches)
    }

    function setTestTopMargin(value: real): void {
        check(
            "settings-set-topMargin-" + value,
            settings.setTopMargin(value) && settings.topMargin === value
        )
    }

    function runSettingsInvalidTests(): void {
        var invalidBoolean = settings.setNotificationsEnabled(1)
        var invalidColor = settings.setAccentColor("not-a-color")
        var invalidColorType = settings.setPillColor(42)
        var invalidMargins =
            !settings.setTopMargin(-1) &&
            !settings.setTopMargin(201) &&
            !settings.setTopMargin("37") &&
            !settings.setTopMargin(Number.NaN) &&
            !settings.setTopMargin(Number.POSITIVE_INFINITY)
        check(
            "settings-invalid-values-rejected",
            !invalidBoolean &&
                !invalidColor &&
                !invalidColorType &&
                invalidMargins
        )
        check(
            "settings-invalid-values-preserve-state",
            !settings.notificationsEnabled &&
                settings.pillColor === "#654321" &&
                Qt.colorEqual(settings.accentColor, "#123456") &&
                settings.topMargin === 37
        )
    }

    function runSettingsPersistenceUiTests(): void {
        var previousPhase = settings.migrationPhase
        var previousWriteReady = settings.writeReady
        var previousIssue = settings.persistenceIssue
        var previousSaveError = settings.saveError

        settings.persistenceIssue = ""
        settings.saveError = ""
        settings.writeReady = false
        settings.migrationPhase = "loading-active-file"
        check(
            "settings-ui-loading-state",
            settingsWindow.persistenceState === "loading" &&
                settingsWindow.persistenceNoticeVisible &&
                settingsWindow.persistenceMessage.indexOf("loading") !== -1
        )

        settings.migrationPhase = "ready"
        check(
            "settings-ui-readonly-state",
            settingsWindow.persistenceState === "readonly" &&
                settingsWindow.persistenceNoticeVisible &&
                settingsWindow.persistenceMessage.indexOf("read-only") !== -1
        )

        settings.writeReady = true
        check(
            "settings-ui-writable-state",
            settingsWindow.persistenceState === "writable" &&
                !settingsWindow.persistenceNoticeVisible
        )

        settings.saveError = "Synthetic save failure"
        check(
            "settings-ui-save-error-state",
            settingsWindow.persistenceState === "error" &&
                settingsWindow.persistenceNoticeVisible &&
                settingsWindow.persistenceMessage ===
                    "Synthetic save failure"
        )

        settings.saveError = previousSaveError
        settings.persistenceIssue = previousIssue
        settings.migrationPhase = previousPhase
        settings.writeReady = previousWriteReady
    }

    function reportSettingsState(label: string): void {
        console.info(
            "TEST_SETTINGS_STATE " + label + " " +
                JSON.stringify(settingsState())
        )
    }

    function reportSystemSample(label: string): void {
        console.info(
            "TEST_SYSTEM_SAMPLE " + label + " " +
                JSON.stringify({
                    metricsNeeded: monitor.metricsNeeded,
                    samplerRunning: monitor.samplerRunning,
                    screenDemands: root.systemInfoVisibilityByScreen,
                    cpu: monitor.cpuUsagePercent,
                    memory: monitor.memoryUsagePercent,
                    hasBaseline: monitor.previousCpuSample !== null
                })
        )
    }

    function setCoverage(expanded: bool, powerMenu: bool): void {
        root.coveredExpanded = expanded
        root.coveredPowerMenu = powerMenu
    }

    function setCavaActive(active: bool): void {
        cava.active = active
    }

    function setSpotifyIslandVisible(visible: bool): void {
        spotify.islandVisible = visible
    }

    function setProgressRowForScreen(screenName: string, visible: bool): void {
        root.setProgressRowVisibility(screenName, visible)
    }

    function toggleSpotifyPlaying(): void {
        spotify.togglePlaying()
    }

    function seekSpotifyTo(position: real): void {
        spotify.seekTo(position)
    }

    function spotifyNext(): void {
        spotify.next()
    }

    function spotifyPrevious(): void {
        spotify.previous()
    }

    function reportCavaState(label: string): void {
        console.info(
            "TEST_CAVA_STATE " + label + " " +
                JSON.stringify({
                    active: cava.active,
                    processWanted: cava.processWanted,
                    restartAttempts: cava.restartAttempts,
                    levels: cava.levels
                })
        )
    }

    function reportPanelState(label: string): void {
        console.info(
            "TEST_PANEL_STATE " + label + " " +
                JSON.stringify({
                    appName: watcher.notificationAppName,
                    summary: watcher.notificationSummary,
                    workspaceName: watcher.workspaceToastName,
                    workspaceVisible: watcher.workspaceToastVisible,
                    notificationVisible: watcher.notificationPeekVisible,
                    islandHidden: watcher.islandHidden,
                    notificationsEnabled: settings.notificationsEnabled,
                    expanded: root.coveredExpanded,
                    powerMenu: root.coveredPowerMenu,
                    presentationVisible:
                        settings.notificationsEnabled &&
                        watcher.notificationPeekVisible &&
                        !watcher.islandHidden &&
                        !root.coveredExpanded &&
                        !root.coveredPowerMenu
                })
        )
    }

    Component.onCompleted:
        console.info("TEST_SHELL_DIR " + Quickshell.shellDir)

    IpcHandler {
        target: "tests"

        function runSystemTests(): void {
            root.runSystemTests()
        }

        function runSettingsDefaultTests(): void {
            root.runSettingsDefaultTests()
        }

        function setTestBoolean(name: string, value: bool): void {
            root.setTestBoolean(name, value)
        }

        function setTestColor(name: string, value: string): void {
            root.setTestColor(name, value)
        }

        function setTestTopMargin(value: real): void {
            root.setTestTopMargin(value)
        }

        function runSettingsInvalidTests(): void {
            root.runSettingsInvalidTests()
        }

        function runSettingsPersistenceUiTests(): void {
            root.runSettingsPersistenceUiTests()
        }

        function runExternalTextTests(): void {
            root.runExternalTextTests()
        }

        function reportSettingsState(label: string): void {
            root.reportSettingsState(label)
        }

        function setSystemInfoDemand(
            screenName: string, needed: bool
        ): void {
            root.setSystemInfoVisibility(screenName, needed)
        }

        function reportSystemSample(label: string): void {
            root.reportSystemSample(label)
        }

        function setNotificationsEnabled(enabled: bool): void {
            settings.setNotificationsEnabled(enabled)
        }

        function noOpSettings(): void {
            settings.setNotificationsEnabled(false)
            settings.setPillColor("#654321")
            settings.setAccentColor("#123456")
            settings.setTopMargin(37)
        }

        function setCoverage(expanded: bool, powerMenu: bool): void {
            root.setCoverage(expanded, powerMenu)
        }

        function setCavaActive(active: bool): void {
            root.setCavaActive(active)
        }

        function setSpotifyIslandVisible(visible: bool): void {
            root.setSpotifyIslandVisible(visible)
        }

        function setProgressRowForScreen(
            screenName: string, visible: bool
        ): void {
            root.setProgressRowForScreen(screenName, visible)
        }

        function runWallpaperParserTests(): void {
            root.runWallpaperParserTests()
        }

        function reportWallpaperState(label: string): void {
            root.reportWallpaperState(label)
        }

        function reportSpotifyState(label: string): void {
            root.reportSpotifyState(label)
        }

        function toggleSpotifyPlaying(): void {
            root.toggleSpotifyPlaying()
        }

        function seekSpotifyTo(position: real): void {
            root.seekSpotifyTo(position)
        }

        function spotifyNext(): void {
            root.spotifyNext()
        }

        function spotifyPrevious(): void {
            root.spotifyPrevious()
        }

        function reportCavaState(label: string): void {
            root.reportCavaState(label)
        }

        function reportPanelState(label: string): void {
            root.reportPanelState(label)
        }
    }
}
