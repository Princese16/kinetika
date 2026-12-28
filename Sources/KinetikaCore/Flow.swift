import Foundation

/// A long request in parts: what has been said to the end, what can be begun during speech and what replaces the earlier request.
public enum Flow {
    /// Words that begin a new part of a task.
    static let commands: Set<String> = Set([
        "open", "close", "find", "search", "click", "write", "send",
        "go", "launch", "quit", "press", "scroll", "underline", "circle", "highlight", "show", "read", "summarize", "fix", "correct", "change", "copy", "paste", "add", "create", "make", "save", "download", "check", "compare", "look",
        "switch", "turn", "play", "delete", "remove", "buy", "order", "remember", "forget",
    ]).union(dictation)
    /// Text comes after these, and it can have any words: it is not divided further.
    static let dictation: Set<String> = ["write", "type", "say", "send", "reply", "tell", "ask", "translate", "remember"]
    static let joiners: Set<String> = ["and", "then", "after", "that"]
    static let links: Set<String> = ["and", "then"]
    /// "when it opens", "if there is": without the second half such a part means nothing. "no": the user is changing their mind.
    private static let unsure: Set<String> = ["if", "when", "until", "no", "wait", "actually", "instead", "unless", "rather"]

    public struct Word { var folded: String; var range: Range<String.Index>; var stops: Bool }

    public static func words(_ s: String) -> [Word] {
        var out: [Word] = [], i = s.startIndex
        while i < s.endIndex {
            guard s[i].isLetter || s[i].isNumber else {
                if ",.;!?:".contains(s[i]), !out.isEmpty { out[out.count - 1].stops = true }
                i = s.index(after: i); continue
            }
            var j = i
            while j < s.endIndex, s[j].isLetter || s[j].isNumber { j = s.index(after: j) }
            out.append(Word(folded: Text.fold(String(s[i..<j])), range: i..<j, stops: false))
            i = j
        }
        return out
    }

    /// Whether this is a command word. Hearing sometimes cuts it off or joins it to the next one ("writealetter").
    static func isCommand(_ w: String, in set: Set<String> = commands) -> Bool {
        set.contains(w) || (w.count >= 5 && set.contains { $0.count == w.count + 1 && $0.hasPrefix(w) }) || (w.count >= 9 && set.contains { $0.count >= 6 && w.count >= $0.count + 3 && w.hasPrefix($0) })
    }

    /// The parts of a request in order. All but the last have been said to the end.
    /// `opens`: whether the part is a clear opening: after it a new part can begin even without a comma.
    public static func parts(_ s: String, opens: (String) -> Bool = { _ in false }) -> [String] {
        let w = words(s)
        guard w.count > 2 else { return w.isEmpty ? [] : [s.trimmingCharacters(in: .whitespacesAndNewlines)] }
        var cuts: [Int] = [], begin = 0
        for i in 1..<w.count where isCommand(w[i].folded) && (w[i - 1].stops || links.contains(w[i - 1].folded) || opens(String(s[w[begin].range.lowerBound..<w[i - 1].range.upperBound]))) {
            if w[begin..<i].contains(where: { isCommand($0.folded, in: dictation) }) { break }
            let real = w[begin..<i].filter { !joiners.contains($0.folded) && !Instant.polite.contains($0.folded) }
            // "Press “Open”": one word is not a part yet.
            guard real.count >= 2, real.contains(where: { isCommand($0.folded) }) else { continue }
            cuts.append(i)
            begin = i
        }
        let starts = [0] + cuts
        return starts.enumerated().map { n, a in
            let end = n + 1 < starts.count ? w[starts[n + 1]].range.lowerBound : s.endIndex
            return trimmed(String(s[(a == 0 ? s.startIndex : w[a].range.lowerBound)..<end]))
        }.filter { !$0.isEmpty }
    }

