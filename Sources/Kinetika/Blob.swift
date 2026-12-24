import KinetikaCore
import AppKit
import SwiftUI

/// The living bubble. The system runs the animations (Core Animation), so they are smooth and use almost no processor.
final class BlobLayerView: NSView {
    enum Mood: Equatable { case idle, listening, speaking, thinking, asking }

    static let side: CGFloat = 76
    static let leaf = [0x9DEBDC, 0x4CCDBB, 0x18B09C, 0x0A9484]
    /// While it is dragged, nothing else changes the place of the window.
    static var dragging = false
    private let radius: CGFloat = 27
    private let body = CALayer(), glow = CAShapeLayer(), fill = CAGradientLayer(), shine = CAGradientLayer(), mask1 = CAShapeLayer(), rim = CAShapeLayer(), arrow = CAShapeLayer()
    private(set) var mood = Mood.idle
    private(set) var muted = false
    private(set) var away = false
    var click: () -> Void = {}
    var moved: () -> Void = {}
    var menuItems: () -> NSMenu? = { nil }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: Self.side, height: Self.side) }

    override init(frame: NSRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        layer?.masksToBounds = false
        let box = CGRect(x: 0, y: 0, width: Self.side, height: Self.side), c = CGPoint(x: Self.side / 2, y: Self.side / 2)
        for l in [body, glow, fill, shine, mask1, rim, arrow] { l.frame = box; l.contentsScale = 2 }
        layer?.addSublayer(body)

        glow.path = Self.flower(c, radius - 2, 0.38)
        glow.fillColor = NSColor(srgbRed: 0.05, green: 0.66, blue: 0.58, alpha: 0.4).cgColor
        glow.shadowColor = NSColor(srgbRed: 0.05, green: 0.66, blue: 0.58, alpha: 1).cgColor
        glow.shadowOpacity = 0.8; glow.shadowRadius = 8; glow.shadowOffset = .zero
        body.addSublayer(glow)

        // The green of the pointer: lighter at the top, deeper at the bottom.
        fill.colors = Self.leaf.map(Self.color)
        fill.locations = [0.12, 0.42, 0.66, 0.9]
        fill.startPoint = CGPoint(x: 0.5, y: 0); fill.endPoint = CGPoint(x: 0.5, y: 1)
        body.addSublayer(fill)
        shine.type = .radial
        shine.colors = [NSColor.white.withAlphaComponent(0.42).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        shine.startPoint = CGPoint(x: 0.5, y: 0.5); shine.endPoint = CGPoint(x: 1, y: 1)
        shine.frame = CGRect(x: 12, y: 8, width: 38, height: 34)
        fill.addSublayer(shine)
        mask1.path = Self.flower(c, radius, 0.38)
        fill.mask = mask1
        rim.path = Self.flower(c, radius - 0.6, 0.38)
        rim.fillColor = nil
        rim.strokeColor = NSColor.white.withAlphaComponent(0.42).cgColor
        rim.lineWidth = 1.2
        body.addSublayer(rim)

        arrow.path = Self.arrowPath(c)
        arrow.fillColor = Self.color(0x066156); arrow.strokeColor = Self.color(0x066156)
        arrow.lineWidth = 4; arrow.lineJoin = .round; arrow.opacity = 0.85
        body.addSublayer(arrow)
        toolTip = L("Click to type. Right-click for the menu.")
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Kinetika")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { live() } }

    static func color(_ h: Int) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }

    /// Eight soft petals. The number of points is always the same, so the shapes flow into each other.
    /// The shape is eight merged circles; `petal` is their size.
    static func flower(_ c: CGPoint, _ r: CGFloat, _ petal: CGFloat) -> CGPath {
        let p = CGMutablePath(), n = 192, d = 1 - petal, step = CGFloat.pi / 4
        for k in 0..<n {
            let a = CGFloat(k) / CGFloat(n) * 2 * .pi, off = abs((a / step).rounded() * step - a)
            // The dents are softened a little so that there are no sharp corners.
            let f = off > 0.33 ? 0.33 + (off - 0.33) * 0.45 : off
            let s = r * (d * cos(f) + sqrt(max(0, petal * petal - d * d * sin(f) * sin(f))))
            let q = CGPoint(x: c.x + s * cos(a + 0.2), y: c.y + s * sin(a + 0.2))
            k == 0 ? p.move(to: q) : p.addLine(to: q)
        }
        p.closeSubpath()
        return p
    }

    static func arrowPath(_ c: CGPoint) -> CGPath {
        let p = CGMutablePath(), o = CGPoint(x: c.x - 6.5, y: c.y - 6.5)
        p.move(to: o)
        p.addLine(to: CGPoint(x: o.x + 14, y: o.y + 5.4))
        p.addLine(to: CGPoint(x: o.x + 7.2, y: o.y + 8.2))
        p.addLine(to: CGPoint(x: o.x + 4.2, y: o.y + 14.6))
        p.closeSubpath()
        return p
    }

    // MARK: Movements

    private static let calm = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)

    private func live() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let c = CGPoint(x: Self.side / 2, y: Self.side / 2)
        for (l, r) in [(mask1, radius), (rim, radius - 0.6), (glow, radius - 2)] {
            l.removeAllAnimations()
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0; spin.toValue = 2 * CGFloat.pi; spin.duration = 36; spin.repeatCount = .infinity
            spin.preferredFrameRateRange = Self.calm
            l.add(spin, forKey: "spin")
            let breathe = CAKeyframeAnimation(keyPath: "path")
            breathe.values = [Self.flower(c, r, 0.38), Self.flower(c, r * 1.035, 0.43), Self.flower(c, r * 0.985, 0.35), Self.flower(c, r, 0.38)]
            breathe.duration = 5.5; breathe.repeatCount = .infinity; breathe.calculationMode = .cubic
            breathe.preferredFrameRateRange = Self.calm
            l.add(breathe, forKey: "breathe")
        }
        let drift = CAKeyframeAnimation(keyPath: "position")
        drift.values = [CGPoint(x: 31, y: 25), CGPoint(x: 45, y: 28), CGPoint(x: 38, y: 42), CGPoint(x: 31, y: 25)].map { NSValue(point: $0) }
        drift.duration = 7; drift.repeatCount = .infinity; drift.calculationMode = .cubicPaced
        drift.preferredFrameRateRange = Self.calm
        shine.add(drift, forKey: "drift")
        pace()
    }

    /// The speed is changed without interrupting the movement, so nothing jumps.
    private func pace() {
        let v: Float = switch mood { case .thinking: 7; case .speaking: 3; case .asking: 2; default: 1 }
        for l in [mask1, rim, glow, shine] as [CALayer] {
            let now = l.convertTime(CACurrentMediaTime(), from: nil)
            l.speed = v
            l.timeOffset = 0
            l.beginTime = 0
            let after = l.convertTime(CACurrentMediaTime(), from: nil)
            l.timeOffset = now - after
        }
    }

    private(set) var waking = false
    /// Just turned on: grey; once it has arrived it turns green.
    func wake(_ gray: Bool) {
        guard gray != waking else { return }
        waking = gray
        CATransaction.begin()
        CATransaction.setAnimationDuration(gray ? 0 : 0.35)
        fill.colors = (gray ? [0xEDEFF0, 0xCDD2D4, 0xAEB5B8, 0x959DA1] : Self.leaf).map(Self.color)
        glow.opacity = gray ? 0 : 1
        arrow.fillColor = Self.color(gray ? 0x5C6569 : 0x066156); arrow.strokeColor = arrow.fillColor
        CATransaction.commit()
    }

    private var lang = Lang.now
    func set(_ m: Mood, muted: Bool, away: Bool) {
        guard m != mood || muted != self.muted || away != self.away || lang != Lang.now else { return }
        lang = Lang.now
        let faster = m != mood
        mood = m; self.muted = muted; self.away = away
        if faster { pace() }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.3)
        arrow.opacity = away ? 0 : 0.85
        rim.strokeColor = (m == .asking ? NSColor.systemOrange : NSColor.white.withAlphaComponent(0.42)).cgColor
        body.opacity = muted && m == .idle ? 0.8 : 1
        CATransaction.commit()
        let scale: CGFloat = switch m { case .speaking: 1.13; case .thinking: 1.04; default: 1 }
        spring(to: scale)
        let said = switch m { case .thinking: L("Working"); case .speaking: L("Hearing you"); case .listening: L("Listening"); case .asking: L("Waiting for an answer"); case .idle: L("Listening is off") }
        setAccessibilityValue(said)
        let tip = L("Click to type. Right-click for the menu.")
        if toolTip != tip { toolTip = tip }
    }

    private func spring(to s: CGFloat) {
        let a = CASpringAnimation(keyPath: "transform.scale")
        a.fromValue = body.presentation()?.value(forKeyPath: "transform.scale") ?? 1
        a.toValue = s
        a.mass = 1; a.stiffness = 210; a.damping = 15; a.duration = a.settlingDuration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body.setValue(s, forKeyPath: "transform.scale")
        CATransaction.commit()
        body.add(a, forKey: "scale")
    }

    // MARK: The mouse

    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? {
        let q = convert(p, from: superview)
        return hypot(q.x - Self.side / 2, q.y - Self.side / 2) <= radius + 3 ? self : nil
    }
    override func accessibilityPerformPress() -> Bool { click(); return true }

    override func mouseDown(with e: NSEvent) {
        guard let w = window else { return }
        spring(to: 0.93)
        let from = w.frame.origin, grab = NSEvent.mouseLocation
        var far = false
        while let n = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), n.type != .leftMouseUp {
            let m = NSEvent.mouseLocation, dx = m.x - grab.x, dy = m.y - grab.y
            if !far, hypot(dx, dy) > 4 { far = true; Self.dragging = true }
            if far { w.setFrameOrigin(CGPoint(x: from.x + dx, y: from.y + dy)) }
        }
        Self.dragging = false
        spring(to: 1)
        far ? moved() : click()
    }

    override func rightMouseDown(with e: NSEvent) { if let m = menuItems() { NSMenu.popUpContextMenu(m, with: e, for: self) } }
}

struct BlobView: NSViewRepresentable {
    var mood: BlobLayerView.Mood
    var muted: Bool
    var away: Bool
    var waking = false
    var click: () -> Void = {}
    var moved: () -> Void = {}
    var menu: () -> NSMenu? = { nil }

    func makeNSView(context: Context) -> BlobLayerView { BlobLayerView(frame: .zero) }
    func updateNSView(_ v: BlobLayerView, context: Context) {
        v.click = click; v.moved = moved; v.menuItems = menu
        v.wake(waking)
        v.set(mood, muted: muted, away: away)
    }
    func sizeThatFits(_ p: ProposedViewSize, nsView: BlobLayerView, context: Context) -> CGSize? { CGSize(width: BlobLayerView.side, height: BlobLayerView.side) }
}
