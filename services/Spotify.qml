import QtQuick
import Quickshell.Services.Mpris
import "../utils/TextUtils.js" as TextUtils

Item {
    id: spotify

    property bool islandVisible: true
    property bool positionViewVisible: false
    property real position: 0

    // Keep external strings bounded before marquee layout or artwork handling.
    readonly property int maxMetadataGraphemes: 256
    readonly property int maxArtworkUrlLength: 4096

    property string artworkUrl: ""

    // Keep untrusted MPRIS artwork separate from the local display source.
    readonly property string mprisArtworkUrl: {
        var url = player ? String(player.trackArtUrl || "") : ""
        if (url.length > maxArtworkUrlLength)
            return ""
        return url.replace("open.spotify.com/image", "i.scdn.co/image")
    }

    width: 0
    height: 0
    visible: false

    readonly property var player: {
        var players = Mpris.players.values

        for (var i = 0; i < players.length; i++) {
            var candidate = players[i]

            if (!candidate)
                continue

            var appId = (
                String(candidate.dbusName || "") + " " +
                String(candidate.identity || "") + " " +
                String(candidate.desktopEntry || "")
            ).toLowerCase()

            if (appId.indexOf("spotify") !== -1)
                return candidate
        }

        return null
    }

    readonly property string trackTitle:
        player
        ? TextUtils.truncateGraphemes(
              player.trackTitle, maxMetadataGraphemes
          )
        : ""

    readonly property string trackArtist:
        player
        ? TextUtils.truncateGraphemes(
              player.trackArtist, maxMetadataGraphemes
          )
        : ""

    readonly property bool hasTrack:
        player !== null && trackTitle.length > 0

    readonly property bool isPlaying:
        hasTrack && player.isPlaying

    readonly property bool canTogglePlaying:
        player !== null && player.canTogglePlaying

    readonly property bool canGoPrevious:
        player !== null && player.canGoPrevious

    readonly property bool canGoNext:
        player !== null && player.canGoNext

    readonly property bool canSeek:
        player !== null && player.canSeek

    readonly property bool positionSupported:
        player !== null && player.positionSupported

    readonly property real trackLength:
        player && player.lengthSupported ? player.length : 0

    readonly property real progress:
        trackLength > 0
        ? Math.max(0, Math.min(1, position / trackLength))
        : 0

    function refreshPosition(): void {
        position = player ? player.position : 0
    }

    function formatTime(seconds: real): string {
        var totalSeconds = Math.max(0, Math.floor(seconds))
        var minutes = Math.floor(totalSeconds / 60)
        var remainder = totalSeconds % 60
        return minutes + ":" + (remainder < 10 ? "0" : "") + remainder
    }

    function seekTo(positionSeconds: real): void {
        if (player && player.positionSupported) {
            player.position = Math.max(
                0,
                Math.min(trackLength, positionSeconds)
            )
        }
    }

    function togglePlaying(): void {
        if (player && player.canTogglePlaying)
            player.togglePlaying()
    }

    function previous(): void {
        if (player && player.canGoPrevious)
            player.previous()
    }

    function next(): void {
        if (player && player.canGoNext)
            player.next()
    }

    onPlayerChanged: refreshPosition()
    onTrackTitleChanged: refreshPosition()
    onPositionViewVisibleChanged: {
        if (positionViewVisible)
            refreshPosition()
    }

    Component.onCompleted: refreshPosition()

    Connections {
        target: spotify.player

        function onPositionChanged(): void {
            spotify.refreshPosition()
        }
    }

    Timer {
        interval: 500
        repeat: true
        running:
            spotify.player !== null &&
            spotify.hasTrack &&
            spotify.isPlaying &&
            spotify.positionSupported &&
            spotify.positionViewVisible &&
            spotify.islandVisible
        onTriggered: spotify.refreshPosition()
    }
}
