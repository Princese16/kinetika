import Foundation

/// The limits between which Kinetika changes the thinking effort by itself. The effort set by the user is the usual level it returns to.
public struct EffortRange: Equatable, Sendable {
    public static let levels = ["low", "medium", "high", "xhigh", "max"]
    public private(set) var least: String, most: String
    public init(_ least: String = "low", _ most: String = "high") {
        let a = Self.levels.firstIndex(of: least) ?? 0, b = Self.levels.firstIndex(of: most) ?? 2
        self.least = Self.levels[min(a, b)]; self.most = Self.levels[max(a, b)]
    }
    /// When one limit is moved past the other, the other moves along.
    public func with(least l: String) -> EffortRange { Self.at(l) > Self.at(most) ? .init(l, l) : .init(l, most) }
    public func with(most m: String) -> EffortRange { Self.at(m) < Self.at(least) ? .init(m, m) : .init(least, m) }
    private static func at(_ e: String) -> Int { levels.firstIndex(of: e) ?? 0 }

    /// What effort to think with in this step. `allowed`: what the model itself can do.
    public func effort(_ set: String, _ tier: Tier, allowed: [String] = levels) -> String {
        guard Self.levels.contains(set), !allowed.isEmpty else { return set }
        let lo = Self.at(least), hi = Self.at(most), base = min(max(Self.at(set), lo), hi)
        let want = switch tier { case .light: lo; case .fast, .strong: base; case .deep: min(base + 1, hi); case .most: hi }
        let can = allowed.compactMap { Self.levels.firstIndex(of: $0) }.sorted()
        // When the model does not have this level, take the nearest lower one, but stay within the limits if at all possible.
        let i = can.last { $0 <= want && $0 >= lo } ?? can.first { $0 >= want && $0 <= hi } ?? can.last { $0 <= want } ?? can.first
        return i.map { Self.levels[$0] } ?? set
    }
}
