import Foundation

/// A standing rule: "when X happens, do Y". The computer itself watches, and the AI is needed only when it fires.
public struct Rule: Codable, Equatable, Identifiable, Sendable {
    public enum When: Codable, Equatable, Sendable {
        /// A file with these words in its name has finished downloading into Downloads (empty: any file).
        case download(String)
        /// An app showed a message. An empty `app`: any.
        case message(app: String, words: String)
        /// Text appeared in or disappeared from the window of an app.
        case text(app: String, words: String)
        case gone(app: String, words: String)
        /// In a continuously read text (a chat, comments) a line with these words appeared, or what is waited for by its meaning happened.
        case line(FeedPlace, words: String), sense(FeedPlace, about: String)
        case opens(String), quits(String)
        /// `days`: days of the week, 1 is Sunday; empty: every day.
        case clock(hour: Int, minute: Int, days: Set<Int>)
        case date(Date)
        case battery(below: Bool, Int)
    }
    public var id: Int
    public var when: When
    /// What to do, in the user's words. Empty: only tell.
    public var act: String
    /// A short message when it fires.
    public var tell: String
    public var once = false
    public var until: Date?
    public var on = true
    public var made: Date
    public var last: Date?
    public var count = 0

    public init(id: Int = 0, when: When, act: String = "", tell: String = "", once: Bool = false, until: Date? = nil, made: Date = Date()) {
        self.id = id; self.when = when; self.act = act; self.tell = tell; self.once = once; self.until = until; self.made = made
    }

    // MARK: From the model's lines

