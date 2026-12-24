import Foundation

/// When Kinetika is on, everything it hears is meant for it. In the settings it can be made to react only to its name.
public enum Addressing: Equatable, Sendable {
    case yes(String)      // the text without the name
    case no

    /// Sighs and the like: nothing can be done with them.
    static let noise: Set<String> = ["mhm", "mm", "mmm", "hm", "hmm", "aha", "e", "a", "aa", "o", "u", "m", "uh", "um", "thanks", "thank", "you"]

    public static func judge(_ raw: String, nameOnly: Bool) -> Addressing {
        var text = Text.collapse(raw)
        // "キネティカサファリを開いて": the name is joined to the sentence.
        if Lang.now.glued, let n = names.first(where: { Text.fold(text).hasPrefix($0) }), Text.fold(text).count == text.count, text.count > n.count, text[text.index(text.startIndex, offsetBy: n.count)].isLetter {
            text.insert(" ", at: text.index(text.startIndex, offsetBy: n.count))
        }
        var t = Tokens(text)
        guard !t.folded.isEmpty, text.count >= 2 || Text.isGlued(text) else { return .no }
        while let f = t.first, ["hey", "hi", "hello", "okay", "ok"].contains(f), t.folded.count > 1 { t.dropFirst() }
        if let n = named(t.folded, text, nameOnly: nameOnly) {
            let rest = t.tail(n)
            return rest.isEmpty ? .no : .yes(rest)
        }
        if nameOnly { return isStop(text) ? .yes(text) : .no }
        return t.folded.allSatisfy(noise.contains) ? .no : .yes(text)
    }

    /// The name and how speech recognition sometimes hears it.
    static let names: Set<String> = Set(["kinetika", "kinetikas", "kinetyka", "kinetica", "kinetikah", "kinettika", "cinetika", "cinetica", "ginetika",
                                      "cinetique", "kineetika", "kinetiikka", "кинетика", "кінетика", "кінетіка", "κινητικα", "κινετικα", "كينيتيكا", "كينتيكا", "كينيتكا", "كاينيتيكا"] + ["キネティカ", "キネチカ", "キネティカー", "키네티카", "키네틱카", "기네티카", "基内蒂卡", "奇内蒂卡", "凯内蒂卡", "金内蒂卡"].map(Text.fold))
    /// Real English words: a name only when followed by a comma, or when it reacts only to its name.
    static let nearNames: Set<String> = ["kinetic", "kinetics", "kinetik"]
    /// How many of the first words are the name (speech recognition sometimes splits it in two).
    static func named(_ w: [String], _ raw: String, nameOnly: Bool) -> Int? {
        guard let f = w.first else { return nil }
        if names.contains(f) { return 1 }
        if nearNames.contains(f), nameOnly || raw.range(of: "(?i)\\bkineti(c|cs|k)\\s*[,.!:–-]", options: .regularExpression) != nil { return 1 }
        return w.count > 1 && names.contains(f + w[1]) ? 2 : nil
    }
    static func isStop(_ s: String) -> Bool {
        let p = Text.words(s).joined(separator: " ")
        return Instant.stopPhrases.contains(p) || Instant.offPhrases.contains(p) || Words.now.map { $0.stop.contains(p) || $0.off.contains(p) } == true
    }
}
