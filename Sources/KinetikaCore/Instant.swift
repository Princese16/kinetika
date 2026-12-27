import Foundation

/// Commands that are carried out at once, without any model.
public enum Instant: Equatable, Sendable {
    case stop
    case listenOff
    case action(Action)
    /// "press X": X is looked for on the screen.
    case clickNamed(String)
    /// Hide the answer and the drawings.
    case tidy
    /// The text size of Kinetika's answers.
    case text(TextSize)
    /// "close X": only if X is in front now.
    case close(Closing)
    /// "move the cursor": Kinetika's pointer steps aside.
    case aside(Aside)
    /// "Switch to English".
    case language(Lang)
    /// "Stop recording".
    case recordOff
    /// "Wait" and "continue".
    case pause, goOn

    public enum TextSize: Equatable, Sendable { case bigger, smaller, normal }

    public enum Closing: Equatable, Sendable {
        case front, window, mail
        case site(String)
    }

    static let closeVerbs: Set<String> = ["close"]
    static let browserNames: Set<String> = ["Safari", "Google Chrome", "Firefox", "Microsoft Edge", "Brave Browser", "Arc", "Opera", "Vivaldi", "ChatGPT Atlas", "Comet"]
    static let offVerbs: Set<String> = ["quit"]
    public static let polite: Set<String> = ["please", "can", "could", "you", "now", "ok", "okay"]
    static let openVerbs: Set<String> = ["open", "launch", "start"]
    static let clickVerbs: Set<String> = ["click", "press", "tap"]
    static let typeVerbs: Set<String> = ["type"]
    static let joiners: Set<String> = ["and", "then", "with"]

