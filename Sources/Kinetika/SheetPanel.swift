import AppKit
import KinetikaCore
import SwiftUI

/// A sheet of paper for a sketch or a drawing. It can be dragged and closed.
@MainActor final class SheetPanel {
    static let edge: CGFloat = 26, shade: CGFloat = 20
    private(set) var sketch: Sketch?
    private var panel: NSPanel?
    private(set) var view: SheetView?
    /// The place of the card from the top of the screen, without the shadow.
    var area: CGRect? { sketch == nil ? nil : panel.map { ReplyPanel.turned($0.frame).insetBy(dx: Self.shade, dy: Self.shade) } }

    /// How many screen points one unit of the drawing takes.
    private static func zoom(_ s: Sketch, in a: CGRect, _ text: CGFloat) -> CGFloat {
        let b = s.bounds
        return min(0.68 * max(0.8, text), min(720, a.width * 0.6) / max(1, b.width), min(520, a.height * 0.6) / max(1, b.height))
    }
    static func size(_ s: Sketch, in a: CGRect, _ text: CGFloat) -> CGSize {
        let k = zoom(s, in: a, text), b = s.bounds
        return CGSize(width: max(120, b.width * k + edge * 2), height: max(80, b.height * k + edge * 2))
    }

    func show(_ s: Sketch, _ r: CGRect, still: Bool) {
        close()
        sketch = s
        let w = SheetWindow(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView], backing: .buffered, defer: false)
        w.isFloatingPanel = true
        w.level = .statusBar
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        w.backgroundColor = .clear
        w.isOpaque = false
        w.hasShadow = false
        w.hidesOnDeactivate = false
        w.animationBehavior = .none
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.title = "Kinetika schema"
        let v = SheetView(sketch: s, still: still) { [weak self] in self?.close() }
        v.setAccessibilityLabel(Self.words(s))
        w.contentView = v
        w.setFrame(ReplyPanel.turned(r).insetBy(dx: -Self.shade, dy: -Self.shade).integral, display: true)
        w.alphaValue = still ? 1 : 0
        w.orderFrontRegardless()
        if !still { NSAnimationContext.runAnimationGroup { $0.duration = 0.2; w.animator().alphaValue = 1 } }
        v.draw()
        panel = w
        view = v
    }

    /// Adds to the same card. What is already drawn stays; if a new thing does not fit, the card grows.
    func change(_ s: Sketch, in area: CGRect, still: Bool) {
        guard let old = sketch, let v = view, let w = panel else { return }
        let (fresh, gone) = v.keys.move(from: old, to: s)
        sketch = s
        v.sketch = s
        v.setAccessibilityLabel(Self.words(s))
        let k = v.k, b = s.bounds, slack = Self.edge * 0.6 / k
        guard !v.box.insetBy(dx: -slack, dy: -slack).contains(b) else { v.more(fresh, gone); return }
        let box = v.box.union(b), z = min(k, min(720, area.width * 0.6) / max(1, box.width), min(520, area.height * 0.6) / max(1, box.height)), was = ReplyPanel.turned(w.frame).insetBy(dx: Self.shade, dy: Self.shade)
        let size = CGSize(width: max(120, box.width * z + Self.edge * 2), height: max(80, box.height * z + Self.edge * 2))
        // The paper grows to the side where room was missing.
        var r = z < k ? CGRect(x: was.midX - size.width / 2, y: was.midY - size.height / 2, width: size.width, height: size.height)
            : CGRect(origin: CGPoint(x: was.minX + (box.minX - v.box.minX) * k, y: was.minY + (box.minY - v.box.minY) * k), size: size)
        r.origin.x = max(area.minX + 6, min(r.minX, area.maxX - 6 - r.width)); r.origin.y = max(area.minY + 6, min(r.minY, area.maxY - 6 - r.height))
        v.box = box
        w.setFrame(ReplyPanel.turned(r).insetBy(dx: -Self.shade, dy: -Self.shade).integral, display: true)
        v.draw(fresh)
    }
    private static func words(_ s: Sketch) -> String { L("Sketch: ") + s.items.map(\.text).filter { !$0.isEmpty }.joined(separator: ", ") }

    func close() {
        sketch = nil
        guard let w = panel else { return }
        panel = nil
        view = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.18; w.animator().alphaValue = 0 }, completionHandler: { MainActor.assumeIsolated { w.orderOut(nil) } })
    }
}

private final class SheetWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
}

final class SheetView: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    var sketch: Sketch, keys: PartKeys
    /// Which part of the drawing the card shows and how many screen points one of its units takes.
    var box: CGRect
    private(set) var k: CGFloat = 1
    private var busy: CFTimeInterval = 0
    private let still: Bool, paper = CALayer(), art = CALayer(), x: NSHostingView<AnyView>
    private let id = UUID()

    init(sketch: Sketch, still: Bool, close: @escaping () -> Void) {
        self.sketch = sketch; self.still = still; keys = PartKeys(sketch.items.count); box = sketch.bounds
        x = NSHostingView(rootView: AnyView(Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white).frame(width: 17, height: 17).background(Circle().fill(Color(white: 0.55))).contentShape(Circle().inset(by: -5))
        }.buttonStyle(Press()).help(L("Dismiss")).accessibilityLabel(L("Dismiss the sketch"))))
        super.init(frame: .zero)
        wantsLayer = true
        paper.backgroundColor = NSColor(white: 0.99, alpha: 1).cgColor
        paper.cornerRadius = 16
        paper.borderWidth = 0.5
        paper.borderColor = NSColor(white: 0, alpha: 0.1).cgColor
        paper.shadowColor = .black; paper.shadowOpacity = 0.26; paper.shadowRadius = 10; paper.shadowOffset = CGSize(width: 0, height: 3)
        layer?.addSublayer(paper)
        layer?.addSublayer(art)
        addSubview(x)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }
    required init?(coder: NSCoder) { nil }

    /// `fresh`: what is new. Only that is drawn before your eyes, everything else is already there. nil: everything is drawn.
    func draw(_ fresh: Set<Int>? = nil) {
        let inner = bounds.insetBy(dx: SheetPanel.shade, dy: SheetPanel.shade)
        x.frame = CGRect(x: inner.minX - 6, y: inner.minY - 6, width: 17, height: 17)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        paper.frame = inner
        art.frame = bounds
        art.sublayers?.forEach { $0.removeFromSuperlayer() }
        let e = SheetPanel.edge
        k = min((inner.width - e * 2) / max(1, box.width), (inner.height - e * 2) / max(1, box.height))
        if let fresh { put(Set(sketch.items.indices).subtracting(fresh), 0) }
        put(fresh, CACurrentMediaTime() + 0.18)
    }

    /// Adds and erases, and leaves everything else alone.
    func more(_ fresh: Set<Int>, _ gone: Set<Int>) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        Art.rub(gone, in: art, still: still)
        put(fresh, max(CACurrentMediaTime() + (gone.isEmpty ? 0.05 : 0.25), busy))
    }

    private func put(_ only: Set<Int>?, _ start: CFTimeInterval) {
        let inner = bounds.insetBy(dx: SheetPanel.shade, dy: SheetPanel.shade), k = k, o = CGPoint(x: inner.midX - box.midX * k, y: inner.midY - box.midY * k)
        let end = Art.sketch(sketch, id: id, keys: keys.all, only: only, into: art, map: { CGPoint(x: o.x + $0.x * k, y: o.y + $0.y * k) }, kx: k, ky: k, over: false, window?.backingScaleFactor ?? 2, still ? 0 : start)
        if start > 0, !still { busy = end + 0.25 }
    }
}
