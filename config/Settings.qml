import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: settings

    function validAbsoluteUserPath(path: string): string {
        if (!path || !path.startsWith("/"))
            return ""

        var normalizedPath = path.replace(/\/+$/, "")
        return normalizedPath ? normalizedPath : ""
    }

    readonly property string configHome: {
        var xdgConfigHome =
            validAbsoluteUserPath(Quickshell.env("XDG_CONFIG_HOME"))
        if (xdgConfigHome)
            return xdgConfigHome

        var home = validAbsoluteUserPath(Quickshell.env("HOME"))
        return home ? home + "/.config" : ""
    }
    readonly property string destinationDirectory:
        configHome ? configHome.replace(/\/+$/, "") + "/pocket-dots" : ""
    readonly property string destinationPath:
        destinationDirectory ? destinationDirectory + "/settings.json" : ""
    readonly property string legacyPath:
        Quickshell.shellDir + "/config/settings.json"

    property string activePath: ""
    property string migrationPhase: "validating-path"
    property bool writeReady: false
    property bool writePending: false
    property bool allowActiveFileWrites: false
    property bool allowMissingTarget: false
    property bool copyLegacyAfterDirectoryCreation: false
    property string legacySettingsText: ""
    property string persistenceIssue: ""
    property string saveError: ""

    readonly property string persistenceState: {
        if (saveError || migrationPhase === "blocked")
            return "error"
        if (writeReady)
            return "writable"
        if (migrationPhase === "ready")
            return "readonly"
        return "loading"
    }
    readonly property string persistenceMessage: {
        if (saveError)
            return saveError
        if (persistenceIssue)
            return persistenceIssue
        if (writeReady)
            return ""
        if (migrationPhase === "ready") {
            return "Settings are loaded read-only; edits apply only until Orbyte exits. Check configuration permissions and restart after correcting them."
        }
        if (migrationPhase === "blocked") {
            return "Settings could not be loaded or saved. Check the configuration path and permissions, then restart Orbyte."
        }
        return "Settings are still loading. Wait until loading finishes before editing; changes made now may not be saved."
    }

    readonly property string pillColor: values.pillColor
    readonly property color accentColor: values.accentColor
    readonly property bool useWallpaperAccent: values.useWallpaperAccent
    readonly property real topMargin: values.topMargin
    readonly property bool followPanel: values.followPanel
    readonly property bool animationsEnabled: values.animationsEnabled
    readonly property bool spotifyEnabled: values.spotifyEnabled
    readonly property bool visualizerEnabled: values.visualizerEnabled
    readonly property bool batteryEnabled: values.batteryEnabled
    readonly property bool workspaceEnabled: values.workspaceEnabled
    readonly property bool notificationsEnabled: values.notificationsEnabled
    readonly property bool powerMenuEnabled: values.powerMenuEnabled

    function rejectInvalidSetting(name: string, expected: string): bool {
        console.warn("Pocket Dots settings: rejected invalid value for", name, "(expected", expected + ")")
        return false
    }

    function setBooleanSetting(name: string, value): bool {
        if (typeof value !== "boolean")
            return rejectInvalidSetting(name, "a boolean")
        if (values[name] === value)
            return true

        values[name] = value
        return true
    }

    function colorChannelHex(channel: real): string {
        var hex = Math.round(channel * 255).toString(16)
        return hex.length === 1 ? "0" + hex : hex
    }

    function normalizedColor(value): string {
        if (typeof value === "string") {
            var colorString = value.trim()
            if (colorString === "")
                return ""
            try {
                return Qt.color(colorString).valid ? colorString : ""
            } catch (error) {
                return ""
            }
        }

        if (!value || value.valid !== true)
            return ""

        var channels = [value.a, value.r, value.g, value.b]
        for (var i = 0; i < channels.length; ++i) {
            if (typeof channels[i] !== "number" || !isFinite(channels[i]) ||
                    channels[i] < 0 || channels[i] > 1)
                return ""
        }

        return "#" + colorChannelHex(value.a) + colorChannelHex(value.r) +
                colorChannelHex(value.g) + colorChannelHex(value.b)
    }

    function setColorSetting(name: string, value): bool {
        var colorString = normalizedColor(value)
        if (colorString === "")
            return rejectInvalidSetting(name, "a valid color")

        var currentColorString = normalizedColor(values[name])
        if (currentColorString !== "" &&
                Qt.colorEqual(Qt.color(currentColorString), colorString))
            return true

        values[name] = colorString
        return true
    }

    function setPillColor(value): bool {
        return setColorSetting("pillColor", value)
    }

    function setAccentColor(value): bool {
        return setColorSetting("accentColor", value)
    }

    function setUseWallpaperAccent(value): bool {
        return setBooleanSetting("useWallpaperAccent", value)
    }

    function setFollowPanel(value): bool {
        return setBooleanSetting("followPanel", value)
    }

    function setAnimationsEnabled(value): bool {
        return setBooleanSetting("animationsEnabled", value)
    }

    function setSpotifyEnabled(value): bool {
        return setBooleanSetting("spotifyEnabled", value)
    }

    function setVisualizerEnabled(value): bool {
        return setBooleanSetting("visualizerEnabled", value)
    }

    function setBatteryEnabled(value): bool {
        return setBooleanSetting("batteryEnabled", value)
    }

    function setWorkspaceEnabled(value): bool {
        return setBooleanSetting("workspaceEnabled", value)
    }

    function setNotificationsEnabled(value): bool {
        return setBooleanSetting("notificationsEnabled", value)
    }

    function setPowerMenuEnabled(value): bool {
        return setBooleanSetting("powerMenuEnabled", value)
    }

    function setTopMargin(value): bool {
        if (typeof value !== "number" || !isFinite(value) || value < 0 || value > 200)
            return rejectInvalidSetting("topMargin", "a number from 0 to 200")
        if (values.topMargin === value)
            return true

        values.topMargin = value
        return true
    }

    function isValidSettingsDocument(text: string): bool {
        var document
        try {
            document = JSON.parse(text)
        } catch (error) {
            return false
        }

        if (!document || typeof document !== "object" || Array.isArray(document))
            return false

        var booleanKeys = [
            "useWallpaperAccent",
            "followPanel",
            "animationsEnabled",
            "spotifyEnabled",
            "visualizerEnabled",
            "batteryEnabled",
            "workspaceEnabled",
            "notificationsEnabled",
            "powerMenuEnabled"
        ]
        for (var i = 0; i < booleanKeys.length; ++i) {
            var booleanKey = booleanKeys[i]
            if (document[booleanKey] !== undefined &&
                    typeof document[booleanKey] !== "boolean")
                return false
        }

        if (document.topMargin !== undefined &&
                (typeof document.topMargin !== "number" ||
                 !isFinite(document.topMargin) ||
                 document.topMargin < 0 ||
                 document.topMargin > 200))
            return false

        if (document.pillColor !== undefined &&
                (typeof document.pillColor !== "string" ||
                 normalizedColor(document.pillColor) === ""))
            return false

        if (document.accentColor !== undefined &&
                (typeof document.accentColor !== "string" ||
                 normalizedColor(document.accentColor) === ""))
            return false

        return true
    }

    function activateSettingsFile(
        path: string,
        allowMissing: bool,
        allowWrites: bool
    ): void {
        writeReady = false
        saveError = ""
        allowMissingTarget = allowMissing
        allowActiveFileWrites = allowWrites
        activePath = path
        migrationPhase = "loading-active-file"
    }

    function handleDestinationLoaded(): void {
        if (migrationPhase !== "checking-destination" &&
                migrationPhase !== "waiting-for-destination")
            return

        if (!isValidSettingsDocument(destinationProbe.text())) {
            console.warn(
                "Pocket Dots settings: destination exists but is invalid; preserving it and disabling persistence:",
                destinationPath
            )
            persistenceIssue =
                "The existing settings file is invalid and was preserved. Repair it manually before restarting Orbyte: " +
                destinationPath
            migrationPhase = "blocked"
            return
        }

        activateSettingsFile(destinationPath, false, true)
    }

    function handleDestinationLoadFailure(error: var): void {
        if (migrationPhase === "checking-destination" &&
                error === FileViewError.FileNotFound) {
            migrationPhase = "checking-legacy"
            return
        }

        if (migrationPhase === "waiting-for-destination") {
            if (copyLegacyAfterDirectoryCreation) {
                activateLegacyFallback(
                    "migrated destination could not be read"
                )
            } else {
                console.warn(
                    "Pocket Dots settings: destination could not be read:",
                    error
                )
                persistenceIssue =
                    "The settings file could not be read (" + String(error) +
                    "). Check its permissions: " + destinationPath
                migrationPhase = "blocked"
            }
            return
        }

        if (migrationPhase === "checking-destination") {
            console.warn(
                "Pocket Dots settings: destination could not be checked:",
                error
            )
            persistenceIssue =
                "The settings destination could not be checked (" +
                String(error) + "). Check directory permissions: " +
                destinationDirectory
            migrationPhase = "blocked"
        }
    }

    function handleLegacyLoaded(): void {
        if (migrationPhase !== "checking-legacy")
            return

        legacySettingsText = legacyProbe.text()
        if (!isValidSettingsDocument(legacySettingsText)) {
            console.warn(
                "Pocket Dots settings: legacy settings are invalid; preserving them and using defaults:",
                legacyPath
            )
            persistenceIssue =
                "Legacy settings are invalid and were preserved; Orbyte is using defaults. Current settings can still be saved to: " +
                destinationPath
            ensureDestinationDirectory(false)
            return
        }

        ensureDestinationDirectory(true)
    }

    function handleLegacyLoadFailure(error: var): void {
        if (migrationPhase !== "checking-legacy")
            return

        if (error === FileViewError.FileNotFound) {
            ensureDestinationDirectory(false)
            return
        }

        console.warn(
            "Pocket Dots settings: legacy settings could not be read:",
            error
        )
        persistenceIssue =
            "Legacy settings could not be read (" + String(error) +
            "). Check its permissions: " + legacyPath
        migrationPhase = "blocked"
    }

    function ensureDestinationDirectory(copyLegacy: bool): void {
        if (!destinationDirectory || !destinationPath) {
            console.warn(
                "Pocket Dots settings: no absolute user configuration directory is available"
            )
            persistenceIssue =
                "Settings cannot be saved because XDG_CONFIG_HOME and HOME do not identify a valid absolute, non-root user directory. Set a valid XDG_CONFIG_HOME or HOME, then restart Orbyte."
            migrationPhase = "blocked"
            return
        }

        copyLegacyAfterDirectoryCreation = copyLegacy
        migrationPhase = "creating-destination-directory"
        directoryProcess.running = true
    }

    function handleDirectoryProcessExit(exitCode: int): void {
        if (migrationPhase !== "creating-destination-directory")
            return

        if (exitCode !== 0) {
            console.warn(
                "Pocket Dots settings: could not create destination directory; retaining legacy settings:",
                destinationDirectory
            )
            if (copyLegacyAfterDirectoryCreation)
                activateLegacyFallback("destination directory is unavailable")
            else {
                persistenceIssue =
                    "The settings directory could not be created. Check its parent directory permissions: " +
                    destinationDirectory
                migrationPhase = "blocked"
            }
            return
        }

        if (copyLegacyAfterDirectoryCreation) {
            migrationPhase = "copying-legacy-settings"
            copyProcess.running = true
            return
        }

        migrationPhase = "waiting-for-destination"
        activateSettingsFile(destinationPath, true, true)
    }

    function handleCopyProcessExit(exitCode: int): void {
        if (migrationPhase !== "copying-legacy-settings")
            return

        if (exitCode !== 0) {
            activateLegacyFallback("legacy settings could not be copied")
            return
        }

        migrationPhase = "waiting-for-destination"
        destinationProbe.reload()
    }

    function activateLegacyFallback(reason: string): void {
        console.warn(
            "Pocket Dots settings: migration unavailable; continuing with legacy settings:",
            reason
        )
        activateSettingsFile(legacyPath, false, false)
        persistenceIssue =
            "Settings are loaded from the legacy file in read-only mode because " +
            reason + ". The legacy file was preserved. Check destination permissions and restart Orbyte: " +
            destinationDirectory
    }

    function handleActiveFileLoaded(): void {
        if (!isValidSettingsDocument(settingsFile.text())) {
            console.warn(
                "Pocket Dots settings: active settings file is invalid; preserving it and disabling persistence:",
                activePath
            )
            persistenceIssue =
                "The active settings file is invalid and was preserved. Repair it manually before restarting Orbyte: " +
                activePath
            migrationPhase = "blocked"
            return
        }

        writeReady = allowActiveFileWrites
        allowMissingTarget = false
        migrationPhase = "ready"
    }

    function handleActiveFileLoadFailure(error: var): void {
        if (activePath === destinationPath &&
                allowMissingTarget &&
                error === FileViewError.FileNotFound) {
            writeReady = true
            allowMissingTarget = false
            migrationPhase = "ready"
            return
        }

        console.warn(
            "Pocket Dots settings: active settings file could not be loaded:",
            error
        )
        persistenceIssue =
            "The active settings file could not be loaded (" +
            String(error) + "). Check its permissions: " + activePath
        writeReady = false
        migrationPhase = "blocked"
    }

    width: 0
    height: 0
    visible: false

    FileView {
        id: destinationProbe

        path: settings.migrationPhase === "validating-path" ||
              settings.migrationPhase === "blocked"
              ? "" : settings.destinationPath
        watchChanges: false

        onLoaded: settings.handleDestinationLoaded()
        onLoadFailed: error => settings.handleDestinationLoadFailure(error)
    }

    FileView {
        id: legacyProbe

        path:
            settings.migrationPhase === "checking-legacy"
            ? settings.legacyPath : ""
        watchChanges: false

        onLoaded: settings.handleLegacyLoaded()
        onLoadFailed: error => settings.handleLegacyLoadFailure(error)
    }

    Process {
        id: directoryProcess

        command: ["mkdir", "-p", settings.destinationDirectory]
        stderr: SplitParser {
            onRead: data => console.warn(
                "Pocket Dots settings directory creation:",
                data
            )
        }

        onExited: (exitCode, exitStatus) =>
            settings.handleDirectoryProcessExit(exitCode)
    }

    Process {
        id: copyProcess

        command: [
            "cp", "--no-clobber", "--",
            settings.legacyPath,
            settings.destinationPath
        ]
        stderr: SplitParser {
            onRead: data => console.warn(
                "Pocket Dots settings migration copy:",
                data
            )
        }

        onExited: (exitCode, exitStatus) =>
            settings.handleCopyProcessExit(exitCode)
    }

    FileView {
        id: settingsFile

        path: settings.activePath
        blockLoading: true
        watchChanges: true

        onFileChanged: {
            reload()
        }
        onLoaded: settings.handleActiveFileLoaded()
        onAdapterUpdated: {
            if (settings.writeReady) {
                settings.writePending = true
                writeAdapter()
            }
        }
        onLoadFailed: error => settings.handleActiveFileLoadFailure(error)
        onSaved: {
            settings.writePending = false
            settings.saveError = ""
        }
        onSaveFailed: error => {
            settings.writePending = false
            settings.saveError =
                "The last settings save failed (" + String(error) +
                "). Changes remain only in memory. Check file permissions and available disk space; after correcting the problem, change a setting again to retry."
            console.warn("Pocket Dots settings save failed:", error)
        }

        JsonAdapter {
            id: values

            property string pillColor: "#101010"
            property string accentColor: "#e53945"
            property bool useWallpaperAccent: true
            property real topMargin: 8
            property bool followPanel: true
            property bool animationsEnabled: true
            property bool spotifyEnabled: true
            property bool visualizerEnabled: true
            property bool batteryEnabled: true
            property bool workspaceEnabled: true
            property bool notificationsEnabled: true
            property bool powerMenuEnabled: true
        }
    }

    Component.onCompleted: {
        if (!destinationPath) {
            console.warn(
                "Pocket Dots settings: XDG_CONFIG_HOME and HOME do not provide a valid absolute, non-root configuration path"
            )
            persistenceIssue =
                "Settings cannot be saved because XDG_CONFIG_HOME and HOME do not identify a valid absolute, non-root user directory. Set a valid XDG_CONFIG_HOME or HOME, then restart Orbyte."
            migrationPhase = "blocked"
            return
        }

        migrationPhase = "checking-destination"
    }
}
