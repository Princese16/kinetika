import CoreGraphics
import Foundation

/// One visible line of a list or a page.
public struct Row: Equatable, Sendable {
    public var name: String, top: CGFloat, bottom: CGFloat
    public init(_ name: String, top: CGFloat, bottom: CGFloat) { self.name = name; self.top = top; self.bottom = bottom }
}

public enum Rows {
    public enum Shift: Equatable, Sendable {
        /// How far the content moved up; 0: it did not move.
        case by(CGFloat)
        /// There is not a single common line: an unseen gap was left between the views.
        case gap
        /// Lines without different names: they cannot be compared.
        case unknown
    }

    private static func single(_ r: [Row]) -> [String: CGFloat] {
        var n: [String: Int] = [:], at: [String: CGFloat] = [:]
        for x in r { n[x.name, default: 0] += 1; at[x.name] = x.top }
        return at.filter { n[$0.key] == 1 }
    }

    public static func shift(_ a: [Row], _ b: [Row]) -> Shift {
        if a == b { return a.isEmpty ? .unknown : .by(0) }
        let x = single(a), y = single(b)
        guard x.count >= 2, y.count >= 2 else { return .unknown }
        let moves = x.compactMap { n, t in y[n].map { t - $0 } }
        // A sticky header stays in place, so the other lines show the movement.
        let real = moves.filter { abs($0) >= 2 }.sorted()
        if !real.isEmpty { return .by(real[real.count / 2]) }
        return moves.count * 2 >= min(x.count, y.count) ? .by(0) : .gap
    }

    /// Adds a new view to the list looked through so far: overlapping lines are not written a second time.
    public static func join(_ all: inout [String], _ page: [String]) {
        for n in stride(from: min(all.count, page.count), to: 0, by: -1) where all.suffix(n).elementsEqual(page.prefix(n)) {
            all += page.dropFirst(n); return
        }
        // Something changed in the meantime: add only what was not there yet.
        let known = Set(all.suffix(120))
        all += page.filter { !known.contains($0) }
    }
}

/// Scrolls little by little and checks after every step whether the new view touches the earlier one.
public struct Stepper: Sendable {
    public enum Result: Equatable, Sendable { case moved([Row]), end([Row]), gap([Row]), stopped }
    public let height: CGFloat
    /// How many times further than asked the list really moves.
    var gain: CGFloat = 1
    public init(height: CGFloat) { self.height = height }

    /// `scroll(amount, again)`: a positive number scrolls down. `calm` waits until the view settles.
    public mutating func go(down: Bool = true, pages: CGFloat = 0.75, from before: [Row], isolation: isolated (any Actor)? = #isolation,
                            scroll: (CGFloat, Bool) async -> Bool, calm: () async -> Void, rows: () async -> [Row]?) async -> Result {
        let sign: CGFloat = down ? 1 : -1, ask = max(40, height * min(pages, 0.75) / gain)
        guard await scroll(sign * ask, false) else { return .stopped }
        await calm()
        guard var now = await rows() else { return .stopped }
        var s = Rows.shift(before, now)
        if s == .by(0) || (s == .unknown && now == before) {
            // Perhaps it is still loading, or the app did not accept the scrolling.
            guard await scroll(sign * ask, true) else { return .stopped }
            await calm()
            guard let again = await rows() else { return .stopped }
            now = again; s = Rows.shift(before, now)
            if s == .by(0) || now == before { return .end(now) }
        }
        if case .by(let d) = s {
            let g = abs(d) / ask
            gain = g > 1.05 ? min(8, g) : max(1, gain * 0.7)
            return .moved(now)
        }
        guard s == .gap else { return .moved(now) }
        // It jumped over: go back little by little until a line seen before is visible again.
        gain = min(8, max(gain * 1.6, 1.6))
        var back: CGFloat = 0.4
        for _ in 0..<10 {
            guard await scroll(-sign * back * height, false) else { return .stopped }
            await calm()
            guard let r = await rows() else { return .stopped }
            now = r
            guard case .by(let d) = Rows.shift(before, now) else { continue }
            if d * sign > 0 { return .moved(now) }
            // It went back too far: a little forward again.
            back = back > 0 ? -0.2 : -0.1
        }
        return .gap(now)
    }
}
