import SwiftUI

// MARK: - Puck

/// The resting state: 44 x 44 instead of 348 x 400.
///
/// Roll Call is something you glance at, not something you work in, so the face alone is
/// the right default size. It grows to a peek when a session needs a decision, and to the
/// full panel when you click it.
struct PuckView: View {
    @ObservedObject var store: Store
    @State private var hovering = false

    /// Whose face the puck is wearing: whoever is waiting on you, else whoever is working.
    private var lead: SessionState? {
        store.waiting.first
            ?? store.sessions.first { $0.phase == .working }
            ?? store.sessions.first { $0.phase == .done }
            ?? store.sessions.first
    }

    private var waiting: Int { store.waiting.count }

    var body: some View {
        let s = lead
        let colour = s.map { Theme.color($0.colorIndex) } ?? Theme.dim
        let asleep = s == nil || store.sessions.allSatisfy { $0.phase == .idle }

        ZStack {
            Circle().fill(Theme.bg.opacity(0.95))
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 1)

            if let s, s.phase == .working, let f = s.progress.fraction {
                Circle()
                    .trim(from: 0, to: f)
                    .stroke(Theme.lime, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(1.5)
            }
            if waiting > 0 {
                Circle().stroke(Theme.lime, lineWidth: 2)
            }

            Mascot(color: asleep ? Theme.dim : colour,
                   phase: asleep ? .idle : (s?.phase ?? .idle),
                   size: 22,
                   seed: s?.seed ?? 0,
                   bob: s?.bobTick ?? 0,
                   alert: waiting > 0,
                   look: store.look)
                .opacity(asleep ? 0.55 : 1)

            if waiting > 1 {
                Text("\(waiting)")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(.black)
                    .frame(width: 17, height: 17)
                    .background(Circle().fill(Theme.lime))
                    .offset(x: 15, y: -15)
            }
        }
        .frame(width: Theme.puck, height: Theme.puck)
        // The glow goes in a background, not in the ZStack. A sized child inflates a ZStack to
        // its own size, and the stack then re-proposes that to every flexible child — so a 58 pt
        // glow quietly grew the face, its border and the lime ring from 44 pt to 58 pt for as
        // long as a session was waiting. A background draws behind without taking part in layout.
        .background(
            Circle()
                .fill(RadialGradient(colors: [Theme.lime.opacity(0.34), Theme.lime.opacity(0)],
                                     center: .center, startRadius: 20, endRadius: 29))
                .frame(width: 58, height: 58)
                .opacity(waiting > 0 ? 1 : 0)
        )
        .scaleEffect(hovering ? 1.06 : 1)
        .animation(.spring(response: 0.2, dampingFraction: 0.7), value: hovering)
        .contentShape(Circle())
        .onHover { hovering = $0 }
        .onTapGesture { store.openPanel() }
        .help(waiting > 0 ? "\(waiting) session\(waiting == 1 ? "" : "s") waiting on you — click to open"
                          : "Roll Call — click to open")
        .accessibilityLabel(waiting > 0 ? "Roll Call, \(waiting) waiting on you" : "Roll Call")
        .accessibilityAddTraits(.isButton)
        // Room for the glow and the hover scale to render. The margin is transparent and has no
        // content, so it is not hit-tested and clicks in it fall through to whatever is behind.
        .frame(width: Theme.puckBox, height: Theme.puckBox)
    }
}

// MARK: - Peek

/// One card, no header, no list: the smallest thing that can show what is going on.
///
/// Two jobs. A permission does not need the whole widget — it needs the one session that
/// asked. And while a session is simply working, this is the strip that says which one and
/// how far along. The chevron grows it into the full panel for the times you want the list.
struct PeekView: View {
    @ObservedObject var store: Store

    private var session: SessionState? {
        store.peekID.flatMap { store.session($0) } ?? store.focus
    }

    var body: some View {
        if let s = session {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Mascot(color: Theme.color(s.colorIndex), phase: s.phase, size: 22,
                           seed: s.seed, bob: s.bobTick, alert: s.needsAttention)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.title).font(.system(size: 13, weight: .bold)).foregroundColor(.white).lineLimit(1)
                        Text(s.note ?? s.status)
                            .font(.system(size: 11.5, weight: s.needsAttention ? .bold : .regular))
                            .foregroundColor(s.needsAttention ? Theme.lime : Theme.dim)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    let others = s.needsAttention ? store.waiting.count - 1
                                                  : store.sessions.filter { $0.isBusy && $0.id != s.id }.count
                    if others > 0 {
                        Text("+\(others)")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundColor(s.needsAttention ? .black : .white.opacity(0.75))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(s.needsAttention ? Theme.lime : Color.white.opacity(0.12)))
                    }
                    if !s.needsAttention {
                        HStack(spacing: 6) {
                            if !s.todos.isEmpty {
                                Text(s.progress.count).font(.system(size: 11.5, weight: .heavy))
                                    .foregroundColor(.white.opacity(0.8))
                            }
                            ProgressRing(fraction: s.todos.isEmpty ? nil : s.progress.fraction)
                        }
                    }
                    IconButton(symbol: "chevron.up.chevron.down", help: "Show every session", filled: true) {
                        store.openPanel()
                    }
                }
                .padding(.leading, 2)

                if let p = s.permissions.first {
                    PermissionBox(store: store, s: s, p: p)
                } else if let q = s.question {
                    QuestionBox(store: store, s: s, q: q)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.bg.opacity(0.98)))
            // Lime only means "answer me". A session merely working gets the ordinary edge.
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(s.needsAttention ? Theme.lime : Color.white.opacity(0.09),
                        lineWidth: s.needsAttention ? 1.5 : 1))
        } else {
            // The prompt went away while we were growing: fall back rather than show a blank.
            Color.clear.frame(width: 1, height: 1).onAppear { store.surface = .puck }
        }
    }
}
