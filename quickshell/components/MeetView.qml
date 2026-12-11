import QtQuick
import "../state/ThemePalette.js" as ThemePalette

// Favo Meet dashboard: the calls going on now, read from the running Linux
// client. A tap asks the daemon to join by room slug; links stay in the daemon.
Item {
    id: root

    property var meet: ({"available": false, "meetings": []})
    property var theme: ThemePalette.fallback
    property bool reducedMotion: false

    signal joinRequested(string meetingId)
    signal interacted()

    readonly property bool available: meet !== null && meet !== undefined
        && meet.available === true
    readonly property var meetings: available && Array.isArray(meet.meetings) ? meet.meetings : []
    readonly property bool animated: visible && !reducedMotion
    readonly property color accent: theme.blue
    readonly property color liveColor: theme.green
    readonly property color readablePrimary: ThemePalette.ensureContrast(
        String(theme.textPrimary), String(theme.surface), 7)
    readonly property color readableMuted: ThemePalette.ensureContrast(
        String(theme.textMuted), String(theme.surface), 4.5)
    readonly property var hues: [theme.blue, theme.magenta, theme.green, theme.yellow,
                                 theme.orange, theme.cyan]

    property double nowMs: Date.now()
    property string joiningId: ""

    Timer {
        interval: 1000
        repeat: true
        running: root.visible && root.meetings.length > 0
        triggeredOnStart: true
        onTriggered: root.nowMs = Date.now()
    }

    Timer {
        id: joiningReset
        interval: 4000
        onTriggered: root.joiningId = ""
    }

    function hueFor(name) {
        var text = String(name)
        var hash = 0
        for (var index = 0; index < text.length; index += 1)
            hash = (hash * 31 + text.charCodeAt(index)) % 2147483647
        return hues[hash % hues.length]
    }

    function initials(name) {
        var words = String(name).trim().split(/\s+/).filter(function(word) { return word.length > 0 })
        if (words.length === 0)
            return "?"
        var first = words[0].charAt(0)
        var last = words.length > 1 ? words[words.length - 1].charAt(0) : ""
        return (first + last).toUpperCase()
    }

    function elapsed(startedAt) {
        var started = Number(startedAt)
        if (!(started > 0))
            return "LIVE"
        var total = Math.max(0, Math.floor(root.nowMs / 1000 - started))
        var hours = Math.floor(total / 3600)
        var minutes = Math.floor((total % 3600) / 60)
        var seconds = total % 60
        var mmss = (hours > 0 && minutes < 10 ? "0" : "") + minutes + ":" + (seconds < 10 ? "0" : "") + seconds
        return hours > 0 ? hours + ":" + mmss : mmss
    }

    function kindLabel(kind) {
        switch (kind) {
        case "personal":
            return "ROOM"
        case "team":
            return "TEAM"
        case "instant":
            return "INSTANT"
        default:
            return ""
        }
    }

    function peopleLine(meeting) {
        var people = meeting.people || []
        if (people.length === 0) {
            var count = Number(meeting.live_count) || 0
            return count === 1 ? "1 person in the call" : count + " people in the call"
        }
        var shown = people.slice(0, 4).join(", ")
        var rest = Math.max(Number(meeting.live_count) || 0, people.length) - Math.min(4, people.length)
        return rest > 0 ? shown + " and " + rest + " more" : shown
    }

    function join(meetingId) {
        if (!root.enabled)
            return
        interacted()
        root.joiningId = String(meetingId)
        joiningReset.restart()
        joinRequested(String(meetingId))
    }

    Item {
        id: titleRow

        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
        }
        height: 40
        visible: root.available

        Row {
            anchors {
                left: parent.left
                verticalCenter: parent.verticalCenter
            }
            spacing: 12

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 10
                height: 10
                radius: 5
                color: root.meetings.length > 0 ? root.liveColor : root.readableMuted

                SequentialAnimation on opacity {
                    running: root.animated && root.meetings.length > 0
                    loops: Animation.Infinite
                    NumberAnimation { to: 0.35; duration: 900; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 1; duration: 900; easing.type: Easing.InOutSine }
                }
            }

            Text {
                objectName: "meetTitle"
                anchors.verticalCenter: parent.verticalCenter
                text: root.meetings.length === 0
                    ? "FAVO MEET  //  NO CALLS RIGHT NOW"
                    : "FAVO MEET  //  " + root.meetings.length
                      + (root.meetings.length === 1 ? " LIVE CALL" : " LIVE CALLS")
                textFormat: Text.PlainText
                color: root.readableMuted
                font {
                    family: "monospace"
                    pixelSize: 13
                    weight: Font.DemiBold
                    letterSpacing: 0.8
                }
            }
        }

        Text {
            anchors {
                right: parent.right
                verticalCenter: parent.verticalCenter
            }
            visible: root.meetings.length > 0
            text: "TAP A CALL TO JOIN"
            textFormat: Text.PlainText
            color: root.readableMuted
            font {
                family: "monospace"
                pixelSize: 12
                letterSpacing: 0.8
            }
        }
    }

    GridView {
        id: grid

        objectName: "meetMeetings"
        readonly property int meetingCount: root.meetings.length
        readonly property int columns: Math.max(1, Math.min(4, meetingCount))
        readonly property int rows: meetingCount <= 4 ? 1 : 2
        readonly property real availableWidth: parent.width

        anchors {
            top: titleRow.bottom
            bottom: parent.bottom
            horizontalCenter: parent.horizontalCenter
            topMargin: 8
        }
        width: Math.min(availableWidth, columns * cellWidth)
        visible: root.available && meetingCount > 0
        interactive: meetingCount > 8
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        cellWidth: meetingCount === 1 ? Math.min(availableWidth, 1280) : availableWidth / columns
        cellHeight: height / rows
        model: root.meetings

        delegate: Item {
            id: cell

            required property var modelData
            required property int index

            readonly property var meeting: modelData
            readonly property bool youAreIn: meeting.you_are_in === true
            readonly property bool joining: root.joiningId === String(meeting.id)
            readonly property color hue: youAreIn ? root.liveColor : root.hueFor(meeting.title)
            readonly property bool compact: height < 380

            objectName: "meetMeeting_" + index
            width: grid.cellWidth
            height: grid.cellHeight

            Rectangle {
                id: card

                anchors {
                    fill: parent
                    margins: 10
                }
                radius: 24
                color: root.theme.surface
                border.width: cell.youAreIn ? 2 : 1
                border.color: Qt.alpha(cell.hue, cell.youAreIn ? 0.85 : 0.45)
                scale: cardTap.pressed ? 0.985 : 1
                clip: true

                Behavior on scale {
                    enabled: !root.reducedMotion
                    NumberAnimation { duration: 120; easing.type: Easing.OutQuad }
                }

                Rectangle {
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                    }
                    height: parent.height * 0.62
                    radius: card.radius
                    gradient: Gradient {
                        GradientStop { position: 0; color: Qt.alpha(cell.hue, 0.20) }
                        GradientStop { position: 1; color: Qt.alpha(cell.hue, 0) }
                    }
                }

                Item {
                    id: content

                    anchors {
                        fill: parent
                        margins: cell.compact ? 20 : 30
                    }

                    Row {
                        id: liveBadge

                        anchors {
                            left: parent.left
                            top: parent.top
                        }
                        height: 28
                        spacing: 10

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: liveText.implicitWidth + 44
                            height: 28
                            radius: 14
                            color: Qt.alpha(root.liveColor, 0.14)
                            border.width: 1
                            border.color: Qt.alpha(root.liveColor, 0.6)

                            Row {
                                anchors.centerIn: parent
                                spacing: 3

                                Repeater {
                                    model: 4

                                    Rectangle {
                                        id: bar

                                        required property int index

                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 3
                                        radius: 1.5
                                        height: 6
                                        color: root.liveColor

                                        SequentialAnimation on height {
                                            running: root.animated
                                            loops: Animation.Infinite
                                            PauseAnimation { duration: bar.index * 110 }
                                            NumberAnimation { to: 14; duration: 380 + bar.index * 60; easing.type: Easing.InOutSine }
                                            NumberAnimation { to: 5; duration: 420 + bar.index * 40; easing.type: Easing.InOutSine }
                                        }
                                    }
                                }

                                Item { width: 5; height: 1 }

                                Text {
                                    id: liveText

                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.elapsed(cell.meeting.started_at)
                                    textFormat: Text.PlainText
                                    color: ThemePalette.ensureContrast(
                                        String(root.liveColor), String(root.theme.surface), 4.5)
                                    font {
                                        family: "monospace"
                                        pixelSize: 13
                                        weight: Font.Bold
                                        letterSpacing: 0.6
                                    }
                                }
                            }
                        }

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: kindText.text !== ""
                            width: kindText.implicitWidth + 22
                            height: 24
                            radius: 12
                            color: "transparent"
                            border.width: 1
                            border.color: Qt.alpha(cell.hue, 0.55)

                            Text {
                                id: kindText

                                anchors.centerIn: parent
                                text: root.kindLabel(cell.meeting.kind)
                                textFormat: Text.PlainText
                                color: ThemePalette.ensureContrast(
                                    String(cell.hue), String(root.theme.surface), 4.5)
                                font {
                                    family: "monospace"
                                    pixelSize: 10
                                    weight: Font.DemiBold
                                    letterSpacing: 0.8
                                }
                            }
                        }
                    }

                    Text {
                        id: countText

                        anchors {
                            right: parent.right
                            verticalCenter: liveBadge.verticalCenter
                        }
                        text: cell.meeting.live_count
                        textFormat: Text.PlainText
                        color: Qt.alpha(root.readablePrimary, 0.9)
                        font {
                            family: "monospace"
                            pixelSize: cell.compact ? 22 : 30
                            weight: Font.Bold
                        }

                        Text {
                            anchors {
                                right: parent.left
                                baseline: parent.baseline
                                rightMargin: 8
                            }
                            text: "IN CALL"
                            textFormat: Text.PlainText
                            color: root.readableMuted
                            font {
                                family: "monospace"
                                pixelSize: 10
                                letterSpacing: 0.8
                            }
                        }
                    }

                    Text {
                        id: title

                        anchors {
                            left: parent.left
                            right: parent.right
                            top: liveBadge.bottom
                            topMargin: cell.compact ? 10 : 22
                        }
                        text: String(cell.meeting.title)
                        textFormat: Text.PlainText
                        color: root.readablePrimary
                        wrapMode: Text.WordWrap
                        maximumLineCount: cell.compact ? 1 : 2
                        elide: Text.ElideRight
                        lineHeight: 1.05
                        font {
                            pixelSize: cell.compact ? 26 : (grid.meetingCount === 1 ? 46 : 36)
                            weight: Font.Bold
                            letterSpacing: -0.4
                        }
                    }

                    Item {
                        id: peopleArea

                        anchors {
                            left: parent.left
                            right: parent.right
                            top: title.bottom
                            bottom: joinButton.top
                        }
                    }

                    Item {
                        id: avatars

                        readonly property int size: cell.compact ? 44 : 84
                        readonly property int step: Math.round(size * 0.84)
                        readonly property var people: cell.meeting.people || []
                        readonly property int total: Math.max(Number(cell.meeting.live_count) || 0,
                                                              people.length)
                        // Unnamed participants (rooms that only report a count) as plain circles.
                        readonly property int faces: people.length > 0 ? people.length : total
                        readonly property int capacity: Math.max(1, Math.floor((width - size) / step))
                        readonly property int shown: Math.min(faces,
                            faces > capacity + 1 ? capacity : capacity + 1)
                        readonly property int overflow: Math.max(0, total - shown)

                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: peopleArea.verticalCenter
                            verticalCenterOffset: namesLine.visible ? -(namesLine.height + namesLine.anchors.topMargin) / 2 : 0
                        }
                        height: size

                        Repeater {
                            model: avatars.shown

                            Rectangle {
                                id: avatar

                                required property int index
                                readonly property bool named: index < avatars.people.length
                                readonly property string name: named ? String(avatars.people[index]) : ""
                                readonly property color tint: named ? root.hueFor(name) : root.theme.textMuted

                                x: index * avatars.step
                                z: avatars.shown - index
                                width: avatars.size
                                height: avatars.size
                                radius: width / 2
                                color: ThemePalette.mixColors(
                                    String(root.theme.surface), String(tint), named ? 0.34 : 0.12)
                                border.width: cell.compact ? 3 : 4
                                border.color: root.theme.surface

                                Rectangle {
                                    anchors {
                                        fill: parent
                                        margins: 3
                                    }
                                    radius: width / 2
                                    color: "transparent"
                                    border.width: 1
                                    border.color: Qt.alpha(avatar.tint, 0.7)
                                }

                                Item {
                                    anchors.fill: parent
                                    visible: !avatar.named
                                    opacity: 0.55

                                    Rectangle {
                                        x: (parent.width - width) / 2
                                        y: parent.height * 0.22
                                        width: parent.width * 0.26
                                        height: width
                                        radius: width / 2
                                        color: root.readableMuted
                                    }

                                    Rectangle {
                                        x: (parent.width - width) / 2
                                        y: parent.height * 0.54
                                        width: parent.width * 0.48
                                        height: parent.height * 0.26
                                        radius: height / 2
                                        color: root.readableMuted
                                    }
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: avatar.named
                                    text: root.initials(avatar.name)
                                    textFormat: Text.PlainText
                                    color: ThemePalette.ensureContrast(
                                        String(root.theme.textPrimary),
                                        String(avatar.color), 4.5)
                                    font {
                                        pixelSize: Math.round(avatars.size * 0.36)
                                        weight: Font.Bold
                                    }
                                }
                            }
                        }

                        Rectangle {
                            x: avatars.shown * avatars.step
                            z: 0
                            visible: avatars.overflow > 0
                            width: avatars.size
                            height: avatars.size
                            radius: width / 2
                            color: root.theme.surfaceRaised
                            border.width: cell.compact ? 3 : 4
                            border.color: root.theme.surface

                            Text {
                                anchors.centerIn: parent
                                text: "+" + avatars.overflow
                                textFormat: Text.PlainText
                                color: root.readableMuted
                                font {
                                    pixelSize: Math.round(avatars.size * 0.32)
                                    weight: Font.DemiBold
                                }
                            }
                        }
                    }

                    Text {
                        id: namesLine

                        anchors {
                            left: parent.left
                            right: parent.right
                            top: avatars.bottom
                            topMargin: 16
                        }
                        visible: !cell.compact
                        text: root.peopleLine(cell.meeting)
                        textFormat: Text.PlainText
                        color: root.readableMuted
                        elide: Text.ElideRight
                        font.pixelSize: 18
                    }

                    Rectangle {
                        id: joinButton

                        anchors {
                            left: parent.left
                            right: parent.right
                            bottom: parent.bottom
                        }
                        height: cell.compact ? 50 : 68
                        radius: height / 2
                        color: cell.youAreIn
                            ? "transparent"
                            : cardTap.pressed || cell.joining
                              ? Qt.darker(root.accent, 1.15)
                              : root.accent
                        border.width: cell.youAreIn ? 2 : 0
                        border.color: root.liveColor

                        Text {
                            anchors.centerIn: parent
                            text: cell.joining
                                ? "OPENING FAVO MEET…"
                                : cell.youAreIn ? "YOU'RE IN THIS CALL" : "JOIN  →"
                            textFormat: Text.PlainText
                            color: cell.youAreIn
                                ? ThemePalette.ensureContrast(
                                    String(root.liveColor), String(root.theme.surface), 4.5)
                                : ThemePalette.ensureContrast(
                                    String(root.theme.surface), String(root.accent), 4.5)
                            font {
                                family: "monospace"
                                pixelSize: cell.compact ? 16 : 20
                                weight: Font.Bold
                                letterSpacing: 1.4
                            }
                        }
                    }
                }

                Accessible.role: Accessible.Button
                Accessible.name: (cell.youAreIn ? "Show " : "Join ") + String(cell.meeting.title)
                Accessible.onPressAction: root.join(cell.meeting.id)

                TapHandler {
                    id: cardTap
                    gesturePolicy: TapHandler.ReleaseWithinBounds
                    onTapped: root.join(cell.meeting.id)
                }
            }
        }
    }

    Item {
        objectName: "meetQuiet"
        anchors.centerIn: parent
        width: 520
        height: 360
        visible: root.available && root.meetings.length === 0

        Repeater {
            model: 3

            Rectangle {
                id: ripple

                required property int index

                anchors.centerIn: rippleCore
                width: 120
                height: 120
                radius: width / 2
                color: "transparent"
                border.width: 2
                border.color: root.accent
                opacity: root.animated ? 0 : 0.25 - index * 0.07
                scale: root.animated ? 1 : 1 + index * 0.35

                ParallelAnimation {
                    running: root.animated && ripple.visible
                    loops: Animation.Infinite
                    SequentialAnimation {
                        PauseAnimation { duration: ripple.index * 1300 }
                        ParallelAnimation {
                            NumberAnimation { target: ripple; property: "scale"; from: 1; to: 2.1; duration: 3900; easing.type: Easing.OutCubic }
                            NumberAnimation { target: ripple; property: "opacity"; from: 0.45; to: 0; duration: 3900; easing.type: Easing.OutCubic }
                        }
                    }
                }
            }
        }

        Rectangle {
            id: rippleCore

            anchors {
                horizontalCenter: parent.horizontalCenter
                top: parent.top
                topMargin: 60
            }
            width: 120
            height: 120
            radius: 60
            color: ThemePalette.mixColors(String(root.theme.surface), String(root.accent), 0.18)
            border.width: 2
            border.color: Qt.alpha(root.accent, 0.7)

            Text {
                anchors.centerIn: parent
                text: "0"
                textFormat: Text.PlainText
                color: root.readablePrimary
                font {
                    family: "monospace"
                    pixelSize: 44
                    weight: Font.Bold
                }
            }
        }

        Text {
            id: quietTitle

            anchors {
                horizontalCenter: parent.horizontalCenter
                top: rippleCore.bottom
                topMargin: 84
            }
            text: "NO CALLS RIGHT NOW"
            textFormat: Text.PlainText
            color: root.readablePrimary
            font {
                family: "monospace"
                pixelSize: 24
                weight: Font.Bold
                letterSpacing: 1.2
            }
        }

        Text {
            anchors {
                horizontalCenter: parent.horizontalCenter
                top: quietTitle.bottom
                topMargin: 10
            }
            text: "A call shows up here the moment someone joins."
            textFormat: Text.PlainText
            color: root.readableMuted
            font.pixelSize: 15
        }
    }

    Column {
        objectName: "meetOffline"
        anchors.centerIn: parent
        spacing: 14
        visible: !root.available

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "FAVO MEET  //  OFFLINE"
            textFormat: Text.PlainText
            color: root.readablePrimary
            font {
                family: "monospace"
                pixelSize: 30
                weight: Font.Bold
                letterSpacing: 1.2
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "Start Favo Meet and sign in to see live calls here."
            textFormat: Text.PlainText
            color: root.readableMuted
            font {
                family: "monospace"
                pixelSize: 15
                letterSpacing: 0.4
            }
        }
    }
}
