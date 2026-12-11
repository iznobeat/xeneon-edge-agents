import QtQuick
import QtQuick.Effects
import "../state/ThemePalette.js" as ThemePalette

// cava's frame is one averaged channel, bass at index 0 to treble at 111.
Item {
    id: root

    property var spectrum: ({"bands": [], "at_ms": 0})
    property string mode: "spectrum"
    property var theme: ThemePalette.fallback
    property bool running: false
    property bool playing: false
    property string artUrl: ""
    property color accent: theme.green
    property color accentTwo: theme.magenta

    readonly property int bandCount: 112
    property var levels: []
    property var peaks: []
    property real bass: 0
    property real energy: 0
    property real time: 0
    property bool live: false

    function step(dt) {
        time += dt
        var bands = spectrum && Array.isArray(spectrum.bands) ? spectrum.bands : []
        live = playing && bands.length === bandCount && Date.now() - Number(spectrum.at_ms) < 600
        var next = levels.length === bandCount ? levels.slice() : new Array(bandCount).fill(0)
        var held = peaks.length === bandCount ? peaks.slice() : new Array(bandCount).fill(0)
        var rise = 1 - Math.exp(-dt * 26)
        var fall = 1 - Math.exp(-dt * 6)
        var total = 0
        var low = 0
        for (var index = 0; index < bandCount; index += 1) {
            var target = live
                ? Math.pow(Number(bands[index]), 0.7)
                : 0.035 + 0.025 * Math.sin(time * 1.4 + index * 0.21)
            next[index] += (target - next[index]) * (target > next[index] ? rise : fall)
            held[index] = Math.max(next[index], held[index] - dt * 0.32)
            total += next[index]
            if (index < 12)
                low += next[index]
        }
        levels = next
        peaks = held
        energy = total / bandCount
        bass += (low / 12 - bass) * (1 - Math.exp(-dt * 14))
        if (mode === "wave")
            wave.requestPaint()
        else if (mode === "halo")
            halo.requestPaint()
    }

    function level(index) {
        return levels.length === bandCount ? Number(levels[index]) : 0
    }

    // For the symmetric scenes: bass in the middle, treble at both ends.
    function folded(position) {
        var u = Math.max(0, Math.min(1, position))
        return Math.min(bandCount - 1, Math.floor(Math.abs(u * 2 - 1) * bandCount))
    }

    function tint(fraction) {
        return ThemePalette.mixColors(String(accent), String(accentTwo), Math.max(0, Math.min(1, fraction)))
    }

    FrameAnimation {
        running: root.running && root.visible
        onTriggered: root.step(Math.min(0.05, frameTime))
    }

    Item {
        id: bars

        readonly property real gap: 3
        readonly property real barWidth: (width - gap * (root.bandCount - 1)) / root.bandCount
        readonly property real floorY: height * 0.7

        anchors.fill: parent
        visible: root.mode === "spectrum"

        Rectangle {
            x: 0
            y: bars.floorY
            width: parent.width
            height: 1
            color: Qt.alpha(root.accent, 0.25)
        }

        Repeater {
            model: root.bandCount

            Item {
                id: bar

                required property int index

                readonly property real value: root.level(index)
                readonly property real peak: root.peaks.length === root.bandCount ? Number(root.peaks[index]) : 0
                readonly property real reach: bars.floorY - 14
                readonly property color colour: root.tint(index / (root.bandCount - 1))

                x: index * (bars.barWidth + bars.gap)
                width: bars.barWidth
                height: bars.height

                Rectangle {
                    y: bars.floorY - height
                    width: parent.width
                    height: Math.max(3, bar.value * bar.reach)
                    radius: width / 2
                    gradient: Gradient {
                        GradientStop { position: 0; color: bar.colour }
                        GradientStop { position: 1; color: Qt.alpha(bar.colour, 0.55) }
                    }
                }

                Rectangle {
                    y: bars.floorY + 4
                    width: parent.width
                    height: Math.max(2, bar.value * bar.reach * 0.32)
                    radius: width / 2
                    gradient: Gradient {
                        GradientStop { position: 0; color: Qt.alpha(bar.colour, 0.28) }
                        GradientStop { position: 1; color: Qt.alpha(bar.colour, 0) }
                    }
                }

                Rectangle {
                    y: bars.floorY - Math.max(3, bar.peak * bar.reach) - 7
                    width: parent.width
                    height: 3
                    radius: 1.5
                    color: bar.colour
                    opacity: root.live ? 0.9 : 0
                }
            }
        }
    }

    Canvas {
        id: wave

        anchors.fill: parent
        visible: root.mode === "wave"
        renderStrategy: Canvas.Cooperative
        onVisibleChanged: if (visible) requestPaint()

        function sample(layer, points) {
            var values = []
            for (var point = 0; point < points; point += 1) {
                var u = point / (points - 1)
                var index = root.folded(u)
                var drift = 0.5 + 0.5 * Math.sin(root.time * (0.7 + layer * 0.35) + point * (0.55 + layer * 0.2))
                values.push(root.level(index) * (0.75 + 0.25 * drift) + 0.02 * drift)
            }
            return values
        }

        function blob(ctx, values, mid, amp, colour, alpha) {
            var w = width
            var n = values.length
            function xAt(index) { return index / (n - 1) * w }
            ctx.beginPath()
            ctx.moveTo(0, mid)
            for (var side = -1; side <= 1; side += 2) {
                var start = side < 0 ? 0 : n - 1
                var end = side < 0 ? n - 1 : 0
                var stepBy = side < 0 ? 1 : -1
                var previousX = xAt(start)
                var previousY = mid + side * values[start] * amp
                ctx.lineTo(previousX, previousY)
                for (var index = start + stepBy; side < 0 ? index <= end : index >= end; index += stepBy) {
                    var x = xAt(index)
                    var y = mid + side * values[index] * amp
                    ctx.quadraticCurveTo(previousX, previousY, (previousX + x) / 2, (previousY + y) / 2)
                    previousX = x
                    previousY = y
                }
                ctx.lineTo(previousX, mid)
            }
            ctx.closePath()
            var fill = ctx.createLinearGradient(0, mid - amp, 0, mid + amp)
            fill.addColorStop(0, Qt.alpha(colour, 0))
            fill.addColorStop(0.5, Qt.alpha(colour, alpha))
            fill.addColorStop(1, Qt.alpha(colour, 0))
            ctx.fillStyle = fill
            ctx.fill()
        }

        onPaint: {
            var ctx = getContext("2d")
            ctx.reset()
            ctx.globalCompositeOperation = "lighter"
            var mid = height / 2
            var amp = height * 0.48
            blob(ctx, sample(0, 30), mid, amp, root.accent, 0.55)
            blob(ctx, sample(1, 24), mid, amp * 0.78, root.accentTwo, 0.5)
            blob(ctx, sample(2, 18), mid, amp * 0.52, root.tint(0.5), 0.45)
            ctx.globalCompositeOperation = "source-over"
            ctx.strokeStyle = Qt.alpha(root.theme.textPrimary, 0.35)
            ctx.lineWidth = 1.5
            ctx.beginPath()
            var values = sample(0, 60)
            for (var index = 0; index < values.length; index += 1) {
                var x = index / (values.length - 1) * width
                var y = mid - values[index] * amp * 0.12 * Math.sin(root.time * 3 + index * 0.6)
                if (index === 0)
                    ctx.moveTo(x, y)
                else
                    ctx.lineTo(x, y)
            }
            ctx.stroke()
        }
    }

    Item {
        id: haloScene

        readonly property real core: Math.min(width, height) * 0.27

        anchors.fill: parent
        visible: root.mode === "halo"

        Image {
            id: haloArt

            anchors.centerIn: parent
            width: haloScene.core * 2
            height: width
            source: root.mode === "halo" ? root.artUrl : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            visible: false
        }

        Rectangle {
            id: haloMask

            anchors.fill: haloArt
            radius: width / 2
            visible: false
            layer.enabled: true
        }

        MultiEffect {
            anchors.fill: haloArt
            source: haloArt
            visible: haloArt.status === Image.Ready
            maskEnabled: true
            maskSource: haloMask
            rotation: root.time * 9
            scale: 1 + root.bass * 0.06
            opacity: 0.92
        }

        Rectangle {
            anchors.centerIn: parent
            width: haloScene.core * 2
            height: width
            radius: width / 2
            visible: haloArt.status !== Image.Ready
            color: Qt.alpha(root.accent, 0.15)
            scale: 1 + root.bass * 0.06
        }

        Canvas {
            id: halo

            anchors.fill: parent
            renderStrategy: Canvas.Cooperative
            onVisibleChanged: if (visible) requestPaint()

            onPaint: {
                var ctx = getContext("2d")
                ctx.reset()
                var cx = width / 2
                var cy = height / 2
                var inner = haloScene.core * (1 + root.bass * 0.06) + 10
                var reach = Math.min(width, height) / 2 - inner - 6
                var glow = ctx.createRadialGradient(cx, cy, inner * 0.9, cx, cy, inner + reach)
                glow.addColorStop(0, Qt.alpha(root.accent, 0.08 + root.bass * 0.3))
                glow.addColorStop(1, Qt.alpha(root.accent, 0))
                ctx.fillStyle = glow
                ctx.beginPath()
                ctx.arc(cx, cy, inner + reach, 0, Math.PI * 2)
                ctx.fill()
                ctx.lineCap = "round"
                ctx.lineWidth = Math.max(2, inner * 2 * Math.PI / root.bandCount * 0.55)
                var spin = root.time * 0.12
                for (var index = 0; index < root.bandCount; index += 1) {
                    var angle = index / root.bandCount * Math.PI * 2 + spin - Math.PI / 2
                    var band = root.folded((index / root.bandCount + 0.5) % 1)
                    var value = root.level(band)
                    var length = 4 + value * reach
                    var cos = Math.cos(angle)
                    var sin = Math.sin(angle)
                    ctx.strokeStyle = root.tint(band / (root.bandCount - 1))
                    ctx.globalAlpha = 0.45 + value * 0.55
                    ctx.beginPath()
                    ctx.moveTo(cx + cos * inner, cy + sin * inner)
                    ctx.lineTo(cx + cos * (inner + length), cy + sin * (inner + length))
                    ctx.stroke()
                }
                ctx.globalAlpha = 1
                ctx.strokeStyle = Qt.alpha(root.accent, 0.35 + root.bass * 0.5)
                ctx.lineWidth = 2
                ctx.beginPath()
                ctx.arc(cx, cy, inner - 5, 0, Math.PI * 2)
                ctx.stroke()
            }
        }
    }
}
