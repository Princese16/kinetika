import Foundation

/// An interface text in English. It remembers its shape ("Opened {0}."), so that the same text can be found in other languages.
public struct Phrase: ExpressibleByStringInterpolation, Sendable {
    /// The English text with {0}, {1}… in place of the changing parts.
    let key: String
    let parts: [String]

    public init(stringLiteral v: String) { key = v; parts = [] }
    public init(stringInterpolation i: StringInterpolation) { key = i.key; parts = i.parts }

    public struct StringInterpolation: StringInterpolationProtocol {
        var key = "", parts: [String] = []
        public init(literalCapacity: Int, interpolationCount: Int) { key.reserveCapacity(literalCapacity + 4 * interpolationCount) }
        public mutating func appendLiteral(_ s: String) { key += s }
        public mutating func appendInterpolation<T>(_ v: T) { key += "{\(parts.count)}"; parts.append(String(describing: v)) }
    }

    /// Puts the changing parts into a text. One pass, so braces inside a part stay as they are.
    func filled(_ t: String) -> String {
        guard !parts.isEmpty else { return t }
        var out = "", rest = t[...]
        while let a = rest.firstIndex(of: "{") {
            out += rest[..<a]
            let after = rest[rest.index(after: a)...]
            if let b = after.firstIndex(of: "}"), let n = Int(after[..<b]), parts.indices.contains(n) {
                out += parts[n]; rest = after[after.index(after: b)...]
            } else { out += "{"; rest = after }
        }
        return out + rest
    }

    public func text(in l: Lang) -> String {
        guard var t = Phrasebook.find(key, l) else { return filled(key) }
        // Wide punctuation already has its space: "按下：“发送”", not "按下： “发送”".
        if [.ja, .zh].contains(l) { for c in "。：？！，、；" { t = t.replacingOccurrences(of: "\(c) ", with: "\(c)") } }
        // An Arabic sentence that begins with a Latin name ("Google …") would be laid out from left to right: the invisible mark prevents it.
        return (l.rightToLeft && t.first { $0.isLetter }?.isASCII == true ? "\u{200F}" : "") + filled(t)
    }
}

/// Translations of the interface. Each language has its own file in this folder: an English line, and under it "= " with the translation.
/// English texts are written in the code itself. What has no translation is shown in English.
public enum Phrasebook {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var open: [Lang: [String: String]] = [:]

    static func find(_ key: String, _ l: Lang) -> String? {
        guard l != .en else { return nil }
        return lock.withLock {
            if let b = open[l] { return b[key] }
            let b = read(source(l))
            open[l] = b
            return b[key]
        }
    }

    static func read(_ s: String) -> [String: String] {
        var out: [String: String] = [:], key: String?
        for l in s.split(separator: "\n", omittingEmptySubsequences: true) {
            if l.hasPrefix("= ") {
                if let k = key { out[k] = plain(l.dropFirst(2)) }
                key = nil
            } else { key = plain(l) }
        }
        return out
    }
    private static func plain(_ s: Substring) -> String { s.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\"", with: "\"") }

    static func source(_ l: Lang) -> String {
        switch l {
        case .en: ""
        case .da: da; case .de: de; case .et: et; case .es: es; case .fr: fr; case .hr: hr; case .it: it; case .lv: lv; case .lt: lt
        case .hu: hu; case .nl: nl; case .nb: nb; case .pl: pl; case .pt: pt; case .ro: ro; case .sk: sk; case .fi: fi
        case .sv: sv; case .tr: tr; case .cs: cs; case .el: el; case .bg: bg; case .ru: ru; case .uk: uk; case .ar: ar
        case .ja: ja; case .ko: ko; case .zh: zh
        }
    }
}
