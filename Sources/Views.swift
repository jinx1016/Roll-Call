import SwiftUI

// MARK: - Theme

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

enum Theme {
    static let width: CGFloat = 348
    static let puck: CGFloat = 44
    /// The window the puck lives in. Bigger than the face on purpose: the waiting glow and the
    /// hover scale draw *outside* the 44 pt disc, and anything outside the window is clipped by
    /// it — which turned the glow into four lime wedges in the corners of a 44 pt square.
    static let puckBox: CGFloat = 62
    static var puckInset: CGFloat { (puckBox - puck) / 2 }
    static let bg = Color(hex: 0x1C1C1E)
    static let card = Color(hex: 0x28282A)
    static let hover = Color(hex: 0x323235)
    static let inner = Color(hex: 0x363639)
    static let lime = Color(hex: 0xD6F53F)
    static let dim = Color(hex: 0x9C9CA3)
    /// The quieter tier. Not darker than this: below it, text fails WCAG AA on our cards.
    static let dim2 = Color(hex: 0x909099)
    static let red = Color(hex: 0xEF3B36)
    static let palette: [Color] = [0x4F7DF7, 0xF772A6, 0xF79A45, 0x9B6CF5, 0x3CC9B4, 0xE8C83A].map { Color(hex: $0) }
    static func color(_ i: Int) -> Color { palette[i % palette.count] }
}

// MARK: - Small parts

struct IconButton: View {
    let symbol: String
    var size: CGFloat = 13
    var help: String?
    var filled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundColor(.white.opacity(0.85))
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(filled ? 0.10 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help ?? "")
    }
}

struct Pill: View {
    let title: String
    var primary = false
    var enabled = true
    var icon: String?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)) }
                Text(title).font(.system(size: 11.5, weight: .bold))
            }
            .foregroundColor(primary ? .black : .white.opacity(0.8))
            .padding(.horizontal, primary ? 12 : 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(primary ? Theme.lime : Color.white.opacity(enabled ? 0.14 : 0)))
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// Replaces the full-width bar and its label: the fraction as a 16 pt ring.
/// A nil fraction means "working, but there is no plan to measure against".
struct ProgressRing: View {
    let fraction: Double?
    var size: CGFloat = 16
    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: size * 0.2)
            Circle()
                .trim(from: 0, to: fraction ?? 0.25)
                .stroke(Theme.lime.opacity(fraction == nil ? 0.5 : 1),
                        style: StrokeStyle(lineWidth: size * 0.2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }
}

/// Rows that wrap. SwiftUI has no flow layout and the question options need one.
struct Flow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [[(Int, CGSize)]] {
        var out: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, v) in subviews.enumerated() {
            // Measure with the width the chip will really get, never unconstrained: a label
            // that wraps to two lines still reports one line when asked unconstrained, and the
            // row then comes out too short and the next row draws on top of it.
            let ideal = v.sizeThatFits(.unspecified)
            let s = v.sizeThatFits(ProposedViewSize(width: min(ideal.width, width), height: nil))
            if x > 0 && x + spacing + s.width > width {
                out.append([])
                x = 0
            }
            out[out.count - 1].append((i, s))
            x += (x > 0 ? spacing : 0) + s.width
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        let rs = rows(width, subviews)
        let h = rs.reduce(0) { $0 + ($1.map(\.1.height).max() ?? 0) } + CGFloat(max(0, rs.count - 1)) * lineSpacing
        return CGSize(width: width, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.minX
            let rowH = row.map(\.1.height).max() ?? 0
            for (i, s) in row {
                subviews[i].place(at: CGPoint(x: x, y: y + (rowH - s.height) / 2),
                                  proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += rowH + lineSpacing
        }
    }
}

struct SizeKey: PreferenceKey {
    static let defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let n = nextValue()
        value = CGSize(width: max(value.width, n.width), height: max(value.height, n.height))
    }
}

struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Grows with its content up to `cap`, then scrolls. Used to stop a question with four
/// long options from making the widget taller than the corner of the screen it lives in.
struct CappedScroll<Content: View>: View {
    let cap: CGFloat
    @ViewBuilder var content: Content
    @State private var h: CGFloat = 0

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            content.background(GeometryReader { g in
                Color.clear.preference(key: HeightKey.self, value: g.size.height)
            })
        }
        .frame(height: min(max(h, 1), cap))
        .onPreferenceChange(HeightKey.self) { h = $0 }
        // When there is more below, fade the last few points. Without it a chip cut off
        // mid-height reads as a broken layout rather than as something you can scroll.
        .mask(
            LinearGradient(stops: h > cap
                ? [.init(color: .black, location: 0), .init(color: .black, location: 0.88),
                   .init(color: .black.opacity(0.05), location: 1)]
                : [.init(color: .black, location: 0), .init(color: .black, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        )
    }
}

// MARK: - Root

struct RootView: View {
    @ObservedObject var store: Store

    var body: some View {
        content
            .background(GeometryReader { g in
                Color.clear.preference(key: SizeKey.self, value: g.size)
            })
            .onPreferenceChange(SizeKey.self) { store.onSize?($0) }
            .onHover { store.pointerInside = $0 }
            .animation(.spring(response: 0.26, dampingFraction: 0.82), value: store.surface)
            // The window grows from one edge; the content has to be glued to that same edge.
            // Without this the content lays out from the left of an already-resized window,
            // so clicking a puck parked on the right unfolds the panel left-to-right.
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: store.growFromRight ? .topTrailing : .topLeading)
    }

    @ViewBuilder private var content: some View {
        switch store.surface {
        case .puck:
            PuckView(store: store)
        case .peek:
            PeekView(store: store)
                .frame(width: Theme.width)
                .fixedSize(horizontal: false, vertical: true)
        case .panel:
            panel
                .frame(width: Theme.width)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.bg))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.09), lineWidth: 1))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var panel: some View {
        if let id = store.selected, let s = store.session(id) {
            DetailView(store: store, s: s)
        } else {
            ListView(store: store)
        }
    }
}

// MARK: - List

struct ListView: View {
    @ObservedObject var store: Store

    private var shown: [SessionState] { store.visibleSessions }

    var body: some View {
        VStack(spacing: 6) {
            header
            if store.sessions.isEmpty {
                note("No sessions yet. Start Claude Code in a terminal or in VS Code and it will show up here.")
            } else if shown.isEmpty {
                note("Nothing running right now. \(store.hiddenCount) idle \(store.hiddenCount == 1 ? "session is" : "sessions are") hidden.")
                showAllButton
            }
            ForEach(shown) { s in
                SessionCard(store: store, s: s)
            }
            if !shown.isEmpty && store.hiddenCount > 0 { showAllButton }
        }
        .padding(8)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Circle().fill(Theme.lime).frame(width: 7, height: 7)
            Text("Roll Call").font(.system(size: 13, weight: .heavy)).foregroundColor(.white)
            Text("\(shown.count)").font(.system(size: 13, weight: .bold)).foregroundColor(Theme.dim)
            if store.waiting.count > 0 {
                Text("\(store.waiting.count) needs you")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundColor(.black)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Theme.lime))
            }
            Spacer(minLength: 0)
            HeaderButtons(store: store)
        }
        .padding(.leading, 6)
        .frame(height: 22)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundColor(Theme.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
    }

    private var showAllButton: some View {
        Button { store.showAll = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "moon.zzz.fill").font(.system(size: 10, weight: .semibold))
                Text("\(store.hiddenCount) idle — show \(store.hiddenCount == 1 ? "it" : "them")")
                    .font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 0)
            }
            .foregroundColor(Theme.dim2)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.05)))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct HeaderButtons: View {
    @ObservedObject var store: Store
    var body: some View {
        HStack(spacing: 2) {
            IconButton(symbol: store.showAll ? "line.3.horizontal.decrease.circle"
                                             : "line.3.horizontal.decrease.circle.fill",
                       help: store.showAll ? "Showing every session — click to show only the active ones"
                                           : "Showing active sessions only — click to show the idle ones too") {
                store.showAll.toggle()
            }
            IconButton(symbol: store.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill",
                       help: store.soundOn ? "Mute" : "Unmute") { store.soundOn.toggle() }
            IconButton(symbol: "minus", help: "Shrink to the face") { store.shrinkToPuck() }
        }
    }
}

// MARK: - Card

