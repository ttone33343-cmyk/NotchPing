import AppKit

// KERN_PROC_UID supplies names and parent links without argv, environment or files.
struct ProcessTable {
    struct Entry {
        let name: String
        let parent: pid_t
    }
    let entries: [pid_t: Entry]

    static func read() -> Self? {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return nil }
        let stride = MemoryLayout<kinfo_proc>.stride
        var rows = Array(repeating: kinfo_proc(), count: size / stride + 32)
        let result = rows.withUnsafeMutableBytes { buffer in
            size = buffer.count
            return sysctl(&mib, 4, buffer.baseAddress, &size, nil, 0)
        }
        guard result == 0 else { return nil }
        var entries = [pid_t: Entry]()
        for var row in rows.prefix(size / stride) where row.kp_proc.p_stat != SZOMB {
            let name = withUnsafeBytes(of: &row.kp_proc.p_comm) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            entries[row.kp_proc.p_pid] = Entry(name: name, parent: row.kp_eproc.e_ppid)
        }
        return Self(entries: entries)
    }

    func lineage(_ pid: pid_t) -> [pid_t] {
        var result = [pid_t]()
        var next = pid
        while next > 1, result.count < 64, !result.contains(next) {
            result.append(next)
            guard let parent = entries[next]?.parent else { break }
            next = parent
        }
        return result
    }

    func host(of pid: pid_t) -> NSRunningApplication? {
        for ancestor in lineage(pid) {
            if let app = NSRunningApplication(processIdentifier: ancestor),
               app.activationPolicy == .regular, !app.isTerminated { return app }
        }
        return nil
    }

    func runningAgents() -> [AgentEvent] {
        var seen = Set<String>()
        var agents = [AgentEvent]()
        let tools = entries.filter { $0.value.name == "claude" || $0.value.name == "codex" }
        for (pid, entry) in tools.sorted(by: { $0.key < $1.key }) {
            let name = entry.name
            // One card per tool and host, even when an IDE starts several workers.
            let host = host(of: pid)
            let key = "watch-\(name)-\(host?.processIdentifier ?? pid)"
            guard seen.insert(key).inserted else { continue }
            let app = host?.localizedName
            agents.append(AgentEvent(name == "claude" ? "Claude Code" : "Codex", .running,
                                     app.map { "Process running in \($0)" } ?? "Process running",
                                     session: "watch-\(name)-\(pid)", bundleId: host?.bundleIdentifier, app: app, pid: pid))
        }
        return agents
    }
}

enum HostResolver {
    // First name is the display name. The remaining aliases include TERM_PROGRAM values.
    private static let hosts = [
        ["Codex", "com.openai.codex", "codex cli"],
        ["Claude", "com.anthropic.claudefordesktop", "claude code", "claude-code"],
        ["Cursor", "com.todesktop.230313mzl4w4u92"],
        ["Visual Studio Code", "com.microsoft.vscode", "vscode", "code"],
        ["Antigravity", "com.google.antigravity"],
        ["iTerm2", "com.googlecode.iterm2", "iterm.app", "iterm"],
        ["Ghostty", "com.mitchellh.ghostty"],
        ["Warp", "dev.warp.warp-stable", "warpterminal"],
        ["Terminal", "com.apple.terminal", "apple_terminal"],
        ["Ollama", "com.electron.ollama"]
    ]

    private static let aliases = Dictionary(uniqueKeysWithValues: hosts.flatMap { names in
        names.map { ($0.lowercased(), names[0]) }
    })

    static func canonical(_ name: String) -> String {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return aliases[key] ?? key
    }

    @MainActor static func target(for event: AgentEvent) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.activationPolicy != .prohibited && $0.processIdentifier != getpid()
        }
        if let pid = event.pid, pid > 1, let app = apps.first(where: { $0.processIdentifier == pid }) {
            return app
        }
        if let id = event.bundleId, let app = apps.first(where: { $0.bundleIdentifier == id }) { return app }
        func match(_ name: String) -> NSRunningApplication? {
            let key = canonical(name)
            guard !key.isEmpty else { return nil }
            return apps.first {
                canonical($0.localizedName ?? "") == key || canonical($0.bundleIdentifier ?? "") == key
            }
        }
        if let name = event.app, let app = match(name) { return app }
        if let pid = event.pid, pid > 1, let host = ProcessTable.read()?.host(of: pid) { return host }
        guard event.bundleId == nil && event.app == nil else { return nil }
        if let app = match(event.agent) { return app }
        let agent = event.agent.lowercased()
        for host in hosts where agent.contains(host[0].lowercased()) {
            if let app = match(host[0]) { return app }
        }
        for name in ["Terminal", "iTerm2", "Ghostty", "Warp", "Cursor", "Visual Studio Code", "Antigravity"] {
            if let app = match(name) { return app }
        }
        return nil
    }
}

private final class LocalOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

actor Watcher {
    private struct Response: Decodable {
        struct Model: Decodable { let name: String }
        let models: [Model]
    }
    private let client: URLSession
    private var models = [AgentEvent]()
    private var failures = 0

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.5
        config.timeoutIntervalForResource = 0.5
        config.connectionProxyDictionary = [:]
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        client = URLSession(configuration: config, delegate: LocalOnly(), delegateQueue: nil)
    }

    static func modelEvents(_ data: Data) throws -> [AgentEvent] {
        let response = try JSONDecoder().decode(Response.self, from: data)
        let names = Set(response.models.map(\.name).filter { !$0.isEmpty && $0.count <= 600 })
        return names.sorted().map {
            AgentEvent("Ollama", .running, $0, session: "watch-ollama-\($0)", app: "Ollama")
        }
    }

    func sample() async -> (agents: [AgentEvent], livePIDs: Set<pid_t>)? {
        do {
            let url = URL(string: "http://127.0.0.1:11434/api/ps")!
            let (data, response) = try await client.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            models = try Self.modelEvents(data)
            failures = 0
        } catch {
            failures += 1
            if failures >= 2 { models.removeAll() }
        }
        guard let table = ProcessTable.read() else { return nil }
        return (table.runningAgents() + models, Set(table.entries.keys))
    }
}
