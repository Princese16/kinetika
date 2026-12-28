import Foundation

/// Long-term memory: short facts about the user. Kept on this Mac, visible and editable in the settings.
public struct Memory: Codable, Equatable, Sendable {
    public struct Fact: Codable, Equatable, Identifiable, Sendable {
        public var id: Int
        public var text: String
        /// Until when it is valid; nil: forever.
        public var until: Date?
        public init(id: Int, text: String, until: Date? = nil) { self.id = id; self.text = text; self.until = until }
    }

    /// Limits so that the memory never slows anything down: all of it fits into about one screen of text.
    public static let most = 40, longest = 160, budget = 3_000, longestStay = 30
    /// By how much the limits may be exceeded for a while, until similar facts are joined.
    static let spare = 8, spareText = 1_000

    public var facts: [Fact] = []
    private var next = 1

    public init() {}

    /// From the old free text in the settings.
    public init(text: String) {
        for l in text.split(whereSeparator: \.isNewline) {
            // A new sentence begins with a capital letter, so a dot inside a sentence does not divide it.
            var parts: [String] = []
            for p in String(l).components(separatedBy: ". ") {
                if let c = p.first, !c.isUppercase, !parts.isEmpty { parts[parts.count - 1] += ". " + p } else { parts.append(p) }
            }
            for p in parts { add(p.trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespaces))) }
        }
    }

    /// `days`: for how many days after today to keep it (0: only today); nil: forever.
    @discardableResult public mutating func add(_ raw: String, days: Int? = nil, now: Date = Date()) -> Bool {
        prune(now)
        let t = Text.clip(Text.collapse(raw), Self.longest)
        guard !t.isEmpty, !Self.isSecret(t) else { return false }
        let key = Text.words(t)
        facts.removeAll { Text.words($0.text) == key || Text.words($0.text).isEmpty }
        let until = days.flatMap { Calendar.current.date(byAdding: .day, value: min(Self.longestStay, max(0, $0)) + 1, to: Calendar.current.startOfDay(for: now)) }
        facts.append(Fact(id: next, text: t, until: until))
        next += 1
        // The oldest make room at once only when the spare room is used up too.
        cut(Self.most + Self.spare, Self.budget + Self.spareText)
        return true
    }
    private var size: Int { facts.reduce(0) { $0 + $1.text.count } }
    private mutating func cut(_ n: Int, _ chars: Int) { while facts.count > n || size > chars { facts.removeFirst() } }
    /// Whether it is time to tidy up. Half of the spare room is left, so that the model is not asked about every new fact.
    public var isFull: Bool { facts.count > Self.most + Self.spare / 2 || size > Self.budget + Self.spareText / 2 }
    /// After joining: what does not fit into the usual limits goes, the oldest first.
    public mutating func trim() { cut(Self.most, Self.budget) }

    /// Clears what mattered only on that day.
    public mutating func prune(_ now: Date = Date()) { facts.removeAll { $0.until.map { $0 <= now } ?? false } }

    public mutating func forget(_ id: Int) -> Fact? {
        guard let i = facts.firstIndex(where: { $0.id == id }) else { return nil }
        return facts.remove(at: i)
    }

    /// How the model sees the facts.
    public var lines: String {
        facts.filter { !Text.words($0.text).isEmpty && !Self.isSecret($0.text) }.map { "m\($0.id). \($0.until == nil ? "" : "(for now) ")\(Text.clip(Text.collapse($0.text), Self.longest))" }.joined(separator: "\n")
    }

    /// Passwords, cards, personal and account numbers, keys.
    public static func isSecret(_ s: String) -> Bool {
        let w = Text.words(s)
        if w.contains(where: { ["password", "passcode"].contains(where: $0.hasPrefix) || ["pin", "cvv", "cvc"].contains($0) }) { return true }
        var digits = "", before: Character = " "
        for c in s + "|" {
            if c.isASCII, c.isNumber { digits.append(c); continue }
            if c == " " || c == "-", !digits.isEmpty { continue }
            let phone = before == "+" || digits.hasPrefix("0") && digits.count <= 12
            if digits.count >= 11, !phone { return true }
            digits = ""; before = c
        }
        // A long mixture of letters and digits without spaces is a key or a code.
        return s.split(whereSeparator: { $0.isWhitespace || "/.?=&@:„“\"".contains($0) }).contains { t in
            t.count >= 20 && t.contains(where: \.isNumber) && t.contains(where: \.isLetter)
        }
    }

    /// Is the fact really from the user's words and not from text on the screen?
    public static func isFrom(_ said: String, _ fact: String) -> Bool { !marks(said).isDisjoint(with: marks(fact)) }
    /// The beginnings of the words that tell what a sentence is about. Without spaces between words: every three characters in a row.
    private static func marks(_ s: String) -> Set<String> {
        var out: Set<String> = []
        for w in Text.words(s) where !Common.contains(w) {
            if !Text.isGlued(w) { if w.count >= 3 { out.insert(String(w.prefix(4))) }; continue }
            if w.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) || (0x1100...0x11FF).contains($0.value) }) { if w.count >= 2 { out.insert(String(w.prefix(2))) }; continue }
            for r in w.split(whereSeparator: { Text.isGlued(String($0)) }) where r.count >= 3 && !Common.contains(String(r)) { out.insert(String(r.prefix(4))) }
            let c = Array(w)
            // Hiragana is mostly grammar, so at least two of the three characters must be something else.
            for i in 0..<max(0, c.count - 2) {
                let t = c[i...i + 2]
                if t.allSatisfy({ Text.isGlued(String($0)) }), t.filter({ !("\u{3041}"..."\u{309F}").contains($0) }).count >= 2 { out.insert(String(t)) }
            }
        }
        return out
    }

    /// Is the user really asking to forget, or correcting an old fact?
    public static func asksToForget(_ said: String) -> Bool {
        Text.words(said).contains { $0.hasPrefix("forget") }
    }
}

