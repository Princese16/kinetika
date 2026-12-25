import Foundation

/// The notes of a long job: what has been found and done. The model always sees them, so nothing gets lost over many steps.
public struct Notes: Equatable, Sendable, Codable {
    /// The rows of a table (the header first) and simple notes separately.
    public private(set) var table: [[String]] = []
    public private(set) var lines: [String] = []
    /// The job this was collected for.
    public var about = ""
    public init(about: String = "") { self.about = about }

    public var isEmpty: Bool { table.isEmpty && lines.isEmpty }
    /// Whether there are gaps ("?") left in the notes.
    public var lacks: Bool { table.contains { $0.contains("?") } || lines.contains { $0.contains("?") } }
    /// How many entries there are without the header.
    public var count: Int { table.isEmpty ? lines.count : max(0, table.count - 1) }

    /// A line with "|" is a row of the table. The same first cell means the same row: it is updated and not repeated.
    public mutating func add(_ text: String) {
        for raw in text.split(whereSeparator: \.isNewline) {
            let l = Text.collapse(String(raw))
            guard !l.isEmpty else { continue }
            guard l.contains("|") else { if !lines.contains(l) { lines.append(Text.clip(l, 400)) }; if lines.count > 120 { lines.removeFirst() }; continue }
            var c = l.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            if l.hasPrefix("|") { c.removeFirst() }
            if l.hasSuffix("|"), !c.isEmpty { c.removeLast() }
            // "|---|---|" is only a Markdown line.
            guard c.contains(where: { !$0.isEmpty }), !c.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) else { continue }
            c = c.map { Text.clip($0, 400) }
            if let i = table.firstIndex(where: { Text.fold($0[0]) == Text.fold(c[0]) && !c[0].isEmpty }) { table[i] = c } else if table.count < 400 { table.append(c) }
        }
    }

    /// A table separated by tabs: all spreadsheet apps understand cells this way. "=" at the start would be a formula, so it is blocked.
    /// If there is no table (a long job can be anything), the simple notes are given.
    public var sheet: String { table.isEmpty ? lines.joined(separator: "\n") : table.map { $0.map { ["=", "+", "@"].contains($0.prefix(1)) ? "'" + $0 : $0 }.joined(separator: "\t") }.joined(separator: "\n") }

    /// How the model sees the notes.
    public func shown(_ budget: Int = 9_000) -> String {
        var s = ""
        if !table.isEmpty { s += "Table so far (\(max(0, table.count - 1)) rows below the header):\n" + table.map { "  " + $0.joined(separator: " | ") }.joined(separator: "\n") + "\n" }
        if !lines.isEmpty { s += "Notes:\n" + lines.map { "  - " + $0 }.joined(separator: "\n") + "\n" }
        return s.count <= budget ? s : String(s.prefix(budget)) + "…\n(all of it is kept, only the end is not shown here)\n"
    }
}

/// Everything the user said about one job, and the list of its parts. Nothing is dropped when they speak for several minutes.
public struct Agenda: Equatable, Sendable {
    public private(set) var said: [String]
    /// The list made by the model; "[x]" means done.
    public private(set) var items: [String] = []
    /// 5 minutes of speech are about 5,000 letters, so twice as much fits too.
    static let room = 14_000
    public init(_ first: String) { said = [first] }

    public mutating func add(_ s: String) { said.append(Text.clip(s, 4_000)) }
    /// A continuation of the same sentence: not a new wish.
    public mutating func extend(_ s: String) { said[said.count - 1] = Text.clip(said[said.count - 1] + " " + s, 6_000) }
    public var full: String {
        let all = said.joined(separator: " / ")
        return all.count <= Self.room ? all : String(all.prefix(5_000)) + " … " + String(all.suffix(Self.room - 5_000))
    }
    /// A big job: the user spoke for long or added several times.
    public var isBig: Bool { said.count >= 4 || full.count > 500 }

    public mutating func plan(_ text: String) {
        let rows = text.split(whereSeparator: \.isNewline).map { Text.clip(String($0), 300) }.filter { !$0.isEmpty }
        if !rows.isEmpty { items = Array(rows.prefix(60)) }
    }
    public var open: [String] { items.filter { !$0.lowercased().hasPrefix("[x]") } }
    public var shown: String { items.isEmpty ? "" : "Your checklist of the user's wishes:\n" + items.map { "  " + ($0.hasPrefix("[") ? $0 : "[ ] " + $0) }.joined(separator: "\n") + "\n" }
}

