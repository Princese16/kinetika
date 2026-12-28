import Foundation

/// How something was once done successfully: the next time the same request can be carried out at once, without the model.
public struct Habit: Codable, Equatable, Sendable {
    public enum Step: Codable, Equatable, Sendable {
        case open(String), url(String), press(String), find(String)
        /// An element is recognised by its kind and label, not by its place or number.
        case click(kind: String, name: String)
        /// A search in a certain part of the window; `part` is its description ("column 2 of 4 from the left").
        case findIn(String, part: String)
        /// Underline, circle or point to it with an arrow: an element (if there is a `kind`) or text.
        case mark(shape: String, kind: String?, name: String)
        /// Type into the search field what is said in the request itself.
        case type(field: String, text: String)
    }
    public var key: String
    public var steps: [Step]
    public var at: Date
    /// Where it began (the app and the site). Empty if the first step leads there by itself.
    public var place: String
    /// The steps only lead to the place, and the model finishes or answers, because that is different every time.
    public var asks: Bool?
    public init(key: String, steps: [Step], place: String = "", asks: Bool? = nil, at: Date = Date()) { self.key = key; self.steps = steps; self.place = place; self.asks = asks; self.at = at }

    static func place(_ s: ScreenState) -> String { s.bundleID + "|" + (URLComponents(string: s.url)?.host ?? "") }
    static func needsPlace(_ steps: [Step]) -> Bool { switch steps.first { case .open?, .url?: false; default: true } }

    /// The same request even if it is said with "please" or other punctuation.
    public static func key(_ request: String) -> String {
        Text.words(request).filter { !Instant.polite.contains($0) && !filler.contains($0) }.joined(separator: " ")
    }
    private static let filler: Set<String> = ["us", "and", "then", "the", "a", "an", "me", "for", "kinetika"]

    /// Whether this is the same word with another ending. Numbers must match exactly.
    static func same(_ a: Substring, _ b: Substring) -> Bool {
        if a == b { return true }
        let (s, l) = a.count < b.count ? (a, b) : (b, a)
        return s.count >= 5 && l.count - s.count <= 2 && l.hasPrefix(s) && !l.contains(where: \.isNumber)
    }
    static func matches(_ a: String, _ b: String, start: Bool = false) -> Bool {
        let x = a.split(separator: " "), y = b.split(separator: " ")
        guard start ? x.count <= y.count : x.count == y.count, !x.isEmpty else { return false }
        return zip(x, y).allSatisfy(same)
    }

    /// What can be repeated: everything, only the opening of the app (what comes next depends on the screen), or nothing.
    enum Scope { case none, opening, whole }
    /// Turning on can become turning off, and "a channel with people in it" will be another one the next time.
    private static let depends = ["turn", "who", "which", "cheap", "best", "empty", "people", "someone", "any"]
    static func scope(_ request: String) -> Scope {
        let w = Text.words(request)
        guard w.count >= 2, w.count <= 20, !request.contains(" / "), !Risk.isVital(request) else { return .none }
        if w.contains(where: { x in pointing.contains(x) || changing.contains { x.hasPrefix($0) } }) { return .none }
        return w.contains { x in depends.contains { x.hasPrefix($0) } } ? .opening : .whole
    }

    /// Words because of which the same sentence means something else the next time ("this", "first", "newest", "tomorrow", "turn on").
    private static let changing = ["this", "that", "next", "last", "first", "new", "today", "tomorrow"]
    private static let pointing: Set<String> = ["it", "here", "there"]

    /// Whether the request is worth remembering.
    public static func lasting(_ request: String) -> Bool { scope(request) != .none }

