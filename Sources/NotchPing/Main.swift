import AppKit
import SwiftUI

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // On a notched display the island belongs above the menu-bar safe area.
        frameRect
    }
}

@MainActor
final class NotchPingApp: NSObject, NSApplicationDelegate {
    private let state = IslandState()
    private let panel = IslandPanel(contentRect: .zero,
                                    styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: true)
    private var statusItem: NSStatusItem?
    private var mouseTimer: Timer?
    private var eventTimer: Timer?
    private var watchTask: Task<Void, Never>?
    private let hooks = HookHelper()
    private var shrink: Task<Void, Never>?
    private var tail: JSONLTail?
    private var smokeFolder: URL?
    private var screen: NSScreen?
    private var anchor = NSPoint.zero
    private var hoverSince: Date?
    private var leaveSince: Date?

    func applicationDidFinishLaunching(_ note: Notification) {
        configurePanel()
        configureMenu()
        if CommandLine.arguments.contains("--ui-smoke") {
            smokeFolder = FileManager.default.temporaryDirectory.appendingPathComponent("notchping-ui-\(UUID())")
            state.testSilence = true
        }
        configureListener()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        screensChanged()
        mouseTimer = timer(1.0 / 24) { $0.trackMouse() }
        if CommandLine.arguments.contains("--ui-smoke") { smokeUI() }
    }

    private func timer(_ interval: TimeInterval, action: @escaping @MainActor (NotchPingApp) -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func configurePanel() {
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        // isFloatingPanel resets the window level. Apply the override last.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovable = false
        panel.acceptsMouseMovedEvents = true
        panel.animationBehavior = .none
        panel.identifier = NSUserInterfaceItemIdentifier("NotchPing.Island")
        let host = NSHostingView(rootView: IslandView(state: state))
        host.sizingOptions = []
        panel.contentView = host

        state.beforeChange = { [weak self] in self?.shrink?.cancel() }
        state.afterChange = { [weak self] in self?.animateHitArea() }
    }

    private func configureListener() {
        let fm = FileManager.default
        let dir = smokeFolder ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".notchping", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        } catch {
            NSLog("NotchPing cannot initialize event folder: %@", error.localizedDescription)
        }
        tail = JSONLTail(dir.appendingPathComponent("events.jsonl"))
        eventTimer = timer(0.25) { app in
            for event in app.tail?.read() ?? [] { app.state.receive(event) }
        }
        guard smokeFolder == nil else { return }
        do { try hooks.prepareScript() }
        catch { NSLog("NotchPing emitter: %@", error.localizedDescription) }
        watchTask = Task { [weak state] in
            let watcher = Watcher()
            while !Task.isCancelled, let state {
                let next = ContinuousClock.now + .milliseconds(2500)
                if let sample = await watcher.sample() {
                    state.reconcile(sample.agents, livePIDs: sample.livePIDs)
                }
                do { try await Task.sleep(until: next, clock: .continuous) } catch { return }
            }
        }
    }

