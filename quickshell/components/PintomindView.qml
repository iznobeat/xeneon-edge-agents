import QtQuick
import "../state/ThemePalette.js" as ThemePalette

// PinToMind dev slots: what runs in develop/local/main, the worktrees beside
// them, and where the test devices and Tailscale point. Tap a worktree, then a
// slot, to start or move it; every operation is a typed bin/env call in the daemon.
Item {
    id: root

    property var pintomind: ({"available": false, "slots": [], "worktrees": []})
    property var theme: ThemePalette.fallback
    property bool reducedMotion: false

    signal upRequested(string worktree, string slot)
    signal downRequested(string worktree)
    signal devicesRequested(string slot)
    signal tailscaleRequested(string slot)
    signal interacted()

    readonly property bool available: pintomind !== null && pintomind !== undefined
        && pintomind.available === true
    readonly property var slots: available ? pintomind.slots : []
    readonly property var worktrees: available ? pintomind.worktrees : []
    readonly property bool hasDevices: available && pintomind.test_devices === true
    readonly property bool busy: available && String(pintomind.busy || "") !== ""
    readonly property bool animated: visible && !reducedMotion
    readonly property color accent: theme.red
    readonly property color runningColor: theme.green
    readonly property color readablePrimary: ThemePalette.ensureContrast(
        String(theme.textPrimary), String(theme.surface), 7)
    readonly property color readableMuted: ThemePalette.ensureContrast(
        String(theme.textMuted), String(theme.surface), 4.5)
    readonly property var hues: [theme.blue, theme.magenta, theme.green, theme.yellow,
                                 theme.orange, theme.cyan]

    property string selected: ""
    // A destructive tap arms first; a second tap on the same key within 4 s confirms.
    property string armed: ""
    property double nowMs: Date.now()

    readonly property var selectedWorktree: {
        for (var index = 0; index < worktrees.length; index += 1) {
            if (worktrees[index].name === selected)
                return worktrees[index]
        }
        return null
    }

    onWorktreesChanged: if (selected !== "" && selectedWorktree === null) selected = ""
    onVisibleChanged: if (!visible) { selected = ""; armed = "" }

    Timer {
        interval: 1000
        repeat: true
        running: root.visible
        triggeredOnStart: true
        onTriggered: root.nowMs = Date.now()
    }

    Timer {
        id: armedReset
        interval: 4000
        onTriggered: root.armed = ""
    }

    Timer {
        id: selectionReset
        interval: 30000
        onTriggered: root.selected = ""
    }

    function hueFor(name) {
        var text = String(name)
        var hash = 0
        for (var index = 0; index < text.length; index += 1)
            hash = (hash * 31 + text.charCodeAt(index)) % 2147483647
        return hues[hash % hues.length]
    }

    function touch() {
        interacted()
        if (selected !== "")
            selectionReset.restart()
    }

    function confirm(key) {
        if (armed === key) {
            armed = ""
            armedReset.stop()
            return true
        }
        armed = key
        armedReset.restart()
        return false
    }

    function select(name) {
        if (!enabled)
            return
        touch()
        armed = ""
        selected = selected === name ? "" : name
        if (selected !== "")
            selectionReset.restart()
    }

    function placeSelected(slot) {
        if (!enabled || busy || selectedWorktree === null)
            return
        touch()
        var taken = slot.state !== "free" && slot.worktree !== selectedWorktree.name
        if (taken && !confirm("replace:" + slot.slot))
            return
        upRequested(selectedWorktree.name, slot.slot)
        selected = ""
    }

    function stop(slot) {
        if (!enabled || busy || slot.worktree === "")
            return
        touch()
        if (confirm("stop:" + slot.slot))
            downRequested(slot.worktree)
    }

    function seconds(since) {
        var value = Number(since)
        return value > 0 ? Math.max(0, Math.floor(root.nowMs / 1000 - value)) : 0
    }

    readonly property bool lastFailed: available && pintomind.last !== null
        && pintomind.last !== undefined && pintomind.last.ok !== true
    readonly property bool showLast: available && !busy && pintomind.last !== null
        && pintomind.last !== undefined
        && root.nowMs / 1000 - Number(pintomind.last.at) < (lastFailed ? 30 : 10)

    component Chip: Rectangle {
        id: chip

        property string label: ""
        property bool lit: false
        property color tint: root.accent

        width: chipText.implicitWidth + 26
        height: 26
        radius: 13
        color: lit ? Qt.alpha(tint, 0.18) : "transparent"
        border.width: 1
        border.color: lit ? Qt.alpha(tint, 0.75) : Qt.alpha(root.readableMuted, 0.35)

        Text {
            id: chipText

            anchors.centerIn: parent
            text: chip.label
            textFormat: Text.PlainText
            color: chip.lit
                ? ThemePalette.ensureContrast(String(chip.tint), String(root.theme.surface), 4.5)
                : Qt.alpha(root.readableMuted, 0.75)
            font {
                family: "monospace"
                pixelSize: 10
                weight: Font.DemiBold
                letterSpacing: 0.8
            }
        }
    }

    component ActionButton: Rectangle {
        id: button

        property string label: ""
        property color tint: root.accent
        property bool filled: false
        property bool active: true

        signal activated()

        height: 52
        radius: 26
        opacity: active ? 1 : 0.35
        color: filled
            ? (buttonTap.pressed ? Qt.darker(tint, 1.18) : tint)
            : (buttonTap.pressed ? Qt.alpha(tint, 0.2) : Qt.alpha(tint, 0.07))
        border.width: filled ? 0 : 1
        border.color: Qt.alpha(tint, 0.7)

        Behavior on color {
            enabled: !root.reducedMotion
            ColorAnimation { duration: 120 }
        }

        Text {
            anchors {
                fill: parent
                leftMargin: 14
                rightMargin: 14
            }
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: button.label
            textFormat: Text.PlainText
            elide: Text.ElideMiddle
            color: button.filled
                ? ThemePalette.ensureContrast(String(root.theme.surface), String(button.tint), 4.5)
                : ThemePalette.ensureContrast(String(button.tint), String(root.theme.surface), 4.5)
            font {
                family: "monospace"
                pixelSize: 14
                weight: Font.Bold
                letterSpacing: 1.1
            }
        }

        Accessible.role: Accessible.Button
        Accessible.name: button.label
        Accessible.onPressAction: if (button.active) button.activated()

        TapHandler {
            id: buttonTap
            enabled: button.active
            gesturePolicy: TapHandler.ReleaseWithinBounds
            onTapped: button.activated()
        }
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

        Text {
            anchors {
                left: parent.left
                verticalCenter: parent.verticalCenter
            }
            text: "PINTOMIND  //  BIN/ENV"
                + (root.available && root.pintomind.tailscale_host !== ""
                   ? "  //  TAILSCALE " + String(root.pintomind.tailscale_host).split(".")[0].toUpperCase()
                   : "")
            textFormat: Text.PlainText
            color: root.readableMuted
            font {
                family: "monospace"
                pixelSize: 13
                weight: Font.DemiBold
                letterSpacing: 0.8
            }
        }

        Rectangle {
            anchors {
                fill: statusRow
                leftMargin: -16
                rightMargin: -16
                topMargin: -6
                bottomMargin: -6
            }
            visible: statusRow.visible
            radius: height / 2
            color: root.showLast && root.lastFailed
                ? Qt.alpha(root.theme.red, 0.18)
                : root.showLast ? Qt.alpha(root.runningColor, 0.12) : Qt.alpha(root.accent, 0.1)
            border.width: 1
            border.color: root.showLast && root.lastFailed
                ? Qt.alpha(root.theme.red, 0.8)
                : root.showLast ? Qt.alpha(root.runningColor, 0.6) : Qt.alpha(root.accent, 0.5)
        }

        Row {
            id: statusRow

            objectName: "pintomindStatus"
            anchors {
                right: parent.right
                rightMargin: 16
                verticalCenter: parent.verticalCenter
            }
            spacing: 10
            visible: root.busy || root.showLast

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 5
                visible: root.busy

                Repeater {
                    model: 3

                    Rectangle {
                        id: dot

                        required property int index

                        anchors.verticalCenter: parent.verticalCenter
                        width: 8
                        height: 8
                        radius: 4
                        color: root.accent

                        SequentialAnimation on opacity {
                            running: root.animated && root.busy
                            loops: Animation.Infinite
                            PauseAnimation { duration: dot.index * 160 }
                            NumberAnimation { to: 0.2; duration: 420 }
                            NumberAnimation { to: 1; duration: 420 }
                            PauseAnimation { duration: (2 - dot.index) * 160 }
                        }
                    }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.showLast
                text: root.showLast && root.pintomind.last.ok ? "✓" : "✕"
                textFormat: Text.PlainText
                color: root.showLast && root.pintomind.last.ok ? root.runningColor : root.theme.red
                font {
                    pixelSize: 16
                    weight: Font.Bold
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, titleRow.width * 0.55)
                elide: Text.ElideRight
                text: root.busy
                    ? String(root.pintomind.busy).toUpperCase() + "…  " + root.seconds(root.pintomind.busy_since) + "S"
                    : root.showLast ? String(root.pintomind.last.message) : ""
                textFormat: Text.PlainText
                color: root.readablePrimary
                font {
                    family: "monospace"
                    pixelSize: 14
                    weight: Font.DemiBold
                    letterSpacing: 0.5
                }
            }
        }
    }

    Row {
        id: slotRow

        anchors {
            left: parent.left
            right: worktreePanel.left
            top: titleRow.bottom
            bottom: parent.bottom
            topMargin: 10
            rightMargin: 20
        }
        spacing: 18
        visible: root.available

        Repeater {
            model: root.slots

            Rectangle {
                id: card

                required property var modelData
                required property int index

                readonly property var slot: modelData
                readonly property bool running: slot.state !== "free"
                readonly property var sel: root.selectedWorktree
                readonly property bool selectedHere: sel !== null && sel.slot === slot.slot
                readonly property bool target: sel !== null && !selectedHere
                readonly property bool replacing: target && running
                readonly property bool armedReplace: root.armed === "replace:" + slot.slot
                readonly property bool armedStop: root.armed === "stop:" + slot.slot
                readonly property color hue: running && slot.worktree !== ""
                    ? root.hueFor(slot.worktree) : root.readableMuted

                objectName: "pintomindSlot_" + slot.slot
                width: (slotRow.width - slotRow.spacing * Math.max(0, root.slots.length - 1))
                    / Math.max(1, root.slots.length)
                height: slotRow.height
                radius: 24
                color: root.theme.surface
                border.width: target ? 2 : 1
                border.color: target
                    ? Qt.alpha(root.accent, armedReplace ? 1 : 0.75)
                    : running ? Qt.alpha(hue, 0.5) : Qt.alpha(root.readableMuted, 0.25)
                clip: true

                Rectangle {
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                    }
                    height: parent.height * 0.6
                    radius: card.radius
                    visible: card.running
                    gradient: Gradient {
                        GradientStop { position: 0; color: Qt.alpha(card.hue, 0.18) }
                        GradientStop { position: 1; color: Qt.alpha(card.hue, 0) }
                    }
                }

                Rectangle {
                    id: progress

                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                    }
                    height: 3
                    visible: root.busy
                    color: "transparent"
                    clip: true

                    Rectangle {
                        id: sweep

                        width: parent.width * 0.3
                        height: parent.height
                        radius: 1.5
                        color: root.accent

                        NumberAnimation on x {
                            running: root.animated && root.busy
                            loops: Animation.Infinite
                            from: -sweep.width
                            to: progress.width
                            duration: 1400
                            easing.type: Easing.InOutQuad
                        }
                    }
                }

                Item {
                    anchors {
                        fill: parent
                        margins: 26
                    }

                    Text {
                        id: slotName

                        anchors {
                            left: parent.left
                            top: parent.top
                        }
                        text: String(card.slot.slot).toUpperCase()
                        textFormat: Text.PlainText
                        color: root.readablePrimary
                        font {
                            family: "monospace"
                            pixelSize: 26
                            weight: Font.Bold
                            letterSpacing: 2
                        }
                    }

                    Text {
                        anchors {
                            left: slotName.right
                            baseline: slotName.baseline
                            leftMargin: 12
                        }
                        text: ":" + card.slot.port
                        textFormat: Text.PlainText
                        color: root.readableMuted
                        font {
                            family: "monospace"
                            pixelSize: 15
                        }
                    }

                    Row {
                        anchors {
                            right: parent.right
                            verticalCenter: slotName.verticalCenter
                        }
                        spacing: 8

                        Chip {
                            visible: root.hasDevices
                            label: "DEVICES"
                            lit: card.slot.devices
                            tint: root.theme.yellow
                        }

                        Chip {
                            label: "TAILSCALE"
                            lit: card.slot.tailscale
                            tint: root.theme.cyan
                        }
                    }

                    Text {
                        id: hostText

                        anchors {
                            left: parent.left
                            right: parent.right
                            top: slotName.bottom
                            topMargin: 4
                        }
                        text: String(card.slot.host).replace(/^https?:\/\//, "")
                        textFormat: Text.PlainText
                        color: root.readableMuted
                        elide: Text.ElideRight
                        font {
                            family: "monospace"
                            pixelSize: 12
                            letterSpacing: 0.4
                        }
                    }

                    Item {
                        id: body

                        anchors {
                            left: parent.left
                            right: parent.right
                            top: hostText.bottom
                            bottom: actions.top
                            topMargin: 10
                            bottomMargin: 14
                        }

                        Column {
                            anchors {
                                left: parent.left
                                right: parent.right
                                verticalCenter: parent.verticalCenter
                            }
                            spacing: 10
                            visible: card.running

                            Row {
                                spacing: 10

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 10
                                    height: 10
                                    radius: 5
                                    color: root.runningColor

                                    SequentialAnimation on opacity {
                                        running: root.animated && card.running
                                        loops: Animation.Infinite
                                        NumberAnimation { to: 0.35; duration: 1100; easing.type: Easing.InOutSine }
                                        NumberAnimation { to: 1; duration: 1100; easing.type: Easing.InOutSine }
                                    }
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: card.slot.state === "other" ? "SOMETHING ELSE LISTENS" : "RUNNING"
                                    textFormat: Text.PlainText
                                    color: ThemePalette.ensureContrast(
                                        String(root.runningColor), String(root.theme.surface), 4.5)
                                    font {
                                        family: "monospace"
                                        pixelSize: 12
                                        weight: Font.Bold
                                        letterSpacing: 1
                                    }
                                }
                            }

                            Text {
                                width: parent.width
                                text: card.slot.worktree !== "" ? card.slot.worktree : "port " + card.slot.port
                                textFormat: Text.PlainText
                                color: root.readablePrimary
                                elide: Text.ElideRight
                                font {
                                    pixelSize: 38
                                    weight: Font.Bold
                                    letterSpacing: -0.5
                                }
                            }

                            Rectangle {
                                visible: card.slot.branch !== ""
                                width: Math.min(parent.width, branchText.implicitWidth + 28)
                                height: 30
                                radius: 15
                                color: ThemePalette.mixColors(String(root.theme.surface), String(card.hue), 0.16)
                                border.width: 1
                                border.color: Qt.alpha(card.hue, 0.55)

                                Text {
                                    id: branchText

                                    anchors {
                                        fill: parent
                                        leftMargin: 14
                                        rightMargin: 14
                                    }
                                    verticalAlignment: Text.AlignVCenter
                                    text: "⎇  " + card.slot.branch
                                    textFormat: Text.PlainText
                                    elide: Text.ElideMiddle
                                    color: ThemePalette.ensureContrast(
                                        String(card.hue), String(root.theme.surface), 4.5)
                                    font {
                                        family: "monospace"
                                        pixelSize: 13
                                        weight: Font.DemiBold
                                    }
                                }
                            }
                        }

                        Rectangle {
                            anchors.fill: parent
                            visible: !card.running
                            radius: 18
                            color: card.target ? Qt.alpha(root.accent, 0.06) : "transparent"
                            border.width: 0

                            Canvas {
                                id: dashes

                                anchors.fill: parent
                                property color stroke: card.target
                                    ? Qt.alpha(root.accent, 0.8) : Qt.alpha(root.readableMuted, 0.35)
                                onStrokeChanged: requestPaint()
                                onWidthChanged: requestPaint()
                                onHeightChanged: requestPaint()
                                onPaint: {
                                    var context = getContext("2d")
                                    context.reset()
                                    context.strokeStyle = stroke
                                    context.lineWidth = 2
                                    context.setLineDash([10, 9])
                                    var r = 18
                                    context.beginPath()
                                    context.roundedRect(1, 1, width - 2, height - 2, r, r)
                                    context.stroke()
                                }
                            }

                            Column {
                                anchors.centerIn: parent
                                spacing: 6

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: "FREE"
                                    textFormat: Text.PlainText
                                    color: card.target ? root.readablePrimary : root.readableMuted
                                    font {
                                        family: "monospace"
                                        pixelSize: 30
                                        weight: Font.Bold
                                        letterSpacing: 4
                                    }
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: card.target
                                        ? "start " + card.sel.name + " here"
                                        : "pick a worktree, then tap here"
                                    textFormat: Text.PlainText
                                    color: root.readableMuted
                                    font.pixelSize: 14
                                }
                            }
                        }
                    }

                    Row {
                        id: actions

                        anchors {
                            left: parent.left
                            right: parent.right
                            bottom: parent.bottom
                        }
                        height: 52
                        spacing: 10
                        visible: !card.target

                        readonly property int buttons: (card.running && card.slot.worktree !== "" ? 1 : 0)
                            + (card.slot.devices || !root.hasDevices ? 0 : 1)
                            + (card.slot.tailscale ? 0 : 1)
                        readonly property real buttonWidth: (width - spacing * Math.max(0, buttons - 1))
                            / Math.max(1, buttons)

                        ActionButton {
                            visible: card.running && card.slot.worktree !== ""
                            width: actions.buttonWidth
                            label: card.armedStop ? "TAP AGAIN TO STOP" : "STOP"
                            tint: root.theme.red
                            filled: card.armedStop
                            active: root.enabled && !root.busy
                            onActivated: root.stop(card.slot)
                        }

                        ActionButton {
                            visible: root.hasDevices && !card.slot.devices
                            width: actions.buttonWidth
                            label: "DEVICES HERE"
                            tint: root.theme.yellow
                            active: root.enabled && !root.busy
                            onActivated: {
                                root.touch()
                                root.devicesRequested(card.slot.slot)
                            }
                        }

                        ActionButton {
                            visible: !card.slot.tailscale
                            width: actions.buttonWidth
                            label: "TAILSCALE HERE"
                            tint: root.theme.cyan
                            active: root.enabled && !root.busy
                            onActivated: {
                                root.touch()
                                root.tailscaleRequested(card.slot.slot)
                            }
                        }
                    }

                    ActionButton {
                        anchors {
                            left: parent.left
                            right: parent.right
                            bottom: parent.bottom
                        }
                        height: 56
                        visible: card.target
                        filled: true
                        tint: card.replacing ? root.theme.yellow : root.accent
                        active: root.enabled && !root.busy
                        label: card.armedReplace
                            ? "TAP AGAIN TO REPLACE " + card.slot.worktree
                            : card.replacing
                              ? "REPLACE " + (card.slot.worktree || "IT") + " →"
                              : (card.sel !== null && card.sel.slot !== "" ? "MOVE HERE →" : "START HERE →")
                        onActivated: root.placeSelected(card.slot)
                    }
                }

                TapHandler {
                    enabled: card.target && !card.running && !root.busy
                    gesturePolicy: TapHandler.ReleaseWithinBounds
                    onTapped: root.placeSelected(card.slot)
                }
            }
        }
    }

    Rectangle {
        id: worktreePanel

        anchors {
            right: parent.right
            top: titleRow.bottom
            bottom: parent.bottom
            topMargin: 10
        }
        width: 560
        visible: root.available
        radius: 24
        color: root.theme.surface
        border.width: 1
        border.color: Qt.alpha(root.readableMuted, 0.3)

        Text {
            id: panelTitle

            anchors {
                left: parent.left
                top: parent.top
                leftMargin: 22
                topMargin: 18
            }
            text: root.selected !== "" ? "NOW TAP A SLOT" : "WORKTREES  ·  " + root.worktrees.length
            textFormat: Text.PlainText
            color: root.selected !== ""
                ? ThemePalette.ensureContrast(String(root.accent), String(root.theme.surface), 4.5)
                : root.readableMuted
            font {
                family: "monospace"
                pixelSize: 13
                weight: Font.Bold
                letterSpacing: 1
            }
        }

        Text {
            anchors {
                right: parent.right
                verticalCenter: panelTitle.verticalCenter
                rightMargin: 22
            }
            visible: root.selected !== ""
            text: "CANCEL"
            textFormat: Text.PlainText
            color: root.readableMuted
            font {
                family: "monospace"
                pixelSize: 12
                weight: Font.DemiBold
                letterSpacing: 1
            }

            TapHandler {
                gesturePolicy: TapHandler.ReleaseWithinBounds
                onTapped: root.select(root.selected)
            }
        }

        ListView {
            id: list

            objectName: "pintomindWorktrees"
            anchors {
                left: parent.left
                right: parent.right
                top: panelTitle.bottom
                bottom: parent.bottom
                margins: 12
                topMargin: 12
            }
            clip: true
            spacing: 6
            boundsBehavior: Flickable.StopAtBounds
            model: root.worktrees

            delegate: Rectangle {
                id: row

                required property var modelData
                required property int index

                readonly property var worktree: modelData
                readonly property bool isSelected: root.selected === worktree.name
                readonly property color hue: root.hueFor(worktree.name)

                objectName: "pintomindWorktree_" + index
                width: list.width
                height: 64
                radius: 16
                opacity: root.selected !== "" && !isSelected ? 0.45 : 1
                color: isSelected
                    ? Qt.alpha(root.accent, 0.16)
                    : rowTap.pressed ? root.theme.surfacePressed : "transparent"
                border.width: isSelected ? 2 : 0
                border.color: root.accent

                Behavior on opacity {
                    enabled: !root.reducedMotion
                    NumberAnimation { duration: 160 }
                }

                Rectangle {
                    id: swatch

                    anchors {
                        left: parent.left
                        verticalCenter: parent.verticalCenter
                        leftMargin: 14
                    }
                    width: 6
                    height: 36
                    radius: 3
                    color: row.hue
                }

                Text {
                    id: worktreeName

                    anchors {
                        left: swatch.right
                        right: slotPill.left
                        top: parent.top
                        leftMargin: 14
                        rightMargin: 10
                        topMargin: 11
                    }
                    text: row.worktree.name
                    textFormat: Text.PlainText
                    color: root.readablePrimary
                    elide: Text.ElideRight
                    font {
                        pixelSize: 19
                        weight: Font.Bold
                    }
                }

                Text {
                    anchors {
                        left: worktreeName.left
                        right: worktreeName.right
                        top: worktreeName.bottom
                        topMargin: 2
                    }
                    text: (row.worktree.main ? "main checkout  ·  " : "") + row.worktree.branch
                    textFormat: Text.PlainText
                    color: root.readableMuted
                    elide: Text.ElideMiddle
                    font {
                        family: "monospace"
                        pixelSize: 12
                    }
                }

                Chip {
                    id: slotPill

                    anchors {
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                        rightMargin: 14
                    }
                    label: row.worktree.slot !== "" ? row.worktree.slot.toUpperCase() : "STOPPED"
                    lit: row.worktree.slot !== ""
                    tint: root.runningColor
                }

                Accessible.role: Accessible.Button
                Accessible.name: "Select " + row.worktree.name
                Accessible.onPressAction: root.select(row.worktree.name)

                TapHandler {
                    id: rowTap
                    enabled: !root.busy
                    gesturePolicy: TapHandler.ReleaseWithinBounds
                    onTapped: root.select(row.worktree.name)
                }
            }
        }
    }

    Column {
        objectName: "pintomindOffline"
        anchors.centerIn: parent
        spacing: 14
        visible: !root.available

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "PINTOMIND  //  OFFLINE"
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
            text: "Set [pintomind] checkout in dashboards.toml; bin/env status is read every 3 s."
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
