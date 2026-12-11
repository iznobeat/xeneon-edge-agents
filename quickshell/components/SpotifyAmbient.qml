import QtQuick
import QtQuick.Effects
import "../state/ThemePalette.js" as ThemePalette

// Spotify screensaver: the playing track over its own blurred cover, with the
// daemon's cava spectrum of the default output, or its peak level without cava.
Item {
    id: root

    property var spotify: ({"available": false})
    property var lyrics: ({"status": "off", "lines": []})
    property var theme: ThemePalette.fallback
    property bool reducedMotion: false
    property bool running: false
    property real progress: 1

    readonly property bool available: spotify !== null && spotify !== undefined
        && spotify.available === true
    readonly property bool playing: available && spotify.status === "playing"
    readonly property string artUrl: available ? String(spotify.art_url || "") : ""
    readonly property bool listening: running && playing
    readonly property color accent: theme.green
    readonly property color accentTwo: theme.magenta
    readonly property color readablePrimary: ThemePalette.ensureContrast(
        String(theme.textPrimary), String(theme.canvas), 7)
    readonly property color readableMuted: ThemePalette.ensureContrast(
        String(theme.textMuted), String(theme.canvas), 4.5)

    property real level: 0
    property real leftLevel: 0
    property real rightLevel: 0
    property real average: 0.2
    property real beat: 0
    property real time: 0
    property double lastBeatMs: 0

    // Loaded by URL so the portal still loads where Quickshell's PipeWire module is missing.
    property var spectrum: ({"bands": [], "at_ms": 0})
    property var bands: []

    Loader {
        id: meter

        active: root.listening
        source: "AudioPeakMeter.qml"
    }

    FrameAnimation {
        running: root.running && root.visible
        onTriggered: {
            var dt = Math.min(0.05, frameTime)
            root.time += dt
            var level = meter.item
            var peaks = level ? level.peaks : []
            var rawLeft = level ? Number(peaks[0] || level.peak || 0) : 0
            var rawRight = level ? Number(peaks[1] !== undefined ? peaks[1] : rawLeft) : 0
            var raw = Math.max(rawLeft, rawRight)
            function follow(current, target) {
                return current + (target - current) * (target > current ? 0.55 : 0.10)
            }
            root.leftLevel = follow(root.leftLevel, rawLeft)
            root.rightLevel = follow(root.rightLevel, rawRight)
            root.level = follow(root.level, raw)
            root.average += (raw - root.average) * 0.015
            var now = Date.now()
            if (raw > 0.08 && raw > root.average * 1.32 && now - root.lastBeatMs > 260) {
                root.lastBeatMs = now
                root.beat = 1
            }
            root.beat = Math.max(0, root.beat - dt * 3.2)
            var fresh = root.listening && !root.reducedMotion && root.spectrum
                && Array.isArray(root.spectrum.bands) && now - Number(root.spectrum.at_ms) < 500
            root.bands = fresh ? root.spectrum.bands : []
        }
    }

    // Position between daemon samples, as on the Spotify dashboard.
    property double sampledPositionMs: 0
    property double sampledAtMs: Date.now()
    property double nowMs: Date.now()
    property string sampleKey: ""
    readonly property double lengthMs: available ? Number(spotify.length_ms) : 0
    readonly property double positionMs: !available
        ? 0
        : playing ? Math.min(lengthMs, sampledPositionMs + nowMs - sampledAtMs) : sampledPositionMs

    onSpotifyChanged: {
        var live = spotify !== null && spotify !== undefined && spotify.available === true
        var key = live
            ? [spotify.status, spotify.title, spotify.artist, spotify.position_ms].join("\u0000")
            : ""
        if (key === sampleKey)
            return
        sampleKey = key
        sampledPositionMs = live ? Number(spotify.position_ms) : 0
        sampledAtMs = Date.now()
        nowMs = sampledAtMs
    }

    Timer {
        interval: 250
        repeat: true
        running: root.running && root.playing
        onTriggered: root.nowMs = Date.now()
    }

    readonly property string lyricLine: {
        if (lyrics === null || lyrics === undefined || lyrics.status !== "synced")
            return ""
        var lines = lyrics.lines || []
        var at = positionMs + 200
        var found = -1
        for (var index = 0; index < lines.length; index += 1) {
            if (Number(lines[index].at_ms) <= at)
                found = index
            else
                break
        }
        return found >= 0 ? String(lines[found].text) : ""
    }

    function clock(milliseconds) {
        var total = Math.max(0, Math.floor(milliseconds / 1000))
        var seconds = total % 60
        return Math.floor(total / 60) + ":" + (seconds < 10 ? "0" : "") + seconds
    }

    Image {
        id: backdropSource

        anchors.centerIn: parent
        width: parent.width * 1.1
        height: width
        source: root.artUrl
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: true
        visible: false
    }

    MultiEffect {
        anchors.fill: backdropSource
        source: backdropSource
        visible: root.artUrl !== "" && backdropSource.status === Image.Ready
        blurEnabled: true
        blur: 1
        blurMax: 64
        saturation: 0.2
        opacity: 0.42 * root.progress
    }

    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Qt.alpha(root.theme.canvas, 0.55) }
            GradientStop { position: 0.55; color: Qt.alpha(root.theme.canvas, 0.78) }
            GradientStop { position: 1; color: Qt.alpha(root.theme.canvas, 0.92) }
        }
        opacity: root.progress
    }

    Item {
        id: visualizer

        readonly property int bars: 112
        readonly property real gap: 6
        readonly property real barWidth: (width - gap * (bars - 1)) / bars

        anchors {
            left: parent.left
            right: parent.right
            bottom: parent.bottom
            leftMargin: 40
            rightMargin: 40
            bottomMargin: 26
        }
        height: 250
        opacity: root.progress

        Repeater {
            model: visualizer.bars

            Rectangle {
                id: bar

                required property int index

                readonly property real u: index / (visualizer.bars - 1)
                readonly property real channel: u < 0.5 ? root.leftLevel : root.rightLevel
                // Louder toward the middle, like a spectrum's low end mirrored outward.
                readonly property real envelope: 0.35 + 0.65 * Math.pow(Math.sin(Math.PI * u), 0.8)
                readonly property real wobble: 0.55
                    + 0.25 * Math.sin(root.time * (2.1 + (index % 7) * 0.53) + index * 1.7)
                    + 0.20 * Math.sin(root.time * (5.3 + (index % 5) * 0.9) + index * 0.37)
                readonly property real energy: root.bands.length > index
                    ? Math.pow(Number(root.bands[index]), 0.7) * (0.9 + root.beat * 0.15)
                    : root.reducedMotion
                        ? root.level * envelope * 0.8
                        : channel * envelope * wobble * (1 + root.beat * 0.35)

                x: index * (visualizer.barWidth + visualizer.gap)
                anchors.bottom: parent.bottom
                width: visualizer.barWidth
                height: Math.max(4, Math.min(visualizer.height, 6 + energy * visualizer.height * 1.15))
                radius: width / 2
                gradient: Gradient {
                    GradientStop { position: 0; color: ThemePalette.mixColors(String(root.accent), String(root.accentTwo), bar.u) }
                    GradientStop { position: 1; color: Qt.alpha(ThemePalette.mixColors(String(root.accent), String(root.accentTwo), bar.u), 0.25) }
                }
                opacity: root.playing ? 0.9 : 0.25
            }
        }
    }

    Item {
        id: art

        readonly property real size: 400

        anchors {
            left: parent.left
            verticalCenter: parent.verticalCenter
            leftMargin: 150
            verticalCenterOffset: -50
        }
        width: size
        height: size
        opacity: root.progress
        scale: 1 + (root.reducedMotion ? 0 : root.beat * 0.025 + root.level * 0.02)

        Rectangle {
            anchors.centerIn: parent
            width: parent.width + 40 + (root.reducedMotion ? 0 : root.beat * 70)
            height: width
            radius: 40 + width * 0.06
            color: "transparent"
            border.width: 2
            border.color: Qt.alpha(root.accent, root.reducedMotion ? 0 : root.beat * 0.6)
        }

        Rectangle {
            id: artFallback

            anchors.fill: parent
            radius: 28
            color: ThemePalette.mixColors(String(root.theme.surface), String(root.accent), 0.18)
            visible: coverSource.status !== Image.Ready

            Text {
                anchors.centerIn: parent
                text: "♪"
                textFormat: Text.PlainText
                color: root.readableMuted
                font.pixelSize: 140
            }
        }

        Image {
            id: coverSource

            anchors.fill: parent
            source: root.artUrl
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            visible: false
        }

        Rectangle {
            id: coverMask

            anchors.fill: parent
            radius: 28
            visible: false
            layer.enabled: true
        }

        MultiEffect {
            anchors.fill: parent
            source: coverSource
            visible: coverSource.status === Image.Ready
            maskEnabled: true
            maskSource: coverMask
            shadowEnabled: true
            shadowBlur: 1
            shadowOpacity: 0.6
            shadowVerticalOffset: 18
        }
    }

    Column {
        anchors {
            left: art.right
            right: parent.right
            verticalCenter: art.verticalCenter
            leftMargin: 90
            rightMargin: 150
        }
        spacing: 14
        opacity: root.progress

        Text {
            width: parent.width
            text: root.available && root.spotify.title !== "" ? root.spotify.title : "Nothing playing"
            textFormat: Text.PlainText
            color: root.readablePrimary
            elide: Text.ElideRight
            font {
                pixelSize: 76
                weight: Font.Bold
                letterSpacing: -1.5
            }
        }

        Text {
            width: parent.width
            visible: root.available && root.spotify.artist !== ""
            text: root.available ? root.spotify.artist + (root.spotify.album ? "  ·  " + root.spotify.album : "") : ""
            textFormat: Text.PlainText
            color: root.readableMuted
            elide: Text.ElideRight
            font.pixelSize: 30
        }

        Item { width: 1; height: 8 }

        Text {
            id: lyric

            width: parent.width
            visible: text !== ""
            text: root.lyricLine
            textFormat: Text.PlainText
            color: ThemePalette.ensureContrast(String(root.accent), String(root.theme.canvas), 4.5)
            elide: Text.ElideRight
            font {
                pixelSize: 38
                italic: true
                weight: Font.DemiBold
            }

            Behavior on text {
                enabled: !root.reducedMotion
                SequentialAnimation {
                    NumberAnimation { target: lyric; property: "opacity"; to: 0; duration: 140 }
                    PropertyAction {}
                    NumberAnimation { target: lyric; property: "opacity"; to: 1; duration: 260 }
                }
            }
        }

        Item { width: 1; height: 12 }

        Item {
            width: parent.width
            height: 26
            visible: root.lengthMs > 0

            Rectangle {
                id: track

                anchors {
                    left: parent.left
                    right: total.left
                    verticalCenter: parent.verticalCenter
                    rightMargin: 18
                }
                height: 4
                radius: 2
                color: Qt.alpha(root.readableMuted, 0.25)

                Rectangle {
                    width: parent.width * Math.min(1, root.positionMs / Math.max(1, root.lengthMs))
                    height: parent.height
                    radius: 2
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: root.accent }
                        GradientStop { position: 1; color: root.accentTwo }
                    }
                }
            }

            Text {
                id: total

                anchors {
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                }
                text: root.clock(root.positionMs) + " / " + root.clock(root.lengthMs)
                textFormat: Text.PlainText
                color: root.readableMuted
                font {
                    family: "monospace"
                    pixelSize: 16
                }
            }
        }

        Text {
            visible: root.available && !root.playing && root.spotify.title !== ""
            text: "PAUSED"
            textFormat: Text.PlainText
            color: root.readableMuted
            font {
                family: "monospace"
                pixelSize: 14
                weight: Font.Bold
                letterSpacing: 3
            }
        }
    }
}
