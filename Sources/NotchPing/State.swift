import AppKit
import SwiftUI

@MainActor
final class IslandState: ObservableObject {
    struct Session: Identifiable {
        let event: AgentEvent
        let start: Date
        let changed: Date
        var id: String { event.id }
        var elapsedUntil: Date? { event.state == .completed ? changed : nil }
    }
    @Published private var reported: [Session] = []
    @Published private var detected: [Session] = []
    private var covered = Set<String>()
    var sessions: [Session] { reported + detected }
    @Published private(set) var alert: Session?
    @Published private(set) var hovered = false
    @Published private(set) var jumpHint: String?
    @Published var compactWidth: CGFloat = 150
    @Published var topInset: CGFloat = 0
    @Published var wideWidth: CGFloat = 386
    var beforeChange: (() -> Void)?
    var afterChange: (() -> Void)?
    var testSilence = false
    var muted = UserDefaults.standard.bool(forKey: "muted") {
        didSet { UserDefaults.standard.set(muted, forKey: "muted") }
    }
    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var spring: Animation? { reduceMotion ? nil : .spring(response: 0.39, dampingFraction: 0.78) }
    var compactHeight: CGFloat { topInset > 0 ? max(36, topInset + 7) : 33 }
    var activeCount: Int { sessions.filter { $0.event.state != .completed }.count }
    var accent: Phase {
        alert?.event.state ?? (sessions.contains { $0.event.state == .running } ? .running : sessions.first?.event.state ?? .running)
    }
    var visibleSessions: [Session] {
        let ordered = sessions.sorted {
            if $0.event.state == $1.event.state { return $0.changed > $1.changed }
            return Self.priority($0.event.state) < Self.priority($1.event.state)
        }
        return Array(ordered.prefix(3))
    }
    var targetWidth: CGFloat { hovered ? wideWidth : alert != nil ? min(350, wideWidth) : compactWidth }
    var targetHeight: CGFloat {
        if hovered { return compactHeight + 42 + CGFloat(max(visibleSessions.count, 1)) * 58 + (jumpHint == nil ? 0 : 23) }
        if alert != nil { return compactHeight + 63 }
        return compactHeight
    }

    private var dismissed: Set<String> = []
    private var finishTimer: Task<Void, Never>?
    private var recentTimer: Task<Void, Never>?
    private var demo: Task<Void, Never>?

    private static func priority(_ phase: Phase) -> Int {
        switch phase { case .waiting: 0; case .running: 1; case .completed: 2 }
    }
    private func change(_ body: () -> Void) {
        beforeChange?()
        withAnimation(spring, body)
        afterChange?()
    }
    private func pending() -> Session? {
        reported.first { $0.event.state == .waiting && !dismissed.contains($0.id) }
    }

    func setHovered(_ value: Bool) {
        guard hovered != value else { return }
        change { hovered = value; if !value { jumpHint = nil } }
    }

    private func covers(_ event: AgentEvent, _ process: AgentEvent) -> Bool {
        guard event.session?.hasPrefix("demo-") != true,
              HostResolver.canonical(event.agent) == HostResolver.canonical(process.agent) else { return false }
        if let pid = event.pid, pid == process.pid { return true }
        if let host = event.bundleId, let other = process.bundleId { return host == other }
        if let app = event.app, let other = process.app {
            return HostResolver.canonical(app) == HostResolver.canonical(other)
        }
        return event.pid == nil || process.pid == nil
    }

    // A Stop event covers the rest of this process lifetime, even after its card expires.
    func reconcile(_ agents: [AgentEvent], livePIDs: Set<pid_t>) {
        let expired = reported.filter {
            guard $0.id.hasPrefix("notchping-claude-"), let pid = $0.event.pid else { return false }
            return $0.event.state != .completed && !livePIDs.contains(pid)
        }
        covered.formIntersection(agents.map(\.id))
        let visible = agents.filter { process in
            if covered.contains(process.id) { return false }
            let matched = reported.contains { session in
                if let pid = session.event.pid, !livePIDs.contains(pid) { return false }
                return covers(session.event, process)
            }
            if matched { covered.insert(process.id) }
            return !matched
        }
        guard !expired.isEmpty || visible != detected.map(\.event) else { return }
        let now = Date()
        change {
            for item in expired {
                reported.removeAll { $0.id == item.id }
                dismissed.remove(item.id)
                if alert?.id == item.id { alert = pending() }
            }
            detected = visible.map { event in
                detected.first { $0.event == event } ?? Session(event: event, start: now, changed: now)
            }
        }
    }