struct SessionCard: View {
    @ObservedObject var store: Store
    let s: SessionState
    @State private var hovering = false
    @State private var confirmClose = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Mascot(color: Theme.color(s.colorIndex), phase: s.phase, size: 22,
                       seed: s.seed, bob: s.bobTick, alert: s.needsAttention)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white).lineLimit(1)
                    Text(s.note ?? s.status)
                        .font(.system(size: 11.5, weight: s.needsAttention || s.note != nil ? .bold : .regular))
                        .foregroundColor(s.needsAttention || s.note != nil ? Theme.lime
                                         : (s.phase == .idle ? Theme.dim2 : Theme.dim))
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                trailing
            }
            .contentShape(Rectangle())
            .onTapGesture { store.selected = s.id }

            if let p = s.permissions.first {
                PermissionBox(store: store, s: s, p: p)
            } else if let q = s.question {
                QuestionBox(store: store, s: s, q: q)
            }
        }
        .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(hovering ? Theme.hover : Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(Theme.lime, lineWidth: s.needsAttention ? 1.5 : 0))
        .onHover { hovering = $0; if !$0 { confirmClose = false } }
    }

    /// Actions appear on hover *beside* the ring, never instead of it: pointing at a card
    /// should not take away the number you were reading.
    @ViewBuilder private var trailing: some View {
        HStack(spacing: 6) {
            if hovering {
                HStack(spacing: 2) {
                    IconButton(symbol: "arrow.up.right.square", help: "Go to its terminal tab", filled: true) {
                        store.jump(s.id)
                    }
                    if confirmClose {
                        Button { store.remove(s.id) } label: {
                            Text("Close").font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                                .padding(.horizontal, 7).padding(.vertical, 4)
                                .background(Capsule().fill(Theme.red))
                        }
                        .buttonStyle(.plain)
                    } else {
                        IconButton(symbol: "xmark", help: "Take it off the list", filled: true) {
                            confirmClose = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { confirmClose = false }
                        }
                    }
                }
                .transition(.opacity)
            }
            progress.opacity(hovering ? 0.45 : 1)
        }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }

    @ViewBuilder private var progress: some View {
        if s.phase == .idle {
            Text("Ready · idle").font(.system(size: 11.5)).foregroundColor(Theme.dim2)
        } else if !s.todos.isEmpty {
            HStack(spacing: 6) {
                Text(s.progress.count).font(.system(size: 11.5, weight: .heavy)).foregroundColor(.white.opacity(0.8))
                ProgressRing(fraction: s.progress.fraction)
            }
        } else {
            // No to-do list: show how much has run, and a ring that says "going" not "done".
            HStack(spacing: 5) {
                Text("\(s.steps.count)").font(.system(size: 11.5, weight: .heavy)).foregroundColor(.white.opacity(0.8))
                Text("steps").font(.system(size: 11.5)).foregroundColor(Theme.dim2)
                ProgressRing(fraction: s.phase == .done ? 1 : nil)
            }
        }
    }
}

// MARK: - Prompts

struct PermissionBox: View {
    @ObservedObject var store: Store
    let s: SessionState
    let p: PermissionPrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(p.summary)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundColor(.white.opacity(0.92))
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
            if s.permissions.count > 1 {
                Text("+\(s.permissions.count - 1) more waiting").font(.system(size: 11)).foregroundColor(Theme.dim2)
            }
            HStack(spacing: 6) {
                Pill(title: "Allow", primary: true) { store.decide(s.id, allow: true) }
                Pill(title: "Deny") { store.decide(s.id, allow: false) }
                Spacer(minLength: 0)
                Pill(title: "In \(s.hostLabel)", icon: "terminal") { store.handOff(s.id) }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.inner))
    }
}

struct QuestionBox: View {
    @ObservedObject var store: Store
    let s: SessionState
    let q: QuestionPrompt
    @State private var picked: [Int: [String]] = [:]
    /// Which question to scroll to, and a tick so asking for the same one twice still moves.
    @State private var jumpTo = 0
    @State private var jumpTick = 0

