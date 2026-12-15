import AppKit

extension HookHelper {
    static func selfTest() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("notchping-hooks-\(UUID())")
        let helper = HookHelper(home: home)
        try fm.createDirectory(at: helper.settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        let original = Data(#"""
        {"enabled":false,"permissions":{"allow":["Read"]},"unrelated":[null,1,"中文"],
         "hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo NotchPing"}]}],
                  "PreToolUse":[{"matcher":"Edit","hooks":[{"type":"command","command":"other"}]}],
                  "SessionStart":[{"hooks":[]}],"Notification":[]}}
        """#.utf8)
        try original.write(to: helper.settings)
        try helper.configureClaude(installing: true)
        let backup = try Data(contentsOf: helper.settings.appendingPathExtension("bak"))
        precondition(backup == original && fm.isExecutableFile(atPath: helper.script.path))
        let installed = try Data(contentsOf: helper.settings)
        let text = String(decoding: installed, as: UTF8.self)
        precondition(text.components(separatedBy: "NOTCHPING_HOOK=1").count == 4 && text.contains("permission_prompt"))
        try helper.configureClaude(installing: true)
        let again = try Data(contentsOf: helper.settings)
        precondition(again == installed)
        try helper.configureClaude(installing: false)
        let restored = try Data(contentsOf: helper.settings)
        precondition(restored == original, "Restore existing settings byte for byte")
        try helper.configureClaude(installing: false)

        // A user can edit settings, even inside the new groups, between install and uninstall.
        typealias Object = [String: Any]
        try helper.configureClaude(installing: true)
        var edited = try JSONSerialization.jsonObject(with: installed) as! Object
        edited["newOption"] = true
        var hooks = edited["hooks"] as! Object
        var stop = hooks["Stop"] as! [Object]
        let other = ["type": "command", "command": "echo NOTCHPING_HOOK=1"]
        var handlers = stop[1]["hooks"] as! [Object]
        handlers.append(other)
        stop[1]["hooks"] = handlers
        hooks["Stop"] = stop
        edited["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: edited).write(to: helper.settings)
        try helper.configureClaude(installing: false)
        let result = try JSONSerialization.jsonObject(with: Data(contentsOf: helper.settings)) as! Object
        var expected = try JSONSerialization.jsonObject(with: original) as! Object
        expected["newOption"] = true
        var expectedHooks = expected["hooks"] as! Object
        var expectedStop = expectedHooks["Stop"] as! [Object]
        expectedStop.append(["hooks": [other]])
        expectedHooks["Stop"] = expectedStop
        expected["hooks"] = expectedHooks
        precondition(NSDictionary(dictionary: result).isEqual(to: expected), "Preserve unrelated settings and commands")

        for invalid in ["{", "[]", #"{"a":true,"a":false}"#, #"{"hooks":false}"#, #"{"hooks":{"Stop":{}}}"#] {
            let data = Data(invalid.utf8)
            try data.write(to: helper.settings)
            do {
                try helper.configureClaude(installing: true)
                preconditionFailure("Malformed settings must be rejected")
            } catch {}
            let untouched = try Data(contentsOf: helper.settings)
            precondition(untouched == data)
        }
        print("Claude merge, backup, idempotence and uninstall tests passed")

        let url = helper.script.deletingLastPathComponent().appendingPathComponent("events.jsonl")
        var tail = JSONLTail(url)
        func run(_ args: [String]) throws {
            let process = Process()
            process.executableURL = helper.script
            process.arguments = args
            process.environment = ["HOME": home.path, "TERM_PROGRAM": "Apple_Terminal"]
            process.standardInput = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            precondition(process.terminationStatus == 0)
        }
        let summary = "Quoted \"test\"\n第二行 \\ $(echo literal)"
        try run(["CLI", "running", summary, "session"])
        try run([#"{"type":"agent-turn-complete","input-messages":["ignore-me"]}"#])
        try run(["--codex", #"{"type":"agent-turn-complete","input-messages":["ignore-me"]}"#])
        for event in ["PreToolUse", "Notification", "Stop"] { try run(["--claude", event]) }
        let events = tail.read()
        precondition(events.map(\.state) == [.running, .completed, .completed, .running, .waiting, .completed])
        precondition(events[0].summary == summary && events[0].session == "session")
        precondition(events.allSatisfy { $0.app != nil || $0.bundleId != nil })
        let lines = try String(contentsOf: url, encoding: .utf8)
        precondition(!lines.contains("ignore-me") && lines.split(separator: "\n").count == 6)
        print("Executable emitter, escaping, Codex notify and Claude event tests passed")
    }
}

extension IslandState {
    @MainActor static func selfTest() throws {
        let state = IslandState()
        state.testSilence = true
        let process = AgentEvent("Claude Code", .running, "Process running", session: "watch-claude-123", pid: 123)
        state.reconcile([process], livePIDs: [123])
        let first = state.sessions[0].start
        state.reconcile([process], livePIDs: [123])
        precondition(state.activeCount == 1 && state.sessions[0].start == first && state.alert == nil)
        state.receive(AgentEvent("Claude", .waiting, "Review", session: "a"))
        state.reconcile([process], livePIDs: [123])
        precondition(state.activeCount == 1 && state.alert?.id == "a")
        state.receive(AgentEvent("Codex", .waiting, "Review", session: "b"))
        state.setHovered(true)
        state.finishJump(state.alert!)
        precondition(!state.hovered && state.alert?.id == "a" && state.activeCount == 1)
        state.finishJump(state.alert!)
        state.reconcile([process], livePIDs: [123])
        precondition(state.sessions.isEmpty && state.alert == nil)
        state.reconcile([], livePIDs: [])
        state.reconcile([process], livePIDs: [123])
        precondition(state.activeCount == 1)
        state.receive(AgentEvent("Claude Code", .completed, "Done", session: "a", pid: 123))
        state.reconcile([process], livePIDs: [123])
        precondition(state.activeCount == 0 && state.sessions.count == 1)
        let models = try Watcher.modelEvents(Data(#"{"models":[{"name":"m"},{"name":"m"},{"name":"n"}]}"#.utf8))
        precondition(models.map(\.summary) == ["m", "n"])
        state.reconcile(models, livePIDs: [])
        precondition(state.activeCount == 2)
        state.reconcile([], livePIDs: [])
        precondition(state.activeCount == 0)
        precondition(HostResolver.canonical("Apple_Terminal") == "Terminal")
        precondition(HostResolver.canonical("com.openai.codex") == "Codex")
        print("Passive activity, hook precedence, jump cleanup and model tests passed")
    }
}
