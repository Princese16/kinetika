import Foundation

/// Making text uniform: without diacritics, in lower case, without punctuation at the edges.
public enum Text {
    public static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }

    /// Uniform words; punctuation is dropped.
    public static func words(_ s: String) -> [String] {
        fold(s).split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// Chinese, Japanese or Korean writing.
    static func isGlued(_ w: String) -> Bool { w.unicodeScalars.contains { $0.value >= 0x2E80 && $0.value < 0xFB00 || $0.value >= 0x1100 && $0.value < 0x1200 } }
    /// About how many words: a Chinese or Japanese sentence without spaces is one "word", so two characters count as a word.
    static func size(_ s: String) -> Int { words(s).reduce(0) { $0 + (isGlued($1) ? max(1, $1.count / 2) : 1) } }

    public static func collapse(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }

    public static func clip(_ s: String, _ n: Int) -> String {
        let c = collapse(s)
        return c.count <= n ? c : String(c.prefix(n - 1)) + "…"
    }

    /// The Levenshtein distance, given up once it passes the limit.
    public static func distance(_ a: String, _ b: String, limit: Int = 3) -> Int {
        let x = Array(a), y = Array(b)
        if abs(x.count - y.count) > limit { return limit + 1 }
        if x.isEmpty || y.isEmpty { return max(x.count, y.count) }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var prev = row[0]
            row[0] = i
            var best = row[0]
            for j in 1...y.count {
                let cur = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (x[i - 1] == y[j - 1] ? 0 : 1))
                prev = cur
                best = min(best, row[j])
            }
            if best > limit { return limit + 1 }
        }
        return row[y.count]
    }
}
