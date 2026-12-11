import QtQuick
import "../state/ThemePalette.js" as ThemePalette

// PinToMind screensaver: one vital-signs trace per dev slot, a heartbeat while
// a server runs there and a flat line while the slot is free.
Item {
    id: root

    property var pintomind: ({"available": false, "slots": []})
    property var theme: ThemePalette.fallback
    property bool reducedMotion: false
    property bool running: false
    property real progress: 1
    property real time: 0

    readonly property bool available: pintomind !== null && pintomind !== undefined
        && pintomind.available === true
    readonly property var slots: available && Array.isArray(pintomind.slots) ? pintomind.slots : []
    readonly property string busy: available ? String(pintomind.busy || "") : ""
    readonly property int runningCount: slots.filter(function(slot) {
        return slot.worktree !== ""
    }).length
    readonly property var laneColors: [theme.cyan, theme.green, theme.magenta, theme.yellow]
    readonly property color readablePrimary: ThemePalette.ensureContrast(
        String(theme.textPrimary), String(theme.canvas), 7)
    readonly property color readableMuted: ThemePalette.ensureContrast(
        String(theme.textMuted), String(theme.canvas), 4.5)

    FrameAnimation {
        running: root.running && root.visible && !root.reducedMotion
        onTriggered: root.time += Math.min(0.05, frameTime)
    }

    Row {
        anchors {
            left: parent.left
            top: parent.top
            leftMargin: 64
            topMargin: 40
        }
        spacing: 18
        opacity: root.progress

        Text {
            text: "PINTOMIND"
            textFormat: Text.PlainText
            color: root.readablePrimary
            font {
                family: "monospace"
                pixelSize: 20
                weight: Font.Bold
                letterSpacing: 6
            }
        }

        Text {
            text: !root.available
                ? "OFFLINE"
                : root.busy !== ""
                    ? root.busy.toUpperCase() + "…"
                    : root.runningCount + " OF " + root.slots.length + " SLOTS RUNNING"
            textFormat: Text.PlainText
            color: root.busy !== "" ? root.theme.yellow : root.readableMuted
            font {
                family: "monospace"
                pixelSize: 20
                letterSpacing: 3
            }
        }
    }

    Column {
        id: lanes

        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            bottom: parent.bottom
            leftMargin: 64
            rightMargin: 64
            topMargin: 100
            bottomMargin: 76
        }
        spacing: 18
        opacity: root.progress

        Repeater {
            model: root.slots

            Item {
                id: lane

                required property var modelData
                required property int index

                readonly property bool live: modelData.worktree !== ""
                readonly property color tint: root.laneColors[index % root.laneColors.length]
                readonly property color readableTint: ThemePalette.ensureContrast(
                    String(tint), String(root.theme.canvas), 4.5)
                readonly property real beatSpacing: 210 + index * 37

                width: lanes.width
                height: (lanes.height - lanes.spacing * (root.slots.length - 1)) / Math.max(1, root.slots.length)

                Rectangle {
                    anchors.fill: parent
                    radius: 22
                    color: lane.live ? Qt.alpha(lane.tint, 0.06) : "transparent"
                    border.width: 1
                    border.color: Qt.alpha(lane.live ? lane.tint : root.theme.textMuted, lane.live ? 0.28 : 0.12)
                }

                Column {
                    id: label

                    anchors {
                        left: parent.left
                        verticalCenter: parent.verticalCenter
                        leftMargin: 34
                    }
                    width: 300
                    spacing: 4

                    Row {
                        spacing: 12

                        Text {
                            text: String(lane.modelData.slot).toUpperCase()
                            textFormat: Text.PlainText
                            color: lane.live ? lane.readableTint : root.readableMuted
                            font {
                                family: "monospace"
                                pixelSize: 34
                                weight: Font.Bold
                                letterSpacing: 6
                            }
                        }

                        Text {
                            anchors.baseline: parent.children[0].baseline
                            text: ":" + lane.modelData.port
                            textFormat: Text.PlainText
                            color: root.readableMuted
                            font {
                                family: "monospace"
                                pixelSize: 18
                            }
                        }
                    }

                    Text {
                        text: String(lane.modelData.host || "")
                        textFormat: Text.PlainText
                        color: root.readableMuted
                        opacity: 0.8
                        font {
                            family: "monospace"
                            pixelSize: 14
                        }
                    }
                }

                Canvas {
                    id: trace

                    property real time: root.time

                    anchors {
                        left: label.right
                        right: name.left
                        top: parent.top
                        bottom: parent.bottom
                        topMargin: 18
                        bottomMargin: 18
                        rightMargin: 40
                    }
                    renderStrategy: Canvas.Cooperative
                    onTimeChanged: requestPaint()
                    onWidthChanged: requestPaint()
                    Component.onCompleted: requestPaint()

                    function wave(x) {
                        if (!lane.live)
                            return 0.025 * Math.sin(x * 0.09 + root.time * 2)
                        var t = (x / lane.beatSpacing) % 1
                        function bump(center, width, height) {
                            var d = (t - center) / width
                            return height * Math.exp(-d * d)
                        }
                        return bump(0.18, 0.035, 0.12)
                            - bump(0.36, 0.012, 0.18)
                            + bump(0.39, 0.014, 1)
                            - bump(0.42, 0.014, 0.32)
                            + bump(0.62, 0.06, 0.22)
                    }

                    onPaint: {
                        var ctx = getContext("2d")
                        ctx.reset()
                        var w = width
                        var mid = height * 0.62
                        var amp = height * 0.55
                        var speed = lane.live ? 260 : 120
                        var head = root.reducedMotion ? w : (root.time * speed + lane.index * 300) % w
                        var gap = root.reducedMotion ? 0 : w * 0.06
                        var step = 4
                        var chunk = 48
                        ctx.lineWidth = lane.live ? 3 : 2
                        ctx.lineJoin = "round"
                        ctx.lineCap = "round"
                        for (var start = 0; start < w; start += chunk) {
                            var age = (head - (start + chunk / 2) + w) % w
                            if (age > w - gap)
                                continue
                            var fade = root.reducedMotion ? 1 : Math.pow(1 - age / w, 1.6)
                            ctx.strokeStyle = Qt.alpha(lane.live ? lane.tint : root.theme.textMuted,
                                                       (lane.live ? 0.95 : 0.45) * fade)
                            ctx.beginPath()
                            for (var x = start; x <= Math.min(w, start + chunk); x += step) {
                                var y = mid - wave(x) * amp
                                if (x === start)
                                    ctx.moveTo(x, y)
                                else
                                    ctx.lineTo(x, y)
                            }
                            ctx.stroke()
                        }
                        if (!root.reducedMotion) {
                            var hy = mid - wave(head) * amp
                            ctx.fillStyle = Qt.alpha(lane.live ? lane.tint : root.theme.textMuted, 0.25)
                            ctx.beginPath()
                            ctx.arc(head, hy, 14, 0, Math.PI * 2)
                            ctx.fill()
                            ctx.fillStyle = lane.live ? lane.tint : root.theme.textMuted
                            ctx.beginPath()
                            ctx.arc(head, hy, 5, 0, Math.PI * 2)
                            ctx.fill()
                        }
                    }
                }

                Column {
                    id: name

                    anchors {
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                        rightMargin: 34
                    }
                    width: 620
                    spacing: 6

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignRight
                        text: lane.live ? lane.modelData.worktree : "free"
                        textFormat: Text.PlainText
                        color: lane.live ? root.readablePrimary : root.readableMuted
                        opacity: lane.live ? 1 : 0.6
                        elide: Text.ElideLeft
                        font {
                            pixelSize: lane.live ? 46 : 34
                            weight: lane.live ? Font.Bold : Font.Normal
                            italic: !lane.live
                            letterSpacing: lane.live ? -0.5 : 2
                        }
                    }

                    Row {
                        anchors.right: parent.right
                        spacing: 10
                        visible: lane.live || lane.modelData.tailscale === true || lane.modelData.devices === true

                        Text {
                            visible: lane.live && String(lane.modelData.branch || "") !== ""
                            text: "⎇ " + String(lane.modelData.branch || "")
                            textFormat: Text.PlainText
                            color: lane.readableTint
                            font {
                                family: "monospace"
                                pixelSize: 17
                            }
                        }

                        Repeater {
                            model: [
                                {"on": lane.modelData.tailscale === true, "label": "TAILSCALE"},
                                {"on": lane.modelData.devices === true, "label": "DEVICES"}
                            ]

                            Rectangle {
                                required property var modelData

                                visible: modelData.on
                                width: chip.implicitWidth + 20
                                height: 24
                                radius: 12
                                color: "transparent"
                                border.width: 1
                                border.color: Qt.alpha(root.theme.cyan, 0.7)

                                Text {
                                    id: chip

                                    anchors.centerIn: parent
                                    text: parent.modelData.label
                                    textFormat: Text.PlainText
                                    color: ThemePalette.ensureContrast(
                                        String(root.theme.cyan), String(root.theme.canvas), 4.5)
                                    font {
                                        family: "monospace"
                                        pixelSize: 11
                                        weight: Font.Bold
                                        letterSpacing: 1.5
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Text {
        anchors.centerIn: parent
        visible: !root.available
        text: "bin/env status is not available"
        textFormat: Text.PlainText
        color: root.readableMuted
        opacity: root.progress
        font.pixelSize: 28
    }
}
