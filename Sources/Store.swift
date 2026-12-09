import AppKit
import Foundation

// MARK: - Data

enum Phase { case working, idle, done, permission, question }

/// How much of Roll Call is on screen. The puck is the resting state: the widget is
/// always present, but at 44 x 44 instead of 348 x 400.
enum Surface {
    case puck     // the face alone
    case peek     // one card — the session that needs a decision, and nothing else
    case panel    // the full list
}
enum StepKind { case terminal, edit, read, search, web, agent, other }
enum StepState { case running, done, failed }

struct Step: Identifiable {
    let id: String
    var kind: StepKind
    var title: String
    var state: StepState
}

struct Todo: Identifiable {
    var id: String
    var content: String
    var status: String  // pending | in_progress | completed
}

struct PermissionPrompt {
    let conn: Int
    let tool: String
    let summary: String
}

struct QuestionItem: Identifiable {
    let id: Int
    let header: String
    let question: String
    let options: [String]
    let multi: Bool
}

struct QuestionPrompt {
    let conn: Int
    let items: [QuestionItem]
    let input: [String: Any]
}

struct SessionState: Identifiable {
    let id: String
    var colorIndex: Int
    /// Fixed per session, so two faces never blink on the same beat.
    var seed: Double = 0
    /// Bumped every time a step finishes; the mascot hops once per change.
    var bobTick = 0
    /// When this session last started working or asking. The widget follows the newest.
    var activeAt = Date.distantPast
    var cwd = ""
    var customTitle: String?
    var prompt = ""
    var phase: Phase = .idle
    var status = "Ready"
    var note: String?            // short result line, e.g. "Allowed ✓"
    var steps: [Step] = []
    var todos: [Todo] = []
    var termCmd = ""
    var termOut = ""
    var tty = ""
    var bundle = ""
    var term = ""
    var entry = ""
    var permissions: [PermissionPrompt] = []
    var question: QuestionPrompt?

    var title: String {
        if let t = customTitle, !t.isEmpty { return t }
        let name = (cwd as NSString).lastPathComponent
        return name.isEmpty ? "Claude Code" : name
    }

    var needsAttention: Bool { phase == .permission || phase == .question }

    /// Is anything going on in this session? False only for one sitting at "Ready": no turn in
    /// flight and nothing waiting for you. These are the sessions the Active filter hides.
    var isActive: Bool { phase != .idle }

    /// Doing something right now, or waiting on you. `.done` is finished, not busy.
    var isBusy: Bool { phase == .working || needsAttention }

    var isVSCodeFamily: Bool {
        let b = bundle.lowercased()
        return term == "vscode" || entry.contains("vscode") || b.contains("vscode")
            || b.contains("vscodium") || b.contains("cursor") || b.contains("windsurf")
    }

    var hostLabel: String { isVSCodeFamily ? "VS Code" : "Terminal" }

    /// (done, total, label, fraction). Fraction is nil when there is no plan to measure against.
    var progress: (count: String, label: String, fraction: Double?) {
        if !todos.isEmpty {
            let done = todos.filter { $0.status == "completed" }.count
            let current = todos.first { $0.status == "in_progress" }?.content
                ?? (done == todos.count ? "All done" : todos.first { $0.status != "completed" }?.content ?? "")
            return ("\(done)/\(todos.count)", current, Double(done) / Double(todos.count))
        }
        let n = steps.count
        let label = n == 1 ? "step" : "steps"
        return ("\(n)", label, phase == .done ? 1 : nil)
    }
}

// MARK: - Store

/// Holds every session the widget knows about and turns hook events into state.
/// Main thread only.
final class Store: ObservableObject {
    @Published var surface: Surface = .puck
    /// Which session the peek is showing.
    @Published var peekID: String?
    /// True while the pointer is over the widget. Freezes row order so a card never
    /// moves out from under the cursor between aiming at it and clicking.
    @Published var pointerInside = false {
        didSet {
            frozen = pointerInside ? ordered().map(\.id) : nil
            if !pointerInside { autoSurface() }   // apply anything we held back
        }
    }
    private var frozen: [String]?

    @Published var sessions: [SessionState] = []
    @Published var selected: String?
    @Published var soundOn = true

