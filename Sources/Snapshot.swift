import AppKit
import SwiftUI

/// Renders the widget with made-up sessions to a PNG
/// (`RollCall --snapshot puck|peek|peek-working|list|detail|permission|question|question-long|idle|idle-all|quiet|empty out.png`).
/// Only used to check the look of the UI; it never touches real sessions.
enum Snapshot {
    static func demoStore(_ state: String) -> Store {
        let store = Store()
        store.soundOn = false
        store.remembersFilter = false
        store.surface = .panel   // most states are of the full list
        store.showAll = false   // not whatever this machine remembers, so snapshots stay stable
        store.frontmostBundle = { "" }

        func feed(_ sid: String, _ event: String, _ extra: [String: Any] = [:], wait: Bool = false, conn: Int = 0) {
            var obj: [String: Any] = ["session_id": sid, "hook_event_name": event, "cwd": "/Users/demo/\(sid)"]
            extra.forEach { obj[$0] = $1 }
            let body = try! JSONSerialization.data(withJSONObject: obj)
            store.handle(conn: conn, headers: ["mode": wait ? "wait" : "event", "bundle": "com.apple.Terminal",
                                               "tty": "ttys001"], body: body)
        }
        func todos(_ done: Int, _ total: Int, _ current: String) -> [String: Any] {
            let list: [[String: Any]] = (0..<total).map { n in
                ["content": n == done ? current : "Step \(n + 1)",
                 "status": n < done ? "completed" : (n == done ? "in_progress" : "pending")]
            }
            return ["tool_name": "TodoWrite", "tool_input": ["todos": list]]
        }
        func bash(_ id: String, _ cmd: String, _ desc: String) -> [String: Any] {
            ["tool_name": "Bash", "tool_use_id": id, "tool_input": ["command": cmd, "description": desc]]
        }

        feed("api-server", "UserPromptSubmit", ["prompt": "Fix the failing login test"])
        feed("api-server", "PreToolUse", todos(4, 7, "Running tests"))
        feed("api-server", "PreToolUse", ["tool_name": "Read", "tool_use_id": "a1", "tool_input": ["file_path": "/x/auth.py"]])
        feed("api-server", "PostToolUse", ["tool_name": "Read", "tool_use_id": "a1"])
        feed("api-server", "PreToolUse", ["tool_name": "Edit", "tool_use_id": "a2", "tool_input": ["file_path": "/x/login_service.py"]])
        feed("api-server", "PostToolUse", ["tool_name": "Edit", "tool_use_id": "a2"])
        feed("api-server", "PreToolUse", bash("a3", "pytest tests/auth -q", "Running auth tests"))

        feed("web-app", "UserPromptSubmit", ["prompt": "Review the settings page"])
        feed("web-app", "PreToolUse", todos(2, 5, "Reading settings.tsx"))
        feed("web-app", "PreToolUse", ["tool_name": "Read", "tool_use_id": "b1", "tool_input": ["file_path": "/x/settings.tsx"]])

        feed("deploy-scripts", "UserPromptSubmit", ["prompt": "Check the deploy script"])
        feed("deploy-scripts", "PreToolUse", todos(4, 6, "Checking the dry run"))
        feed("deploy-scripts", "PreToolUse", bash("c1", "./deploy.sh --dry-run", "Dry run of the deploy"))

        feed("docs-site", "UserPromptSubmit", ["prompt": "Draft the setup guide"])
        feed("docs-site", "PreToolUse", todos(3, 5, "Writing the draft"))
        feed("docs-site", "PreToolUse", ["tool_name": "Write", "tool_use_id": "d1", "tool_input": ["file_path": "/x/setup.md"]])

        switch state {
        case "permission", "peek":
            feed("deploy-scripts", "PermissionRequest",
                 ["tool_name": "Bash", "tool_input": ["command": "./deploy.sh --dry-run"]], wait: true, conn: 1)
            if state == "peek" {
                store.surface = .peek
                store.peekID = store.sessions.first { $0.needsAttention }?.id
            }
        case "question":
            feed("web-app", "PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": ["questions": [[
                "header": "Scope", "question": "Which pages should I review?", "multiSelect": false,
                "options": [["label": "Settings only"], ["label": "Profile only"], ["label": "Both"]],
            ]]]], wait: true, conn: 2)
        case "empty":
            // Nothing has ever reported in: the very first launch.
            store.sessions.removeAll()
        case "search":
            // Invented sessions. `frozen` stops the index ever reading your real ones.
            store.index.frozen = true
            let day = 86_400.0
            store.index.entries = [
                e("Fixing the auth test suite", "/Users/demo/api-server", 0.4 * day, "Fix the failing auth tests"),
                e("Settings page", "/Users/demo/web-app", 1.2 * day, "Add a settings page"),
                e("Friday deploy dry run", "/Users/demo/infra/deploy-scripts", 3.0 * day, "Dry run the deploy before Friday"),
                // No title in the transcript: the folder stands in. 23% of real sessions look like this.
                e("", "/Users/demo/docs-site", 6.5 * day, "Rewrite the setup guide for the new installer"),
                e("Rotated archives", "/Users/demo/log-parser", 11.0 * day, "Parse the rotated archives too"),
                e("Backfilling created_at", "/Users/demo/migrations", 23.0 * day, "Backfill the created_at column"),
            ]
        case "puck":
            store.surface = .puck
        case "puck-waiting":
            // The state that hid a clipping bug for a whole release: the glow and the hover
            // scale draw outside the 44 pt face, so this has to render at true window size.
            feed("api-server", "PermissionRequest",
                 ["tool_name": "Bash", "tool_input": ["command": "./deploy.sh --dry-run"]],
                 wait: true, conn: 1)
            store.surface = .puck
        case "quiet":
            // Every session open but idle — the state the Active filter has to explain.
            feed("old-branch", "SessionStart")
            feed("archive-tool", "SessionStart")
            store.sessions.removeAll { $0.isActive }
        case "idle", "idle-all":
            // Two sessions that are open but doing nothing: `SessionStart` with no prompt.
            feed("old-branch", "SessionStart")
            feed("archive-tool", "SessionStart")
            store.showAll = state == "idle-all"
        case "peek-working":
            // No prompt, just work in progress: the strip that says which session and how far.
            store.surface = .peek
            store.peekID = store.sessions.first { $0.title == "api-server" }?.id
        case "question-long":
            // The worst case the tool actually allows: four long labels across two questions.
            // This state had the Send bug in it the whole time and did not show it: a snapshot
            // renders the card untouched, and an untouched Send is *correctly* dim. What was
            // reported is one question answered and Send still dead — a state no still reaches.
            feed("web-app", "PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": ["questions": [
                ["header": "Scope", "question": "Which migration path?", "multiSelect": false,
                 "options": [["label": "Use the existing migration script (Recommended)"],
                             ["label": "Write a fresh one"], ["label": "Skip migrations for now"],
                             ["label": "Ask me again after the schema lands"]]],
                ["header": "Depth", "question": "How carefully should I review it?", "multiSelect": false,
                 "options": [["label": "Skim for obvious breakage"], ["label": "Line by line"]]],
            ]]], wait: true, conn: 3)
        case "detail":
            store.selected = "api-server"
        default:
            break
        }
        return store
    }

    /// Prints the exact text the widget would hand back to Claude Code for each button.
    static func selfTest() {
        for (state, sid) in [("permission", "deploy-scripts"), ("question", "web-app")] {
            for choice in ["yes", "no", "handoff"] {
                let store = demoStore(state)
                store.reply = { _, text in print("\(state)/\(choice): \(text.isEmpty ? "<no output, normal prompt is used>" : text)") }
                if choice == "handoff" {
                    if let i = store.sessions.firstIndex(where: { $0.id == sid }) { store.sessions[i].bundle = "none.such.app" }
                    store.handOff(sid)
                } else if state == "permission" {
                    store.decide(sid, allow: choice == "yes")
                } else if choice == "yes" {
                    store.answer(sid, selections: [0: ["Settings only"]])
                }
            }
        }
    }

    /// One invented search entry, with the lowercased fields the matcher uses filled in.
    private static func e(_ title: String, _ cwd: String, _ ago: Double, _ prompt: String) -> SessionEntry {
        var x = SessionEntry(id: UUID().uuidString, title: title, cwd: cwd,
                             lastUsed: Date().addingTimeInterval(-ago), prompts: [prompt])
        x.head = (title + " " + cwd).lowercased()
        x.body = prompt.lowercased()
        return x
    }

    static func render(state: String, to path: String) {
        let store = demoStore(state)
        // The puck renders at exactly the size of its own window, with no padding and nothing
        // behind it. Padding would give the glow room the real window does not have, which is
        // precisely how a clipped glow shipped: every state looked right in a PNG.
        if state == "search" {
            // The palette is its own window, so it renders on its own, at its real width.
            let v = PaletteView(store: store, index: store.index, close: {})
                .frame(width: 700).fixedSize(horizontal: false, vertical: true)
                .padding(20).background(Color(hex: 0x0E0E10))
            renderHost(NSHostingView(rootView: v), to: path)
            return
        }
        let puck = store.surface == .puck
        let w = puck ? Theme.puckBox : Theme.width
        let view = RootView(store: store).frame(width: w)
            .padding(puck ? 0 : 20)
            .background(puck ? Color.clear : Color(hex: 0x0E0E10))
        renderHost(NSHostingView(rootView: view), to: path)
    }

    private static func renderHost(_ host: NSHostingView<some View>, to path: String) {
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }
}
