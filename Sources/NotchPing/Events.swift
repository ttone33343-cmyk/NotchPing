import Foundation

enum Phase: String, Codable {
    case running, waiting = "waiting_approval", completed
}

struct AgentEvent: Codable, Identifiable, Equatable {
    var id: String { session ?? agent.lowercased() }
    let agent: String
    let state: Phase
    let summary: String
    let session: String?
    let bundleId: String?
    let app: String?
    let pid: Int32?
    let cwd: String?

    init(_ agent: String, _ state: Phase, _ summary: String, session: String? = nil,
         bundleId: String? = nil, app: String? = nil, pid: Int32? = nil, cwd: String? = nil) {
        self.agent = agent
        self.state = state
        self.summary = summary
        self.session = session
        self.bundleId = bundleId
        self.app = app
        self.pid = pid
        self.cwd = cwd
    }

    static func parse(_ line: Data) -> Self? {
        guard let event = try? JSONDecoder().decode(Self.self, from: line),
              !event.agent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !event.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              event.agent.count <= 80, event.summary.count <= 600,
              (event.session?.count ?? 0) <= 120, event.session != "" else { return nil }
        return event
    }
}

struct JSONLTail {
    private let url: URL
    private var identity: String?
    private var offset: UInt64 = 0
    private var partial = Data()
    private var dropping = false
    private let maxLine = 8_192

    init(_ url: URL) {
        self.url = url
        if let stat = stat() {
            identity = stat.id
            offset = stat.size
        }
    }

    private func stat() -> (id: String, size: UInt64)? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              a[.type] as? FileAttributeType == .typeRegular,
              let inode = a[.systemFileNumber] as? NSNumber,
              let device = a[.systemNumber] as? NSNumber,
              let bytes = a[.size] as? NSNumber else { return nil }
        return ("\(device):\(inode)", bytes.uint64Value)
    }

    mutating func read() -> [AgentEvent] {
        guard let stat = stat() else {
            identity = nil; offset = 0; partial.removeAll(); dropping = false
            return []
        }
        if stat.id != identity || stat.size < offset {
            identity = stat.id; offset = 0; partial.removeAll(); dropping = false
        }
        guard stat.size > offset, let file = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? file.close() }
        do {
            try file.seek(toOffset: offset)
            guard let data = try file.read(upToCount: Int(min(65_536, stat.size - offset))) else { return [] }
            offset += UInt64(data.count)
            var events: [AgentEvent] = []
            for byte in data {
                if byte == 10 {
                    if !dropping, let event = AgentEvent.parse(partial) { events.append(event) }
                    partial.removeAll(keepingCapacity: true); dropping = false
                } else if !dropping {
                    if partial.count == maxLine {
                        partial.removeAll(keepingCapacity: true); dropping = true
                    } else { partial.append(byte) }
                }
            }
            return events
        } catch { return [] }
    }
}

extension JSONLTail {
    static func selfTest() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("notchping-\(UUID())")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let url = folder.appendingPathComponent("events.jsonl")
        let event = Data(#"{"agent":"Claude Code","state":"waiting_approval","summary":"Review changes","session":"one"}"#.utf8)
        try (event + Data([10])).write(to: url)
        var tail = JSONLTail(url)
        precondition(tail.read().isEmpty, "Do not replay on launch")
        func append(_ data: Data) throws {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        }
        try append(Data("invalid\n".utf8) + event)
        precondition(tail.read().isEmpty, "Wait for newline")
        try append(Data([10]))
        let legacy = tail.read()
        precondition(legacy == [AgentEvent("Claude Code", .waiting, "Review changes", session: "one")])
        let extended = #"{"agent":"Codex","state":"running","summary":"Working","bundleId":"com.apple.Terminal","app":"Terminal","pid":123,"cwd":"/tmp/a b"}"#
        try append(Data((extended + "\n").utf8))
        precondition(tail.read() == [AgentEvent("Codex", .running, "Working", bundleId: "com.apple.Terminal",
                                               app: "Terminal", pid: 123, cwd: "/tmp/a b")])
        precondition(tail.read().isEmpty, "Never duplicate")
        try (Data(repeating: 65, count: 9_000) + Data([10]) + event + Data([10])).write(to: url, options: .atomic)
        precondition(tail.read().map(\.id) == ["one"], "Handle rotation and oversized line")
        print("JSONL smoke tests passed")
    }
}
