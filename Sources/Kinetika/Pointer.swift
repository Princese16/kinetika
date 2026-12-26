import AppKit
import KinetikaCore
import KinetikaKit
import SwiftUI

/// Kinetika's pointer: shows where it clicks and types. It does not move the user's mouse and lets clicks through.
@MainActor final class Pointer {
    private let look = PointerLook()
    private var window: NSPanel?
    private var active = false
    /// A new flight, a start or an end interrupts the earlier ones.
    private var turn = 0
    /// The number of the flight: an interrupted flight tidies up its own needle unless another one has begun.
    private var flight = 0
    /// Every start or end of a job: the old wait for returning is no longer valid.
    private var rest = 0
    /// Flying or clicking: it must not step aside now.
    private var working = false
    /// It shows the user a place: it must stay there even if it covers some text.
    private var showsPlace = false
    private var settled = Date.distantPast
    private var guarding: Task<Void, Never>?
    private var writing: Task<Void, Never>?
    /// Where there is something to read on the screen (coordinates from the top).
    var room: (CGRect) async -> Room? = { _ in nil }

    /// The place of the bubble: it flies out from here and returns here.
    var home: () -> CGPoint? = { nil }
    var out: (Bool) -> Void = { _ in }
    var isOut: Bool { look.shown }

    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// The tip in Cocoa coordinates.
    var shown: Bool { look.shown }
    var tip: CGPoint? { window.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) } }

    /// A task has begun. The pointer appears only when there is something to show on the screen.
    func begin() {
        showsPlace = false
        turn += 1
        rest += 1
        active = true
        // "Done" or another label of the earlier job no longer fits the new one.
        look.text = ""
        look.mood = .act
        look.still = still
    }

    private func emerge() {
        let w = window ?? make()
        window = w
        guard !look.shown else { return }
        turn += 1
        place(home().map(Self.nose) ?? { let m = NSEvent.mouseLocation; return CGPoint(x: m.x + 26, y: m.y - 22) }())
        w.orderFrontRegardless()
        look.shown = true
        out(true)
        stayClear()
    }

    /// The tip of the arrow drawn in the bubble.
    private static func nose(_ c: CGPoint) -> CGPoint { CGPoint(x: c.x - 7, y: c.y + 7) }

    /// What the pointer is doing now: thinking, clicking or waiting. Typing is over.
    func say(_ text: String, _ mood: PointerLook.Mood) {
        guard active else { return }
        if mood != .act { look.cross = false }
        if mood != .wait { endWriting() }
        look.text = text
        look.mood = mood
    }

    /// The dot follows the text being typed.
    private func startWriting() {
        endWriting()
        guard look.shown else { return }
        look.dot = true
        guard !still else { return }
        writing = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(70))
                let c = await Task.detached(priority: .utility) { AXScreen.caret() }.value
                guard !Task.isCancelled, look.dot else { return }
                guard let c, let t = tip else { continue }
                let to = Self.flip(CGPoint(x: c.x + 9, y: c.y))
                guard hypot(to.x - t.x, to.y - t.y) > 1 else { continue }
                // It catches up gently so that it does not jump.
                for k in 1...4 {
                    place(CGPoint(x: t.x + (to.x - t.x) * CGFloat(k) / 4, y: t.y + (to.y - t.y) * CGFloat(k) / 4))
                    try? await Task.sleep(for: .milliseconds(9), tolerance: .zero)
                    if Task.isCancelled { return }
                }
            }
        }
    }

    func endWriting() {
        writing?.cancel()
        writing = nil
        if look.dot { look.dot = false; settled = Date() }
    }

    /// Flies to the place and only then allows the action.
    func show(_ cue: Cue) async {
        guard active else { return }
        if cue.pulls, let p = cue.at { turn += 1; place(Self.flip(p)); settled = Date(); return }
        working = true
        defer { working = false; settled = Date() }
        if cue.at != nil { emerge() }
        say(cue.text, .act)
        if let p = cue.at { await fly(to: Self.flip(p), hurry: cue.hurry) }
        guard active, look.shown else { return }
        defer { if cue.writes { startWriting() } }
        guard cue.taps else { return }
        look.cross = cue.cross
        look.taps += 1
        // So that the click can be seen before the screen changes.
        try? await Task.sleep(for: .milliseconds(110))
    }

    /// Shows the user a place outside of any job, such as Kinetika's icon at the top, and later returns by itself.
    func guide(_ text: String, to place: CGPoint, for seconds: Double = 7) async {
        begin()
        showsPlace = true
        await show(Cue(text: text, at: Self.flip(place)))
        guard active, look.shown else { return }
        leave(after: seconds)
    }

    func finish(ok: Bool) {
        guard active else { return }
        say(ok ? L("Done") : L("Failed"), ok ? .done : .bad)
        // The label goes away and the pointer stays: it returns only after a longer time without work.
        leave(after: Self.patience)
        let mine = rest
        Task {
            try? await Task.sleep(for: .seconds(ok ? 0.9 : 1.6))
            if rest == mine { look.text = ""; look.mood = .act }
        }
    }

    /// After this many seconds without work it returns to the bubble.
    static let patience = 10.0

    /// Stopped: the pointer calmly stays.
    func hide() { if active { say("", .act); look.cross = false; leave(after: Self.patience) } }

    /// Kinetika is being turned off: it returns at once.
    func dismiss() { endWriting(); if look.shown { look.text = ""; leave(after: 0) } else { active = false; turn += 1; rest += 1 } }

    private func leave(after s: Double) {
        active = false
        turn += 1
        rest += 1
        let mine = rest
        Task {
            try? await Task.sleep(for: .seconds(s))
            guard rest == mine else { return }
            await goHome()
        }
    }

    /// Returns to the bubble. If the job goes on, it flies out again when needed.
    private func goHome() async {
        guard look.shown else { return }
        let mine = rest
        working = true
        defer { working = false }
        endWriting()
        look.text = ""
        if let h = home() { await fly(to: Self.nose(h)); guard rest == mine else { return } }
        look.shown = false
        guarding?.cancel()
        out(false)
        try? await Task.sleep(for: .seconds(0.25))
        if !look.shown { window?.orderOut(nil) }
    }

    /// The user asked to move the pointer away.
    func aside(_ to: Aside) async {
        guard look.shown, let t = tip, let s = NSScreen.screens.first(where: { NSMouseInRect(t, $0.frame, false) })?.visibleFrame.insetBy(dx: 30, dy: 30) else { return }
        let step = CGVector(dx: s.width * 0.22, dy: s.height * 0.22)
        let p: CGPoint
        switch to {
        case .away, .element, .mouse: await goHome(); return
        case .left: p = CGPoint(x: t.x - step.dx, y: t.y)
        case .right: p = CGPoint(x: t.x + step.dx, y: t.y)
        case .up: p = CGPoint(x: t.x, y: t.y + step.dy)
        case .down: p = CGPoint(x: t.x, y: t.y - step.dy)
        }
        working = true
        await fly(to: CGPoint(x: min(max(p.x, s.minX), s.maxX), y: min(max(p.y, s.minY), s.maxY)))
        working = false
        settled = Date()
    }

    // MARK: Not covering text

    /// While the pointer stands on the screen, it makes sure that it does not cover what is being read.
    private func stayClear() {
        guarding?.cancel()
        guarding = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, look.shown else { return }
                if !working, !showsPlace, !look.dot, Date().timeIntervalSince(settled) > 0.45 { await uncover() }
            }
        }
    }

    /// The space taken by the arrow and its label, y from the top.
    private func footprint(_ tip: CGPoint) -> CGRect { CGRect(x: tip.x - 5, y: tip.y - 5, width: 32, height: 36) }

    func uncover() async {
        guard let t = tip, let screen = NSScreen.screens.first(where: { NSMouseInRect(t, $0.frame, false) }) else { return }
        let at = Self.flip(t), v = screen.visibleFrame, whole = CGRect(origin: Self.flip(CGPoint(x: v.minX, y: v.maxY)), size: v.size)
        let near = CGRect(x: at.x - 260, y: at.y - 200, width: 520, height: 400).intersection(whole)
        guard !near.isNull, let r = await room(near), !working, tip == t else { return }
        // The label stands on the side of the arrow where it covers the least text.
        if !look.text.isEmpty {
            let w = min(230, Double(look.text.count) * 5.4 + 18)
            func label(_ left: Bool, _ up: Bool) -> CGRect { CGRect(x: left ? at.x - 6 - w : at.x + 22, y: at.y + (up ? -26 : 23), width: w, height: 18) }
            let sides = [(look.left, look.up), (false, false), (false, true), (true, false), (true, true)].filter { near.contains(label($0.0, $0.1)) }
            if let best = sides.min(by: { r.busy(label($0.0, $0.1)) < r.busy(label($1.0, $1.1)) - 0.02 }), best != (look.left, look.up) {
                withAnimation(.easeOut(duration: 0.18)) { look.left = best.0; look.up = best.1 }
            }
        }
        let now = r.busy(footprint(at))
        guard now > 0.06 else { return }
        let free = r.place([CGSize(width: 32, height: 36)], avoid: [], near: CGPoint(x: at.x + 11, y: at.y + 13)).frame
        guard r.busy(free) < now * 0.4 else {
            // There is only text around: when standing still it is better to return to the bubble.
            if !active { await goHome() }
            return
        }
        working = true
        await fly(to: Self.flip(CGPoint(x: free.minX + 5, y: free.minY + 5)))
        working = false
        settled = Date()
    }

    // MARK: Movement

    private func fly(to end: CGPoint, hurry: Bool = false) async {
        guard let start = tip else { return }
        turn += 1
        flight += 1
        let mine = turn, trip = flight
        let dx = end.x - start.x, dy = end.y - start.y, far = hypot(dx, dy)
        guard far > 2, !still else { look.trail.tail = .zero; place(end); return }
        let time = min(0.28, 0.12 + far / 4000) * (hurry ? 0.5 : 1), bend = min(40, far * 0.08), begun = CACurrentMediaTime()
        func at(_ t: Double) -> CGPoint {
            let t = min(1, max(0, t)), e = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2   // speeds up, then gently stops
            let arc = sin(.pi * e) * bend
            return CGPoint(x: start.x + dx * e - dy / far * arc, y: start.y + dy * e + dx / far * arc)
        }
        defer { if flight == trip { look.trail.tail = .zero } }
        while true {
            let t = min(1, (CACurrentMediaTime() - begun) / time), head = at(t), back = at(t - Self.lag / time)
            place(head)
            // In flight the arrow stretches into a needle: the faster, the longer.
            let v = CGSize(width: back.x - head.x, height: head.y - back.y), l = hypot(v.width, v.height), k = l > PointerView.reach ? PointerView.reach / l : 1
            look.trail.tail = CGSize(width: v.width * k, height: v.height * k)
            if t >= 1 { return }
            do { try await Task.sleep(for: .milliseconds(8), tolerance: .zero) } catch { return }
            guard turn == mine else { return }
        }
    }

    /// How far back in time the end of the needle reaches.
    private static let lag = 0.05

    private func place(_ p: CGPoint) {
        window?.setFrameOrigin(CGPoint(x: p.x - PointerView.size.width / 2, y: p.y - PointerView.size.height / 2))
        guard let s = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) })?.visibleFrame else { return }
        // Near an edge the label moves to the other side so that it does not leave the screen.
        let left = p.x + PointerView.size.width / 2 > s.maxX, up = p.y - 56 < s.minY
        if look.left != left { look.left = left }
        if look.up != up { look.up = up }
    }

    /// Screen reading counts y from the top, windows from the bottom.
    static func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y) }

    private func make() -> NSPanel {
        let w = PointerPanel(contentRect: CGRect(origin: .zero, size: PointerView.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)   // above menus
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        w.backgroundColor = .clear
        w.isOpaque = false
        w.hasShadow = false
        w.hidesOnDeactivate = false
        w.ignoresMouseEvents = true
        w.animationBehavior = .none
        w.isReleasedWhenClosed = false
        w.setAccessibilityElement(false)
        let h = NSHostingView(rootView: PointerView(look: look))
        h.sizingOptions = []
        w.contentView = h
        return w
    }
}

