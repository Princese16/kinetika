import Foundation

/// How text "flows" while typing: letter by letter, fast, with a barely noticeable human rhythm.
public enum Typing {
    public struct Beat: Equatable, Sendable {
        public var text: String
        /// When to type each one, in seconds from the start.
        public var at: Double
    }

    /// A short sentence takes about half a second, a long letter 3 to 4 s.
    public static func duration(_ n: Int) -> Double { min(4, min(Double(n), 60) * 0.012 + Double(max(0, n - 60)) * 0.003) }

    public static func beats(_ text: String) -> [Beat] {
        let all = Array(text)
        guard !all.isEmpty else { return [] }
        let total = duration(all.count), size = max(1, Int((Double(all.count) * 0.008 / total).rounded(.up)))
        var parts: [String] = [], now = ""
        for c in all {
            if c.isNewline { if !now.isEmpty { parts.append(now); now = "" }; parts.append("\n"); continue }
            now.append(c)
            if now.count >= size { parts.append(now); now = "" }
        }
        if !now.isEmpty { parts.append(now) }
        let weights = parts.map { p -> Double in
            let c = p.last!
            return Double.random(in: 0.6...1.4) + (".,!?;:".contains(c) ? 1.6 : c == " " ? 0.5 : 0)
        }
        let k = total / weights.reduce(0, +)
        var t = 0.0
        return zip(parts, weights).map { p, w in defer { t += w * k }; return Beat(text: p, at: t) }
    }
}