    /// The user says that it was done wrong: such a way is not repeated.
    public static func scolds(_ said: String) -> Bool {
        let w = Text.words(said), t = " " + w.joined(separator: " ") + " "
        guard !w.isEmpty, w.count <= 12 else { return false }
        if ["not bad", "no problem"].contains(where: { t.contains(" " + $0 + " ") }) { return false }
        return w.contains { x in ["wrong", "incorrect", "mistake"].contains { x.hasPrefix($0) } }
            || ["not that", "not this", "not there", "not what"].contains { t.hasPrefix(" " + $0 + " ") || t.contains(" it s " + $0 + " ") || t.contains(" is " + $0 + " ") }
    }

    /// A label without what changes: "VC 1 (voice channel), Emma" → "VC 1 (voice channel)", "Inbox (3)" → "Inbox".
    static func clean(_ name: String) -> String {
        let first = name.split(separator: ",", maxSplits: 1).first.map(String.init) ?? name
        let s = (first.count >= 3 ? first : name).replacingOccurrences(of: #"\s*\(\d+\)"#, with: "", options: .regularExpression)
        return Text.collapse(s)
    }
    /// A number in a label is fine only when the user said it themselves: otherwise it is a price, a time or an amount.
    private static func steady(_ name: String, _ request: String) -> Bool {
        let said = Text.fold(request).filter { $0.isLetter || $0.isNumber }
        return Text.words(name).filter { $0.contains(where: \.isNumber) }.allSatisfy { said.contains($0) }
    }
    static func isSearch(_ e: ScreenElement) -> Bool {
        e.kind == .field && !e.secure && Text.words(e.name + " " + e.hint).contains { w in w.hasPrefix("search") }
    }
    static func part(_ near: Int?, _ s: ScreenState) -> String? {
        guard let near, let e = s.element(near) else { return nil }
        return e.kind == .part ? e.label : s.element(e.part)?.label
    }

    /// An action that can be repeated. nil: such a job depends on the circumstances and is not remembered.
    static func step(_ a: Action, on s: ScreenState, request: String, after last: Step? = nil) -> Step? {
        switch a {
        case .openApp(let n): return .open(n)
        case .openURL(let u): return u.count < 400 && !Text.fold(u).contains("token") ? .url(u) : nil
        case .find(let t, let near): return part(near, s).map { .findIn(t, part: $0) } ?? .find(t)
        case .press(let k):
            if k.text == "return", case .type? = last { return .press(k.text) }
            return k.closes || ["return", "delete", "forwarddelete"].contains(k.key) ? nil : .press(k.text)
        case .click(let id):
            guard let e = s.element(id), [.button, .link, .tab, .menu, .row, .radio, .menuItem].contains(e.kind), !e.inDialog, Risk.riskyWord(in: e.name) == nil else { return nil }
            let n = clean(e.name)
            guard (2...60).contains(n.count), Text.words(n).count <= 8, steady(n, request) else { return nil }
            return .click(kind: e.kind.rawValue, name: n)
        case .type(let id?, let t), .replace(let id, let t):
            // Only a search and only the user's own words: messages are never written from memory.
            guard let e = s.element(id), isSearch(e), t.count <= 80 else { return nil }
            let said = Text.words(request).map { Substring($0) }
            guard Text.words(t).allSatisfy({ w in said.contains { same($0, Substring(w)) || $0.prefix(4) == w.prefix(4) && w.count >= 5 } }) else { return nil }
            return .type(field: clean(e.name), text: t)
        case .mark(let m):
            // The colour and the label depend on the request, so such a mark is not repeated.
            guard m.tint == nil, m.note == nil else { return nil }
            if let id = m.id, let e = s.element(id), e.kind != .part {
                let n = clean(e.name)
                return (2...80).contains(n.count) && steady(n, request) ? .mark(shape: m.shape.rawValue, kind: e.kind.rawValue, name: n) : nil
            }
            guard let t = m.text, t.count <= 60, steady(t, request) else { return nil }
            return .mark(shape: m.shape.rawValue, kind: nil, name: t)
        default: return nil
        }
    }

    /// The only such element on the screen.
    static func match(_ kind: String, _ name: String, in s: ScreenState) -> ScreenElement? {
        let all = s.elements.filter { $0.kind.rawValue == kind && $0.enabled }
        let hits = all.filter { $0.name == name }
        if hits.count == 1 { return hits[0] }
        let near = all.filter { clean($0.name) == name }
        return hits.isEmpty && near.count == 1 ? near[0] : nil
    }
}

/// The way by which the job worked. Wrong turns are left out.
struct Route {
    private(set) var steps: [Habit.Step] = []
    /// From here the job depends on the circumstances: the model continues it.
    private(set) var open = false
    private var stumbled = false, scrolled: (yes: Bool, part: String?) = (false, nil)
    init(_ steps: [Habit.Step] = []) { self.steps = steps }