private final class PointerPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
    override func accessibilityHitTest(_ p: NSPoint) -> Any? { nil }
}

@MainActor final class PointerLook: ObservableObject {
    enum Mood { case think, act, wait, done, bad }
    /// Separate, so that the whole arrow is not redrawn in flight.
    final class Trail: ObservableObject { @Published var tail = CGSize.zero }
    let trail = Trail()
    @Published var shown = false
    @Published var text = ""
    @Published var left = false
    @Published var up = false
    /// Typing: a dot instead of the arrow.
    @Published var dot = false
    @Published var mood = Mood.think
    @Published var taps = 0
    @Published var cross = false
    @Published var still = false
}

struct PointerView: View {
    /// The longest needle; the window is big enough for it to fit in every direction.
    static let reach: CGFloat = 170
    static let size = CGSize(width: 560, height: 2 * reach + 40)   // the tip is exactly in the middle
    @ObservedObject var look: PointerLook

    static let green = Color(red: 0.05, green: 0.66, blue: 0.58)
    private var tint: Color {
        switch look.mood {
        case .wait, .bad: Color(red: 0.95, green: 0.55, blue: 0.10)
        default: Self.green
        }
    }

    var body: some View {
        ZStack {
            Ripple(tint: tint, taps: look.taps)
            if look.cross { Cross(taps: look.taps) }
            Shapely(trail: look.trail, tint: tint, dot: look.dot, breathes: look.shown && look.mood == .think && !look.still).keyframeAnimator(initialValue: 1.0, trigger: look.taps) { v, k in v.scaleEffect(k, anchor: .center) } keyframes: { _ in
                CubicKeyframe(0.8, duration: 0.08)
                SpringKeyframe(1.0, duration: 0.25)
            }
            label
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .opacity(look.shown ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: look.shown)
        .animation(.easeOut(duration: 0.15), value: look.mood)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var label: some View {
        // While typing a label would cover the text, so it is shown only under the bubble.
        if !look.text.isEmpty, !look.dot {
            HStack(spacing: 4) {
                if look.mood == .done { Image(systemName: "checkmark").fontWeight(.bold) }
                Text(look.text).lineLimit(1)
            }
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6.5).padding(.vertical, 2.5)
            .background(Capsule().fill(tint.mix(with: .black, by: 0.38)))
            .padding(1)
            .background(Capsule().fill(.white.opacity(0.85)))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            .frame(maxWidth: 230, alignment: look.left ? .trailing : .leading)
            .frame(width: 230, alignment: look.left ? .trailing : .leading)
            .offset(x: look.left ? -121 : 137, y: look.up ? -17 : 32)
        }
    }

    /// An arrow, in flight a needle, while typing a dot.
    private struct Shapely: View {
        @ObservedObject var trail: PointerLook.Trail
        var tint: Color
        var dot: Bool
        var breathes = false
        var body: some View {
            let far = hypot(trail.tail.width, trail.tail.height), k = min(1, far / 34)
            ZStack {
                Needle(tail: trail.tail).fill(tint).opacity(far > 2 ? min(1, k * 1.4) : 0).shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                Circle().fill(RadialGradient(colors: [tint.opacity(0.55), tint.opacity(0)], center: .center, startRadius: 0, endRadius: 26))
                    .frame(width: 52, height: 52)
                    .modifier(Breath(on: breathes))
                    .offset(x: dot ? 0 : 9, y: dot ? 0 : 10).opacity(1 - k)
                ZStack {
                    ArrowShape().stroke(.white, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1.5)
                    ArrowShape().stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    ArrowShape().fill(tint)
                }
                .frame(width: 18, height: 21)
                .offset(x: 9 + 3, y: 10.5 + 3)   // the white edge starts at the tip
                .scaleEffect(1 - 0.75 * k).opacity(1 - k)
                .scaleEffect(dot ? 0.2 : 1).opacity(dot ? 0 : 1)
                Circle().fill(tint).frame(width: 13, height: 13).overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .scaleEffect(dot ? 1 : 0.2).opacity(dot ? 1 - k : 0)
            }
            // The size is constant: otherwise, when the needle appears, the pulsing glow slides off the arrow.
            .frame(width: PointerView.size.width, height: PointerView.size.height)
            .animation(.spring(response: 0.26, dampingFraction: 0.72), value: dot)
        }
    }
}

/// The needle: the front is round and thick, the end is sharp. `tail`: where the end is, from the middle.
struct Needle: Shape {
    var tail: CGSize
    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY), l = max(0.001, hypot(tail.width, tail.height)), w: CGFloat = 4.4
        let a = atan2(tail.height, tail.width), nx = -sin(a) * w, ny = cos(a) * w
        var p = Path()
        p.move(to: CGPoint(x: c.x + nx, y: c.y + ny))
        p.addArc(center: c, radius: w, startAngle: .radians(a + .pi / 2), endAngle: .radians(a + .pi * 1.5), clockwise: false)
        p.addLine(to: CGPoint(x: c.x + cos(a) * l, y: c.y + sin(a) * l))
        p.closeSubpath()
        return p
    }
}

