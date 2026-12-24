import KinetikaCore
import AppKit
import KinetikaKit

/// The animation of a picture being taken: a frame closes around the place, flashes, and the picture flies to the corner and stays there for a moment.
@MainActor final class SnapFx {
    private var stage: NSPanel?
    private var thumb: NSPanel?
    private var end: Task<Void, Never>?
    private var turn = 0
    /// For previews: in which part to show it.
    var area: CGRect?

    /// How long the picture stays in the corner.
    static let stay = 5.0
    static let frameTime = 0.42, flight = 0.62

    func show(_ s: Snap) {
        turn += 1
        let mine = turn
        end?.cancel()
        dropThumb(fast: true)
        stage?.orderOut(nil)
        let r = ReplyPanel.turned(s.rect)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: r.midX, y: r.midY)) }) ?? NSScreen.main else { return }
        let v = self.area ?? screen.visibleFrame, k = min(200 / r.width, 140 / r.height, 1), size = CGSize(width: max(36, r.width * k), height: max(28, r.height * k))
        let home = CGRect(x: v.maxX - size.width - 22, y: v.minY + 22, width: size.width, height: size.height)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { place(s, home); return }

        let w = OverlayPanel.make(frame: screen.frame, level: NSWindow.Level.statusBar.rawValue + 1)
        w.title = "Kinetika picture"
        let host = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        host.wantsLayer = true
        w.contentView = host
        stage = w
        w.orderFrontRegardless()
        guard let root = host.layer else { return }
        let o = screen.frame.origin, area = r.offsetBy(dx: -o.x, dy: -o.y), goal = home.offsetBy(dx: -o.x, dy: -o.y), all = root.bounds
        let whole = area.width * area.height > all.width * all.height * 0.9
        let now = CACurrentMediaTime(), shut = now + (whole ? 0.05 : Self.frameTime + 0.12)
        let glide = CAMediaTimingFunction(controlPoints: 0.16, 0.9, 0.24, 1)

        func anim(_ key: String, _ a: Any, _ b: Any, _ at: CFTimeInterval, _ d: CFTimeInterval, _ f: CAMediaTimingFunction) -> CABasicAnimation {
            let x = CABasicAnimation(keyPath: key)
            x.fromValue = a; x.toValue = b; x.beginTime = at; x.duration = d; x.timingFunction = f; x.fillMode = .both; x.isRemovedOnCompletion = false
            return x
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !whole {
            // The surroundings get darker and the bright area shrinks to the place needed.
            let start = area.insetBy(dx: -max(60, area.width * 0.35), dy: -max(60, area.height * 0.35))
            func hole(_ q: CGRect) -> CGPath { let p = CGMutablePath(); p.addRect(all); p.addPath(CGPath(roundedRect: q, cornerWidth: 9, cornerHeight: 9, transform: nil)); return p }
            let dim = CAShapeLayer()
            dim.fillRule = .evenOdd
            dim.fillColor = CGColor(gray: 0, alpha: 0.34)
            dim.path = hole(area)
            dim.opacity = 0
            root.addSublayer(dim)
            dim.add(anim("path", hole(start), hole(area), now, Self.frameTime, glide), forKey: nil)
            let shade = CAKeyframeAnimation(keyPath: "opacity")
            shade.values = [0, 1, 1, 0]; shade.keyTimes = [0, 0.22, 0.6, 1]; shade.beginTime = now; shade.duration = Self.frameTime + 0.5
            dim.add(shade, forKey: nil)

            let edge = CAShapeLayer()
            edge.fillColor = nil
            edge.strokeColor = Palette.ink.cgColor
            edge.lineWidth = 3
            edge.lineCap = .round
            edge.path = Self.corners(area)
            edge.opacity = 0
            Palette.glow(edge, 7)
            root.addSublayer(edge)
            edge.add(anim("path", Self.corners(start), Self.corners(area), now, Self.frameTime, glide), forKey: nil)
            let seen = CAKeyframeAnimation(keyPath: "opacity")
            seen.values = [0, 1, 1, 0]; seen.keyTimes = [0, 0.2, 0.72, 1]; seen.beginTime = now; seen.duration = Self.frameTime + 0.3
            edge.add(seen, forKey: nil)
        }

        let card = CALayer(), photo = CALayer(), flash = CALayer()
        card.bounds = CGRect(origin: .zero, size: goal.size)
        card.position = CGPoint(x: goal.midX, y: goal.midY)
        card.shadowColor = .black; card.shadowOpacity = 0.4; card.shadowRadius = 14; card.shadowOffset = CGSize(width: 0, height: -5)
        for l in [photo, flash] { l.frame = card.bounds; l.cornerRadius = 9; l.masksToBounds = true; l.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]; card.addSublayer(l) }
        photo.contents = s.image
        photo.contentsGravity = .resizeAspectFill
        photo.borderColor = CGColor(gray: 1, alpha: 0.85); photo.borderWidth = 2
        flash.backgroundColor = .white
        flash.opacity = 0
        root.addSublayer(card)
        // While the frame is closing there is no picture yet.
        card.add(anim("opacity", 0, 1, shut, 0.01, CAMediaTimingFunction(name: .linear)), forKey: nil)
        flash.add(anim("opacity", 0.9, 0, shut, 0.34, CAMediaTimingFunction(name: .easeOut)), forKey: nil)
        // It flies in a curve and shrinks; both movements keep the same rhythm, so they look like one.
        let go = shut + 0.16, ease = CAMediaTimingFunction(controlPoints: 0.55, 0.02, 0.18, 1)
        let path = CGMutablePath(), from = CGPoint(x: area.midX, y: area.midY), to = card.position
        path.move(to: from)
        path.addQuadCurve(to: to, control: CGPoint(x: from.x + (to.x - from.x) * 0.62, y: max(from.y, to.y) + min(90, hypot(to.x - from.x, to.y - from.y) * 0.12)))
        let fly = CAKeyframeAnimation(keyPath: "position")
        fly.path = path; fly.calculationMode = .paced; fly.beginTime = go; fly.duration = Self.flight; fly.timingFunction = ease; fly.fillMode = .both; fly.isRemovedOnCompletion = false
        card.add(fly, forKey: nil)
        let scale = CATransform3DMakeScale(area.width / goal.width, area.height / goal.height, 1)
        card.add(anim("transform", scale, CATransform3DIdentity, go, Self.flight, ease), forKey: nil)
        CATransaction.commit()

        let wait = go + Self.flight - CACurrentMediaTime()
        Task {
            try? await Task.sleep(for: .seconds(wait))
            guard mine == turn else { w.orderOut(nil); return }
            place(s, home)
            try? await Task.sleep(for: .milliseconds(80))
            w.orderOut(nil)
            if stage === w { stage = nil }
        }
    }

    /// The four corners of the frame.
    private static func corners(_ r: CGRect) -> CGPath {
        let p = CGMutablePath(), c: CGFloat = 9, l = min(26, r.width * 0.3, r.height * 0.3) + c
        for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0), (r.maxX, r.maxY, -1.0, -1.0), (r.minX, r.maxY, 1.0, -1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            p.move(to: CGPoint(x: x + dx * l, y: y))
            p.addLine(to: CGPoint(x: x + dx * c, y: y))
            p.addQuadCurve(to: CGPoint(x: x, y: y + dy * c), control: CGPoint(x: x, y: y))
            p.addLine(to: CGPoint(x: x, y: y + dy * l))
        }
        return p
    }

    // MARK: The picture in the corner

    private func place(_ s: Snap, _ r: CGRect) {
        let pad: CGFloat = 24
        let w = OverlayPanel.make(frame: r.insetBy(dx: -pad, dy: -pad), level: NSWindow.Level.statusBar.rawValue)
        w.ignoresMouseEvents = false
        w.title = "Kinetika picture card"
        let host = NSView(frame: CGRect(origin: .zero, size: w.frame.size))
        host.wantsLayer = true
        let t = Thumb(frame: CGRect(x: pad, y: pad, width: r.width, height: r.height), snap: s)
        t.over = { [weak self] in self?.end?.cancel(); if !$0 { self?.leave(after: 2) } }
        t.done = { [weak self] in self?.dropThumb() }
        host.addSubview(t)
        w.contentView = host
        w.orderFrontRegardless()
        thumb = w
        leave(after: Self.stay)
    }

    private func leave(after s: Double) {
        end?.cancel()
        end = Task { try? await Task.sleep(for: .seconds(s)); if !Task.isCancelled { dropThumb() } }
    }

    private func dropThumb(fast: Bool = false) {
        guard let w = thumb else { return }
        thumb = nil
        if fast { w.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.32
            c.timingFunction = CAMediaTimingFunction(name: .easeIn)
            w.animator().setFrameOrigin(CGPoint(x: w.frame.minX + 70, y: w.frame.minY))
            w.animator().alphaValue = 0
        } completionHandler: { MainActor.assumeIsolated { w.orderOut(nil) } }
    }
}

