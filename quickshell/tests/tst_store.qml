import QtQuick
import QtTest
import "../state"

TestCase {
    id: testCase

    name: "PortalStore"

    PortalStore {
        id: store
    }

    SignalSpy {
        id: semanticActivitySpy
        target: store
        signalName: "semanticActivityChanged"
    }

    function init() {
        store.reset()
        semanticActivitySpy.clear()
    }

    function metric(value, unit) {
        return {
            "available": value !== null,
            "value": value,
            "unit": unit
        }
    }

    function health() {
        return {
            "cpu": metric(12, "%"),
            "cpu_temperature": metric(47, "°C"),
            "gpu": metric(9, "%"),
            "gpu_temperature": metric(null, "°C"),
            "memory": metric(40, "%"),
            "network_down": metric(1000, "B/s"),
            "network_up": metric(2000, "B/s"),
            "battery": metric(80, "%")
        }
    }

    function snapshot(sequence, epoch, agents, connectionState) {
        return {
            "schema_version": 1,
            "type": "snapshot",
            "sequence": sequence,
            "daemon_epoch": epoch,
            "generated_at_ms": 1000 + sequence,
            "connection": connectionState || "connected",
            "sessions": [{
                "name": "fixture",
                "state": "connected",
                "version": "1.0",
                "protocol": 1,
                "last_sync_ms": 900 + sequence
            }],
            "agents": agents,
            "voice": {
                "available": true,
                "state": "idle",
                "owned": false
            },
            "health": health()
        }
    }

    function agent(id, sourceOrder, status) {
        return {
            "id": id,
            "display_name": "Agent " + id,
            "agent": "fixture",
            "status": status,
            "launch_pending": false,
            "workspace": "fixture-workspace",
            "repository": "fixture/repository",
            "worktree": "fixture-worktree",
            "session": "fixture",
            "focused": false,
            "review_ready": false,
            "observed_for_seconds": 3,
            "state_change_seq": 0,
            "source_order": sourceOrder,
            "terminal_text": "must be discarded",
            "prompt_text": "must be discarded",
            "actions": {
                "open": true,
                "zoom": true,
                "approve": sourceOrder === 0
                    ? {
                        "capability_id": "approve-" + id,
                        "kind": "approve",
                        "expires_at_ms": 9000,
                        "expected_revision": 2
                    }
                    : null,
                "interrupt": null
            }
        }
    }

    function test_meetKeepsOnlyValidRoomsAndNames() {
        var normalized = store.normalizeMeet({
            "available": true,
            "meetings": [
                {"id": "standup", "title": "Standup", "kind": "team", "started_at": 1700000000,
                 "live_count": 1, "people": ["Kari", "", 7, "Ola"], "you_are_in": true},
                {"id": "Bad Slug", "title": "x", "people": []},
                {"id": "favomeet://join/x", "title": "x", "people": []},
                {"id": "room-2", "title": "", "kind": "secret", "live_count": -4, "people": "Kari"}
            ]
        })
        compare(normalized.available, true)
        compare(normalized.meetings.length, 2)
        compare(normalized.meetings[0].people, ["Kari", "7", "Ola"])
        compare(normalized.meetings[0].live_count, 3)
        compare(normalized.meetings[0].you_are_in, true)
        compare(normalized.meetings[1].title, "room-2")
        compare(normalized.meetings[1].kind, "")
        compare(normalized.meetings[1].live_count, 0)
        compare(store.normalizeMeet({"available": false}).meetings.length, 0)
    }

    function test_pintomindKeepsNamesNotPaths() {
        var normalized = store.normalizePintomind({
            "available": true,
            "test_devices": true,
            "slots": [
                {"slot": "develop", "port": 3000, "host": "https://develop.infoskjermen.no",
                 "state": "checkout", "worktree": "pintomind-develop", "branch": "develop",
                 "devices": false, "tailscale": true},
                {"slot": "../etc", "port": 1, "state": "free"},
                {"slot": "main", "port": 3002, "state": "weird", "worktree": "a/b"}
            ],
            "worktrees": [
                {"name": "pintomind-develop", "branch": "develop", "slot": "develop", "main": true},
                {"name": "-rf", "branch": "x", "slot": ""},
                {"name": "redpanda", "branch": "feature/redpanda", "slot": "nope/x"}
            ],
            "busy": "Starting redpanda in main",
            "busy_since": 1700000000,
            "last": {"ok": false, "message": "boom", "at": 1700000001}
        })
        compare(normalized.slots.length, 2)
        compare(normalized.slots[1].state, "other")
        compare(normalized.slots[1].worktree, "")
        compare(normalized.worktrees.length, 2)
        compare(normalized.worktrees[1].slot, "")
        compare(normalized.test_devices, true)
        compare(normalized.busy, "Starting redpanda in main")
        compare(normalized.last.ok, false)
        compare(store.normalizePintomind(null).available, false)
    }

    function test_slackImagesAreBareCacheFileNamesOnly() {
        var normalized = store.normalizeSlack({
            "available": true,
            "channels": [{
                "name": "dev", "available": true, "unread": 0, "unread_capped": false,
                "messages": [{
                    "id": "CDEV-1700000200.000300", "author": "Kari", "text": "look",
                    "at": 1700000200, "replies": 0, "unread": false,
                    "reactions": [
                        {"emoji": "👍", "count": 3},
                        {"emoji": "", "count": 2},
                        {"emoji": ":partyparrot:", "count": 0}
                    ],
                    "images": [
                        {"file": "FIMG1.png", "width": 480, "height": 135},
                        {"file": "../../etc/passwd", "width": 1, "height": 1},
                        {"file": "https://files.slack.com/x.png", "width": 1, "height": 1},
                        {"file": "FIMG2.png", "width": 0, "height": 10},
                        {"file": "FIMG3.jpg", "width": 360, "height": 200}
                    ]
                }]
            }],
            "notifications": []
        })
        var images = normalized.channels[0].messages[0].images
        // Rejected entries do not use up the two image slots.
        compare(images.length, 2)
        compare(images[0].file, "FIMG1.png")
        compare(images[1].file, "FIMG3.jpg")
        var reactions = normalized.channels[0].messages[0].reactions
        compare(reactions.length, 1)
        compare(reactions[0].emoji, "👍")
        compare(reactions[0].count, 3)
    }

    function test_lyricsAreBoundedAndOnlySyncedLinesKeepTimes() {
        compare(store.normalizeLyrics(null).status, "off")
        compare(store.normalizeLyrics({"status": "karaoke"}).status, "off")
        var longText = new Array(300).join("x")
        var synced = store.normalizeLyrics({
            "status": "synced", "title": "Track", "artist": "Artist",
            "lines": [{"at_ms": 1500, "text": longText}, null, {"at_ms": -4, "text": 7}]
        })
        compare(synced.lines.length, 2)
        compare(synced.lines[0].at_ms, 1500)
        compare(synced.lines[0].text.length, 200)
        compare(synced.lines[1].at_ms, 0)
        compare(synced.lines[1].text, "7")
        var plain = store.normalizeLyrics({
            "status": "plain", "lines": [{"at_ms": 9000, "text": "Verse"}]
        })
        compare(plain.lines[0].at_ms, 0)
        compare(plain.title, "")
    }

    function test_acceptsFullSnapshotAndSortsAttention() {
        var accepted = store.ingestEnvelope(snapshot(
            10,
            "epoch-a",
            [
                agent("later", 5, "working"),
                agent("first", 0, "blocked"),
                Object.assign(agent("middle", 2, "done"), {
                    "review_ready": true
                })
            ]
        ))

        verify(accepted)
        verify(store.hasSnapshot)
        compare(store.sequence, 10)
        compare(store.daemonEpoch, "epoch-a")
        compare(store.agents.length, 3)
        compare(store.agents[0].id, "first")
        compare(store.agents[1].id, "middle")
        compare(store.agents[2].id, "later")
        compare(store.agents[0].actions.approve.capability_id, "approve-first")
        compare(store.agents[0].actions.open, true)
        compare(store.agents[0].terminal_text, undefined)
        compare(store.agents[0].prompt_text, undefined)
        compare(store.connection.state, "connected")
        compare(store.health.gpu_temperature.available, false)
        compare(store.health.gpu_temperature.value, null)
        compare(store.health.status, "partial")
        compare(store.voice.state, "idle")
        compare(store.surfaceState(), "ready")
    }

    function test_incompatibleSessionSurfacesBoundedReason() {
        var incompatible = snapshot(
            11,
            "epoch-incompatible",
            [],
            "reconnecting"
        )
        incompatible.sessions[0].state = "incompatible"
        incompatible.sessions[0].protocol = 21
        incompatible.sessions[0].message =
            "Herdr protocol 21 is unsupported; expected 20"

        verify(store.ingestEnvelope(incompatible))
        compare(store.sessions[0].state, "incompatible")
        compare(store.sessions[0].message,
                "Herdr protocol 21 is unsupported; expected 20")
        compare(store.connection.state, "reconnecting")
        compare(store.connection.detail,
                "Herdr protocol 21 is unsupported; expected 20")
    }

    function test_backendIsNormalizedAndDrivesManagerCopy() {
        var legacy = snapshot(12, "epoch-backend", [agent("one", 0, "idle")])
        verify(store.ingestEnvelope(legacy))
        compare(store.backend.mode, "herdr")
        compare(store.backend.switchable, false)
        compare(store.managerName(), "Herdr")
        compare(store.managerLabel(), "HERDR")
        compare(store.connection.detail, "Herdr state synchronized")
        semanticActivitySpy.clear()

        var t3 = snapshot(13, "epoch-backend", [agent("one", 0, "idle")])
        t3.backend = {"mode": "t3code", "switchable": true}
        verify(store.ingestEnvelope(t3))
        compare(store.backend.mode, "t3code")
        compare(store.backend.switchable, true)
        compare(store.managerName(), "T3 Code")
        compare(store.managerLabel(), "T3 CODE")
        compare(store.connection.detail, "T3 Code state synchronized")
        compare(semanticActivitySpy.count, 1,
                "a manager switch wakes the surface even with equal agents")

        var offline = snapshot(14, "epoch-backend", [], "offline")
        offline.backend = {"mode": "t3code", "switchable": true}
        verify(store.ingestEnvelope(offline))
        compare(store.connection.detail, "T3 Code is offline")

        var hostile = snapshot(15, "epoch-backend", [])
        hostile.backend = {
            "mode": "tmux<img src=x>",
            "switchable": "yes"
        }
        verify(store.ingestEnvelope(hostile))
        compare(store.backend.mode, "herdr")
        compare(store.backend.switchable, false)
        compare(store.managerName("t3code"), "T3 Code")
        compare(store.managerName("anything"), "Herdr")

        store.reset()
        compare(store.backend.mode, "herdr")
        compare(store.backend.switchable, false)
    }

    function test_agentOrderSwitchesBetweenHerdrGroupedAndPriorityOrder() {
        var grouped = snapshot(
            1,
            "epoch-order",
            [
                agent("workspace-first", 0, "idle"),
                agent("attention-first", 1, "blocked")
            ]
        )
        grouped.agent_order = {"available": true, "mode": "grouped"}
        verify(store.ingestEnvelope(grouped))
        compare(store.agentOrder.mode, "grouped")
        compare(store.agents[0].id, "workspace-first")

        var priority = snapshot(
            2,
            "epoch-order",
            grouped.agents
        )
        priority.agent_order = {"available": true, "mode": "priority"}
        verify(store.ingestEnvelope(priority))
        compare(store.agentOrder.mode, "priority")
        compare(store.agents[0].id, "attention-first")

        var priorityTie = snapshot(
            3,
            "epoch-order",
            [
                Object.assign(agent("older-working", 0, "working"), {
                    "state_change_seq": 3
                }),
                Object.assign(agent("newer-working", 1, "working"), {
                    "state_change_seq": 9
                })
            ]
        )
        priorityTie.agent_order = {"available": true, "mode": "priority"}
        verify(store.ingestEnvelope(priorityTie))
        compare(store.agents[0].id, "newer-working")

        var unavailable = snapshot(4, "epoch-order", grouped.agents)
        unavailable.agent_order = {"available": false, "mode": "grouped"}
        verify(store.ingestEnvelope(unavailable))
        compare(store.agentOrder.available, false)
        compare(store.agents[0].id, "attention-first")
    }

    function test_rejectsStaleSequenceButAcceptsNewEpoch() {
        verify(store.ingestEnvelope(snapshot(
            10,
            "epoch-a",
            [agent("old", 0, "working")]
        )))
        verify(!store.ingestEnvelope(snapshot(
            9,
            "epoch-a",
            [agent("stale", 0, "blocked")]
        )))
        compare(store.agents[0].id, "old")

        verify(store.ingestEnvelope(snapshot(
            1,
            "epoch-b",
            [agent("new", 0, "idle")]
        )))
        compare(store.sequence, 1)
        compare(store.daemonEpoch, "epoch-b")
        compare(store.agents[0].id, "new")
    }

    function test_equalSequenceAcceptsOnlyNewerHealthSnapshot() {
        var initial = snapshot(
            10,
            "epoch-health",
            [agent("health-agent", 0, "working")]
        )
        initial.generated_at_ms = 2000
        verify(store.ingestEnvelope(initial))
        compare(semanticActivitySpy.count, 0)

        var refresh = snapshot(
            10,
            "epoch-health",
            [agent("health-agent", 0, "working")]
        )
        refresh.generated_at_ms = 3000
        refresh.health.cpu.value = 67
        refresh.connection = "offline"
        refresh.sessions = []
        refresh.agents = [agent("retargeted", 0, "blocked")]
        refresh.agents[0].actions.approve.capability_id = "replacement"
        verify(store.ingestEnvelope(refresh))
        compare(store.sequence, 10)
        compare(store.generatedAtMs, 3000)
        compare(store.health.cpu.value, 67)
        compare(store.connection.state, "connected")
        compare(store.sessions.length, 1)
        compare(store.agents.length, 1)
        compare(store.agents[0].id, "health-agent")
        compare(
            store.agents[0].actions.approve.capability_id,
            "approve-health-agent"
        )
        compare(semanticActivitySpy.count, 0)

        verify(!store.ingestEnvelope(refresh))
        refresh.generated_at_ms = 2500
        verify(!store.ingestEnvelope(refresh))
        compare(store.health.cpu.value, 67)
    }

    function test_equalSequenceRefreshesUsageAndMicroWithoutAmbientWake() {
        var initial = snapshot(
            12,
            "epoch-telemetry",
            [agent("telemetry-agent", 0, "working")]
        )
        initial.generated_at_ms = 12000
        initial.usage = {
            "providers": [{
                "id": "codex",
                "label": "Codex",
                "kind": "quota",
                "available": true,
                "stale": false,
                "source": "rpc",
                "status": "allowed",
                "primary": {
                    "label": "Weekly",
                    "utilization": 0.4,
                    "reset_at_ms": 50000
                },
                "today_tokens": -1,
                "tokens_per_hour": "1000"
            }]
        }
        initial.micro = {
            "connected": false,
            "charging": false
        }
        verify(store.ingestEnvelope(initial))
        compare(store.usage.providers[0].today_tokens, null)
        compare(store.usage.providers[0].tokens_per_hour, null)
        semanticActivitySpy.clear()

        var refresh = snapshot(
            12,
            "epoch-telemetry",
            [agent("replacement", 0, "blocked")]
        )
        refresh.generated_at_ms = 12001
        refresh.usage = {
            "providers": [{
                "id": "codex",
                "label": "Codex",
                "kind": "quota",
                "available": true,
                "stale": false,
                "source": "rpc",
                "status": "allowed",
                "primary": {
                    "label": "Weekly",
                    "utilization": 1.4,
                    "reset_at_ms": 60000
                },
                "secondary": {
                    "label": "5h",
                    "utilization": 0.25,
                    "reset_at_ms": 55000
                },
                "today_tokens": 53960987620,
                "tokens_per_hour": 1778512401,
                "raw_tokens": 999999
            }, {
                "id": "hostile-provider",
                "label": "Discard me",
                "kind": "quota",
                "available": true
            }]
        }
        refresh.micro = {
            "connected": true,
            "firmware": "0.4.1",
            "battery": 46,
            "charging": false,
            "layer": 1,
            "profile": 0,
            "last_updated_ms": 12001,
            "raw_message": "discard me"
        }

        verify(store.ingestEnvelope(refresh))
        compare(store.agents[0].id, "telemetry-agent")
        compare(store.usage.providers.length, 1)
        compare(store.usage.providers[0].id, "codex")
        compare(store.usage.providers[0].primary.utilization, 1)
        compare(store.usage.providers[0].secondary.utilization, 0.25)
        compare(store.usage.providers[0].today_tokens, 53960987620)
        compare(store.usage.providers[0].tokens_per_hour, 1778512401)
        compare(store.usage.providers[0].raw_tokens, undefined)
        compare(store.micro.connected, true)
        compare(store.micro.battery, 46)
        compare(store.micro.raw_message, undefined)
        compare(semanticActivitySpy.count, 0)
    }

    function test_launchPendingIsTypedAndHostileValuesDoNotCoerce() {
        var launching = agent("launching", 0, "unknown")
        launching.launch_pending = true
        var hostile = agent("hostile", 1, "unknown")
        hostile.launch_pending = "true"
        verify(store.ingestEnvelope(snapshot(
            13,
            "epoch-launch",
            [launching, hostile]
        )))
        compare(store.agents[0].launch_pending, true)
        compare(store.agents[1].launch_pending, false)
    }

    function test_semanticActivityIgnoresSequenceOnlyChanges() {
        verify(store.ingestEnvelope(snapshot(
            1,
            "epoch-activity",
            [agent("activity-agent", 0, "working")]
        )))
        verify(store.ingestEnvelope(snapshot(
            2,
            "epoch-activity",
            [agent("activity-agent", 0, "working")]
        )))
        compare(semanticActivitySpy.count, 0)

        verify(store.ingestEnvelope(snapshot(
            3,
            "epoch-activity",
            [agent("activity-agent", 0, "blocked")]
        )))
        compare(semanticActivitySpy.count, 1)
    }

    function test_reviewReadyIdleSortsWithDoneAttention() {
        var review = agent("review", 4, "idle")
        review.review_ready = true
        verify(store.ingestEnvelope(snapshot(
            4,
            "epoch-review",
            [
                agent("working", 0, "working"),
                review,
                agent("idle", 1, "idle")
            ]
        )))
        compare(store.agents[0].id, "review")
        compare(store.agents[0].review_ready, true)
        compare(store.agents[1].id, "working")
        compare(store.agents[2].id, "idle")
    }

    function test_acknowledgedDoneSortsAsIdle() {
        var done = agent("done", 0, "done")
        done.review_ready = false
        var review = agent("review", 2, "idle")
        review.review_ready = true
        verify(store.ingestEnvelope(snapshot(
            5,
            "epoch-done-ack",
            [
                done,
                agent("working", 1, "working"),
                review
            ]
        )))
        compare(store.agents[0].id, "review")
        compare(store.agents[1].id, "working")
        compare(store.agents[2].id, "done")
    }

    function test_equalSequenceVoiceChangeIsAcceptedAndWakesActivity() {
        var initial = snapshot(
            7,
            "epoch-voice",
            [agent("voice-agent", 0, "idle")]
        )
        initial.generated_at_ms = 7000
        verify(store.ingestEnvelope(initial))
        semanticActivitySpy.clear()

        var recording = snapshot(
            7,
            "epoch-voice",
            [agent("voice-agent", 0, "idle")]
        )
        recording.generated_at_ms = 7001
        recording.voice = {
            "available": true,
            "state": "recording",
            "owned": true
        }
        verify(store.ingestEnvelope(recording))
        compare(store.voice.state, "recording")
        compare(store.voice.owned, true)
        compare(semanticActivitySpy.count, 1)
    }

    function test_acceptsCapturedAtAlias() {
        var envelope = snapshot(
            3,
            "epoch-alias",
            [agent("alias", 0, "idle")]
        )
        delete envelope.generated_at_ms
        envelope.captured_at_ms = 9876

        verify(store.ingestEnvelope(envelope))
        compare(store.generatedAtMs, 9876)
    }

    function test_requiresFullSnapshotEnvelope() {
        verify(!store.ingestEnvelope({
            "schema_version": 1,
            "type": "agents",
            "sequence": 2,
            "agents": []
        }))
        compare(store.protocolError, "Unsupported envelope type")

        verify(!store.ingestEnvelope({
            "schema_version": 2,
            "type": "snapshot"
        }))
        compare(store.protocolError, "Unsupported schema version")
    }

    function test_capabilityKindMustMatchSlot() {
        var mismatched = agent("mismatch", 0, "blocked")
        mismatched.actions.approve.kind = "interrupt"
        verify(store.ingestEnvelope(snapshot(
            12,
            "epoch-capability",
            [mismatched]
        )))
        compare(store.agents[0].actions.approve, null)
    }

    function test_spectrumFramesAreClampedAndLeasesStaySilent() {
        verify(store.ingestEnvelope({
            "schema_version": 1,
            "type": "spectrum",
            "bands": [0, 50, 100, 250, -3, "x"]
        }))
        compare(store.spectrum.bands, [0, 0.5, 1, 1, 0, 0])
        verify(store.spectrum.at_ms > 0)
        var tooMany = []
        for (var index = 0; index < 129; index += 1)
            tooMany.push(1)
        verify(!store.ingestEnvelope({"schema_version": 1, "type": "spectrum", "bands": tooMany}))

        var before = store.lastActionResult
        verify(store.trackCommand({"request_id": "lease-1", "action": "audio_spectrum"}))
        verify(store.ingestEnvelope({
            "schema_version": 1,
            "type": "action_result",
            "request_id": "lease-1",
            "ok": true,
            "code": "ok",
            "message": "audio_spectrum_leased"
        }))
        compare(store.lastActionResult, before)
    }

    function test_actionResultAndNoticeAreNormalized() {
        verify(store.trackCommand({
            "request_id": "request-1",
            "action": "approve"
        }))
        verify(store.ingestEnvelope({
            "schema_version": 1,
            "type": "action_result",
            "request_id": "request-1",
            "ok": true,
            "code": "ok",
            "message": "Accepted",
            "raw_output": "discarded"
        }))
        compare(store.lastActionResult.ok, true)
        compare(store.lastActionResult.code, "ok")
        compare(store.lastActionResult.action, "approve")
        compare(store.lastActionResult.raw_output, undefined)

        verify(store.ingestEnvelope({
            "schema_version": 1,
            "type": "notice",
            "level": "warning",
            "code": "session_stale",
            "message": "Session metadata is stale",
            "raw_output": "discarded"
        }))
        compare(store.lastNotice.code, "session_stale")
        compare(store.lastNotice.raw_output, undefined)

        verify(!store.ingestEnvelope({
            "schema_version": 1,
            "type": "action_result",
            "request_id": "missing-result-fields"
        }))
    }

    function test_restoreFocusResultsRemainSeparatelyCorrelated() {
        verify(store.trackCommand({
            "request_id": "guarded-request",
            "action": "interrupt"
        }))
        verify(store.trackCommand({
            "request_id": "restore-request",
            "action": "restore_focus"
        }))
        store.awaitFreshSnapshot("disconnected", "Bridge exited (1)")

        verify(store.ingestEnvelope({
            "schema_version": 1,
            "type": "action_result",
            "request_id": "guarded-request",
            "ok": false,
            "code": "stale_capability",
            "message": "The guarded action failed"
        }))
        compare(store.lastActionResult.action, "interrupt")
        compare(store.lastActionResult.ok, false)

        verify(store.ingestEnvelope({
            "schema_version": 1,
            "type": "action_result",
            "request_id": "restore-request",
            "ok": true,
            "code": "focus_restored",
            "message": "Focus restored"
        }))
        compare(store.lastActionResult.action, "restore_focus")
        compare(store.pendingRequestOrder.length, 0)
    }

    function test_invalidAvailableMetricBecomesUnavailable() {
        var invalid = snapshot(
            20,
            "epoch-invalid-health",
            [agent("health", 0, "working")]
        )
        invalid.health.cpu = {"available": true, "unit": "%"}
        invalid.health.gpu = {
            "available": true,
            "value": "73",
            "unit": "%"
        }

        verify(store.ingestEnvelope(invalid))
        compare(store.health.cpu.available, false)
        compare(store.health.cpu.value, null)
        compare(store.health.gpu.available, false)
        compare(store.health.gpu.value, null)
        compare(store.health.status, "partial")
    }

    function test_reconnectRequiresFreshNonstaleSnapshot() {
        verify(store.ingestEnvelope(snapshot(
            8,
            "epoch-reconnect",
            [agent("before-exit", 0, "working")]
        )))
        compare(store.surfaceState(), "ready")

        store.awaitFreshSnapshot("disconnected", "Bridge exited (1)")
        compare(store.surfaceState(), "disconnected")
        compare(store.sequence, 8)
        compare(store.agents[0].id, "before-exit")

        store.awaitFreshSnapshot("streaming", "Waiting for snapshot")
        compare(store.surfaceState(), "loading")
        verify(!store.ingestEnvelope(snapshot(
            7,
            "epoch-reconnect",
            [agent("stale", 0, "blocked")]
        )))
        compare(store.surfaceState(), "loading")

        verify(store.ingestEnvelope(snapshot(
            8,
            "epoch-reconnect",
            [agent("fresh", 0, "idle")]
        )))
        compare(store.surfaceState(), "ready")
        compare(store.agents[0].id, "before-exit")

        verify(store.ingestEnvelope(snapshot(
            9,
            "epoch-reconnect",
            [agent("fresh", 0, "idle")]
        )))
        compare(store.agents[0].id, "fresh")
    }

    function test_offlineAndEmptyStates() {
        verify(store.ingestEnvelope(snapshot(
            4,
            "epoch-offline",
            [],
            "offline"
        )))
        compare(store.surfaceState(), "disconnected")

        store.reset()
        verify(store.ingestEnvelope(snapshot(
            5,
            "epoch-empty",
            [],
            "connected"
        )))
        compare(store.surfaceState(), "empty")
    }
}