/// An arrow whose tip is in the top left corner.
private struct ArrowShape: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
        var a = Path()
        a.move(to: p(0, 0))
        a.addLine(to: p(1, 0.40))
        a.addLine(to: p(0.50, 0.55))
        a.addLine(to: p(0.28, 1))
        a.closeSubpath()
        return a
    }
}

/// A slow pulse while it is thinking.
private struct Breath: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View {
        if on {
            content.phaseAnimator([0.75, 1.25]) { v, k in v.scaleEffect(k) } animation: { _ in .easeInOut(duration: 0.7) }
        } else { content }
    }
}

/// A cross where something is closed: Safari shows its own only when the real mouse is over it.
private struct Cross: View {
    var taps: Int
    var body: some View {
        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
            .frame(width: 18, height: 18).background(Circle().fill(Color(red: 0.85, green: 0.25, blue: 0.22)))
            .keyframeAnimator(initialValue: 1.0, trigger: taps) { v, k in v.opacity(k) } keyframes: { _ in
                LinearKeyframe(1.0, duration: 0.45)
                LinearKeyframe(0.0, duration: 0.2)
            }
    }
}

/// A ripple at the place of a click.
private struct Ripple: View {
    var tint: Color
    var taps: Int
    var body: some View {
        Circle().stroke(tint, lineWidth: 3).frame(width: 60, height: 60)
            .keyframeAnimator(initialValue: 0.0, trigger: taps) { v, k in
                v.scaleEffect(0.15 + 0.85 * k).opacity(k == 0 ? 0 : 1 - k)
            } keyframes: { _ in
                CubicKeyframe(0.01, duration: 0.01)
                CubicKeyframe(1.0, duration: 0.4)
                MoveKeyframe(0.0)
            }
    }
}