    private var answered: Int { q.items.filter { !(picked[$0.id] ?? []).isEmpty }.count }
    private var ready: Bool { answered == q.items.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Capped so four long options, or four questions, cannot push the widget off
            // the corner of the screen. Three rows of chips, then it scrolls.
            CappedScroll(cap: 132) {
                ScrollViewReader { proxy in
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(q.items) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    if !item.header.isEmpty {
                                        Text(item.header.uppercased())
                                            .font(.system(size: 9.5, weight: .heavy))
                                            .foregroundColor(.black)
                                            .padding(.horizontal, 5).padding(.vertical, 1)
                                            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.lime))
                                    }
                                    Text(item.question)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(.white)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Flow(spacing: 6, lineSpacing: 6) {
                                    ForEach(item.options, id: \.self) { option in
                                        chip(item, option)
                                    }
                                }
                            }
                            .id(item.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: jumpTick) { _, _ in
                        withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(jumpTo, anchor: .top) }
                    }
                }
            }
            // One Send for the whole prompt, however many questions it holds.
            HStack(spacing: 6) {
                Pill(title: "Type in \(s.hostLabel)", icon: "terminal") { store.handOff(s.id) }
                Spacer(minLength: 0)
                // A Send that is merely dim reads as a broken button — which is how it was
                // reported. Past one question the card is taller than its 132 pt cap, so the
                // unanswered one can be entirely out of sight: say how many are answered, and
                // make the button carry you to the one that is missing instead of doing nothing.
                if !ready, q.items.count > 1 {
                    Pill(title: "Send · \(answered) of \(q.items.count)") {
                        jumpTo = q.items.first { (picked[$0.id] ?? []).isEmpty }?.id ?? 0
                        jumpTick += 1
                    }
                } else {
                    Pill(title: "Send", primary: ready, enabled: ready) { store.answer(s.id, selections: picked) }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.inner))
    }

    private func chip(_ item: QuestionItem, _ option: String) -> some View {
        let on = (picked[item.id] ?? []).contains(option)
        return Button {
            var cur = picked[item.id] ?? []
            if item.multi {
                if on { cur.removeAll { $0 == option } } else { cur.append(option) }
            } else {
                cur = [option]
            }
            picked[item.id] = cur
        } label: {
            HStack(spacing: 6) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 10))
                    .foregroundColor(on ? Theme.lime : Theme.dim)
                Text(option)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(on ? .white : .white.opacity(0.8))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 9).padding(.vertical, 5)
            .frame(maxWidth: 290, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.lime.opacity(0.12) : Color.white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.lime, lineWidth: on ? 1 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Detail

struct DetailView: View {
    @ObservedObject var store: Store
    let s: SessionState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The tabs are the title: the lit one already says which session this is, so
            // there is no second, larger copy of the card you just tapped.
            HStack(spacing: 6) {
                IconButton(symbol: "chevron.left", help: "Back to the list") { store.selected = nil }
                ForEach(store.visibleSessions) { other in
                    Button { store.selected = other.id } label: {
                        Mascot(color: Theme.color(other.colorIndex), phase: other.phase, size: 13,
                               seed: other.seed, bob: other.bobTick)
                            .padding(3)
                            .background(RoundedRectangle(cornerRadius: 6)
                                .fill(Color.white.opacity(other.id == s.id ? 0.16 : 0)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Text(s.progress.count).font(.system(size: 11.5, weight: .heavy)).foregroundColor(Theme.dim2)
                IconButton(symbol: "arrow.up.right.square", help: "Go to its terminal tab") { store.jump(s.id) }
                IconButton(symbol: "minus", help: "Shrink to the face") { store.shrinkToPuck() }
            }
            .frame(height: 22)

            VStack(alignment: .leading, spacing: 8) {
                if let p = s.permissions.first {
                    PermissionBox(store: store, s: s, p: p)
                } else if let q = s.question {
                    QuestionBox(store: store, s: s, q: q)
                }

                if !s.todos.isEmpty {
                    let done = s.todos.filter { $0.status == "completed" }.count
                    // Finished work folds into one line; only what is live stays spelled out.
                    if done > 0 {
                        row(state: .done, symbol: "checkmark", title: "\(done) step\(done == 1 ? "" : "s") done")
                    }
                    ForEach(s.todos.filter { $0.status != "completed" }.prefix(4)) { t in
                        row(state: t.status == "in_progress" ? .running : nil, symbol: "list.bullet", title: t.content)
                    }
                    Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
                }

                if s.steps.isEmpty {
                    Text(s.prompt.isEmpty ? "Nothing has run yet." : Store.oneLine(s.prompt, 120))
                        .font(.system(size: 11.5)).foregroundColor(Theme.dim2)
                } else {
                    ForEach(s.steps.suffix(5)) { step in
                        row(state: step.state, symbol: Self.symbol(step.kind), title: step.title)
                    }
                }

                if !s.termCmd.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("$ " + Store.oneLine(s.termCmd, 200))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Theme.lime).lineLimit(2)
                        if !s.termOut.isEmpty {
                            Text(s.termOut)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.white.opacity(0.8)).lineLimit(3)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.45)))
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Theme.lime, lineWidth: s.needsAttention ? 1.5 : 0))
        }
        .padding(8)
    }

    static func symbol(_ k: StepKind) -> String {
        switch k {
        case .terminal: return "terminal"
        case .edit: return "pencil"
        case .read: return "doc.text"
        case .search: return "magnifyingglass"
        case .web: return "globe"
        case .agent: return "person.2"
        case .other: return "wrench.and.screwdriver"
        }
    }

    private func row(state: StepState?, symbol: String, title: String) -> some View {
        HStack(spacing: 8) {
            Group {
                switch state {
                case .some(.done): Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.dim2)
                case .some(.failed): Image(systemName: "xmark.circle.fill").foregroundColor(Theme.red)
                case .some(.running): Image(systemName: "circle.dotted").foregroundColor(Theme.lime)
                case .none: Image(systemName: "circle").foregroundColor(Theme.dim2)
                }
            }
            .font(.system(size: 12))
            .frame(width: 15)
            Image(systemName: symbol).font(.system(size: 10)).foregroundColor(Theme.dim2).frame(width: 13)
            Text(title)
                .font(.system(size: 12, weight: state == .some(.running) ? .bold : .medium))
                .foregroundColor(state == .some(.running) ? .white : .white.opacity(0.78))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}