/// Writing into a spreadsheet app.
public enum Sheet {
    private static let places = ["excel", "numbers", "sheet", "spreadsheet"]
    private static let puts = ["put", "write", "fill", "enter", "paste", "add", "save", "list"]
    private static let looks = ["find", "search", "look", "compare"]
    private static func any(_ w: [String], _ stems: [String]) -> Bool { w.contains { x in stems.contains { x.hasPrefix($0) } } }

    /// Is it asked to write something into a table?
    public static func wanted(_ request: String) -> Bool { let w = Text.words(request); return any(w, places) && any(w, puts) }
    /// Whether a table is being talked about.
    public static func isMeant(_ request: String) -> Bool { any(Text.words(request), places) }
    /// It is only asked to write down what has already been found: no new search is needed and the old notes must not be dropped.
    public static func usesNotes(_ request: String) -> Bool {
        let w = Text.words(request)
        if any(w, ["continue", "resume"]) { return true }
        return any(w, puts) && !any(w, looks)
    }
    public static func size(_ t: String) -> (rows: Int, columns: Int) {
        let r = t.split(whereSeparator: \.isNewline)
        return (r.count, r.map { $0.split(separator: "\t", omittingEmptySubsequences: false).count }.max() ?? 1)
    }
    public static func hasData(_ s: String) -> Bool { s.contains { !$0.isWhitespace && !$0.isNewline } }
    /// Do the copied cells have the whole table? Apps may show numbers and spaces a little differently.
    private static func cells(_ s: String) -> [String] { s.split(whereSeparator: { $0 == "\t" || $0.isNewline }).map { String(Text.fold(String($0)).filter { $0.isLetter || $0.isNumber }) }.filter { !$0.isEmpty } }
    /// Is everything in the cells from that table?
    public static func isPart(_ there: String, of table: String) -> Bool { let b = Set(cells(table)); return !b.isEmpty && cells(there).allSatisfy(b.contains) }
    public static func holds(_ want: String, _ got: String) -> Bool {
        let a = cells(want), b = Set(cells(got))
        guard !a.isEmpty, !b.isEmpty else { return false }
        return Double(a.filter(b.contains).count) >= Double(a.count) * 0.8
    }
}

/// A short question for the user; possible answers come after "|".
public struct Question: Equatable, Sendable {
    public var text: String
    public var options: [String]
    public init?(_ raw: String) {
        let p = raw.split(separator: "|").map { Text.collapse(String($0)) }.filter { !$0.isEmpty }
        guard let f = p.first else { return nil }
        text = Text.clip(f, 140)
        options = p.dropFirst().prefix(4).map { Text.clip($0, 28) }
    }
}