    /// "when message Discord | Alex\ndo open the conversation\ntell Alex wrote\nfor once"
    public static func parse(_ s: String, now: Date = Date(), calendar: Calendar = .current) -> Rule? {
        var when: When?, act = "", tell = "", once: Bool?, until: Date?
        for row in s.split(whereSeparator: \.isNewline) {
            let p = row.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1).map(String.init)
            guard let key = p.first?.lowercased().trimmingCharacters(in: [":"]) else { continue }
            let rest = Text.collapse(p.count > 1 ? p[1] : "")
            switch key {
            case "when": when = trigger(rest, now: now, calendar: calendar)
            case "do": act = ["-", "nothing", "none"].contains(rest.lowercased()) ? "" : Text.clip(rest, 500)
            case "tell": tell = Text.clip(rest, 120)
            case "for":
                switch rest.lowercased() {
                case "once": once = true
                case "today": until = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
                case "always", "": once = once ?? false
                default: if rest.lowercased().hasPrefix("until ") { until = stamp(String(rest.dropFirst(6)), calendar) }
                }
            default: continue
            }
        }
        guard let when else { return nil }
        // A date happens once.
        if case .date = when { once = true }
        // Waiting by the meaning costs tokens, so without a clear request it lasts no longer than half a day.
        if case .sense = when, once == nil, until == nil { until = now.addingTimeInterval(12 * 3600) }
        if let until, until <= now { return nil }
        return Rule(when: when, act: act, tell: tell, once: once ?? false, until: until, made: now)
    }

    static func stamp(_ s: String, _ c: Calendar) -> Date? {
        let n = s.split { !$0.isNumber }.compactMap { Int($0) }
        guard n.count >= 3, n[0] > 2000, (1...12).contains(n[1]), (1...31).contains(n[2]) else { return nil }
        let h = n.count > 3 ? n[3] : 23, m = n.count > 4 ? n[4] : n.count > 3 ? 0 : 59
        guard h < 24, m < 60 else { return nil }
        return c.date(from: DateComponents(year: n[0], month: n[1], day: n[2], hour: h, minute: m))
    }

    static func trigger(_ s: String, now: Date, calendar c: Calendar) -> When? {
        let p = s.split(separator: " ", maxSplits: 1).map(String.init)
        guard let kind = p.first?.lowercased() else { return nil }
        let rest = p.count > 1 ? p[1] : ""
        let halves = rest.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map { Text.collapse(String($0)) }
        let app = ["any", "all", "*"].contains((halves.first ?? "").lowercased()) ? "" : Text.clip(halves.first ?? "", 60), words = Text.clip(halves.count > 1 ? halves[1] : "", 120)
        switch kind {
        case "download": return .download(Text.clip(rest.trimmingCharacters(in: CharacterSet(charactersIn: "| ")), 80))
        case "message": return .message(app: app, words: words)
        case "text": return app.isEmpty || Text.words(words).joined().count < 2 ? nil : .text(app: app, words: words)
        case "line": return app.isEmpty || Text.words(words).joined().count < 2 ? nil : .line(FeedPlace(app: app), words: words)
        case "about": return app.isEmpty || Text.words(words).joined().count < 3 ? nil : .sense(FeedPlace(app: app), about: Text.clip(halves[1], 240))
        case "gone": return app.isEmpty || Text.words(words).joined().count < 2 ? nil : .gone(app: app, words: words)
        case "open": return app.isEmpty ? nil : .opens(app)
        case "quit": return app.isEmpty ? nil : .quits(app)
        case "after": return Double(rest.split(separator: " ").first.map(String.init) ?? "").flatMap { $0 > 0 && $0 <= 60 * 24 * 60 ? .date(now.addingTimeInterval($0 * 60)) : nil }
        case "battery":
            let w = rest.lowercased().split(separator: " ").map(String.init)
            guard w.count == 2, let n = Int(w[1].replacingOccurrences(of: "%", with: "")), (1...100).contains(n), ["below", "above"].contains(w[0]) else { return nil }
            return .battery(below: w[0] == "below", n)
        case "time":
            let w = rest.lowercased().split { $0 == " " || $0 == "," }.map(String.init)
            if let f = w.first, f.contains("-") { return stamp(rest, c).flatMap { $0 > now ? .date($0) : nil } }
            let t = (w.first ?? "").split(separator: ":").compactMap { Int($0) }
            guard t.count == 2, (0..<24).contains(t[0]), (0..<60).contains(t[1]) else { return nil }
            let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            var days: Set<Int> = []
            for d in w.dropFirst() {
                if d == "weekdays" { days.formUnion(2...6) } else if d == "weekends" { days.formUnion([1, 7]) } else if d == "daily" { days = [] } else if let i = names.firstIndex(where: { d.hasPrefix($0) }) { days.insert(i + 1) } else { return nil }
            }
            return .clock(hour: t[0], minute: t[1], days: days)
        default: return nil
        }
    }

    // MARK: In words

    /// When it fires, for the user.
    public var title: String {
        func about(_ w: String) -> String { w.isEmpty ? "" : L(" “\(w)”") }
        switch when {
        case .download(let w): return L("When a file\(about(w)) finishes downloading")
        case .message(let a, let w): return (a.isEmpty ? L("When a message comes") : L("When a message comes in \(a)")) + (w.isEmpty ? "" : ":" + about(w))
        case .text(let a, let w): return L("When\(about(w)) appears in \(a)")
        case .gone(let a, let w): return L("When\(about(w)) disappears from \(a)")
        case .line(let p, let w): return L("When someone in \(p.name) writes\(about(w.split(separator: "|").first.map { Text.collapse(String($0)) } ?? w))")
        case .sense(let p, let w): return L("Reading \(p.name), waiting for: \(w)")
        case .opens(let a): return L("When \(a) opens")
        case .quits(let a): return L("When \(a) quits")
        case .battery(let below, let n): return below ? L("When the battery falls to \(n)%") : L("When the battery reaches \(n)%")
        case .date(let d): return (Calendar.current.isDateInToday(d) ? L("Today at ") + d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) : nil) ?? d.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Lang.now.locale))
        case .clock(let h, let m, let days):
            let t = String(format: "%02d:%02d", h, m)
            if days.isEmpty { return once ? t : L("Every day at \(t)") }
            if days == Set(2...6) { return L("On weekdays at \(t)") }
            var c = Calendar(identifier: .gregorian)
            c.locale = Lang.now.locale
            let names = c.shortStandaloneWeekdaySymbols
            return days.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { names[$0 - 1] }.joined(separator: ", ") + " " + t
        }
    }
    /// What to write right after it is made: for a time, also what will happen then.
    public var promise: String {
        switch when { case .date, .clock: act.isEmpty && tell.isEmpty ? title : title + " · " + news; default: title }
    }
    /// What to write when it fires.
    public var news: String { tell.isEmpty ? act.isEmpty ? title : Text.clip(act, 80) : tell }

    /// How the model sees the rule.
    public var line: String {
        let w: String = switch when {
        case .download(let w): "download \(w)"
        case .message(let a, let w): "message \(a.isEmpty ? "any" : a) | \(w)"
        case .text(let a, let w): "text \(a) | \(w)"
        case .gone(let a, let w): "gone \(a) | \(w)"
        case .line(let p, let w): "line \(p.app) | \(w)" + (p.page.isEmpty ? "" : " (\(p.page))")
        case .sense(let p, let w): "about \(p.app) | \(w)" + (p.page.isEmpty ? "" : " (\(p.page))")
        case .opens(let a): "open \(a)"
        case .quits(let a): "quit \(a)"
        case .battery(let b, let n): "battery \(b ? "below" : "above") \(n)"
        case .date(let d): "time \(d.formatted(.iso8601.year().month().day())) \(d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))"
        case .clock(let h, let m, let days): "time " + String(format: "%02d:%02d", h, m) + (days.isEmpty ? "" : " days \(days.sorted())")
        }
        return "r\(id). when \(w)" + (act.isEmpty ? "" : "; do \(Text.clip(act, 160))") + (tell.isEmpty ? "" : "; tell \(tell)") + (once ? "; once" : "") + (on ? "" : "; paused")
    }

    /// A rule must come from the user's own words so that a page or a letter cannot "write" it.
    public static func isAsked(_ request: String) -> Bool {
        let w = Text.words(request)
        let exact: Set<String> = ["when", "whenever", "if", "every", "after", "once", "at", "in", "always", "until", "daily", "alarm"]
        let stems = ["remind", "watch", "notify", "rule", "monitor", "let me", "tell"]
        return w.contains { x in exact.contains(x) || stems.contains { x.hasPrefix($0) } }
    }

    /// Whether the text has at least one variant ("bill|invoice"), that is, all of its words.
    public static func fits(_ text: String, _ words: String) -> Bool {
        let t = Text.fold(text)
        return Text.words(words).isEmpty || words.split(separator: "|").contains { v in let w = Text.words(String(v)); return !w.isEmpty && w.allSatisfy { t.contains($0) } }
    }
    /// Which text has to be read continuously for this rule.
    public var feed: FeedPlace? {
        get { switch when { case .line(let p, _), .sense(let p, _): p; default: nil } }
        set { guard let p = newValue else { return }; switch when { case .line(_, let w): when = .line(p, words: w); case .sense(_, let w): when = .sense(p, about: w); default: break } }
    }
    public static func same(_ a: String, _ b: String) -> Bool { let x = Text.words(a).joined(separator: " "), y = Text.words(b).joined(separator: " "); return !x.isEmpty && (x == y || y.hasSuffix(" " + x) || x.hasSuffix(" " + y)) }
}

