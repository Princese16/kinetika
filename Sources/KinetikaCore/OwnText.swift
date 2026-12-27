import Foundation

/// What to do with Kinetika's own text on the screen (the answer), and not with the app under it.
public enum OwnText: Equatable, Sendable {
    case size(Instant.TextSize)
    /// An exact size, 1 is the usual one.
    case scale(Double)
    case move(Side)
    case hide
    /// The user wants the text to stay until they say it is enough. `next`: the one the model is giving now.
    case keep(next: Bool)
    /// The kept texts are not needed any more.
    case release
    /// Show once more the one that has just gone.
    case back
    public enum Side: String, CaseIterable, Sendable { case left, right, up, down }

    public init?(_ s: String) {
        let t = Text.fold(s).trimmingCharacters(in: .whitespacesAndNewlines)
        switch t {
        case "bigger": self = .size(.bigger)
        case "smaller": self = .size(.smaller)
        case "normal": self = .size(.normal)
        case "hide": self = .hide
        case "keep": self = .keep(next: false)
        case "keep new": self = .keep(next: true)
        case "release": self = .release
        case "back": self = .back
        default:
            if let d = Side(rawValue: t) { self = .move(d); return }
            guard let n = Double(t.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)), n >= 40, n <= 300 else { return nil }
            self = .scale(n / 100)
        }
    }

    /// How long a text is visible: 0.4 s for a word, but not less than 5 s.
    public static func seconds(_ text: String) -> Double { max(5, 0.4 * Double(Text.count(text))) }

    /// For the model: what is written on the screen now, and that the user is mostly talking about that.
    public static func line(_ text: String, scale: Double, kept: [String] = []) -> String {
        let held = kept.isEmpty ? "" : "Texts of yours that stay on the screen because the user asked for it (mytext release takes them away when the user has had enough of them, in whatever words):\n" + kept.map { "- " + PlannerWire.quote(Text.clip($0, 600)) }.joined(separator: "\n")
        return text.isEmpty ? held : now(text, scale) + (held.isEmpty ? "" : "\n" + held)
    }
    private static func now(_ text: String, _ scale: Double) -> String {
        """
        Your own text that the user sees on the screen now, written by you, not part of any app (letters \(Int((scale * 100).rounded())) %): \(PlannerWire.quote(Text.clip(text, 1_200)))
        The user can talk about it in any words: "the text", "the letters", "your answer", "what you wrote", "it", "this". Wishes about how a text looks (size, place, being in the way, going away) mean THIS text and the action mytext, not the app in front. But when they name an app, a window, a page, a chat, a picture or a document, also as "the letters in this window" or "the text on this page", or the words fit only that, they mean that thing: then change it there (for example cmd+plus in that app) and do not send mytext. If they want the text to say something else (shorter, simpler, in another language, a mistake put right), that is about the words and not the letters: only answer with the new text in say, without mytext; it takes the place of the old one.
        """
    }
}

/// Where a text was written: the app, its window, the page. The text lives as long as the same is in front.
public struct Spotted: Equatable, Sendable {
    public var app: Int32, title: String, url: String
    /// An app whose window shows different pages: a browser, Discord, Finder.
    public var pages: Bool
    public init(app: Int32, title: String, url: String = "", pages: Bool = false) { self.app = app; self.title = title; self.url = url; self.pages = pages }

    /// Numbers (unread letters) and signs in a title change by themselves.
    static func plain(_ s: String) -> String { Text.fold(s).filter { $0.isLetter || $0 == " " }.split(separator: " ").joined(separator: " ") }

    /// Whether something else is in front now. `sameWindow`: whether it is the same window.
    public func left(for now: Spotted, sameWindow: Bool) -> Bool {
        if app != now.app || !sameWindow { return true }
        // The titles of other apps change without going anywhere (Terminal, a music player, an unsaved file).
        guard pages || now.pages else { return false }
        let retitled = Self.plain(title) != Self.plain(now.title)
        guard let a = URLComponents(string: url), let b = URLComponents(string: now.url), a.host != nil, b.host != nil else { return retitled }
        // The place of a map in the address ("@40.7,-74.0") changes just by dragging it.
        func path(_ c: URLComponents) -> [Substring] { c.path.split(separator: "/").filter { !$0.hasPrefix("@") } }
        if a.host != b.host { return true }
        // Only the title or only the end of the address can change by itself: it is another page when both have changed.
        return path(a) != path(b) ? (retitled || path(a).count != path(b).count || !a.path.contains("@")) : (a.query != b.query || a.fragment != b.fragment) && retitled
    }
}