/// The memory of the day: what was asked today and where it took place. Only in memory, never written to disk.
public struct Past: Equatable, Sendable {
    public var at: Date, request: String, result: String, place: String
    public init(at: Date, request: String, result: String, place: String = "") { self.at = at; self.request = request; self.result = result; self.place = place }

    /// Yesterday's requests no longer matter, but a conversation does not break off at midnight.
    public func isFresh(_ now: Date, _ calendar: Calendar = .current) -> Bool { calendar.isDate(at, inSameDayAs: now) || now.timeIntervalSince(at) < 3 * 3600 }

    func line(_ now: Date, full: Bool) -> String {
        let m = max(0, Int(now.timeIntervalSince(at) / 60))
        let ago = m < 1 ? "just now" : m < 60 ? "\(m) min ago" : "\(m / 60) h ago"
        let done = result == "done"
        var s = "[\(ago)] \(PlannerWire.quote(Text.clip(request, full ? 300 : 70)))"
        if full || !done { s += " → " + Text.clip(result, full ? 300 : 50) }
        if !place.isEmpty { s += " (on screen then: \(Text.clip(place, full ? 260 : 130)))" }
        return s
    }

    /// The newest four almost complete, older ones a short line each, and the total length is limited.
    public static func lines(_ all: [Past], now: Date, full: Int = 4, budget: Int = 3_000) -> [String] {
        var out: [String] = [], left = budget, last: Past?
        for (i, p) in all.filter({ $0.isFresh(now) }).reversed().enumerated() {
            if let l = last, l.request == p.request, l.place == p.place { continue }
            let t = p.line(now, full: i < full)
            left -= t.count
            if left < 0, !out.isEmpty { break }
            out.append(t)
            last = p
        }
        return out.reversed()
    }

    /// The app, the title of the window and the address. Titles are written by others, so they are quoted.
    public static func place(_ s: ScreenState) -> String {
        guard !s.appName.isEmpty || !s.url.isEmpty else { return "" }
        let u = s.url.count > 160 ? String(s.url.prefix { $0 != "?" && $0 != "#" }.prefix(160)) : s.url
        return [s.appName, s.windowTitle.isEmpty ? "" : PlannerWire.quote(Text.clip(s.windowTitle, 60)), u].filter { !$0.isEmpty }.joined(separator: " ")
    }
}
