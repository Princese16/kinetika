import Foundation

/// A small grey picture of the window. It is compared only on this Mac: never sent or stored.
public struct Glance: Equatable, Sendable {
    public static let wide = 64, high = 40, fine = 4
    /// Which window it belongs to: when the window changes there is nothing to compare.
    public var place: [Int]
    public var pixels: [UInt8]
    public init(place: [Int], pixels: [UInt8]) { self.place = place; self.pixels = pixels }
    static var size: Int { wide * fine * high * fine }

    /// Which squares differ. nil: another window or another size of it.
    func differs(from o: Glance) -> Set<Int>? {
        guard place == o.place, pixels.count == Self.size, o.pixels.count == Self.size else { return nil }
        var out: Set<Int> = []
        let row = Self.wide * Self.fine
        for y in 0..<Self.high { for x in 0..<Self.wide {
            var sum = 0
            for j in 0..<Self.fine { let i = (y * Self.fine + j) * row + x * Self.fine; for k in i..<i + Self.fine { sum += abs(Int(pixels[k]) - Int(o.pixels[k])) } }
            if sum >= Self.fine * Self.fine * 7 { out.insert(y * Self.wide + x) }
        } }
        return out
    }
}

/// What changed on the screen after an action.
public enum Change: Equatable, Sendable {
    case none
    /// A small change: perhaps a switch, or perhaps only the colour of a button. The place in thousandths of the window (left, top, right, bottom).
    case small([Int])
    case big
}

/// Remembers a few of the last pictures and tells a real change from what always moves on the screen (a video, a blinking cursor, an advertisement).
public struct Watcher: Sendable {
    private var last: Glance?, before: Glance?
    /// How many times in the last comparisons the square changed by itself.
    private var trail: [Set<Int>] = []
    private var known: Set<Int> = []
    public init() {}
    static let memory = 12, often = 3
    /// Whether the picture is still moving (not counting what always moves).
    public private(set) var moving = false

    /// `learn`: whether to learn from this picture what always moves; nothing is learned from the quick looks after an action.
    public mutating func see(_ g: Glance, learn: Bool = true) {
        defer { last = g }
        guard let l = last, let d = g.differs(from: l) else { trail = []; if last != nil { known = []; moving = true }; return }
        moving = d.subtracting(known).count >= 2
        guard learn else { return }
        trail.append(d)
        if trail.count > Self.memory { trail.removeFirst() }
    }
    /// Right before the action.
    public mutating func mark() {
        before = last
        // What moved before the action does not move because of it.
        var n: [Int: Int] = [:]
        for s in trail { for c in s { n[c, default: 0] += 1 } }
        known = Set(n.filter { $0.value >= Self.often }.keys)
    }

    public func change() -> Change? {
        guard let b = before, let l = last else { return nil }
        guard let d = l.differs(from: b) else { return .big }
        // Next to a moving place too: the edge of a video or a scrolling line.
        let near = Set(known.flatMap { c in [c, c - 1, c + 1, c - Glance.wide, c + Glance.wide] })
        let real = d.subtracting(near)
        if real.count >= Glance.wide * Glance.high / 25 { return .big }
        guard real.count >= 2 else { return Change.none }
        let xs = real.map { $0 % Glance.wide }, ys = real.map { $0 / Glance.wide }
        return .small([xs.min()! * 1000 / Glance.wide, ys.min()! * 1000 / Glance.high, (xs.max()! + 1) * 1000 / Glance.wide, (ys.max()! + 1) * 1000 / Glance.high])
    }
}
