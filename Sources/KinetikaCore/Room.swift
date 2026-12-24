import CoreGraphics
import Foundation

/// Where there is something to read on the screen and where it is empty. Coordinates from the top left corner, like those of elements.
public struct Room: @unchecked Sendable {
    public let area: CGRect
    static let cell: CGFloat = 8
    private let cols: Int, rows: Int
    /// A table of sums: how full any rectangle is can be found at once.
    private var sums: [Float]

    /// The average brightness of the background, 0…1. nil: unknown.
    public var light: ((CGRect) -> CGFloat?)?

    /// How to write in such a place.
    public enum Paper: Equatable, Sendable { case white, black, busy(dark: Bool) }

    /// A plain light or dark background suits text without a panel; a busy or grey one needs a panel.
    public func paper(_ r: CGRect) -> Paper {
        guard let l = light?(r) else { return .busy(dark: false) }
        guard area.contains(r.insetBy(dx: 2, dy: 2)), busy(r) < 0.015, l > 0.62 || l < 0.4 else { return .busy(dark: l < 0.5) }
        return l > 0.5 ? .white : .black
    }

    /// `busy`: how full a square is, 0…1.
    public init(area: CGRect, busy: (CGRect) -> Float) {
        self.area = area
        cols = max(1, Int((area.width / Self.cell).rounded(.up))); rows = max(1, Int((area.height / Self.cell).rounded(.up)))
        sums = [Float](repeating: 0, count: (cols + 1) * (rows + 1))
        for y in 0..<rows {
            var line: Float = 0
            for x in 0..<cols {
                line += busy(CGRect(x: area.minX + CGFloat(x) * Self.cell, y: area.minY + CGFloat(y) * Self.cell, width: Self.cell, height: Self.cell))
                sums[(y + 1) * (cols + 1) + x + 1] = sums[y * (cols + 1) + x + 1] + line
            }
        }
    }

    /// What part of the rectangle is full, 0…1.
    public func busy(_ r: CGRect) -> CGFloat {
        let x0 = min(cols, max(0, Int((r.minX - area.minX) / Self.cell))), x1 = min(cols, max(0, Int(((r.maxX - area.minX) / Self.cell).rounded(.up))))
        let y0 = min(rows, max(0, Int((r.minY - area.minY) / Self.cell))), y1 = min(rows, max(0, Int(((r.maxY - area.minY) / Self.cell).rounded(.up))))
        guard x1 > x0, y1 > y0 else { return 0 }
        let w = cols + 1, s = sums[y1 * w + x1] - sums[y0 * w + x1] - sums[y1 * w + x0] + sums[y0 * w + x0]
        return CGFloat(max(0, s)) / CGFloat((x1 - x0) * (y1 - y0))
    }

    /// The freest place for one of the sizes; of equally free ones the nearest to `near`. `avoid` (drawings, the bubble) must not be covered.
    public func place(_ sizes: [CGSize], avoid: [CGRect], near: CGPoint) -> (index: Int, frame: CGRect) {
        let inner = area.insetBy(dx: 10, dy: 10), far = max(1, hypot(area.width, area.height))
        var best = (index: 0, frame: CGRect.zero), least = CGFloat.infinity
        for (i, s) in sizes.enumerated() {
            let dx = max(0, inner.width - s.width), dy = max(0, inner.height - s.height), nx = Int(dx / 14) + 1, ny = Int(dy / 14) + 1
            for a in 0...nx { for b in 0...ny {
                let r = CGRect(x: inner.minX + dx * CGFloat(a) / CGFloat(nx), y: inner.minY + dy * CGFloat(b) / CGFloat(ny), width: s.width, height: s.height)
                var cost = busy(r.insetBy(dx: -6, dy: -6)) * 160 + hypot(r.midX - near.x, r.midY - near.y) / far * 8 + CGFloat(i) * 0.7
                guard cost < least else { continue }
                for v in avoid { let o = r.intersection(v); if !o.isNull, o.width > 0, o.height > 0 { cost += 60 + 200 * o.width * o.height / (r.width * r.height) } }
                if cost < least { least = cost; best = (i, r) }
            } }
        }
        return best
    }
}