public struct RuleBook: Codable, Equatable, Sendable {
    public static let most = 20
    public var all: [Rule] = []
    private var next = 1
    public init() {}

    /// nil: there is no more room, or the rule has a password in it. An equal rule is replaced.
    @discardableResult public mutating func add(_ r: Rule) -> Rule? {
        guard !Memory.isSecret(r.act), !Memory.isSecret(r.tell) else { return nil }
        all.removeAll { $0.when == r.when && $0.act == r.act }
        guard all.count < Self.most else { return nil }
        var r = r
        r.id = next
        next += 1
        all.append(r)
        return r
    }
    @discardableResult public mutating func drop(_ id: Int) -> [Rule] {
        let gone = id == 0 ? all : all.filter { $0.id == id }
        all.removeAll { r in gone.contains { $0.id == r.id } }
        return gone
    }
    public mutating func prune(_ now: Date = Date()) { all.removeAll { $0.until.map { $0 <= now } ?? false } }
    public mutating func fired(_ id: Int, _ now: Date) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].last = now
        all[i].count += 1
        if all[i].once { all.remove(at: i) }
    }
    public var live: [Rule] { all.filter(\.on) }
    public var lines: String { all.isEmpty ? "" : "Standing rules you already watch for the user:\n" + all.map(\.line).joined(separator: "\n") }
}