    /// The usual English names of the Mac's own apps (the beginning of the word) → the name of the app in the system.
    static let appStems: [(String, String)] = [
        ("calendar", "Calendar"), ("notes", "Notes"), ("setting", "System Settings"), ("preference", "System Settings"), ("calculator", "Calculator"),
        ("photos", "Photos"), ("maps", "Maps"), ("reminder", "Reminders"), ("finder", "Finder"), ("music", "Music"), ("messages", "Messages"),
        ("weather", "Weather"), ("clock", "Clock"), ("dictionary", "Dictionary"),
    ]
    static let spokenApps: [(String, String)] = [
        ("calculator", "Calculator"), ("systemsettings", "System Settings"), ("calendar", "Calendar"), ("reminders", "Reminders"), ("dictionary", "Dictionary"), ("messages", "Messages"),
    ]
    /// Where the user's mail is opened. Learned from what Kinetika remembers about them.
    nonisolated(unsafe) public static var mail: String?
    /// From the remembered facts: "Mail: Gmail in the browser (https://mail.google.com)".
    public static func mail(in facts: [String]) -> String? {
        for f in facts {
            let t = Text.fold(f)
            guard t.replacingOccurrences(of: #"\S+@\S+"#, with: " ", options: .regularExpression).contains("mail"), !t.contains("mailbox") else { continue }
            if let r = f.range(of: #"https://[^\s)„“"”]+"#, options: .regularExpression) { return String(f[r]) }
            if t.contains("gmail") { return "https://mail.google.com" }
        }
        return nil
    }
    static let sites: [(String, String)] = [
        ("youtub", "https://www.youtube.com"), ("gmail", "https://mail.google.com"),
        ("google", "https://www.google.com"), ("facebook", "https://www.facebook.com"),
        ("instagram", "https://www.instagram.com"), ("wikipedi", "https://en.wikipedia.org"), ("github", "https://github.com"), ("netflix", "https://www.netflix.com"),
        ("chatgpt", "https://chatgpt.com"),
    ]

    /// English opening words: "I want you to find…" → "find…".
    private static let leads: [[String]] = ["i want you to", "i need you to", "i would like you to", "i d like you to", "i would like to", "i d like to", "i want to", "i need to", "can you", "could you", "would you", "will you", "please", "let s", "lets"].map { $0.split(separator: " ").map(String.init) }
    static func withoutLead(_ s: String) -> String {
        var t = Tokens(s)
        while let l = leads.first(where: { t.folded.count > $0.count && t.folded.starts(with: $0) }) { for _ in l { t.dropFirst() } }
        guard t.folded.count < Tokens(s).folded.count, let from = t.ranges.first?.lowerBound else { return s }
        return String(s[from...])
    }

    public static func parse(_ said: String, apps: [String], isBrowser: Bool, browser: String? = nil) -> Instant? {
        let raw = withoutLead(said)
        var tokens = Tokens(raw)
        while let w = tokens.first, polite.contains(w) { tokens.dropFirst() }
        while let w = tokens.last, ["please"].contains(w) { tokens.dropLast() }
        let w = tokens.folded
        guard !w.isEmpty else { return nil }
        let joined = w.joined(separator: " ")

        let own = Words.now
        if let own {
            // Short words in the chosen language; the model understands everything else.
            if own.stop.contains(joined) { return .stop }
            if own.off.contains(joined) { return .listenOff }
            if own.thanks.contains(joined) { return .tidy }
            if Lang.now.glued, let name = own.opened(w.joined()) {
                if let app = resolveApp(name, apps: apps.filter { a in name.contains(Text.words(a).joined()) || Text.words(a).last == name }, browser: browser) { return .action(.openApp(app)) }
                if let s = sites.first(where: { $0.0 == name }) { return .action(.openURL(s.1)) }
            }
        }
        if Pause.wants(raw) { return .pause }
        if Pause.goesOn(raw) { return .goOn }
        if stopPhrases.contains(joined) { return .stop }
        if offPhrases.contains(joined) { return .listenOff }
        if tidyPhrases.contains(joined) { return .tidy }
        if Recording.stops(w) { return .recordOff }
        if let l = Lang.spoken(w) { return .language(l) }
        if let t = textSize(w) { return .text(t) }
        if let a = aside(w) { return .aside(a) }
        if let a = fixed(joined, isBrowser: isBrowser) { return .action(a) }
        if let a = Amount.said(w) { return .action(a) }
        // Speech recognition sometimes distorts short commands.
        if w.count <= 5, let near = nearest(w.joined(), in: stopPhrases.union(offPhrases).union(isBrowser ? anywhere.union(inBrowser) : anywhere)) {
            if stopPhrases.contains(near) { return .stop }
            if offPhrases.contains(near) { return .listenOff }
            if let a = fixed(near, isBrowser: isBrowser) { return .action(a) }
        }

        if typeVerbs.contains(w[0]), w.count > 1 {
            // "enter the password" is not text to be typed.
            if w[1].hasPrefix("password") { return nil }
            guard let text = Dictation.text(raw), Dictation.split(text).tail == nil else { return nil }
            return .action(.type(nil, text))
        }
        if isVerb(w[0], openVerbs) || own?.open.contains(w[0]) == true, w.count > 1, w.count <= 5 {
            var rest = Array(w.dropFirst())
            while let f = rest.first, ["the", "app", "my", "up"].contains(f) || own?.small.contains(f) == true, rest.count > 1 { rest.removeFirst() }
            while rest.count > 1, let l = rest.last, ["app", "application", "website", "site"].contains(l) || own?.small.contains(l) == true { rest.removeLast() }
            if rest.contains(where: joiners.contains) { return nil }
            if let mail, rest.count == 1, ["email", "mail"].contains(rest[0]) { return .action(.openURL(mail)) }
            if let app = resolveApp(rest.joined(separator: " "), apps: apps, browser: browser) { return .action(.openApp(app)) }
            if rest.count == 1, let s = sites.first(where: { rest[0].hasPrefix($0.0) && rest[0].count <= $0.0.count + 5 }) { return .action(.openURL(s.1.replacingOccurrences(of: "//en.wikipedia", with: "//\(Lang.now.wiki).wikipedia"))) }
            return nil
        }
        if isBrowser, let t = TabPick.spoken(w) { return .action(.closeTabs(t)) }
        if isVerb(w[0], closeVerbs), w.count <= 5 {
            var rest = Array(w.dropFirst())
            if rest.contains(where: joiners.contains) { return nil }
            while let f = rest.first, ["the", "this", "my"].contains(f) { rest.removeFirst() }
            if rest.count > 1, rest[0] == "app" { rest.removeFirst() }
            let what = rest.joined(separator: " ")
            switch what {
            case "", "page", "tab", "it", "site", "website": return .close(.front)
            case "window": return .close(.window)
            case "app": return isBrowser ? .close(.window) : .action(.closeApp("", quit: true))
            case "gmail", "email", "mail": return .close(.mail)
            default: break
            }
            if rest.count == 1, let s = sites.first(where: { rest[0].hasPrefix($0.0) && rest[0].count <= $0.0.count + 5 }), let h = URLComponents(string: s.1)?.host {
                return .close(.site(h.replacingOccurrences(of: "www.", with: "")))
            }
            if what == "whole app" { return .action(.closeApp("", quit: true)) }
            // An app that is named is quit completely, but only the window of a browser is closed: it may have many open pages.
            return resolveApp(what, apps: apps, browser: browser).map { .action(.closeApp($0, quit: $0 != browser && !Self.browserNames.contains($0))) }
        }
        // Only the exact word: "on" and "off" are one letter apart.
        if offVerbs.contains(w[0]), w.count > 1, w.count <= 5 {
            var rest = Array(w.dropFirst())
            if rest.contains(where: joiners.contains) { return nil }
            while let f = rest.first, ["the", "this", "my"].contains(f) { rest.removeFirst() }
            if rest.count > 1, rest[0] == "app" { rest.removeFirst() }
            let what = rest.joined(separator: " ")
            if what == "app" { return .action(.closeApp("", quit: true)) }
            // "Turn off the music", "turn off the clock" mostly mean the sound and not an app.
            guard let app = resolveApp(what, apps: apps, browser: browser), !["Music", "Clock"].contains(app) || Text.fold(app) == what else { return nil }
            return .action(.closeApp(app, quit: true))
        }
        if isVerb(w[0], clickVerbs), w.count > 1, w.count <= 7 {
            var skip = 1
            while skip < w.count - 1, ["on", "the", "link", "button"].contains(w[skip]) { skip += 1 }
            if w[skip...].contains(where: joiners.contains) { return nil }
            while tokens.folded.count > skip + 1, let l = tokens.last, ["button", "link", "icon"].contains(l) { tokens.dropLast() }
            let name = tokens.tail(skip).trimmingCharacters(in: CharacterSet(charactersIn: " .,!?„“\"”"))
            if w.count - skip == 1, let k = spokenKeys[w[skip]], let chord = KeyChord(k) { return .action(.press(chord)) }
            return name.isEmpty ? nil : .clickNamed(name)
        }
        return nil
    }

    static let spokenKeys = ["enter": "return", "return": "return", "escape": "escape", "esc": "escape", "tab": "tab", "space": "space"]

    static let stopPhrases: Set<String> = [
        "stop", "cancel", "stop it", "stop now", "enough", "that s enough",
    ]
    /// This ends a job while it is being done. At other times these words stop nothing.
    private static let quitPhrases: Set<String> = [
        "never mind", "nevermind", "forget it", "drop it", "leave it", "that s all", "we re done", "i m done", "stop working", "stop writing", "stop that", "stop this", "don t do it", "no need", "not needed", "not anymore",
    ]
    /// "That's enough", "no need any more", "drop that job": said while working.
    public static func quits(_ said: String) -> Bool {
        var w = Text.words(said)
        while w.count > 1, let f = w.first, ["kinetika", "ok", "okay", "please"].contains(f) { if quitPhrases.contains(w.joined(separator: " ")) { return true }; w.removeFirst() }
        while w.count > 1, let l = w.last, ["kinetika", "please", "now"].contains(l) { w.removeLast() }
        return quitPhrases.contains(w.joined(separator: " "))
    }
    static let offPhrases: Set<String> = [
        "stop listening", "turn off the microphone", "turn the microphone off",
    ]

    /// "make the text bigger", "make the letters a little smaller", "put the text size back".
    static func textSize(_ w: [String]) -> TextSize? {
        guard w.count <= 5, w.contains(where: { ["text", "font", "letters"].contains(where: $0.hasPrefix) }) else { return nil }
        return sizeWord(w)
    }

    /// Whether the words say themselves that Kinetika's text is meant. Other languages are understood by the model.
    public static func ownsText(_ raw: String) -> Bool { Text.words(raw).contains { ["your", "kinetika"].contains(where: $0.hasPrefix) } }

    /// A continuation right after changing the size: "more", "even bigger", "put it back".
    public static func sizeFollowUp(_ raw: String, last: TextSize) -> TextSize? {
        let w = Text.words(raw)
        guard !w.isEmpty, w.count <= 4 else { return nil }
        if let s = sizeWord(w), w.allSatisfy({ sizeWord([$0]) != nil || filler.contains($0) }) { return s }
        return last != .normal && w.allSatisfy(filler.contains) && w.contains("more") ? last : nil
    }
    private static let filler: Set<String> = ["more", "it", "a", "bit", "little", "even", "still", "again", "make", "put", "to", "the"]

    private static func sizeWord(_ w: [String]) -> TextSize? {
        for x in w {
            if ["bigger", "larger", "increase"].contains(where: x.hasPrefix) { return .bigger }
            if ["smaller", "decrease"].contains(where: x.hasPrefix) { return .smaller }
            if ["normal", "reset"].contains(where: x.hasPrefix) || x == "back" { return .normal }
        }
        return nil
    }

    /// "move the cursor", "the cursor covers the text", "step to the right".
    static func aside(_ w: [String]) -> Aside? {
        guard w.count <= 8 else { return nil }
        let nouns = ["cursor", "pointer"], verbs = ["move", "hide", "away", "covers", "covering", "blocks", "blocking"]
        let has = w.contains { x in nouns.contains { x.hasPrefix($0) } }
        // Some words fit only the pointer, others also ask for other things ("move the window").
        guard has ? w.contains(where: { x in verbs.contains { x.hasPrefix($0) } }) : w.starts(with: ["move", "aside"]) && w.count <= 3 else { return nil }
        // If a certain place is asked for ("next to the send button"), the model decides.
        guard !w.contains(where: { ["button", "over", "next", "onto", "window"].contains($0) }) || w.contains(where: { $0.hasPrefix("cover") || $0.hasPrefix("block") }) else { return nil }
        for (stem, to) in [("left", Aside.left), ("right", .right), ("up", .up), ("down", .down)] where w.contains(where: { $0.hasPrefix(stem) }) { return to }
        return .away
    }

    /// Only a thank-you or "got it", in English or the chosen language: a text that was asked to stay does not go because of it, the user has to say it is enough.
    public static func onlyThanks(_ raw: String) -> Bool {
        let w = Text.words(raw)
        if Words.now?.thanks.contains(w.joined(separator: " ")) == true { return true }
        return !w.isEmpty && w.allSatisfy { ["thanks", "thank", "you", "very", "much", "so", "a", "lot", "ok", "okay", "got", "it"].contains($0) }
    }
    static let tidyPhrases: Set<String> = [
        "thanks", "thank you", "clear", "hide", "got it", "that s all", "that s all thanks", "thanks a lot", "thank you very much", "okay thanks", "ok thanks", "never mind", "hide the answer", "hide answer", "clear the screen", "clear screen",
        "remove the drawings", "clear the drawings",
    ]
    static let shotPhrases: Set<String> = [
        "screenshot", "take a screenshot", "take screenshot", "take a screen shot", "make a screenshot", "take a picture of the screen",
    ]

    static let windowShotPhrases: Set<String> = [
        "screenshot this window", "screenshot the window", "take a screenshot of this window", "take a screenshot of the window",
    ]

    static let anywhere: Set<String> = shotPhrases.union(windowShotPhrases).union([
        "scroll down", "scroll up",
    ])
    static let inBrowser: Set<String> = ["close this tab", "open a new tab", "refresh the page", "reload the page"]

    /// A short shout that sounds like "stop".
    public static func soundsLikeStop(_ raw: String) -> Bool {
        let w = Text.words(raw)
        guard let f = w.first, w.count <= 2, !["store", "stores", "story", "stock", "stone"].contains(f) else { return false }
        // "Shop for a ticket" is a job and not "stop".
        guard !Flow.isCommand(f), f.count <= 6 || !f.hasPrefix("sto") else { return false }
        if let own = Words.now { return own.stop.contains(w.joined(separator: " ")) || own.stop.contains(f) || ["stop", "stopp", "stoppa"].contains(f) }
        return f.hasPrefix("sto")
    }

    static func isVerb(_ w: String, _ set: Set<String>) -> Bool {
        set.contains(w) || (w.count >= 6 && set.contains { $0.count >= 6 && Text.distance($0, w, limit: 1) <= 1 })
    }

    /// The nearest phrase if there is only one and it differs by no more than a fifth of the letters. Spaces do not matter.
    static func nearest(_ glued: String, in phrases: Set<String>) -> String? {
        var best: (String, Int)?, tie = false
        for p in phrases {
            let g = p.replacingOccurrences(of: " ", with: "")
            let limit = min(2, g.count / 5)
            guard limit > 0, g.count >= 6 else { continue }
            let d = Text.distance(g, glued, limit: limit)
            guard d <= limit else { continue }
            if let b = best, d >= b.1 { if d == b.1 { tie = true } } else { best = (p, d); tie = false }
        }
        return tie ? nil : best?.0
    }

    static func fixed(_ s: String, isBrowser: Bool) -> Action? {
        switch s {
        case "scroll down", "page down": return .scroll(.down, pages: Amount.usual)
        case "scroll up", "page up": return .scroll(.up, pages: Amount.usual)
        case "scroll to bottom", "scroll to the bottom", "scroll all the way down", "go to the bottom": return .scroll(.bottom, pages: 0)
        case "scroll to top", "scroll to the top", "scroll all the way up", "go to the top": return .scroll(.top, pages: 0)
        case _ where shotPhrases.contains(s): return .screenshot()
        case _ where windowShotPhrases.contains(s): return .screenshot(.window)
        case "undo": return key("cmd+z")
        case "copy", "copy it", "copy that": return key("cmd+c")
        case "select all": return key("cmd+a")
        default: break
        }
        guard isBrowser else { return nil }
        switch s {
        case "new tab", "open new tab", "open a new tab": return key("cmd+t")
        case "close tab", "close the tab", "close this tab": return key("cmd+w")
        case "next tab": return key("ctrl+tab")
        case "previous tab": return key("ctrl+shift+tab")
        case "go back", "back": return key("cmd+[")
        case "go forward", "forward": return key("cmd+]")
        case "reload", "refresh", "reload the page", "refresh the page": return key("cmd+r")
        case "zoom in": return key("cmd+=")
        case "zoom out": return key("cmd+-")
        default: return nil
        }
    }

    private static func key(_ s: String) -> Action? { KeyChord(s).map(Action.press) }

    /// Finds one clear app. Ambiguous means nil: the model decides.
    public static func resolveApp(_ spoken: String, apps: [String], browser: String? = nil) -> String? {
        var q = Text.words(spoken).joined(separator: " ")
        // "safari’s" → "safari"
        if q.hasSuffix(" s") { q.removeLast(2) }
        guard !q.isEmpty else { return nil }
        if let browser, !q.contains(" "), q == "browser" { return browser }
        let table = apps.map { ($0, Text.words($0).joined(separator: " ")) }
        if let hit = table.first(where: { $0.1 == q }) { return hit.0 }
        if !q.contains(" "), let s = appStems.first(where: { q.hasPrefix($0.0) }), table.contains(where: { $0.0 == s.1 }) { return s.1 }
        // "calcu lator" → "calculator"
        let glued = q.replacingOccurrences(of: " ", with: "")
        if glued.count >= 7, let s = spokenApps.first(where: { Text.distance($0.0, glued, limit: 2) <= min(2, $0.0.count / 5) }), table.contains(where: { $0.0 == s.1 }) { return s.1 }
        guard q.count >= 4 else { return nil }
        // The ending of a name: "slacks" → "slack".
        let ended = table.filter { $0.1.count >= 4 && q.hasPrefix($0.1) && q.count - $0.1.count <= 3 && !q.dropFirst($0.1.count).contains(" ") }
        if let best = ended.max(by: { $0.1.count < $1.1.count }) { return best.0 }
        // "chrome" → "Google Chrome", "word" → "Microsoft Word": the whole last word is the same.
        let tail = table.filter { $0.1.split(separator: " ").last.map(String.init) == q && $0.1.contains(" ") }
        if tail.count == 1 { return tail[0].0 }
        // One recognition mistake in a longer name.
        guard q.count >= 5 else { return nil }
        let near = table.filter { $0.1.count >= 5 && Text.distance($0.1, q, limit: 1) <= 1 }
        return near.count == 1 ? near[0].0 : nil
    }
}

/// Words with references to the original text, so that "type Hello, Alex!" keeps its spelling.
struct Tokens {
    let raw: String
    var ranges: [Range<String.Index>]
    var folded: [String]

    init(_ raw: String) {
        self.raw = raw
        var out: [Range<String.Index>] = []
        var i = raw.startIndex
        while i < raw.endIndex {
            if raw[i].isLetter || raw[i].isNumber {
                var j = i
                while j < raw.endIndex, raw[j].isLetter || raw[j].isNumber { j = raw.index(after: j) }
                out.append(i..<j); i = j
            } else { i = raw.index(after: i) }
        }
        ranges = out
        folded = out.map { Text.fold(String(raw[$0])) }
    }

    var first: String? { folded.first }
    var last: String? { folded.last }
    mutating func dropFirst() { ranges.removeFirst(); folded.removeFirst() }
    mutating func dropLast() { ranges.removeLast(); folded.removeLast() }
    /// The original text from the n-th word to the end.
    func tail(_ n: Int) -> String {
        guard n < ranges.count, let end = ranges.last?.upperBound else { return "" }
        // The punctuation of the last word (! ? .) belongs to the text.
        let after = raw[end...].prefix { "!?.…)".contains($0) }
        return String(raw[ranges[n].lowerBound..<after.endIndex])
    }
}
