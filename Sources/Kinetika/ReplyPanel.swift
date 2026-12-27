import AppKit
import Combine
import KinetikaCore
import KinetikaKit
import SwiftUI

/// The text of the answer in its own window: it appears where the screen is empty, not necessarily next to the bubble.
@MainActor final class ReplyPanel {
    final class State: ObservableObject {
        @Published var reply: AppModel.Reply?
        @Published var shown = false
        @Published var fading = false
        @Published var scale = 1.0
        @Published var wide: CGFloat = 300
        @Published var paper = Room.Paper.busy(dark: false)
        /// Only the first time: the text is written before your eyes.
        var writes = false
    }

    /// A margin for the shadow and the "×" button.
    static let margin: CGFloat = 22
    let state = State()
    private let model: AppModel
    private(set) var panel: NSPanel!
    private var turn = 0
    /// The centre of the bubble in Cocoa coordinates.
    var blob: () -> CGPoint? = { nil }
    /// In which part of the screen to show it and where that part is empty (replaced in previews).
    var area: () -> CGRect? = { nil }
    var room: (CGRect) async -> Room

    /// A text that was asked to stay has its own window; nil: the usual answer.
    let pin: AppModel.Reply?
    /// The other texts of Kinetika on the screen: not to be put over them.
    var others: () -> [CGRect] = { [] }
    typealias Spot = (frame: NSRect, wide: CGFloat, scale: Double)