    mutating func failed() { stumbled = true }

    mutating func did(_ a: Action, on s: ScreenState, request: String, seen: Bool) {
        guard !open else { return }
        switch a {
        // Another time it will be another video: such a job is not repeated from memory.
        case .moment, .readPage: open = true; return
        case .wait, .remember, .forget, .aside, .mytext, .sketch, .addSketch, .board, .rule, .dropRule, .record, .stopRecord, .clearMarks, .ask, .job, .note, .todo, .follow, .unfollow, .lines, .seen: return
        case .scroll(_, _, let near): scrolled = (true, Habit.part(near, s)); return
        // Pressed, but nothing happened: such a step is not needed.
        case .click where !seen, .tap where !seen: stumbled = true; return
        default: break
        }
        guard let step = Habit.step(a, on: s, request: request, after: steps.last) else { open = true; return }
        switch step {
        case .open, .url:
            // Started again somewhere else: the earlier attempts gave nothing.
            if stumbled { steps = [] }
            stumbled = false
        // What was found by scrolling is found at once the next time.
        case .click(_, let n), .mark(_, _, let n):
            if scrolled.yes { steps.append(scrolled.part.map { .findIn(n, part: $0) } ?? .find(n)) }
        default: break
        }
        scrolled = (false, nil)
        // Several searches in a row: only the one that found it matters.
        if step.isFind, steps.last?.isFind == true { steps.removeLast() }
        steps.append(step)
    }
}
extension Habit.Step { var isFind: Bool { switch self { case .find, .findIn: true; default: false } } }

/// All the remembered jobs.
public struct Habits: Codable, Equatable, Sendable {
    public private(set) var all: [Habit] = []
    public init() {}
    public static let most = 500

    public mutating func learn(_ request: String, _ steps: [Habit.Step], place: String = "", asks: Bool = false, at: Date = Date()) {
        var steps = steps, asks = asks
        switch Habit.scope(request) {
        case .none: return
        case .opening:
            steps = Array(steps.prefix { if case .open = $0 { true } else { false } })
            asks = true
        case .whole: break
        }
        guard (1...12).contains(steps.count) else { return }
        // It does not pay to only scroll or search and then ask the model again.
        if asks, steps.allSatisfy(\.isFind) { return }
        forget(request)
        all.append(Habit(key: Habit.key(request), steps: steps, place: Habit.needsPlace(steps) ? place : "", asks: asks ? true : nil, at: at))
        if all.count > Self.most { all.removeFirst() }
    }
    public func find(_ request: String) -> Habit? {
        let k = Habit.key(request)
        guard Habit.scope(request) != .none else { return nil }
        return all.last { $0.key == k } ?? all.last { Habit.matches(Habit.key($0.key), k) }
    }
    public mutating func forget(_ request: String) { let k = Habit.key(request); all.removeAll { $0.key == k || Habit.matches(Habit.key($0.key), k) } }
    /// Whether the beginning of a remembered request has been said: then it is worth waiting for the end, because everything will be done at once.
    public func starts(with s: String) -> Bool { let k = Habit.key(s); return !k.isEmpty && all.contains { $0.key.hasPrefix(k) || Habit.matches(k, Habit.key($0.key), start: true) } }
}
