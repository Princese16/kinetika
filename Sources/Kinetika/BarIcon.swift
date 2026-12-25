import AppKit

/// The sign from the app icon for the menu bar: an arrow with the trails of its flight. In one colour, so that the Mac
/// makes it white or black to suit the bar. Filled: Kinetika is on; an outline: off.
enum BarIcon {
    @MainActor static let on = image(filled: true)
    @MainActor static let off = image(filled: false)
    static let side: CGFloat = 18

    static func image(filled: Bool) -> NSImage {
        let i = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.setLineCap(.round); c.setLineJoin(.round)
            for (from, to, a, b, alpha) in [
                (CGPoint(x: 1.6, y: 3.0), CGPoint(x: 8.0, y: 7.2), CGPoint(x: 4.4, y: 2.2), CGPoint(x: 6.6, y: 4.0), 1.0),
                (CGPoint(x: 1.6, y: 6.4), CGPoint(x: 6.4, y: 9.2), CGPoint(x: 3.8, y: 5.9), CGPoint(x: 5.4, y: 7.2), 0.65),
            ] {
                c.move(to: from); c.addCurve(to: to, control1: a, control2: b)
                c.setLineWidth(1.5); c.setStrokeColor(CGColor(gray: 0, alpha: alpha)); c.strokePath()
            }
            let p = CGMutablePath()
            p.addLines(between: [CGPoint(x: 16.4, y: 16.2), CGPoint(x: 6.9, y: 11.7), CGPoint(x: 10.6, y: 10.4), CGPoint(x: 12.2, y: 6.6)]); p.closeSubpath()
            c.addPath(p); c.setLineWidth(1.3); c.setStrokeColor(.black); c.setFillColor(.black)
            c.drawPath(using: filled ? .fillStroke : .stroke)
            return true
        }
        i.isTemplate = true
        i.accessibilityDescription = "Kinetika"
        return i
    }
}
