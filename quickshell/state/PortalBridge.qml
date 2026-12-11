import QtQml
import Quickshell.Io

QtObject {
    id: root

    required property var store
    property bool enabled: true
    property bool previewMode: false
    property string fixturePath: ""
    readonly property bool ready: !store.freshSnapshotRequired
        && (previewMode || bridgeProcess.running)

    signal commandEmitted(var command)
    signal commandRejected(string reason)

    property CommandBuilder commandBuilder: CommandBuilder {}

    property Timer restartTimer: Timer {
        interval: 1500
        repeat: false
        onTriggered: {
            if (root.enabled && !root.bridgeProcess.running)
                root.bridgeProcess.running = true
        }
    }

    property Process bridgeProcess: Process {
        command: root.previewMode
            ? ["/usr/bin/tail", "-n", "+1", "-f", root.fixturePath]
            : ["xeneon-agentctl", "qml-bridge"]
        running: root.enabled
        stdinEnabled: !root.previewMode

        stdout: SplitParser {
            onRead: function(line) {
                root.handleLine(line)
            }
        }

        stderr: SplitParser {
            onRead: function(_line) {
                root.store.setTransportState(
                    "degraded",
                    "Bridge reported a warning"
                )
            }
        }

        onStarted: {
            root.store.awaitFreshSnapshot(
                root.previewMode ? "fixture" : "streaming",
                root.previewMode
                    ? "Waiting for deterministic fixture snapshot"
                    : "Waiting for a fresh bridge snapshot"
            )
        }

        onExited: function(exitCode, exitStatus) {
            root.store.awaitFreshSnapshot(
                "disconnected",
                "Bridge exited (" + exitCode + ")"
            )
            if (root.enabled)
                root.restartTimer.restart()
        }
    }

    function handleLine(line) {
        var trimmed = String(line || "").trim()
        if (trimmed === "")
            return

        try {
            var accepted = store.ingestEnvelope(JSON.parse(trimmed))
            if (accepted && store.transportState === "degraded") {
                store.setTransportState(
                    root.previewMode ? "fixture" : "streaming",
                    ""
                )
            }
        } catch (error) {
            store.reject("Invalid NDJSON envelope")
        }
    }

    function sendBuilt(
        action,
        agentId,
        capabilityId,
        pinnedSequence,
        appId,
        itemId
    ) {
        if (store.freshSnapshotRequired) {
            commandRejected("Waiting for a fresh snapshot")
            return ""
        }

        var command = commandBuilder.build(
            action,
            agentId,
            capabilityId,
            pinnedSequence,
            appId,
            itemId
        )
        if (command === null) {
            commandRejected(commandBuilder.lastError)
            return ""
        }

        if (previewMode) {
            store.trackCommand(command)
            commandEmitted(command)
            return command.request_id
        }

        if (!bridgeProcess.running) {
            commandRejected("Bridge is disconnected")
            return ""
        }

        store.trackCommand(command)
        bridgeProcess.write(JSON.stringify(command) + "\n")
        commandEmitted(command)
        return command.request_id
    }

    function openAgent(agentId) {
        return sendBuilt("open", agentId, "", store.sequence)
    }

    function zoomAgent(agentId) {
        return sendBuilt("zoom", agentId, "", store.sequence)
    }

    function approveAgent(agentId, capabilityId, pinnedSequence) {
        return sendBuilt(
            "approve",
            agentId,
            capabilityId,
            pinnedSequence
        )
    }

    function interruptAgent(agentId, capabilityId, pinnedSequence) {
        return sendBuilt(
            "interrupt",
            agentId,
            capabilityId,
            pinnedSequence
        )
    }

    function restoreFocus(pinnedSequence) {
        var sequence = pinnedSequence === undefined
            ? store.sequence
            : pinnedSequence
        return sendBuilt("restore_focus", "", "", sequence)
    }

    function openDesktopApp(appId) {
        return sendBuilt("desktop_app", "", "", store.sequence, appId)
    }

    function showGame() {
        return sendBuilt("game_show", "", "", store.sequence)
    }

    function pintomindUp(worktree, slot) {
        return sendBuilt("pintomind_up", "", "", store.sequence, "", worktree + "@" + slot)
    }

    function pintomindDown(worktree) {
        return sendBuilt("pintomind_down", "", "", store.sequence, "", worktree)
    }

    function pintomindDevices(slot) {
        return sendBuilt("pintomind_devices", "", "", store.sequence, "", slot)
    }

    function pintomindTailscale(slot) {
        return sendBuilt("pintomind_tailscale", "", "", store.sequence, "", slot)
    }

    function requestSpectrum() {
        return sendBuilt("audio_spectrum", "", "", store.sequence, "", "")
    }

    function joinMeeting(meetingId) {
        return sendBuilt("meet_open", "", "", store.sequence, "", meetingId)
    }

    function openGithubItem(itemId) {
        return sendBuilt("github_open", "", "", store.sequence, "", itemId)
    }

    function openSlackItem(itemId) {
        return sendBuilt("slack_open", "", "", store.sequence, "", itemId)
    }

    function openBasecampItem(itemId) {
        return sendBuilt("basecamp_open", "", "", store.sequence, "", itemId)
    }

    function spotifyPlayPause() {
        return sendBuilt("spotify_play_pause", "", "", store.sequence)
    }

    function spotifyNext() {
        return sendBuilt("spotify_next", "", "", store.sequence)
    }

    function spotifyPrevious() {
        return sendBuilt("spotify_previous", "", "", store.sequence)
    }

    function startVoice() {
        return sendBuilt("voice_start", "", "", store.sequence)
    }

    function stopVoice() {
        return sendBuilt("voice_stop", "", "", store.sequence)
    }

    function cancelVoice() {
        return sendBuilt("voice_cancel", "", "", store.sequence)
    }

    function setAgentOrder(mode) {
        if (mode !== "grouped" && mode !== "priority") {
            commandRejected("Agent order must be grouped or priority")
            return ""
        }
        return sendBuilt("order_" + mode, "", "", store.sequence)
    }
}