/// A small picture: a click opens it, and it can be dragged into a letter or another app.
private final class Thumb: NSView, NSDraggingSource {
    private let snap: Snap
    private var from: CGPoint?
    var over: (Bool) -> Void = { _ in }, done: () -> Void = {}

    init(frame: CGRect, snap: Snap) {
        self.snap = snap
        super.init(frame: frame)
        wantsLayer = true
        let back = CALayer()
        back.frame = bounds
        back.backgroundColor = .white
        back.cornerRadius = 9
        back.shadowColor = .black; back.shadowOpacity = 0.4; back.shadowRadius = 14; back.shadowOffset = CGSize(width: 0, height: -5)
        layer?.addSublayer(back)
        let l = CALayer()
        l.frame = bounds
        l.contents = snap.image
        l.contentsGravity = .resizeAspectFill
        l.cornerRadius = 9
        l.masksToBounds = true
        l.borderColor = CGColor(gray: 1, alpha: 0.85)
        l.borderWidth = 2
        layer?.addSublayer(l)
        layer?.masksToBounds = false
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(L("Open the picture"))
        toolTip = L("Click to open, drag to put it somewhere")
    }
    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseEntered(with e: NSEvent) { over(true) }
    override func mouseExited(with e: NSEvent) { over(false) }
    override func mouseDown(with e: NSEvent) { from = e.locationInWindow }
    override func mouseUp(with e: NSEvent) { if from != nil { open() } ; from = nil }
    override func accessibilityPerformPress() -> Bool { open(); return true }
    private func open() { NSWorkspace.shared.open(snap.file); done() }

    override func mouseDragged(with e: NSEvent) {
        guard let f = from, hypot(e.locationInWindow.x - f.x, e.locationInWindow.y - f.y) > 4 else { return }
        from = nil
        let i = NSDraggingItem(pasteboardWriter: snap.file as NSURL)
        i.setDraggingFrame(bounds, contents: NSImage(cgImage: snap.image, size: bounds.size))
        beginDraggingSession(with: [i], event: e, source: self)
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) { if operation.isEmpty { over(false) } else { done() } }
}
