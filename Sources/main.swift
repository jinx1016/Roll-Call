import AppKit
import SwiftUI

/// Roll Call: a floating widget listing every running Claude Code session.
///
/// 1. Claude Code hooks run `~/.rollcall/rollcall-send`, which sends each event to our Unix socket.
/// 2. `Store` turns events into session cards.
/// 3. Clicking Allow / Deny / an answer sends the decision back down the hook's own connection.
/// 4. When any session needs a decision, the widget comes back on screen even if it was hidden.
///
/// The widget has three sizes, and the window follows whichever one the content asks for:
/// a 44 pt **puck** at rest, a **peek** holding the one session that needs a decision, and
/// the full **panel**. It grows from its top-right corner, so it expands left and down from
/// wherever you parked it.

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    var server: SocketServer!
    var panel: FloatingPanel!
    var statusItem: NSStatusItem!
    var palette: Palette!
    var searchKeyOK = false
    var widgetKeyOK = false

    func applicationDidFinishLaunching(_ note: Notification) {
        let dir = NSHomeDirectory() + "/.rollcall"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        chmod(dir, 0o700)

        server = SocketServer(path: dir + "/sock")
        server.onMessage = { [weak self] m in self?.store.handle(conn: m.conn, headers: m.headers, body: m.body) }
        server.onGone = { [weak self] id in self?.store.connectionGone(id) }
        store.reply = { [weak self] conn, text in self?.server.reply(conn, text) }
        store.onHide = { [weak self] in self?.hidePanel() }
        // A decision is waiting: show the panel again. `orderFrontRegardless` on a
        // non-activating panel does not steal focus, so it never interrupts typing.
        store.onAttention = { [weak self] in
            self?.panel.orderFrontRegardless()
            self?.syncClock()
        }
        store.onSize = { [weak self] size in self?.setSize(size) }

        do {
            try server.start()
        } catch SocketServer.StartError.alreadyRunning {
            NSApp.terminate(nil)
            return
        } catch {
            let alert = NSAlert()
            alert.messageText = "Roll Call could not start"
            alert.informativeText = "Could not open \(dir)/sock (\(error))."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        buildPanel()
        watchPointer()
        syncClock()
        palette = Palette(store: store)
        store.onSearch = { [weak self] in self?.palette.show() }
        searchKeyOK = HotKeys.register(.search) { [weak self] in self?.palette.toggle() }
        widgetKeyOK = HotKeys.register(.widget) { [weak self] in self?.toggleWidget() }
        buildStatusItem()

        // Sessions that were already running send no event until their next prompt, so look them up.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = Running.scan()
            DispatchQueue.main.async { self?.store.restore(found) }
        }

        // Debug aid: `kill -USR1 <pid>` writes a one-line-per-session summary to ~/.rollcall/state.txt.
        signal(SIGUSR1, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        src.setEventHandler { [weak self] in
            guard let self = self else { return }
            let lines = self.store.sessions.map { s in
                "\(s.title) | \(s.status) | phase=\(s.phase) | steps=\(s.steps.count) todos=\(s.todos.count) "
                    + "| host=\(s.bundle) term=\(s.term) entry=\(s.entry) tty=\(s.tty) "
                    + "| prompts=\(s.permissions.count + (s.question == nil ? 0 : 1))"
            }
            let path = dir + "/state.txt"
            try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
            // The dump names every running session, its folder and what it is doing, so it is
            // yours to read and nobody else's on a shared Mac. `atomically` writes a new file
            // and renames it over the old one, so the mode has to be re-applied every time —
            // the same reason the search index does it on every write, in Index.swift.
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        }
        src.resume()
        debugSignal = src
    }

    private var debugSignal: DispatchSourceSignal?

    func applicationWillTerminate(_ note: Notification) {
        server?.stop()
    }

    private func buildPanel() {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Opens as the puck; the content tells us the moment it wants to be anything bigger.
        let side = Theme.puckBox
        // Offsets are to the visible face, not to the window, so the transparent margin around
        // the puck does not push it away from the corner.
        let frame = NSRect(x: screen.maxX - side - (16 - Theme.puckInset),
                           y: screen.maxY - side - (12 - Theme.puckInset),
                           width: side, height: side)
        panel = FloatingPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true

        let host = NSHostingView(rootView: RootView(store: store))
        host.sizingOptions = []
        panel.contentView = host
        panel.orderFrontRegardless()
    }

    /// Follow the content in both axes, keeping the top-right corner pinned, so the widget
    /// grows left and down from wherever it is parked rather than jumping to a fixed place.
    private func setSize(_ size: CGSize) {
        guard let panel = panel, size.width > 1, size.height > 1 else { return }
        let vis = (panel.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let w = min(size.width, max(120, vis.width - 24))
        let h = min(size.height, max(120, vis.height - 24))
        var f = panel.frame
        guard abs(f.width - w) > 0.5 || abs(f.height - h) > 0.5 else { return }

        // Decide the direction while we are still puck-sized: unfold toward the middle of
        // the screen, away from whichever edge the face is parked against. Once we have
        // started growing, keep it, so the window cannot change its mind mid-animation.
        if f.width <= Theme.puckBox + 1, !vis.isEmpty {
            store.growFromRight = f.midX > vis.midX
        }

        let right = f.maxX, left = f.minX, top = f.maxY
        f.size = CGSize(width: w, height: h)
        f.origin = CGPoint(x: store.growFromRight ? right - w : left, y: top - h)
        if !vis.isEmpty {   // never let a grown widget walk off the screen
            f.origin.x = min(max(f.origin.x, vis.minX + 8), vis.maxX - w - 8)
            f.origin.y = min(max(f.origin.y, vis.minY + 8), vis.maxY - h - 8)
        }
        panel.setFrame(f, display: true)
        panel.invalidateShadow()
    }

    /// The puck's eyes lean toward the pointer. Only the app delegate knows where the
    /// window actually is, so the tracking lives here and the view just reads `store.look`.
    private func watchPointer() {
        let update: (NSEvent) -> Void = { [weak self] _ in
            guard let self = self, let panel = self.panel,
                  self.store.surface == .puck, panel.isVisible else { return }
            let p = NSEvent.mouseLocation
            let c = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
            let far = hypot(p.x - c.x, p.y - c.y) > 220
            let v = far ? 0 : max(-1, min(1, (p.x - c.x) / 90))
            if abs(v - self.store.look) > 0.04 { self.store.look = v }
        }
        mouseMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved], handler: update),
            NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { update($0); return $0 },
        ].compactMap { $0 }
    }

    private var mouseMonitors: [Any] = []

    /// The motion clock only ticks while something is on screen to animate.
    private func syncClock() { MotionClock.shared.running(panel?.isVisible ?? false) }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "person.3.fill", accessibilityDescription: "Roll Call")
        let menu = NSMenu()
        let toggle = widgetKeyOK ? "Face / Full List  (\(Shortcut.widget.label))" : "Face / Full List"
        menu.addItem(withTitle: toggle, action: #selector(toggleWidget), keyEquivalent: "").target = self
        // A shortcut macOS refused is worse than no shortcut: the key just does nothing and there
        // is no way to tell that from a broken feature. Say so here, where you would go looking.
        let find = searchKeyOK ? "Search Sessions  (\(Shortcut.search.label))" : "Search Sessions"
        menu.addItem(withTitle: find, action: #selector(openSearch), keyEquivalent: "").target = self
        if !searchKeyOK {
            let note = NSMenuItem(title: "\(Shortcut.search.label) is taken by another app", action: nil, keyEquivalent: "")
            note.isEnabled = false
            menu.addItem(note)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open Roll Call", action: #selector(showPanel), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Hide Completely", action: #selector(hidePanel), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Roll Call", action: #selector(quit), keyEquivalent: "q").target = self
        statusItem.menu = menu
    }

    /// ⌃⇧R moves between the puck and the full list. The puck is the resting state now,
    /// so hiding Roll Call altogether is a menu item rather than the shortcut.
    @objc func openSearch() { palette.show() }

    @objc func toggleWidget() {
        if !panel.isVisible {
            panel.orderFrontRegardless()
        } else if store.surface == .panel {
            store.shrinkToPuck()
        } else {
            store.openPanel()
        }
        syncClock()
    }

    @objc func showPanel() {
        panel.orderFrontRegardless()
        store.openPanel()
        syncClock()
    }

    @objc func hidePanel() {
        panel.orderOut(nil)
        syncClock()
    }
    @objc func quit() { NSApp.terminate(nil) }
}

// MARK: - Entry point

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--snapshot"), args.count > i + 2 {
    // Render a demo state to a PNG, for checking the UI without opening the widget.
    Snapshot.render(state: args[i + 1], to: args[i + 2])
    exit(0)
}

if args.contains("--running") {
    // Print the sessions Roll Call would restore on start.
    for f in Running.scan() {
        print("\(f.id) | \(f.cwd) | tty=\(f.tty) | host=\(f.bundle) | \(f.busy ? "busy" : "idle")")
    }
    exit(0)
}

if args.contains("--index") {
    // Build the search index and report its shape. Deliberately prints counts and timing only,
    // never titles, folders or prompts — this runs against your real sessions.
    let t0 = Date()
    let entries = SessionIndex.buildForDebug()
    let ms = Int(Date().timeIntervalSince(t0) * 1000)
    let prompts = entries.reduce(0) { $0 + $1.prompts.count }
    print("indexed \(entries.count) sessions, \(prompts) prompts, in \(ms) ms")
    if let newest = entries.first { print("newest entry is \(Int(Date().timeIntervalSince(newest.lastUsed) / 3600)) h old") }
    exit(0)
}

if args.contains("--selftest") {
    Snapshot.selfTest()
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
