import AppKit
import SwiftUI

// MARK: - Motion clock

/// One clock for every mascot on screen.
///
/// Why a single clock: four cards each running their own timer keeps App Nap awake, and
/// it makes the faces blink in lockstep, which reads as a rendering glitch rather than as
/// life. This publishes the time once; each face offsets it by its own phase.
///
/// It runs only while something is actually on screen to animate — `running(false)` when
/// the widget is hidden, so an idle Mac is left alone.
final class MotionClock: ObservableObject {
    static let shared = MotionClock()

    @Published private(set) var now: TimeInterval = 0

    /// macOS "Reduce Motion" (System Settings → Accessibility → Display).
    /// Blink survives it; the bob and the alert bounce do not.
    @Published private(set) var reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    private var timer: Timer?
    private var wanted = false

    private init() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    }

    func running(_ on: Bool) {
        guard on != wanted else { return }
        wanted = on
        timer?.invalidate()
        timer = nil
        guard on else { return }
        // 20 Hz is plenty: the only thing the clock drives is a 140 ms blink.
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.now += 0.05
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// True for the 140 ms of a blink. `seed` keeps every face on its own schedule.
    func blinking(seed: Double) -> Bool {
        let period = 4.0 + (seed.truncatingRemainder(dividingBy: 1)) * 3.0   // 4–7 s
        let t = (now + seed * 7).truncatingRemainder(dividingBy: period)
        return t < 0.14
    }
}

// MARK: - Mascot

/// Our mascot: a round little bot with an antenna.
///
/// Motion, in the order it was built:
/// 1. **Blink** — constant, driven by `MotionClock`, 140 ms every 4–7 s.
/// 2. **Alert bounce** — three bounces when a decision starts waiting, then it stops.
///    The glow is what persists; a thing that bounces until answered is a thing you mute.
/// 3. **Bob** — one hop each time the session finishes a tool call, so the movement
///    carries information instead of being wallpaper.
/// 4. **Look** — the eyes slide toward the pointer. Only the puck passes this.
struct Mascot: View {
    let color: Color
    let phase: Phase
    var size: CGFloat = 34
    /// Stable per-session number, so two faces never blink in step.
    var seed: Double = 0
    /// Increment to make the head hop once. `Store` bumps it on every finished step.
    var bob: Int = 0
    /// Drives the three-bounce alert when it turns true.
    var alert: Bool = false
    /// −1…1, how far the eyes lean toward the pointer.
    var look: CGFloat = 0

    @ObservedObject private var clock = MotionClock.shared
    @State private var lift: CGFloat = 0
    @State private var squash: CGFloat = 0

    private var blinking: Bool { clock.blinking(seed: seed) }

    var body: some View {
        let headH = size * 0.92 * (1 - squash)
        let headW = size * (1 + squash * 0.5)
        let dot = size * 0.2
        let stem = max(1, size * 1.2 - size * 0.92 - dot)

        VStack(spacing: 0) {
            Circle().fill(color).frame(width: dot, height: dot)
            Rectangle().fill(color).frame(width: max(1.5, size * 0.07), height: stem)
            ZStack {
                RoundedRectangle(cornerRadius: headH * 0.36, style: .continuous).fill(color)
                HStack(spacing: size * 0.2) { eye; eye }
                    .offset(x: look * size * 0.055)
            }
            .frame(width: headW, height: headH)
        }
        .frame(width: size * 1.1, height: size * 1.2)
        .offset(y: -lift)
        .onChange(of: bob) { _, _ in hop() }
        .onChange(of: alert) { _, on in if on { bounce() } }
        .onAppear { if alert { bounce() } }
    }

    @ViewBuilder private var eye: some View {
        let dark = Color.black.opacity(0.75)
        if blinking {
            Capsule().fill(dark).frame(width: size * 0.2, height: max(1.5, size * 0.05))
        } else {
            switch phase {
            case .done, .idle:
                Capsule().fill(dark).frame(width: size * 0.2, height: max(2, size * 0.06))
            case .permission, .question:
                Circle().fill(dark).frame(width: size * 0.24, height: size * 0.24)
            case .working:
                Capsule().fill(dark).frame(width: size * 0.13, height: size * 0.22)
            }
        }
    }

    /// One hop: crouch, up, land with a small overshoot.
    private func hop() {
        guard !clock.reduced else { return }
        withAnimation(.easeOut(duration: 0.06)) { squash = 0.14 }
        after(0.06) {
            withAnimation(.spring(response: 0.18, dampingFraction: 0.45)) {
                squash = -0.06
                lift = size * 0.16
            }
        }
        after(0.22) {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.6)) {
                squash = 0
                lift = 0
            }
        }
    }

    /// Three bounces, then still. Getting you to look is the whole job.
    private func bounce() {
        guard !clock.reduced else { return }
        for (n, height) in [0.22, 0.14, 0.08].enumerated() {
            after(Double(n) * 0.16) {
                withAnimation(.spring(response: 0.16, dampingFraction: 0.4)) { lift = size * height }
            }
            after(Double(n) * 0.16 + 0.08) {
                withAnimation(.spring(response: 0.16, dampingFraction: 0.6)) { lift = 0 }
            }
        }
    }

    private func after(_ t: Double, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: work)
    }
}