    /// Every past session, for the search window. Built in the background and cached on disk.
    let index = SessionIndex()
    var onSearch: (() -> Void)?

    /// false (the default) lists only active sessions; true also lists the idle ones.
    /// Remembered across restarts, because it is a preference and not a mode.
    @Published var showAll = UserDefaults.standard.bool(forKey: Store.showAllKey) {
        didSet { if remembersFilter { UserDefaults.standard.set(showAll, forKey: Store.showAllKey) } }
    }
    private static let showAllKey = "showAllSessions"

    /// Snapshots set this false so rendering a demo never writes to the real preferences.
    var remembersFilter = true

    var reply: ((Int, String) -> Void)?
    var onHide: (() -> Void)?
    /// Called when a session needs a decision, so the window can be put back on screen.
    var onAttention: (() -> Void)?
    /// The content's measured size, so the window can follow it in both axes.
    var onSize: ((CGSize) -> Void)?
    /// Which way the widget unfolds. The window pins that edge and the content is laid
    /// out against it, so growing right-to-left does not look like it starts on the left.
    @Published var growFromRight = true
    /// −1…1: how far the puck's eyes lean toward the pointer. Set by the app delegate,
    /// which is the only thing that knows where the window is on screen.
    @Published var look: CGFloat = 0
    var frontmostBundle: () -> String = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }

    private var created = 0

    func session(_ id: String) -> SessionState? { sessions.first { $0.id == id } }

    /// The sessions the widget lists: filtered, then needs-you first.
    var visibleSessions: [SessionState] { ordered() }

    /// How many sessions the filter is hiding right now.
    var hiddenCount: Int { showAll ? 0 : sessions.count - sessions.filter { $0.isActive }.count }

    /// Everyone waiting on a decision, in the order they asked.
    var waiting: [SessionState] { sessions.filter { $0.needsAttention } }

    /// Any session working or waiting on you. When this goes false the widget shrinks
    /// back to the face.
    var busyNow: Bool { sessions.contains { $0.isBusy } }

    /// The one session the widget should be showing: whoever is waiting on you, else
    /// whoever started working most recently.
    var focus: SessionState? {
        waiting.first ?? sessions.filter { $0.phase == .working }.max { $0.activeAt < $1.activeAt }
    }

    private func rank(_ s: SessionState) -> Int {
        if s.needsAttention { return 0 }
        if s.phase == .working { return 1 }
        if s.phase == .done { return 2 }
        return 3
    }

    private func ordered() -> [SessionState] {
        let base = showAll ? sessions : sessions.filter { $0.isActive }
        if let f = frozen {
            // Hold the order the pointer arrived to; anything new goes on the end.
            return base.sorted { (f.firstIndex(of: $0.id) ?? .max) < (f.firstIndex(of: $1.id) ?? .max) }
        }
        return base.enumerated()
            .sorted { a, b in
                rank(a.element) == rank(b.element) ? a.offset < b.offset
                                                   : rank(a.element) < rank(b.element)
            }
            .map(\.element)
    }

    // MARK: Events from hooks

    func handle(conn: Int, headers: [String: String], body: Data) {
        let wait = headers["mode"] == "wait"
        var consumed = false
        defer { if wait && !consumed { reply?(conn, "") } }

        guard let obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let sid = obj["session_id"] as? String,
              let event = obj["hook_event_name"] as? String else { return }

        if event == "SessionEnd" {
            remove(sid)
            return
        }

        // Events that are allowed to (re)create a card.
        let creates: Set<String> = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest"]
        var idx = sessions.firstIndex { $0.id == sid }
        if idx == nil {
            guard creates.contains(event) else { return }
            sessions.append(SessionState(id: sid, colorIndex: created, seed: Self.seed(sid)))
            created += 1
            idx = sessions.count - 1
        }
        guard let i = idx else { return }

        var s = sessions[i]
        if let cwd = obj["cwd"] as? String, !cwd.isEmpty { s.cwd = cwd }
        if let t = obj["session_title"] as? String, !t.isEmpty { s.customTitle = t }
        for (key, path) in [("tty", \SessionState.tty), ("bundle", \SessionState.bundle),
                            ("term", \SessionState.term), ("entry", \SessionState.entry)] {
            if let v = headers[key], !v.isEmpty { s[keyPath: path] = v }
        }

        let tool = obj["tool_name"] as? String ?? ""
        let input = obj["tool_input"] as? [String: Any] ?? [:]
        let userIsThere = !s.bundle.isEmpty && frontmostBundle() == s.bundle
        var alert = false

        switch event {
        case "SessionStart":
            if s.steps.isEmpty { s.phase = .idle; s.status = "Ready" }

        case "UserPromptSubmit":
            s.prompt = obj["prompt"] as? String ?? ""
            s.phase = .working
            s.status = "Thinking…"
            s.note = nil
            s.steps = []

        case "PreToolUse":
            if tool == "AskUserQuestion" {
                alert = s.phase != .question
                s.phase = .question
                s.status = "asks a question"
                if wait && !userIsThere, let q = Self.questionPrompt(conn: conn, input: input) {
                    if let old = s.question { reply?(old.conn, "") }
                    s.question = q
                    consumed = true
                }
            } else if Self.planTools.contains(tool) {
                applyPlanTool(tool, input, &s)
            } else {
                let d = Self.describe(tool, input)
                let id = obj["tool_use_id"] as? String ?? UUID().uuidString
                s.steps.append(Step(id: id, kind: d.kind, title: d.title, state: .running))
                if s.steps.count > 60 { s.steps.removeFirst(s.steps.count - 60) }
                s.phase = .working
                s.status = d.doing
                s.note = nil
                if tool == "Bash" {
                    s.termCmd = input["command"] as? String ?? ""
                    s.termOut = ""
                }
            }

        case "PermissionRequest":
            if tool == "AskUserQuestion" {
                // Reached only when the question was left to the terminal / VS Code.
                s.phase = .question
                s.status = "asks a question"
            } else {
                alert = s.phase != .permission
                s.phase = .permission
                s.status = "needs permission"
                if wait && !userIsThere {
                    s.permissions.append(PermissionPrompt(conn: conn, tool: tool,
                                                          summary: Self.permissionSummary(tool, input)))
                    consumed = true
                }
            }

        case "PostToolUse", "PostToolUseFailure":
            let failed = event == "PostToolUseFailure"
            let id = obj["tool_use_id"] as? String
            if let k = s.steps.lastIndex(where: { id != nil ? $0.id == id : $0.state == .running }) {
                s.steps[k].state = failed ? .failed : .done
                s.bobTick &+= 1   // one hop per finished step: motion that means something
            }
            if tool == "Bash" {
                s.termOut = failed ? Self.tail(obj["error"] as? String ?? "failed")
                                   : Self.tail(Self.outputText(obj["tool_response"]))
            }
            if tool == "AskUserQuestion" { s.question = nil }
            if s.permissions.isEmpty && s.question == nil {
                s.phase = .working
                if s.status == "needs permission" || s.status == "asks a question" { s.status = "Working…" }
            }
            s.note = nil

        case "TaskCreated":
            if let id = Self.string(obj["task_id"]), !s.todos.contains(where: { $0.id == id }) {
                s.todos.append(Todo(id: id, content: obj["task_subject"] as? String ?? "Task", status: "pending"))
            }

        case "TaskCompleted":
            if let id = Self.string(obj["task_id"]), let k = s.todos.firstIndex(where: { $0.id == id }) {
                s.todos[k].status = "completed"
            }

        case "Notification":
            let type = obj["notification_type"] as? String ?? ""
            if type == "idle_prompt" && !s.needsAttention {
                s.phase = .done
                s.status = "Waiting for you"
            } else if type == "permission_prompt" && s.phase != .permission && s.phase != .question {
                s.phase = .permission
                s.status = "needs permission"
                alert = true
            }

        case "Stop":
            for k in s.steps.indices where s.steps[k].state == .running { s.steps[k].state = .done }
            for p in s.permissions { reply?(p.conn, "") }
            s.permissions = []
            s.phase = .done
            s.status = "Done · your turn"
            s.note = nil
            if soundOn { NSSound(named: "Pop")?.play() }

        default:
            break
        }

        if s.isBusy && !sessions[i].isBusy { s.activeAt = Date() }
        sessions[i] = s
        autoSurface()
        if alert {
            if soundOn { NSSound(named: "Glass")?.play() }
            reveal(for: sid)
        }
    }

    /// A session needs a decision from you. Put the widget back on screen even if you hid it or
    /// collapsed it, and leave any other session's detail view so the prompt is actually visible.
    ///
    /// A session needing a decision is never idle, so the Active filter cannot hide it.
    private func reveal(for sid: String) {
        heldPuck = false   // a decision always comes back, however you left things
        if let open = selected, open != sid { selected = nil }
        // A decision needs one card, not the whole list. Only grow to a peek; if the
        // panel is already open, leave it open.
        if surface == .puck {
            surface = .peek
            peekID = sid
        }
        onAttention?()
    }

    /// Called after a prompt is dealt with: move the peek on to whoever is next, or
    /// shrink back to the puck when nobody is waiting.
    private func settle() {
        guard surface == .peek else { return }
        if let id = peekID, let s = session(id), s.needsAttention { return }
        if let next = waiting.first {
            peekID = next.id
        } else if busyNow {
            peekID = focus?.id
        } else {
            scheduleCollapse()
        }
    }

    /// Follow the work: grow to show whichever session is active, and shrink back to the
    /// face once nothing is. Called after every event.
    ///
    /// Two things it will not do: move the surface while the pointer is over the widget,
    /// and pull you out of the full list once you have opened it yourself — only the
    /// shrink applies there, and only when everything has gone quiet.
    private func autoSurface() {
        guard !pointerInside else { return }
        // You shrank it yourself while work was running: respect that, and start
        // following the work again only once everything has gone quiet.
        if heldPuck {
            if !busyNow { heldPuck = false }
            return
        }
        if busyNow {
            collapseWork?.cancel()
            collapseWork = nil
            guard let f = focus else { return }
            switch surface {
            case .puck:
                surface = .peek
                peekID = f.id
            case .peek:
                // Follow a newly active session, unless the one on show is waiting on you.
                let held = peekID.flatMap { session($0)?.needsAttention } ?? false
                if !held { peekID = f.id }
            case .panel:
                break   // you opened it; it stays open
            }
        } else {
            scheduleCollapse()
        }
    }

    /// Shrink after a breath, so a session moving between two tool calls does not make
    /// the widget flicker shut and open again.
    private func scheduleCollapse() {
        guard surface != .puck, collapseWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.collapseWork = nil
            guard !self.busyNow, !self.pointerInside else { return }
            self.surface = .puck
            self.peekID = nil
            self.selected = nil
        }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    private var collapseWork: DispatchWorkItem?
    private var heldPuck = false

    /// Open the full list because you asked. Clears the manual-shrink hold, so the widget
    /// goes back to following the work once you are done with the list.
    func openPanel() {
        collapseWork?.cancel()
        collapseWork = nil
        heldPuck = false
        selected = nil
        surface = .panel
    }

    /// Shrink because you asked, not because the work stopped. Stays shrunk until the
    /// work finishes — or until a session needs a decision, which always surfaces.
    func shrinkToPuck() {
        collapseWork?.cancel()
        collapseWork = nil
        heldPuck = true
        selected = nil
        peekID = nil
        surface = .puck
    }

    /// A stable number per session id, so a face keeps its blink phase for its whole life.
    static func seed(_ id: String) -> Double {
        Double(abs(id.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) & 0xFFFF }) % 1000) / 1000
    }

    /// The hook holding a prompt went away (answered elsewhere, timed out, session killed).
    func connectionGone(_ conn: Int) {
        for i in sessions.indices {
            let before = sessions[i].permissions.count
            sessions[i].permissions.removeAll { $0.conn == conn }
            var changed = sessions[i].permissions.count != before
            if sessions[i].question?.conn == conn {
                sessions[i].question = nil
                changed = true
            }
            if changed && sessions[i].permissions.isEmpty && sessions[i].question == nil {
                sessions[i].phase = .working
                sessions[i].status = "Working…"
            }
        }
        settle()
    }

    // MARK: Actions from the widget

    func decide(_ sid: String, allow: Bool) {
        guard let i = sessions.firstIndex(where: { $0.id == sid }), !sessions[i].permissions.isEmpty else { return }
        let p = sessions[i].permissions.removeFirst()
        var decision: [String: Any] = ["behavior": allow ? "allow" : "deny"]
        if !allow { decision["message"] = "Denied by the user from the Roll Call widget." }
        reply?(p.conn, Self.json(["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]))
        sessions[i].note = allow ? "Allowed ✓" : "Denied"
        if sessions[i].permissions.isEmpty {
            sessions[i].phase = .working
            sessions[i].status = allow ? "Working…" : "Permission denied"
        }
        settle()
    }

    func answer(_ sid: String, selections: [Int: [String]]) {
        guard let i = sessions.firstIndex(where: { $0.id == sid }), let q = sessions[i].question else { return }
        var answers: [String: String] = [:]
        for item in q.items { answers[item.question] = (selections[item.id] ?? []).joined(separator: ", ") }
        var updated = q.input
        updated["answers"] = answers
        reply?(q.conn, Self.json(["hookSpecificOutput": [
            "hookEventName": "PreToolUse", "permissionDecision": "allow", "updatedInput": updated,
        ]]))
        let first = selections[q.items.first?.id ?? 0]?.first ?? ""
        sessions[i].question = nil
        sessions[i].note = "Using “\(first)”"
        sessions[i].phase = .working
        sessions[i].status = "Working…"
        settle()
    }

    /// Hand the prompt back to the terminal / VS Code and bring that window forward.
    func handOff(_ sid: String) {
        guard let i = sessions.firstIndex(where: { $0.id == sid }) else { return }
        if !sessions[i].permissions.isEmpty {
            let p = sessions[i].permissions.removeFirst()
            reply?(p.conn, "")
        } else if let q = sessions[i].question {
            sessions[i].question = nil
            reply?(q.conn, "")
        }
        Jumper.jump(to: sessions[i])
        settle()
    }

    func jump(_ sid: String) {
        if let s = session(sid) { Jumper.jump(to: s) }
    }

    /// Add cards for sessions that were already running before Roll Call started.
    func restore(_ found: [Running.Found]) {
        for f in found where session(f.id) == nil {
            var s = SessionState(id: f.id, colorIndex: created, seed: Self.seed(f.id))
            created += 1
            s.cwd = f.cwd
            s.customTitle = f.name
            s.tty = f.tty
            s.bundle = f.bundle
            s.entry = f.entry
            s.phase = f.busy ? .working : .idle
            s.status = f.busy ? "Working…" : "Ready"
            sessions.append(s)
        }
    }

    func openSearch() { onSearch?() }

    /// A search result was picked: go to its tab if it is running, otherwise resume it in a new one.
    func open(_ e: SessionEntry) {
        if let live = session(e.id) { Jumper.jump(to: live) }
        else { Jumper.resume(id: e.id, cwd: e.cwd) }
    }

    /// Cross a session off the list. This never stops the session itself.
    func remove(_ sid: String) {
        guard let i = sessions.firstIndex(where: { $0.id == sid }) else { return }
        for p in sessions[i].permissions { reply?(p.conn, "") }
        if let q = sessions[i].question { reply?(q.conn, "") }
        sessions.remove(at: i)
        if selected == sid { selected = nil }
        if peekID == sid { peekID = nil }
        settle()
    }

    // MARK: Plan (todo / task) tools

    static let planTools: Set<String> = ["TodoWrite", "TaskCreate", "TaskUpdate", "TaskList", "TaskGet"]

    private func applyPlanTool(_ tool: String, _ input: [String: Any], _ s: inout SessionState) {
        if tool == "TodoWrite", let list = input["todos"] as? [[String: Any]] {
            s.todos = list.enumerated().map { n, t in
                Todo(id: "\(n)", content: t["content"] as? String ?? "", status: t["status"] as? String ?? "pending")
            }
        } else if tool == "TaskUpdate", let id = Self.string(input["taskId"] ?? input["task_id"] ?? input["id"]),
                  let k = s.todos.firstIndex(where: { $0.id == id }) {
            if let st = input["status"] as? String {
                if st == "deleted" { s.todos.remove(at: k) } else { s.todos[k].status = st }
            }
            if let subject = input["subject"] as? String, s.todos.indices.contains(k) { s.todos[k].content = subject }
        }
    }

    // MARK: Describing tool calls

    static func describe(_ tool: String, _ input: [String: Any]) -> (kind: StepKind, title: String, doing: String) {
        func file() -> String {
            let p = input["file_path"] as? String ?? input["notebook_path"] as? String ?? input["path"] as? String ?? ""
            return p.isEmpty ? "file" : (p as NSString).lastPathComponent
        }
        switch tool {
        case "Bash":
            let cmd = oneLine(input["command"] as? String ?? "", 60)
            let d = input["description"] as? String ?? ""
            return (.terminal, d.isEmpty ? cmd : d, d.isEmpty ? "Running \(cmd)" : d)
        case "Read": return (.read, "Read \(file())", "Reading \(file())")
        case "Edit", "MultiEdit", "NotebookEdit": return (.edit, "Edit \(file())", "Editing \(file())")
        case "Write": return (.edit, "Write \(file())", "Writing \(file())")
        case "Grep", "Glob":
            let pat = oneLine(input["pattern"] as? String ?? "", 40)
            return (.search, "Search \(pat)", "Searching \(pat)")
        case "WebFetch":
            let host = URL(string: input["url"] as? String ?? "")?.host ?? "page"
            return (.web, "Fetch \(host)", "Fetching \(host)")
        case "WebSearch":
            let q = oneLine(input["query"] as? String ?? "", 40)
            return (.web, "Web search \(q)", "Searching the web")
        case "Agent", "Task":
            let d = oneLine(input["description"] as? String ?? "subagent", 40)
            return (.agent, "Agent: \(d)", "Running agent: \(d)")
        default:
            var name = tool
            if tool.hasPrefix("mcp__") {
                let parts = tool.dropFirst(5).components(separatedBy: "__")
                name = parts.count >= 2 ? "\(parts[parts.count - 2]) · \(parts[parts.count - 1])" : String(tool.dropFirst(5))
            }
            return (.other, name, "Using \(name)")
        }
    }

    static func permissionSummary(_ tool: String, _ input: [String: Any]) -> String {
        var text: String
        switch tool {
        case "Bash": text = "Bash: " + (input["command"] as? String ?? "")
        case "Edit", "MultiEdit", "Write", "NotebookEdit", "Read":
            text = "\(tool): " + (input["file_path"] as? String ?? input["notebook_path"] as? String ?? "")
        case "WebFetch": text = "WebFetch: " + (input["url"] as? String ?? "")
        default: text = "\(tool): " + json(input)
        }
        if text.count > 600 {
            let extra = text.count - 600
            text = String(text.prefix(600)) + "… (+\(extra) more characters, open the session to read it all)"
        }
        return text
    }

    static func questionPrompt(conn: Int, input: [String: Any]) -> QuestionPrompt? {
        guard let list = input["questions"] as? [[String: Any]], !list.isEmpty else { return nil }
        var items: [QuestionItem] = []
        for (n, q) in list.enumerated() {
            let options = (q["options"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String }
            guard let text = q["question"] as? String, !options.isEmpty else { return nil }
            items.append(QuestionItem(id: n, header: q["header"] as? String ?? "", question: text,
                                      options: options, multi: q["multiSelect"] as? Bool ?? false))
        }
        return QuestionPrompt(conn: conn, items: items, input: input)
    }

    // MARK: Small helpers

    static func string(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    static func oneLine(_ s: String, _ max: Int) -> String {
        let line = s.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        return line.count > max ? String(line.prefix(max)) + "…" : line
    }

    static func outputText(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let d = v as? [String: Any] {
            let out = d["stdout"] as? String ?? ""
            let err = d["stderr"] as? String ?? ""
            return out.isEmpty ? err : out
        }
        return ""
    }

    static func tail(_ s: String, lines: Int = 3) -> String {
        let all = s.split(separator: "\n", omittingEmptySubsequences: true)
        return all.suffix(lines).map { $0.count > 90 ? String($0.prefix(90)) + "…" : String($0) }.joined(separator: "\n")
    }

    static func json(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }
}