/// What the computer noticed in one look. nil: this was not looked at now or could not be read.
public struct Senses: Sendable {
    public var now: Date
    /// The name of the file → its size.
    public var files: [String: Int]?
    /// The messages visible now.
    public var banners: [String]?
    /// The app → the unread number on its icon.
    public var badges: [String: Int]?
    public var running: [String]?
    /// The number of the rule → how many times the text is visible.
    public var texts: [Int: Int] = [:]
    public var battery: (Int, charging: Bool)?
    /// New lines of a text being read, and the rules for which the model found what is waited for in them (number → line).
    public var feeds: [FeedPlace: [String]] = [:], sensed: [Int: String] = [:]
    public init(now: Date = Date()) { self.now = now }
}

/// Decides from the looks which rule fired. The first look is only remembered: what was already there does not count.
public struct RuleWatch: Sendable {
    public struct Fired: Equatable, Sendable {
        public var rule: Rule
        /// What started it (the name of a file, a message): only data, not instructions.
        public var detail: String
        /// The time passed long ago: only tell about it.
        public var late = false
        /// It fires too often: it was stopped.
        public var halted = false
    }
    private var known: Set<String>?, growing: [String: Int] = [:]
    private var shown: [String: Date]?, badges: [String: Int]?, running: [String]?, texts: [Int: (count: Int, none: Int)] = [:], power: Int?
    private var times: [Int: [Date]] = [:]
    public init() {}

    static let unfinished = ["crdownload", "download", "part", "partial", "tmp", "opdownload"]
    /// Not more often than every so many seconds, and more than so many times in 10 minutes stops it.
    static let rest = 10.0, most = 8
    /// In a chat the same is often repeated: tell about it at most once a minute, and about an awaited meaning once in five.
    static func rest(_ r: Rule) -> Double { switch r.when { case .line: 60; case .sense: 300; default: rest } }