    /// Without joining words at the start and the end: "and write a letter" → "write a letter".
    public static func trimmed(_ s: String) -> String {
        let w = words(s)
        guard var a = w.indices.first, var b = w.indices.last else { return "" }
        while a < b, joiners.contains(w[a].folded) { a += 1 }
        while b > a, joiners.contains(w[b].folded) { b -= 1 }
        if a == b, joiners.contains(w[a].folded) { return "" }
        let end = b == w.count - 1 ? s.endIndex : w[b].range.upperBound
        return String(s[w[a].range.lowerBound..<end]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;:").union(.whitespacesAndNewlines))
    }

    /// Whether a part can be begun while the user is still speaking. Important things (sending, deleting, buying) are never begun from half a sentence.
    public static func canBegin(_ part: String) -> Bool {
        let w = words(part).map(\.folded)
        return !w.isEmpty && !Risk.isVital(part) && !w.contains(where: unsure.contains)
    }

    /// Jobs that begin with opening or searching: when they are begun from the first words, the remaining words spoil nothing.
    private static let gradual: Set<String> = ["open", "launch", "find", "search", "look", "go", "check", "compare", "write", "create"]
    /// More general requests: more words are needed to know what is wanted.
    private static let slower: Set<String> = ["make", "add", "read", "show", "change", "fix", "correct", "explain", "translate", "put", "help", "tell", "summarize", "type"]
    /// After these words the thought is not finished: "write a letter about…".
    private static let open: Set<String> = ["is", "be", "the", "a", "to", "for", "with", "about", "in", "on", "of", "my", "an", "at", "by", "from", "into", "and", "or", "but", "that", "which", "me", "some"]

    /// Adjectives that must still be followed by a thing.
    private static let unfinished = ["best", "good", "cheap", "new", "great", "nice", "small", "used", "wireless"]

    /// Without a continuation the thought hangs in the air after these words: "explain to your…".
    private static let hanging: Set<String> = ["my", "your", "our", "their", "his", "her", "its", "very", "that", "these", "those", "every", "each", "because", "if", "when", "from", "into", "onto", "about", "between", "under", "some", "any", "not", "please", "than", "as", "so", "more", "most",
                                               "are", "was", "were", "do", "does", "did", "can", "could", "will", "would", "should", "i", "you", "he", "she", "we", "they", "how", "what", "where", "why", "who", "whose", "two", "three", "four", "five", "six", "ten"]
    /// More adjectives after which a thing must come: "open the latest…".
    private static let expecting: Set<String> = ["first", "second", "third", "last", "next", "latest", "previous", "other", "same", "big", "bigger", "biggest", "large", "old", "red", "blue", "green", "black", "white", "short", "long", "whole", "fast", "fastest"]
    /// "I want to watch…": besides the commands.
    private static let wishes: Set<String> = ["see", "watch", "get", "know", "have", "do", "use", "learn", "listen", "start", "try", "hear", "book", "put", "explain"]

    /// Whether the words themselves show that the sentence is whole: then there is no long wait for silence.
    /// `clear`: a simple command that Kinetika understands by itself. A mistake costs nothing there: the next words join the same job.
    /// In a language without its list of endings nothing is ever "finished", and the usual wait stays.
    public static func finished(_ s: String, clear: Bool = false) -> Bool {
        let own = Endings.now, w = words(s)
        guard own != nil || Lang.now == .en else { return false }
        guard let l = w.last, let f = w.first, w.count <= 12, !s.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(","), !s.hasSuffix("…") else { return false }
        let has = { (l: Words.List?) in l.map { l in w.contains { l.contains($0.folded) } } == true }
        // "Mach das Licht…" waits for its "aus", and that same "aus" is no longer the beginning of something.
        let split = has(own?.split)
        if split, own?.parts.contains(l.folded) != true { return false }
        if !split, open.contains(l.folded) || links.contains(l.folded) || hanging.contains(l.folded) || own?.open.contains(l.folded) == true { return false }
        // "Send Emma that I'll be late…": the text may go on, and what is sent cannot be taken back. "Send this letter" is clear already.
        let sends = w.contains { ["send", "reply", "forward"].contains($0.folded) }
        if sends, w.count > 2, !w.contains(where: { ["it", "this", "that"].contains($0.folded) }) || w.contains(where: { $0.folded == "saying" }) || (w.count > 4 && w.contains { $0.folded == "that" }) { return false }
        if has(Words.now?.send) { return false }
        if clear { return true }
        // "When it opens…", "if there is…": what to do then is still to be said.
        if ["if", "when", "until", "unless", "once", "after", "before", "while"].contains(f.folded) || own?.first.contains(f.folded) == true { return false }
        let real = w.map(\.folded).filter { !joiners.contains($0) && !Instant.polite.contains($0) && !["kinetika", "me", "a", "an", "the"].contains($0) && own?.open.contains($0) != true }
        guard real.count >= 2 || (split && real.count >= 1 && w.count >= 3) else { return false }
        // In other languages "best…" may begin quite another word: "bestand" is a file.
        if l.folded.allSatisfy(\.isNumber) || unfinished.contains(where: { own == nil ? l.folded.hasPrefix($0) : l.folded == $0 }) || expecting.contains(l.folded) { return false }
        let before = w.count >= 2 ? w[w.count - 2] : nil
        if !split, own?.hangs(l.folded, after: before?.folded) == true { return false }
        // "Open the mail and write", "try to find": the action has been said, but not what to do it with.
        if let before, isCommand(l.folded) && (links.contains(before.folded) || before.stops || before.folded == "to") || (before.folded == "to" && wishes.contains(l.folded)) { return false }
        // "Turn the light…": on or off?
        if ["turn", "switch"].contains(where: { t in w.contains { $0.folded == t } }), !w.contains(where: { ["on", "off", "up", "down", "to", "into", "back", "around", "over"].contains($0.folded) }) { return false }
        // While dictating or telling what to write people often stop to think.
        if let c = real.first(where: { isCommand($0) }), isCommand(c, in: dictation), !isCommand(c, in: final) { return false }
        return !has(own?.tells)
    }

    /// The whole sentence at a pause: the beginning from Google (more accurate, but late) and the end from this Mac, which already hears the last words.
    /// nil: it is not clear yet where Google stopped, so it is better to wait.
    public static func joined(live: String, mac: String) -> String? {
        if Text.isGlued(live) { return joinedWhole(live, mac) }
        let a = words(live), b = words(mac)
        guard let l = a.last, b.count >= 2, a.count >= 2 else { return nil }
        // Where in the text of the Mac the last word of Google is: at about the same place, because one of them sometimes joins or splits a word.
        let near = b.indices.filter { abs($0 - (a.count - 1)) <= 2 && alike(b[$0].folded, l.folded) }
        guard let i = near.min(by: { abs($0 - a.count + 1) < abs($1 - a.count + 1) }) else { return nil }
        let head = String(live[..<l.range.upperBound])
        guard i < b.count - 1 else { return head }
        return head + " " + mac[b[i + 1].range.lowerBound..<b[b.count - 1].range.upperBound]
    }
    /// The same where words are written together: the last two signs of Google are looked for.
    private static func joinedWhole(_ live: String, _ mac: String) -> String? {
        let sign = { (c: Character) in c.isLetter || c.isNumber }
        let a = live.filter(sign), at = mac.indices.filter { sign(mac[$0]) }
        guard a.count >= 4, at.count >= 4 else { return nil }
        let tail = Text.fold(String(a.suffix(2)))
        let near = (1..<at.count).filter { abs($0 - (a.count - 1)) <= 3 && Text.fold(String([mac[at[$0 - 1]], mac[at[$0]]])) == tail }
        guard let i = near.min(by: { abs($0 - a.count + 1) < abs($1 - a.count + 1) }), let end = live.lastIndex(where: sign) else { return nil }
        let head = String(live[...end])
        return i < at.count - 1 ? head + mac[at[i + 1]...at[at.count - 1]] : head
    }
    private static func alike(_ a: String, _ b: String) -> Bool { a == b || (min(a.count, b.count) >= 5 && !a.contains(where: \.isNumber) && Text.distance(a, b, limit: 1) <= 1) }
    /// Whether both listeners heard exactly the same words: then there is no need to wait for Google's final text.
    public static func agree(_ a: String, _ b: String) -> Bool { Text.size(a) >= 2 && HeadStart.key(a) == HeadStart.key(b) }

    /// Whether the sentence clearly broke off halfway ("write a letter about…"): then it is not worth thinking in advance.
    public static func hangs(_ s: String) -> Bool {
        let w = words(s), own = Endings.now, t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let l = w.last?.folded else { return true }
        if t.hasSuffix(",") || t.hasSuffix("…") || t.hasSuffix("，") || t.hasSuffix("、") { return true }
        // "Mach das Licht an": the last little word ends the sentence.
        if let own, own.parts.contains(l), w.contains(where: { own.split.contains($0.folded) }) { return false }
        return open.contains(l) || links.contains(l) || hanging.contains(l) || own?.open.contains(l) == true
    }

    /// Whether the sentence can be ended already. `said`: what this Mac heard, `live`: what Google hears live, `quiet`: for how many quarters of a second it has been quiet.
    /// After the first quarter only if both hear the same finished sentence; after the second it is enough that it looks finished. Otherwise it waits for three, as always.
    public static func ends(_ said: String, live: String, quiet: Int, clear: (String) -> Bool = { _ in false }) -> Bool {
        guard quiet > 0, finished(said, clear: clear(said)) else { return false }
        let ours = words(said).count, theirs = words(live).count
        // Google's text comes a little later: a shorter one means nothing yet.
        guard theirs >= ours else { return quiet >= 2 }
        guard finished(live, clear: clear(live)) else { return false }
        return quiet >= 2 || theirs >= 3
    }

    /// How many of the words said are enough to begin although the sentence goes on. nil: still too early.
    /// `paused`: there was a pause after the last word, so it has certainly been said whole.
    public static func opening(_ s: String, paused: Bool) -> String? {
        let s = Instant.withoutLead(s)
        var w = words(s)
        guard canBegin(s) else { return nil }
        if !paused, !w.isEmpty { w.removeLast() }
        while let l = w.last, open.contains(l.folded) { w.removeLast() }
        // "Find a good…": what to look for has not been said yet.
        while !paused, let l = w.last, unfinished.contains(where: { l.folded.hasPrefix($0) }) { w.removeLast() }
        let real = w.filter { !joiners.contains($0.folded) && !Instant.polite.contains($0.folded) && !["me", "a", "an", "the", "for", "to"].contains($0.folded) }
        guard let f = real.first, let l = w.last, real.count >= (paused || isCommand(f.folded, in: dictation) || w.count > real.count ? 2 : 3) else { return nil }
        if slower.contains(f.folded), real.count >= 4 { return trimmed(String(s[s.startIndex..<l.range.upperBound])) }
        // Switches and buttons are not pressed early: a cut-off word can be taken for the wrong one ("Wi-Fi" instead of "VPN").
        guard isCommand(f.folded, in: gradual) else { return nil }
        return trimmed(String(s[s.startIndex..<l.range.upperBound]))
    }

    /// "Open Claude and…": what to open has been said to the end although the sentence goes on.
    /// `longer`: whether there is an app whose name begins the same way but is longer ("Google" and "Google Chrome").
    public static func openNow(_ s: String, opens: (String) -> Bool, longer: (String) -> Bool = { _ in false }) -> String? {
        let w = words(s)
        guard w.count >= 3 else { return nil }
        for n in stride(from: min(w.count - 1, 7), through: 2, by: -1) {
            let head = String(s[w[0].range.lowerBound..<w[n - 1].range.upperBound])
            guard opens(head) else { continue }
            let next = w[n].folded
            // A new piece of the sentence, not a continuation of the name.
            guard links.contains(next) || afterName.contains(next) || isCommand(next) || (w[n - 1].stops && w.count > n + 1 && !unsure.contains(next)) else { return nil }
            if longer(String(s[w[0].range.lowerBound..<w[n].range.upperBound])) { return nil }
            return trimmed(head)
        }
        return nil
    }
    private static let afterName: Set<String> = ["because", "please"]

    /// New words that can already be handed to the working part. Sending, deleting or buying is ordered only when everything has been heard.
    public static func fresh(_ rest: String, paused: Bool, least: Int = 1) -> String? {
        var w = words(rest)
        if !paused, !w.isEmpty { w.removeLast() }
        if let i = w.firstIndex(where: { isCommand($0.folded, in: final) }) { w.removeSubrange(i...) }
        while let l = w.last, links.contains(l.folded) { w.removeLast() }
        guard let l = w.last, w.contains(where: { !joiners.contains($0.folded) }), w.count >= least else { return nil }
        return String(rest[rest.startIndex..<l.range.upperBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static let final: Set<String> = ["send", "delete", "buy", "pay", "remove", "order", "confirm", "publish", "post", "submit", "press", "click", "close", "quit"]
    /// This marks words that continue the same sentence still being spoken.
    public static let goesOn = "…"

    /// An explanation for the model when the job is begun from the first words.
    public static let whileSpeaking = "The user is still speaking: the request below is only the first words of the sentence, and the next words arrive before each of your steps. Work along with them like a person who starts moving while listening. Do at once what is certain already: open the app or page, start the search, open the new letter, fill in the recipient, and write the part of the text you already know. When more words come, continue the text with type or correct it with replace. End your text exactly where the words end so far, even in the middle of a sentence; do not guess what is still unsaid and do not ask. Never send, submit, delete or buy anything before the sentence is finished."

    /// What is left of the sentence when its beginning has already been started. nil: the beginning does not match (the hearing model understood it differently).
    /// "Open the mail when the file has downloaded": that is not now, so nothing is begun in advance.
    public static func isLater(_ s: String) -> Bool {
        let w = Text.words(s)
        for (i, x) in w.enumerated() where ["in", "after"].contains(x) && i + 1 < w.count {
            // "in 20 minutes", "after an hour", "in half an hour"
            if w[i + 1].allSatisfy(\.isNumber) || w[(i + 1)...].prefix(3).contains(where: { t in ["second", "minute", "hour"].contains { t.hasPrefix($0) } }) { return true }
        }
        return w.contains { ["when", "whenever", "every", "once"].contains($0) || $0.hasPrefix("remind") }
    }

    public static func rest(_ s: String, after begun: [String]) -> String? {
        guard !begun.isEmpty else { return s }
        func glue(_ w: some Sequence<String>) -> String { w.filter { !joiners.contains($0) }.joined() }
        let w = words(s), was = begun.flatMap { words($0).map(\.folded) }, head = glue(was)
        let limit = max(1, head.count * 3 / 10)
        var best: (Int, Int)?
        for n in max(1, was.count - 2)...max(1, was.count + 2 * begun.count + 1) where n <= w.count {
            let d = Text.distance(glue(w[..<n].map(\.folded)), head, limit: limit)
            if d <= limit, d < best?.1 ?? .max { best = (n, d) }
        }
        guard let n = best?.0 else { return nil }
        return n == w.count ? "" : String(s[w[n].range.lowerBound...])
    }

    /// The beginnings of words, so that different forms of the same word fit.
    private static let opposites: [([String], [String])] = [
        (["turn"], ["quit"]),
        (["open"], ["close", "quit"]), (["increas"], ["decreas"]), (["add"], ["remov", "delet"]), (["remember"], ["forget"]),
    ]

    /// Whether the user may want to stop or do it differently: then the remaining steps are not done and the model is asked at once. It decides what it means.
    public static func doubts(_ new: String, _ old: String) -> Bool {
        if replaces(new, old) { return true }
        let stems = ["stop", "instead", "rather", "enough", "later", "wait", "hold", "forget", "never", "different", "cancel", "changed", "second", "moment"]
        let whole: Set<String> = ["don", "not", "no", "else", "break"]
        return Text.words(new).contains { w in whole.contains(w) || stems.contains { w.hasPrefix($0) } }
    }

    /// Whether the new words change what is being done ("no, to Emma", "rather…", "turn it off" after "turn it on"). Otherwise they simply come next.
    public static func replaces(_ new: String, _ old: String) -> Bool {
        var w = Text.words(new)
        while let f = w.first, ["sorry", "oh", "uh", "um", "hmm", "well"].contains(f) { w.removeFirst() }
        guard let f = w.first else { return false }
        if ["no", "wait", "actually", "instead", "nevermind", "cancel"].contains(f) || w.starts(with: ["never", "mind"]) { return true }
        guard !joiners.contains(f) else { return false }
        let o = Text.words(old)
        func has(_ w: String, _ stems: [String]) -> Bool { stems.contains { w.hasPrefix($0) } }
        // "Turn it off" after "turn it on".
        func side(_ w: [String]) -> String? { w.contains { $0.hasPrefix("turn") || $0.hasPrefix("switch") } ? w.first { ["on", "off"].contains($0) } : nil }
        if has(f, ["turn", "switch"]), let n = side(w), let was = side(o), n != was {
            let things = w.dropFirst().filter { $0 != n && !["the", "a", "my"].contains($0) }
            if things.allSatisfy({ ["this", "it", "them", "that", "again", "back"].contains($0) || o.contains($0) }) { return true }
        }
        for (a, b) in opposites {
            for (x, y) in [(a, b), (b, a)] where has(f, x) && o.contains(where: { has($0, y) }) {
                let things = w.dropFirst()
                if things.allSatisfy({ ["this", "it", "them", "that", "again", "back"].contains($0) }) { return true }
                // The same thing even if the ending of the word is different.
                if things.contains(where: { t in o.contains { q in !has(q, y) && q.prefix(max(3, min(t.count, q.count) - 2)) == t.prefix(max(3, min(t.count, q.count) - 2)) } }) { return true }
            }
        }
        return false
    }
}
