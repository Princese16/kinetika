import Foundation

/// "Type: hello, I am not coming tomorrow": the text is typed as it is said, so it can be typed while the user is speaking.
public enum Dictation {
    private static let strict: Set<String> = ["type"]
    private static let loose: Set<String> = ["write"]
    /// Beginnings after which it is clear that this is the text itself and not the subject of a letter.
    private static let greetings: Set<String> = ["hello", "hi", "hey", "dear", "good"]
    /// After "type" this points to something else and not to the text itself.
    private static let points = ["everything", "result", "data", "table", "excel", "password", "code", "about", "email", "message", "program"]
    private static let short: Set<String> = ["i", "it", "them", "this", "that", "these", "the", "my", "in", "into", "what", "a", "an", "down"]
    private static let places = ["excel", "google", "notes", "word", "discord", "search", "field", "document", "email", "message", "chat", "browser", "sheet"]

    /// The dictated text. nil: the model has to understand the request.
    public static func text(_ raw: String) -> String? {
        var t = Tokens(raw)
        while let f = t.first, Instant.polite.contains(f) || Flow.joiners.contains(f), t.folded.count > 1 { t.dropFirst() }
        guard let v = t.first, strict.contains(v) || loose.contains(v), t.folded.count > 1 else { return nil }
        let gap = raw[t.ranges[0].upperBound..<t.ranges[1].lowerBound], colon = gap.contains(":")
        let next = t.folded[1]
        if !colon {
            if strict.contains(v) { if short.contains(next) || points.contains(where: { $0.count > 3 && next.hasPrefix($0) }) { return nil } } else if !greetings.contains(next) { return nil }
            // "Type hello into the search": the place still has to be found.
            for (i, w) in t.folded.enumerated() where i > 1 && i >= t.folded.count - 4 && ["i", "in", "into"].contains(w) {
                if t.folded[(i + 1)...].contains(where: { x in places.contains { x.hasPrefix($0) } }) { return nil }
            }
        }
        if next.hasPrefix("password") { return nil }
        let marks = "„“\"”"
        var s = t.tail(1).trimmingCharacters(in: CharacterSet(charactersIn: " :-").union(.whitespaces))
        // The hearing model puts dictated text into quotes by itself.
        if gap.contains(where: marks.contains) { s.removeAll { marks.contains($0) } }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " :-„“\"”").union(.whitespaces))
        return s.isEmpty ? nil : s
    }

    /// Separates a command said at the end: "hello, how are you, and send it" → the text and "send it".
    public static func split(_ text: String) -> (body: String, tail: String?) {
        let w = Flow.words(text)
        for i in w.indices.dropFirst() where i >= w.count - 4 && Flow.links.contains(w[i - 1].folded) || (i == w.count - 1 && i > 0 && w[i - 1].stops) {
            let rest = w[i...].map(\.folded)
            guard let f = rest.first, ["send", "press"].contains(f) else { continue }
            if f == "press", !rest.contains(where: { ["enter", "send"].contains($0) }) { continue }
            guard rest.count <= 3 else { continue }
            let end = Flow.links.contains(w[i - 1].folded) ? (i >= 2 ? w[i - 2].range.upperBound : text.startIndex) : w[i - 1].range.upperBound
            let body = String(text[..<end]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;").union(.whitespaces))
            return (body, String(text[w[i].range.lowerBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " .,!")))
        }
        return (text, nil)
    }

    /// How much can already be typed while the sentence goes on: the last word may still change.
    public static func live(_ text: String, paused: Bool) -> String {
        var w = Flow.words(text)
        guard !w.isEmpty else { return "" }
        if !paused { w.removeLast() }
        // "…and send it" may be a command and not text: wait for the end.
        if let i = w.indices.last(where: { i in i >= w.count - 3 && (Flow.links.contains(w[i].folded) && (i == w.count - 1 || Flow.isCommand(w[i + 1].folded))) }) { w.removeSubrange(i...) }
        guard let l = w.last else { return "" }
        return String(text[text.startIndex..<l.range.upperBound])
    }

    /// What to erase and what to add so that "was" turns into "want".
    public static func edit(_ was: String, _ want: String) -> (erase: Int, add: String) {
        let a = Array(was), b = Array(want)
        var n = 0
        while n < a.count, n < b.count, a[n] == b[n] { n += 1 }
        return (a.count - n, String(b[n...]))
    }

    /// While the user is speaking, words far back are not corrected so that the text does not flicker: that is done at the end.
    public static func calm(_ was: String, _ want: String, reach: Int = 30) -> String {
        guard edit(was, want).erase > reach else { return want }
        let a = Flow.words(was), b = Flow.words(want)
        guard b.count > a.count, !a.isEmpty else { return was }
        return was + want[b[a.count - 1].range.upperBound...]
    }

    /// Whether this continues what was just dictated and is not a new command.
    public static func goesOn(_ s: String, apps: [String]) -> Bool {
        let w = Flow.words(s).map(\.folded).filter { !Instant.polite.contains($0) }
        guard w.count >= 2, let f = w.first, !Flow.isCommand(f), !w.prefix(3).contains(where: { Flow.isCommand($0) }) else { return false }
        return !Flow.replaces(s, "") && Instant.parse(s, apps: apps, isBrowser: false) == nil && !Instant.soundsLikeStop(s)
    }
}