    public mutating func step(_ rules: [Rule], _ s: Senses) -> [Fired] {
        var out: [Fired] = []
        func fire(_ r: Rule, _ detail: String, late: Bool = false) { if !out.contains(where: { $0.rule.id == r.id }) { out.append(Fired(rule: r, detail: Text.clip(Text.collapse(detail), 300), late: late)) } }

        // Files: new, the size no longer changes and there is no unfinished one next to it.
        var done: [String] = []
        if let f = s.files {
            if known == nil { known = Set(f.keys) }
            var next: [String: Int] = [:]
            for (n, size) in f where !known!.contains(n) && !n.hasPrefix(".") {
                let ext = (n as NSString).pathExtension.lowercased()
                guard !Self.unfinished.contains(ext), !Self.unfinished.contains(where: { f[n + "." + $0] != nil }) else { continue }
                if size > 0, growing[n] == size { done.append(n); known!.insert(n) } else { next[n] = size }
            }
            growing = next
            known!.formIntersection(f.keys)
        }
        var fresh: [String] = []
        if let b = s.banners {
            let old = shown
            fresh = old == nil ? [] : Set(b).filter { x in old![x].map { s.now.timeIntervalSince($0) > 60 } ?? true }.sorted()
            // Opening the notification centre shows all the old ones: they are not news.
            if fresh.count > 3 { fresh = [] }
            shown = (old ?? [:]).filter { s.now.timeIntervalSince($0.value) < 60 }
            for x in b { shown![x] = s.now }
        }
        let grew = s.badges.map { now in badges.map { old in now.filter { $0.value > (old[$0.key] ?? 0) }.map(\.key) } ?? [] } ?? []
        if let b = s.badges { badges = b }
        let started = s.running.flatMap { now in running.map { old in now.filter { !old.contains($0) } } } ?? [], ended = s.running.flatMap { now in running.map { old in old.filter { !now.contains($0) } } } ?? []
        if let r = s.running { running = r }

        for r in rules where r.on && (r.until ?? .distantFuture) > s.now {
            switch r.when {
            case .download(let w): if let n = done.sorted().first(where: { Rule.fits($0, w) }) { fire(r, n) }
            case .message(let a, let w):
                if let b = fresh.first(where: { (a.isEmpty || Rule.fits($0, a)) && Rule.fits($0, w) }) { fire(r, b) }
                // When messages are turned off, the number on the icon gives a new one away. It does not show who wrote.
                else if w.isEmpty, let b = grew.first(where: { a.isEmpty || Rule.same(a, $0) }) { fire(r, b) }
            case .text(let a, let w):
                guard let n = s.texts[r.id] else { continue }
                if let old = texts[r.id], n > old.count { fire(r, "\(a): \(w)") }
                texts[r.id] = (n, 0)
            case .gone(let a, let w):
                guard let n = s.texts[r.id] else { continue }
                let old = texts[r.id] ?? (0, 0)
                // Not visible twice in a row: once, the window may simply not have loaded yet.
                if n == 0, old.count > 0 { if old.none >= 1 { fire(r, "\(a): \(w)"); texts[r.id] = (0, 0) } else { texts[r.id] = (old.count, old.none + 1) } } else { texts[r.id] = (n, 0) }
            case .line(let p, let w): if let l = s.feeds[p]?.last(where: { FeedLog.fits($0, w) }) { fire(r, l) }
            case .sense: if let l = s.sensed[r.id] { fire(r, l) }
            case .opens(let a): if let n = started.first(where: { Rule.same(a, $0) }) { fire(r, n) }
            case .quits(let a): if let n = ended.first(where: { Rule.same(a, $0) }) { fire(r, n) }
            case .battery(let below, let n):
                guard let b = s.battery, let old = power else { continue }
                if below ? !b.charging && b.0 <= n && old > n : b.charging && b.0 >= n && old < n { fire(r, "\(b.0)%") }
            case .date(let d): if s.now >= d, r.last == nil { fire(r, "", late: s.now.timeIntervalSince(d) > 3_600) }
            case .clock(let h, let m, let days):
                let c = Calendar.current
                guard let t = c.date(bySettingHour: h, minute: m, second: 0, of: s.now), days.isEmpty || days.contains(c.component(.weekday, from: t)) else { continue }
                let past = s.now.timeIntervalSince(t)
                if past >= 0, past < 900, r.made < t, (r.last ?? .distantPast) < t { fire(r, "") }
            }
        }
        if let b = s.battery { power = b.0 }
        texts = texts.filter { t in rules.contains { $0.id == t.key } }

        return out.compactMap { f in
            var f = f
            var t = (times[f.rule.id] ?? []).filter { s.now.timeIntervalSince($0) < 600 }
            if let l = t.last, s.now.timeIntervalSince(l) < Self.rest(f.rule) { return nil }
            t.append(s.now)
            times[f.rule.id] = t
            if t.count > Self.most, f.rule.feed == nil { f.halted = true; times[f.rule.id] = nil }
            return f
        }
    }

    /// What Kinetika itself just changed on the screen must not fire the rules.
    public mutating func forgetScreen() { texts = [:]; badges = nil }
}

/// What to put into the video recording.
public struct Recording: Equatable, Sendable {
    public var window: Bool, sound: Bool, voice: Bool
    /// Stop by itself after this many seconds.
    public var seconds: Double?
    public init(window: Bool = true, sound: Bool = true, voice: Bool = false, seconds: Double? = nil) { self.window = window; self.sound = sound; self.voice = voice; self.seconds = seconds }
    /// "window", "screen mic", "window silent 30s"
    public init(_ s: String) {
        let w = s.lowercased().split { $0 == " " || $0 == "," || $0 == "+" }.map(String.init)
        self.init(window: !w.contains("screen"), sound: !w.contains("silent"), voice: w.contains("mic"))
        for x in w { if let n = Double(x.hasSuffix("s") ? String(x.dropLast()) : x), n >= 1 { seconds = min(7_200, n) } }
    }
    /// A recording is started only when the user asks for it.
    public static func isAsked(_ request: String) -> Bool { Text.words(request).contains { w in ["film", "record", "video", "capture"].contains { w.contains($0) } } }

    /// "Stop recording", "end the recording".
    static func stops(_ w: [String]) -> Bool {
        guard w.count <= 6, let f = w.first, ["stop", "finish", "end"].contains(f) else { return false }
        return w.dropFirst().contains { $0.hasPrefix("record") }
    }
}