/// Which pages were really opened and read during a long job.
struct Trail {
    private(set) var searched = false
    private(set) var read: [String] = []
    /// The results of a search are not a source yet.
    static func isSearch(_ url: String) -> Bool {
        guard let c = URLComponents(string: url), let h = c.host?.lowercased() else { return false }
        let engine = ["google.", "bing.com", "duckduckgo.com", "search.yahoo.", "ecosia.org", "startpage.com", "search.brave.com", "yandex."].contains { h.hasPrefix($0) || h.contains("." + $0) }
        return engine && !h.hasPrefix("mail.") && !h.hasPrefix("docs.") && !h.hasPrefix("drive.") && !h.hasPrefix("calendar.") && (c.path.contains("search") || c.queryItems?.contains { $0.name == "q" || $0.name == "p" } == true)
    }
    mutating func add(_ s: ScreenState) {
        guard s.url.hasPrefix("http") else { return }
        if Self.isSearch(s.url) { searched = true; return }
        // An empty page or one that has not loaded was not read.
        guard s.elements.lazy.filter({ $0.kind == .text }).reduce(0, { $0 + $1.label.count }) > 200, let c = URLComponents(string: s.url), let h = c.host else { return }
        let key = h + c.path
        if !read.contains(key) { read.append(key) }
    }
    /// Pages read to the bottom, and the text of the last one.
    private(set) var whole: [String] = []
    private var last: (page: String, lines: [String]) = ("", [])
    /// The page it began with: it does not have to do with the job.
    private var start: String?
    /// Mail, documents and chats are tools and not sources: they are not scrolled to the end.
    static func isTool(_ s: ScreenState) -> Bool {
        let h = URLComponents(string: s.url)?.host?.lowercased() ?? ""
        return Risk.isOffice(s) || ["mail.", "drive.", "calendar.", "outlook.", "web.whatsapp.", "discord.", "messenger.", "chatgpt.", "claude.", "gemini.", "accounts.", "login."].contains { h.hasPrefix($0) || h.contains("." + $0) }
    }
    /// Videos and streams: further down there are only comments and ever new offers, and there is no end.
    static func isEndless(_ url: String) -> Bool {
        let h = URLComponents(string: url)?.host?.lowercased() ?? ""
        return ["youtube.com", "youtu.be", "tiktok.com", "instagram.com", "facebook.com", "x.com", "twitter.com", "pinterest.com", "twitch.tv", "vimeo.com"].contains { h == $0 || h.hasSuffix("." + $0) }
    }
    static func key(_ s: ScreenState) -> String? {
        guard s.url.hasPrefix("http"), let c = URLComponents(string: s.url), let h = c.host else { return nil }
        return h + c.path + (c.query.map { "?" + $0 } ?? "")
    }
    /// A page that still has to be read to the bottom.
    mutating func fresh(_ s: ScreenState) -> String? {
        guard let k = Self.key(s) else { if start == nil { start = "" }; return nil }
        if start == nil { start = k }
        guard k != start, !tools.contains(k), !whole.contains(k), whole.count < 30, !Self.isSearch(s.url), !Self.isTool(s), !Self.isEndless(s.url) else { return nil }
        return k
    }
    /// This is where we write, so it is not read.
    mutating func skip(_ s: ScreenState) { if let k = Self.key(s), !tools.contains(k) { tools.append(k) } }
    private var tools: [String] = []
    /// During an ordinary request: an open page that is worth reading whole.
    func readable(_ s: ScreenState) -> String? { Self.isTool(s) || Self.isSearch(s.url) ? nil : Self.key(s) }
    /// A click brought new text: it is added to what was read.
    mutating func reveal(_ beyond: [String], _ s: ScreenState) {
        guard Self.key(s) == last.page else { return }
        let had = last.lines.joined(separator: " ")
        let new = s.elements.filter { $0.kind == .text && $0.inPage }.map(\.label) + beyond.map { String($0.dropFirst(5)) }
        last.lines += new.reduce(into: [String]()) { out, l in if l.count > 1, !had.contains(l), !out.contains(l) { out.append(l) } }
    }
    mutating func finished(_ page: String, _ lines: [String]) { whole.append(page); last = (page, lines) }
    func text(_ s: ScreenState) -> [String] { Self.key(s) == last.page ? last.lines : [] }

    var sites: Int { Set(read.map { $0.split(separator: "/").first.map(String.init) ?? $0 }).count }
    /// It searched but hardly read the pages themselves.
    var shallow: Bool { (searched || !whole.isEmpty) && (sites < 2 || (!whole.isEmpty && whole.count < 3)) }
}

/// Whether it is asked to work in the background: then no app or window may come to the front.
public enum Background {
    public static var refusal: String { L("I can't do that in the background. Ask without “in the background” and I'll do it on the screen.") }
    public static func wanted(_ request: String) -> Bool {
        let w = Text.words(request)
        guard w.contains("background") else { return false }
        // "Steam is still running in the background": that is how it is now, not a request to work that way.
        if w.contains(where: { ["running", "runs", "stays"].contains($0) }) { return false }
        // "in the background of the picture", "change the background colour": about the picture, not about the work.
        return !w.contains { x in ["photo", "image", "colo"].contains { x.hasPrefix($0) } }
    }
}

public enum Patience {
    /// A long job takes this long at most, not counting the waiting for the user's answers.
    public static let long: Double = 600
    /// How many minutes it may be allowed to work without stopping.
    public static let choices = [10, 15, 20, 30, 45, 60], standard = 10
    public static func seconds(_ minutes: Int) -> Double { Double(min(60, max(10, minutes))) * 60 }
    /// How much time must be left to finish and hand over what was collected.
    static let wrapUp: Double = 100
}
