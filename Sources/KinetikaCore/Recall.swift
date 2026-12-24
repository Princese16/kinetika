import Foundation

/// Condensing the memory: the newest entries stay almost complete, old ones only a short line each, and the total length is limited.
/// It is done on the spot, without the model, so it slows nothing down.
public enum Recall {
    public static func compact(_ lines: [String], full: Int = 4, clip: Int = 400, short: Int = 90, budget: Int = 2_000) -> [String] {
        var out: [String] = [], left = budget
        for (i, l) in lines.reversed().enumerated() {
            let t = Text.clip(l, i < full ? clip : short)
            // The same request several times in a row says nothing new.
            if t == out.last { continue }
            left -= t.count
            if left < 0, !out.isEmpty { break }
            out.append(t)
        }
        return out.reversed()
    }
}
