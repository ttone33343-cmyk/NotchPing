import Foundation

struct HookHelper {
    private typealias Object = [String: Any]
    private let directory: URL
    let settings: URL
    var script: URL { directory.appendingPathComponent("emit.sh") }
    static let oneLiner = #""$HOME/.notchping/emit.sh" --codex"#
    private static let header = "#!/bin/sh\n# Managed by NotchPing\n"
    private static let events = ["PreToolUse", "Notification", "Stop"]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        directory = home.appendingPathComponent(".notchping")
        settings = home.appendingPathComponent(".claude/settings.json")
    }

    enum Failure: LocalizedError {
        case invalidSettings, changed, unmanaged, invalidEvent
        var errorDescription: String? {
            switch self {
            case .invalidSettings: "Unsupported Claude settings or hooks. No settings were changed."
            case .changed: "Claude settings changed during installation. Please retry."
            case .unmanaged: "Refusing to replace an unmanaged emitter or a non-regular file."
            case .invalidEvent: "Expected an agent, state and summary, with an optional session."
            }
        }
    }

    private func ensureDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    private func readRegular(_ url: URL) throws -> Data? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw Failure.unmanaged }
        return try Data(contentsOf: url)
    }

    // Prepare a private file before renaming it, so neither readers nor hooks see a partial write.
    private func replace(_ url: URL, with data: Data, mode: Int, expected: Data?) throws {
        let fm = FileManager.default
        let temp = url.deletingLastPathComponent().appendingPathComponent(".notchping-\(UUID())")
        try data.write(to: temp, options: .withoutOverwriting)
        defer { try? fm.removeItem(at: temp) }
        try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: temp.path)
        guard try readRegular(url) == expected else { throw Failure.changed }
        guard rename(temp.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    func prepareScript() throws {
        try ensureDirectory(directory)
        let previous = try readRegular(script)
        if let previous, !previous.starts(with: Self.header.utf8) { throw Failure.unmanaged }
        guard let executable = Bundle.main.executableURL else { throw CocoaError(.fileNoSuchFile) }
        let path = executable.path.replacingOccurrences(of: "'", with: "'\\''")
        // Codex notify appends a JSON argument. Discard it without parsing or forwarding it.
        let body = Self.header + """
        umask 077
        if [ "$#" -le 1 ] || [ "$1" = --codex ]; then
            set -- Codex completed 'Turn complete'
        fi
        exec '\(path)' --emit "$@"

        """
        let data = Data(body.utf8)
        if previous != data || !FileManager.default.isExecutableFile(atPath: script.path) {
            try replace(script, with: data, mode: 0o700, expected: previous)
        }
    }

    static func emit(_ args: [String]) throws {
        let agent: String, phase: Phase, summary: String
        var session: String?
        let claude = args.first == "--claude"
        if claude, args.count == 2 {
            agent = "Claude Code"
            switch args[1] {
            case "PreToolUse": phase = .running; summary = "Using a tool"
            case "Notification": phase = .waiting; summary = "Permission requested"
            case "Stop": phase = .completed; summary = "Turn complete"
            default: throw Failure.invalidEvent
            }
        } else {
            guard !claude, (3...4).contains(args.count), let state = Phase(rawValue: args[1]) else {
                throw Failure.invalidEvent
            }
            agent = args[0]; phase = state; summary = args[2]
            if args.count == 4 { session = args[3] }
        }
        let table = ProcessTable.read()
        let parent = getppid()
        let tool = HostResolver.canonical(agent) == "Claude" ? "claude" : agent.lowercased()
        let pid = table?.lineage(parent).first { table?.entries[$0]?.name == tool }
        let host = table?.host(of: parent)
        if claude { session = "notchping-claude-\(pid ?? host?.processIdentifier ?? 0)" }
        func variable(_ name: String) -> String? {
            guard let value = getenv(name), value.pointee != 0 else { return nil }
            return String(cString: value)
        }
        let event = AgentEvent(agent, phase, summary, session: session,
                               bundleId: host?.bundleIdentifier ?? variable("__CFBundleIdentifier"),
                               app: host?.localizedName ?? variable("TERM_PROGRAM"), pid: pid)
        let home = variable("HOME").map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
        try HookHelper(home: home).append(event)
    }

    private func append(_ event: AgentEvent) throws {
        var data = try JSONEncoder().encode(event)
        guard data.count <= 8192, AgentEvent.parse(data) != nil else { throw Failure.invalidEvent }
        data.append(10)
        let path = directory.appendingPathComponent("events.jsonl").path
        let fd = open(path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              data.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == data.count else {
            throw POSIXError(.EIO)
        }
    }

    private static func command(_ event: String) -> String {
        #"NOTCHPING_HOOK=1 "$HOME/.notchping/emit.sh" --claude \#(event)"#
    }

    // Foundation silently coalesces duplicate JSON keys. Fail closed before rewriting such a file.
    private static func settingsObject(_ data: Data) throws -> Object {
        guard let root = try JSONSerialization.jsonObject(with: data) as? Object else { throw Failure.invalidSettings }
        func keyCount(_ value: Any) -> Int {
            if let object = value as? Object {
                return object.values.reduce(object.count) { $0 + keyCount($1) }
            }
            if let array = value as? [Any] { return array.reduce(0) { $0 + keyCount($1) } }
            return 0
        }
        var quoted = false, escaped = false, keys = 0
        for byte in data {
            if escaped { escaped = false }
            else if byte == 92 && quoted { escaped = true }
            else if byte == 34 { quoted.toggle() }
            else if byte == 58 && !quoted { keys += 1 }
        }
        guard keys == keyCount(root) else { throw Failure.invalidSettings }
        return root
    }

    private static func edit(_ data: Data, installing: Bool, originalHooks: Object? = nil) throws -> Data {
        var root = try settingsObject(data)
        guard var hooks = (root["hooks"] ?? Object()) as? Object else { throw Failure.invalidSettings }
        var changed = false
        for event in events {
            guard var groups = (hooks[event] ?? [Object]()) as? [Object] else { throw Failure.invalidSettings }
            let command = command(event)
            var found = false
            groups = try groups.compactMap { group in
                guard let handlers = group["hooks"] as? [Object] else { throw Failure.invalidSettings }
                let kept = handlers.filter {
                    !(($0["type"] as? String) == "command" && ($0["command"] as? String) == command)
                }
                guard kept.count != handlers.count else { return group }
                found = true
                if installing { return group }
                if kept.isEmpty { return nil }
                var copy = group
                copy["hooks"] = kept
                return copy
            }
            if installing && !found {
                var group: Object = ["hooks": [["type": "command", "command": command]]]
                if event == "Notification" { group["matcher"] = "permission_prompt" }
                groups.append(group)
            }
            if installing == found { continue }
            changed = true
            hooks[event] = groups.isEmpty && originalHooks?[event] == nil ? nil : groups
        }
        if !changed { return data }
        root["hooks"] = hooks.isEmpty && originalHooks == nil ? nil : hooks
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) + Data([10])
    }

    func configureClaude(installing: Bool) throws {
        let previous = try readRegular(settings)
        let input = previous ?? Data("{}".utf8)
        let backup = settings.appendingPathExtension("bak")
        let prior = try readRegular(backup)
        let originalHooks = prior.flatMap { data -> Object? in
            guard !installing, let root = try? Self.settingsObject(data) else { return nil }
            return root["hooks"] as? Object
        }
        var output = try Self.edit(input, installing: installing, originalHooks: originalHooks)
        if installing { try prepareScript() }
        guard input != output else { return }
        try ensureDirectory(settings.deletingLastPathComponent())
        if let previous {
            // Only use original formatting when install and uninstall both round-trip exactly.
            if !installing, let prior,
               (try? Self.edit(prior, installing: true)) == previous,
               (try? Self.edit(prior, installing: false)) == prior {
                output = prior
            }
            if prior != nil {
                let archive = settings.appendingPathExtension("\(UUID()).bak")
                try FileManager.default.linkItem(at: backup, to: archive)
            }
            try replace(backup, with: previous, mode: 0o600, expected: prior)
        }
        try replace(settings, with: output, mode: 0o600, expected: previous)
    }
}