    func receive(_ event: AgentEvent) {
        let now = Date()
        let previous = reported.first { $0.id == event.id }
        let repeated = previous?.event.state == event.state && previous?.event.summary == event.summary
        let start = (previous?.event.state != .completed ? previous?.start : nil) ?? now
        let session = Session(event: event, start: start, changed: now)
        change {
            let superseded = detected.filter { covers(event, $0.event) }
            if !superseded.isEmpty {
                covered.formUnion(superseded.map(\.id))
                detected.removeAll { covered.contains($0.id) }
            }
            reported.removeAll { $0.id == event.id }
            reported.insert(session, at: 0)
            if reported.count > 24 { reported.removeLast(reported.count - 24) }
            dismissed = dismissed.intersection(Set(reported.map(\.id)))
            if repeated {
                if alert?.id == event.id { alert = session }
                return
            }
            dismissed.remove(event.id)
            if event.state != .running {
                alert = session
            } else if alert?.id == session.id {
                finishTimer?.cancel()
                alert = pending()
            }
        }
        if event.state == .completed { scheduleRecentCleanup() }
        guard event.state != .running, !repeated else { return }
        finishTimer?.cancel()
        if !muted && !testSilence {
            let sound = NSSound(named: event.state == .waiting ? "Tink" : "Glass")
            if sound?.play() != true { NSSound.beep() }
        }
        if event.state == .completed {
            finishTimer = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self else { return }
                change { alert = pending() }
            }
        }
    }

    private func scheduleRecentCleanup() {
        recentTimer?.cancel()
        recentTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard let self else { return }
            change { reported.removeAll { $0.event.state == .completed } }
        }
    }

    func dismiss() {
        finishTimer?.cancel()
        change {
            if let alert, alert.event.state == .waiting { dismissed.insert(alert.id) }
            alert = pending()
        }
    }

    func jump(_ session: Session) {
        guard let target = HostResolver.target(for: session.event),
              target.isActive || target.activate(options: []) else {
            jumpFailed(session)
            return
        }
        Task { [weak self] in
            for _ in 0..<12 {
                if target.isActive { self?.finishJump(session); return }
                try? await Task.sleep(for: .milliseconds(50))
            }
            self?.jumpFailed(session)
        }
    }

    private func jumpFailed(_ session: Session) {
        change {
            hovered = true
            jumpHint = "Couldn’t switch to \(session.event.app ?? session.event.agent)"
        }
    }

    func finishJump(_ session: Session) {
        change {
            hovered = false
            jumpHint = nil
            guard reported.contains(where: { $0.id == session.id && $0.changed == session.changed }) else { return }
            if session.event.state == .waiting {
                reported.removeAll { $0.id == session.id }
                dismissed.remove(session.id)
            }
            if alert?.id == session.id {
                finishTimer?.cancel()
                alert = pending()
            }
        }
    }

    func trigger(_ phase: Phase) {
        demo?.cancel()
        switch phase {
        case .running: receive(AgentEvent("Codex", .running, "Refactoring the project index", session: "demo-codex"))
        case .waiting: receive(AgentEvent("Claude Code", .waiting, "Review changes before running tests", session: "demo-claude"))
        case .completed: receive(AgentEvent("Codex", .completed, "PR Ready", session: "demo-codex"))
        }
    }

    func runDemo() {
        demo?.cancel()
        finishTimer?.cancel()
        change {
            reported.removeAll { $0.id.hasPrefix("demo-") }
            dismissed.subtract(["demo-codex", "demo-claude"])
            if alert?.id.hasPrefix("demo-") == true { alert = pending() }
        }
        receive(AgentEvent("Codex", .running, "Refactoring the project index", session: "demo-codex"))
        demo = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.receive(AgentEvent("Claude Code", .waiting, "Review changes before running tests", session: "demo-claude"))
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            // The scripted approval has resolved. No real approval or tool action is performed.
            if let self {
                _ = dismissed.insert("demo-claude")
                change { reported.removeAll { $0.id == "demo-claude" } }
                receive(AgentEvent("Codex", .completed, "PR Ready", session: "demo-codex"))
            }
        }
    }
}