    init(_ m: AppModel, pin: AppModel.Reply? = nil, at home: Spot? = nil) {
        model = m
        self.pin = pin
        if let pin, let home { spots[pin.id] = home }
        let catalog = m.catalog
        room = { area in
            if let r = await Look.room(area) { return r }
            return await AXScreen(catalog: catalog).room(area)
        }
        panel = MovablePanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.isMovableByWindowBackground = true
        panel.title = "Kinetika answer"
        let host = ReplyHost(rootView: ReplyHolder(state: state, model: m, pin: pin?.id))
        host.sizingOptions = []
        panel.contentView = host
        for n in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: n).receive(on: RunLoop.main).sink { [weak self] _ in self?.disturbed() }.store(in: &bag)
        }
        // When the text is dragged, the arrows follow it.
        NotificationCenter.default.publisher(for: NSWindow.didMoveNotification, object: panel).receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self, self.state.shown, !self.finding else { return }
            if self.pin == nil { self.model.ink.link(self.text, animated: false) }
            self.disturbed()
        }.store(in: &bag)
    }

    private var bag: Set<AnyCancellable> = []
    private var checking: Task<Void, Never>?
    /// The place of the text from the top of the screen, without the empty margins.
    private var text: CGRect { Self.turned(panel.frame).insetBy(dx: Self.margin + 8, dy: Self.margin + 4) }

    /// The answer that is visible now.
    var shown: CGRect? { state.shown ? text : nil }

    /// The picture under the text may have changed (scrolled, another window opened): if the background no longer suits it, the text gets a panel.
    func disturbed() {
        guard state.shown || finding else { return }
        checking?.cancel()
        checking = Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, state.shown, !finding else { return }
            let r = text, map = await room(Self.turned(panel.screen?.visibleFrame ?? panel.frame))
            guard !Task.isCancelled, state.shown, r == text else { return }
            let now = map.paper(r)
            if now != state.paper { state.paper = now }
        }
    }

    /// Called every time the model changes.
    func update() {
        let r = pin.map { p in model.on && model.pinned.contains { $0.id == p.id } ? p : nil } ?? (model.on && model.pending == nil && model.question == nil ? model.reply : nil)
        if let r {
            if r.id != state.reply?.id || !state.shown && !finding { state.scale = model.textScale; Task { await show(r) } } else if model.textScale != state.scale { rescale() }
        } else if state.shown || finding { hide() }
    }

    private var finding = false

    /// Where the text stood that a question or an error covered for a while: it comes back to the same place and is not written again.
    private var spots: [UUID: Spot] = [:]
    /// Where this text is now or was a moment ago.
    func spot(of id: UUID) -> Spot? { state.reply?.id == id && state.shown ? (panel.frame, state.wide, state.scale) : spots[id] }

    /// When asked to move it: closer to that edge of the screen, in an empty place.
    func move(_ to: OwnText.Side) {
        guard state.shown, let r = state.reply else { return }
        let v = Self.turned(panel.screen?.visibleFrame ?? panel.frame), t = text
        let near = switch to { case .left: CGPoint(x: v.minX, y: t.midY); case .right: CGPoint(x: v.maxX, y: t.midY); case .up: CGPoint(x: t.midX, y: v.minY); case .down: CGPoint(x: t.midX, y: v.maxY) }
        Task { await show(r, near: near) }
    }

    private func show(_ r: AppModel.Reply, near aim: CGPoint? = nil) async {
        turn += 1
        let mine = turn
        if state.shown, let o = state.reply, o.id != r.id { spots[o.id] = (panel.frame, state.wide, state.scale) }
        finding = true
        // The old text does not get in the way of finding a place for the new one.
        state.shown = false
        state.fading = false
        let again = spots[r.id]
        spots = spots.filter { $0.key == model.kept?.id || $0.key == pin?.id }
        state.reply = r
        if aim == nil, let a = again, a.scale == state.scale {
            state.wide = a.wide; state.writes = false
            panel.setFrame(a.frame, display: true)
            panel.orderFrontRegardless()
            try? await Task.sleep(for: .milliseconds(20))
            guard mine == turn else { return }
            finding = false; state.shown = true
            if pin == nil { model.ink.link(text) }
            return disturbed()
        }
        guard let c = blob() ?? NSScreen.main.map({ CGPoint(x: $0.frame.midX, y: $0.frame.maxY - 80) }),
              let visible = area() ?? (NSScreen.screens.first { NSMouseInRect(c, $0.frame, false) } ?? NSScreen.main)?.visibleFrame else { finding = false; return }
        let where_ = Self.turned(visible)
        let map = await room(where_)
        guard mine == turn else { return }
        let base = 300 * max(1, state.scale), widths: [CGFloat] = r.text.count > 60 ? [min(560, base), min(440, base * 0.74), min(620, base * 1.35)] : [min(560, base)]
        let sizes = widths.map { size(r, $0) }
        var avoid = model.ink.areas.map { $0.insetBy(dx: -18, dy: -16) }
        avoid += others().map { $0.insetBy(dx: -14, dy: -12) }
        let spot = Pointer.flip(c)
        avoid.append(CGRect(x: spot.x - 42, y: spot.y - 42, width: 84, height: 84))
        if let t = model.pointerTip.map(Pointer.flip) { avoid.append(CGRect(x: t.x - 14, y: t.y - 14, width: 60, height: 60)) }
        // Next to what is being talked about; if nothing is marked, next to the bubble.
        let ink = model.ink.areas.reduce(CGRect.null) { $0.union($1) }
        let near = aim ?? (!ink.isNull && where_.intersects(ink) ? CGPoint(x: ink.midX, y: ink.midY) : CGPoint(x: spot.x, y: spot.y + 60))
        let best = map.place(sizes, avoid: avoid, near: near)
        state.wide = widths[best.index]
        state.paper = map.paper(best.frame)
        state.writes = aim == nil && again == nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(Self.turned(best.frame).insetBy(dx: -Self.margin, dy: -Self.margin).integral, display: true)
        panel.orderFrontRegardless()
        // First the new content and then the appearing, so that the animation starts from it.
        try? await Task.sleep(for: .milliseconds(20))
        guard mine == turn else { return }
        finding = false
        state.shown = true
        if pin == nil { model.ink.link(text) }
    }

    private func hide() {
        turn += 1
        finding = false
        let mine = turn
        if state.shown, let r = state.reply { spots[r.id] = (panel.frame, state.wide, state.scale) }
        state.fading = state.shown
        state.shown = false
        checking?.cancel()
        if pin == nil { model.ink.link(nil, animated: false) }
        Task { try? await Task.sleep(for: .milliseconds(300)); if mine == turn { panel.orderOut(nil); state.reply = nil; state.fading = false } }
    }

    /// When the text size changes it stays in the same place, but does not leave the screen.
    private func rescale() {
        state.scale = model.textScale
        guard let r = state.reply else { return }
        state.wide = min(560, 300 * max(1, state.scale))
        let s = size(r, state.wide), now = panel.frame
        var f = CGRect(x: now.midX - s.width / 2, y: now.midY - s.height / 2, width: s.width, height: s.height)
        if let v = panel.screen?.visibleFrame.insetBy(dx: 8, dy: 8) { f.origin.x = max(v.minX, min(f.minX, v.maxX - f.width)); f.origin.y = max(v.minY, min(f.minY, v.maxY - f.height)) }
        panel.setFrame(f.insetBy(dx: -Self.margin, dy: -Self.margin).integral, display: true)
    }

    private func size(_ r: AppModel.Reply, _ wide: CGFloat) -> CGSize {
        NSHostingController(rootView: ReplyBubble(reply: r, scale: state.scale, wide: wide) {}).sizeThatFits(in: CGSize(width: 900, height: 900))
    }

    /// From Cocoa to top-left coordinates and back.
    static func turned(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - r.maxY, width: r.width, height: r.height) }
}

private final class MovablePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
}

private final class ReplyHost: NSHostingView<ReplyHolder> {
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
}

struct ReplyHolder: View {
    @ObservedObject var state: ReplyPanel.State
    let model: AppModel
    var pin: UUID?
    var body: some View {
        Color.clear.overlay {
            if let r = state.reply {
                // While a place is being looked for, the text is not written yet: writing starts together with appearing.
                if state.shown || state.fading {
                    ReplyBubble(reply: r, scale: state.scale, wide: state.wide, paper: state.paper, writes: state.writes, reading: { if pin == nil { model.readingReply = $0 } }) { if let pin { model.unpin(pin) } else { model.tidy(all: false) } }
                        .id(r.id).fixedSize().opacity(state.shown ? 1 : 0).animation(.easeOut(duration: 0.2), value: state.shown)
                }
            }
        }
        .environment(\.colorScheme, .light)
    }
}