    private func configureMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "circle.bottomhalf.filled", accessibilityDescription: "NotchPing")
        item.button?.image?.isTemplate = true
        item.button?.toolTip = "NotchPing"
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ selector: Selector?, key: String = "") -> NSMenuItem {
            let menuItem = NSMenuItem(title: title, action: selector, keyEquivalent: key)
            menuItem.target = self
            menu.addItem(menuItem)
            return menuItem
        }
        _ = add("Run 10s Demo Sequence", #selector(runDemo))
        menu.addItem(.separator())
        _ = add("Test Running", #selector(testRunning))
        _ = add("Test Waiting for Approval", #selector(testWaiting))
        _ = add("Test Done", #selector(testDone))
        menu.addItem(.separator())
        _ = add("Install Claude Code Hook", #selector(installClaude))
        _ = add("Uninstall Claude Code Hook", #selector(uninstallClaude))
        _ = add("Copy Codex / CLI One-Liner", #selector(copyCommand))
        menu.addItem(.separator())
        let mute = add("Mute Sounds", #selector(toggleMute(_:)))
        mute.state = state.muted ? .on : .off
        add("Launch at Login (Not Available Yet)", nil).isEnabled = false
        menu.addItem(.separator())
        _ = add("Quit NotchPing", #selector(quit), key: "q")
        item.menu = menu
        statusItem = item
    }

    @objc private func runDemo() { state.runDemo() }
    @objc private func testRunning() { state.trigger(.running) }
    @objc private func testWaiting() { state.trigger(.waiting) }
    @objc private func testDone() { state.trigger(.completed) }
    @objc private func installClaude() { performHookAction { try hooks.configureClaude(installing: true) } }
    @objc private func uninstallClaude() { performHookAction { try hooks.configureClaude(installing: false) } }
    @objc private func copyCommand() {
        performHookAction {
            try hooks.prepareScript()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(HookHelper.oneLiner, forType: .string)
        }
    }
    private func performHookAction(_ action: () throws -> Void) {
        do { try action() }
        catch { NSAlert(error: error).runModal() }
    }
    @objc private func toggleMute(_ sender: NSMenuItem) {
        state.muted.toggle()
        sender.state = state.muted ? .on : .off
    }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func screensChanged() {
        if let candidate = screenAtPointer() ?? NSScreen.main { place(on: candidate) }
        else { panel.orderOut(nil) }
    }

    private func screenAtPointer() -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(pointer) }
    }

    private func place(on screen: NSScreen) {
        self.screen = screen
        shrink?.cancel()
        let top = screen.safeAreaInsets.top
        let left = screen.auxiliaryTopLeftArea
        let right = screen.auxiliaryTopRightArea
        let notch = (right?.minX ?? 0) - (left?.maxX ?? 0)
        let physical = top > 0 && left != nil && right != nil && notch > 0
        let center = physical ? ((left?.maxX ?? 0) + (right?.minX ?? 0)) / 2 : screen.frame.midX

        state.wideWidth = min(386, screen.frame.width - 24)
        state.topInset = physical ? top : 0
        state.compactWidth = physical ? min(state.wideWidth, ceil(notch) + 110) : 150
        let fullWidthHalf = state.wideWidth / 2
        anchor = NSPoint(x: min(max(center, screen.frame.minX + fullWidthHalf), screen.frame.maxX - fullWidthHalf),
                         y: physical ? screen.frame.maxY : min(screen.frame.maxY - 7, screen.visibleFrame.maxY - 5))
        resize(state.targetWidth, state.targetHeight)
        panel.orderFrontRegardless()
    }

    private func resize(_ width: CGFloat, _ height: CGFloat) {
        panel.setFrame(NSRect(x: anchor.x - width / 2, y: anchor.y - height - 14,
                              width: width, height: height + 14),
                       display: true, animate: false)
    }

    private func animateHitArea() {
        guard screen != nil else { return }
        let width = state.targetWidth, height = state.targetHeight
        let oldWidth = panel.frame.width, oldHeight = panel.frame.height - 14
        if state.reduceMotion { resize(width, height); return }
        // Grow the backing surface before the spring settles. Shrink after it to avoid clipping.
        resize(max(oldWidth, width), max(oldHeight, height))
        shrink = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(440)) } catch { return }
            self?.resize(width, height)
        }
    }

    private func trackMouse() {
        guard let screen else { return }
        let pointer = NSEvent.mouseLocation
        if !screen.frame.contains(pointer), let next = screenAtPointer() {
            state.setHovered(false)
            hoverSince = nil; leaveSince = nil
            place(on: next)
            return
        }
        let width = state.hovered ? state.targetWidth : state.compactWidth
        let height = state.hovered ? state.targetHeight : state.compactHeight
        let hit = NSRect(x: anchor.x - width / 2, y: anchor.y - height, width: width, height: height)
            .insetBy(dx: state.hovered ? -5 : 0, dy: state.hovered ? -5 : 1)
        let now = Date()
        if hit.contains(pointer) {
            leaveSince = nil
            if hoverSince == nil { hoverSince = now }
            if !state.hovered, now.timeIntervalSince(hoverSince ?? now) > 0.12 { state.setHovered(true) }
        } else {
            hoverSince = nil
            if leaveSince == nil { leaveSince = now }
            if state.hovered, now.timeIntervalSince(leaveSince ?? now) > 0.22 { state.setHovered(false) }
        }
    }

    private func smokeUI() {
        mouseTimer?.invalidate()
        Task { @MainActor in
            guard let screen else { fatalError("No GUI screen available for smoke test") }
            let focus = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard let smokeFolder else { fatalError("Missing smoke-test event folder") }
            defer { try? FileManager.default.removeItem(at: smokeFolder) }
            precondition(panel.isVisible && !panel.canBecomeKey && !panel.canBecomeMain)
            precondition(panel.styleMask.contains(.nonactivatingPanel))
            precondition(abs(panel.frame.midX - anchor.x) < 1 && panel.frame.maxY <= screen.frame.maxY)
            if state.topInset > 0 {
                precondition(panel.frame.maxY == screen.frame.maxY, "Notched panel must touch the top edge")
            }
            state.trigger(.running)
            precondition(state.activeCount == 1 && state.alert == nil)
            state.setHovered(true)
            precondition(panel.level.rawValue > NSWindow.Level.statusBar.rawValue)
            precondition(state.targetWidth == state.wideWidth)
            if state.topInset > 0 {
                precondition(panel.frame.maxY == screen.frame.maxY, "Expansion must preserve the top edge")
            }
            state.setHovered(false)
            let fixture = #"{"agent":"Claude Code","state":"waiting_approval","summary":"Smoke test: review changes","session":"smoke"}"#
            try! Data((fixture + "\n").utf8).write(to: smokeFolder.appendingPathComponent("events.jsonl"))
            try? await Task.sleep(for: .milliseconds(850))
            precondition(state.alert?.id == "smoke" && state.alert?.event.state == .waiting, "File event must trigger approval")
            precondition(panel.level.rawValue > NSWindow.Level.statusBar.rawValue)
            state.trigger(.completed)
            precondition(state.alert?.event.state == .completed)
            try? await Task.sleep(for: .milliseconds(5_350))
            precondition(state.alert?.event.state == .waiting, "Approval should resurface")
            state.dismiss()
            try? await Task.sleep(for: .milliseconds(500))
            precondition(state.alert == nil && abs(panel.frame.width - state.compactWidth) < 1)
            let afterFocus = NSWorkspace.shared.frontmostApplication?.processIdentifier
            print("UI state smoke passed. frontmost unchanged=\(focus == afterFocus); notch inset=\(state.topInset)")
            NSApp.stop(nil)
            NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
        }
    }
}

@main
struct EntryPoint {
    @MainActor static func main() throws {
        let args = CommandLine.arguments.dropFirst()
        if args.first == "--emit" {
            do { try HookHelper.emit(Array(args.dropFirst())) }
            catch {
                FileHandle.standardError.write(Data("NotchPing: \(error.localizedDescription)\n".utf8))
                exit(1)
            }
            return
        }
        if args.first == "--self-test" {
            try JSONLTail.selfTest()
            try HookHelper.selfTest()
            try IslandState.selfTest()
            return
        }
        let app = NSApplication.shared
        let delegate = NotchPingApp()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
