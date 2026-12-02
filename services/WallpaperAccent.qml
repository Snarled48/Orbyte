import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io

Item {
    id: wallpaperAccent

    property string screenName: ""
    property color fallbackColor: "#e53945"
    property color sampledColor: "#e53945"
    property bool hasWallpaperAccent: false

    readonly property string wallpaperPath:
        findWallpaperPath(plasmaConfig.text(), screenName)
    readonly property color accentColor:
        hasWallpaperAccent ? sampledColor : fallbackColor

    width: 32
    height: 32
    opacity: 0.001

    onWallpaperPathChanged: {
        if (wallpaperPath)
            return

        hasWallpaperAccent = false
        if (screenName && plasmaConfig.loaded)
            console.warn("Pocket Dots: no wallpaper found for", screenName)
    }

    function findWallpaperPath(contents: string, outputName: string): string {
        if (!contents || !outputName)
            return ""

        var lines = contents.split(/\r?\n/)
        var activePlugins = ({})

        for (var i = 0; i < lines.length; i++) {
            var rootSection = lines[i].trim().match(
                /^\[Containments\]\[(\d+)\]$/
            )

            if (!rootSection)
                continue

            for (var j = i + 1; j < lines.length; j++) {
                var rootLine = lines[j].trim()
                if (rootLine.startsWith("["))
                    break

                if (rootLine.startsWith("wallpaperplugin=")) {
                    activePlugins[rootSection[1]] =
                        rootLine.substring("wallpaperplugin=".length)
                    break
                }
            }
        }

        for (var k = 0; k < lines.length; k++) {
            var wallpaperSection = lines[k].trim().match(
                /^\[Containments\]\[(\d+)\]\[Wallpaper\]\[([^\]]+)\]\[General\]$/
            )

            if (!wallpaperSection ||
                activePlugins[wallpaperSection[1]] !== wallpaperSection[2])
                continue

            for (var n = k + 1; n < lines.length; n++) {
                var settingLine = lines[n].trim()
                if (settingLine.startsWith("["))
                    break

                if (settingLine.startsWith("Assignments=")) {
                    var assignments
                    try {
                        assignments = JSON.parse(
                            settingLine.substring("Assignments=".length)
                        )
                    } catch (error) {
                        console.warn(
                            "Pocket Dots: invalid wallpaper assignments:",
                            error
                        )
                        continue
                    }

                    var screenAssignment = assignments[outputName]
                    var assignedPath = screenAssignment &&
                        screenAssignment.wallpaper &&
                        screenAssignment.wallpaper.path

                    if (!assignedPath && screenAssignment &&
                        screenAssignment.assignment &&
                        screenAssignment.assignment.source)
                        assignedPath =
                            screenAssignment.assignment.source.path

                    if (assignedPath)
                        return String(assignedPath)
                }

                if (settingLine.startsWith("Image=")) {
                    var imagePath = settingLine.substring("Image=".length)
                    if (imagePath && !imagePath.endsWith("/"))
                        return imagePath
                }
            }
        }

        return ""
    }

    Canvas {
        id: sampler

        anchors.fill: parent
        property string previousWallpaperSource: ""
        property string wallpaperSource: {
            var path = wallpaperAccent.wallpaperPath
            if (!path)
                return ""
            return path.startsWith("file://") ? path : "file://" + path
        }
        property string watchedWallpaperSource: ""
        property string watchedDirectoryUrl: {
            var separator = watchedWallpaperSource.lastIndexOf("/")
            return separator < 0
                ? "" : watchedWallpaperSource.slice(0, separator + 1)
        }
        property string watchedFileName: {
            var separator = watchedWallpaperSource.lastIndexOf("/")
            return separator < 0
                ? "" : watchedWallpaperSource.slice(separator + 1)
        }
        property int retryAttempts: 0
        property bool wallpaperFileWasMissing: false

        function scheduleImageRetry(): bool {
            if (retryAttempts >= 3)
                return false

            retryAttempts++
            imageRetryTimer.restart()
            return true
        }

        function handleWallpaperDirectoryState(
            status: int, count: int, source: string
        ): void {
            if (source !== wallpaperSource)
                return

            if (status !== FolderListModel.Ready)
                return

            if (count <= 0) {
                wallpaperFileWasMissing = true
                return
            }

            if (!wallpaperFileWasMissing)
                return

            wallpaperFileWasMissing = false
            retryAttempts = 0
            imageRetryTimer.stop()

            if (!wallpaperSource || isImageLoaded(wallpaperSource) ||
                    isImageLoading(wallpaperSource))
                return

            unloadImage(wallpaperSource)
            loadImage(wallpaperSource, Qt.size(width, height))
        }

        onWallpaperSourceChanged: {
            retryAttempts = 0
            imageRetryTimer.stop()
            wallpaperFileWasMissing = false
            watchedWallpaperSource = ""
            wallpaperDirectoryReloadTimer.stop()

            if (previousWallpaperSource)
                unloadImage(previousWallpaperSource)

            previousWallpaperSource = wallpaperSource
            if (wallpaperSource) {
                loadImage(wallpaperSource, Qt.size(width, height))
                if (isImageLoaded(wallpaperSource))
                    requestPaint()
                wallpaperDirectoryReloadTimer.start()
            }
        }

        Component.onCompleted: {
            if (wallpaperSource &&
                    watchedWallpaperSource !== wallpaperSource)
                wallpaperDirectoryReloadTimer.start()
        }

        onImageLoaded: {
            if (isImageError(wallpaperSource)) {
                if (!scheduleImageRetry()) {
                    console.warn(
                        "Pocket Dots: wallpaper image unavailable for",
                        wallpaperAccent.screenName
                    )
                    wallpaperAccent.hasWallpaperAccent = false
                }
            } else if (isImageLoaded(wallpaperSource)) {
                requestPaint()
            }
        }

        Loader {
            active: sampler.watchedWallpaperSource !== "" &&
                sampler.watchedWallpaperSource === sampler.wallpaperSource

            sourceComponent: Component {
                FolderListModel {
                    id: wallpaperDirectory

                    property string observedSource: ""

                    folder: sampler.watchedDirectoryUrl
                    nameFilters: [sampler.watchedFileName]
                    showDirs: false
                    showFiles: true
                    showOnlyReadable: true

                    onCountChanged:
                        sampler.handleWallpaperDirectoryState(
                            status, count, observedSource
                        )
                    onStatusChanged:
                        sampler.handleWallpaperDirectoryState(
                            status, count, observedSource
                        )
                    Component.onCompleted: {
                        observedSource = sampler.watchedWallpaperSource
                        sampler.handleWallpaperDirectoryState(
                            status, count, observedSource
                        )
                    }
                }
            }
        }

        Timer {
            id: wallpaperDirectoryReloadTimer

            interval: 0
            repeat: false

            onTriggered: {
                if (sampler.wallpaperSource)
                    sampler.watchedWallpaperSource = sampler.wallpaperSource
            }
        }

        Timer {
            id: imageRetryTimer

            interval: 250
            repeat: false

            onTriggered: {
                if (!sampler.wallpaperSource)
                    return

                sampler.unloadImage(sampler.wallpaperSource)
                sampler.loadImage(
                    sampler.wallpaperSource,
                    Qt.size(sampler.width, sampler.height)
                )
            }
        }

        onPaint: {
            var context = getContext("2d")
            if (!context || !isImageLoaded(wallpaperSource))
                return

            context.clearRect(0, 0, width, height)
            context.drawImage(wallpaperSource, 0, 0, width, height)

            var pixels
            try {
                pixels = context.getImageData(0, 0, width, height).data
            } catch (error) {
                console.warn("Pocket Dots: wallpaper sampling failed:", error)
                wallpaperAccent.hasWallpaperAccent = false
                return
            }

            var hueWeights = []
            var redTotals = []
            var greenTotals = []
            var blueTotals = []
            var visiblePixels = 0

            for (var bucket = 0; bucket < 12; bucket++) {
                hueWeights.push(0)
                redTotals.push(0)
                greenTotals.push(0)
                blueTotals.push(0)
            }

            for (var i = 0; i < pixels.length; i += 4) {
                var red = pixels[i]
                var green = pixels[i + 1]
                var blue = pixels[i + 2]
                var alpha = pixels[i + 3]

                if (alpha < 200)
                    continue
                visiblePixels++

                var high = Math.max(red, green, blue)
                var low = Math.min(red, green, blue)
                var delta = high - low

                if (high < 32 || delta < 1)
                    continue

                var saturation = delta / high
                if (saturation < 0.12)
                    continue

                var hue
                if (high === red)
                    hue = 60 * (((green - blue) / delta) % 6)
                else if (high === green)
                    hue = 60 * ((blue - red) / delta + 2)
                else
                    hue = 60 * ((red - green) / delta + 4)

                if (hue < 0)
                    hue += 360

                var hueBucket = Math.min(11, Math.floor(hue / 30))
                hueWeights[hueBucket] += saturation
                redTotals[hueBucket] += red * saturation
                greenTotals[hueBucket] += green * saturation
                blueTotals[hueBucket] += blue * saturation
            }

            if (visiblePixels === 0) {
                if (!scheduleImageRetry()) {
                    console.warn(
                        "Pocket Dots: wallpaper pixels unavailable for",
                        wallpaperAccent.screenName
                    )
                    wallpaperAccent.hasWallpaperAccent = false
                }
                return
            }

            var dominantBucket = 0
            for (var j = 1; j < hueWeights.length; j++) {
                if (hueWeights[j] > hueWeights[dominantBucket])
                    dominantBucket = j
            }

            if (hueWeights[dominantBucket] === 0) {
                console.warn(
                    "Pocket Dots: wallpaper has no usable accent for",
                    wallpaperAccent.screenName,
                    "(sampled pixels:",
                    visiblePixels,
                    ")"
                )
                wallpaperAccent.hasWallpaperAccent = false
                return
            }

            var sampledRed =
                redTotals[dominantBucket] / hueWeights[dominantBucket] / 255
            var sampledGreen =
                greenTotals[dominantBucket] / hueWeights[dominantBucket] / 255
            var sampledBlue =
                blueTotals[dominantBucket] / hueWeights[dominantBucket] / 255
            var brightest = Math.max(sampledRed, sampledGreen, sampledBlue)
            var scale = brightest < 0.62
                ? 0.62 / brightest
                : brightest > 0.92 ? 0.92 / brightest : 1

            wallpaperAccent.sampledColor = Qt.rgba(
                Math.min(1, sampledRed * scale),
                Math.min(1, sampledGreen * scale),
                Math.min(1, sampledBlue * scale),
                1
            )
            retryAttempts = 0
            imageRetryTimer.stop()
            wallpaperAccent.hasWallpaperAccent = true
            console.info(
                "Pocket Dots: wallpaper accent updated for",
                wallpaperAccent.screenName,
                wallpaperAccent.sampledColor
            )
        }
    }

    FileView {
        id: plasmaConfig

        path:
            (Quickshell.env("XDG_CONFIG_HOME") ||
             (Quickshell.env("HOME") + "/.config")) +
            "/plasma-org.kde.plasma.desktop-appletsrc"
        blockLoading: true
        watchChanges: true

        onFileChanged: configReloadTimer.restart()
        onLoadFailed: error => console.warn("Pocket Dots: Plasma wallpaper config load failed:", error)
    }

    Timer {
        id: configReloadTimer

        interval: 180
        repeat: false

        onTriggered: plasmaConfig.reload()
    }
}
