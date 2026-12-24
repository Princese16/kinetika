import AppKit
import ApplicationServices
import KinetikaCore

/// Continuously reads changing text straight from the app: without pictures and without an AI.
/// A chat that the app marks as one is read only from its end (a few ms). Elsewhere the text of the whole page is compared, but less often.
public actor Feeds {
    public static let shared = Feeds()
    public init() {}

    private static let browsers = Set(NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!).compactMap { Bundle(url: $0)?.bundleIdentifier })
    private final class Source {
        var app: AXUIElement, pid: pid_t, root: AXUIElement?, log: AXUIElement?
        /// The last messages already seen.
        var known: [AXUIElement] = [], last: [String] = []
        var counts: [String: Int]?, noisy: [String: [Date]] = [:]
        var next = Date.distantPast, lost: Date?, checked = Date()
        init(_ a: AXUIElement, _ p: pid_t) { app = a; pid = p }
    }
    private var sources: [FeedPlace: Source] = [:]
    /// How long the last reading took, for the self-check and measurements.
    public private(set) var cost: [FeedPlace: Double] = [:]
    public func isLog(_ p: FeedPlace) -> Bool { sources[p]?.log != nil }
    /// Since when the page has not been visible (the tab was closed or switched).
    public func lost(_ p: FeedPlace) -> Date? { sources[p]?.lost }

    // MARK: The start

    /// What is open in this app now. nil: there is no such app or window, or it may not be read.
    public func place(_ name: String?) -> FeedPlace? {
        let app = name.flatMap { n in Lookout.apps().filter { Rule.same(n, $0.localizedName ?? "") }.max { !$0.isActive && $1.isActive } } ?? (name == nil ? NSWorkspace.shared.frontmostApplication : nil)
        guard let app, app.processIdentifier != getpid(), let title = app.localizedName, !Risk.isForbidden(bundleID: app.bundleIdentifier ?? "") else { return nil }
        let root = Self.root(app)
        guard let w = Self.windows(root).first else { return nil }
        guard Self.browsers.contains(app.bundleIdentifier ?? "") else { return FeedPlace(app: title) }
        // The tree of a page appears only when asked for, so wait a little.
        for _ in 0..<12 { if let a = Self.page(w) { let p = FeedPlace.page(AX.url(a)); if !p.isEmpty { return FeedPlace(app: title, page: p) } }; usleep(120_000) }
        return nil
    }

    private static func root(_ a: NSRunningApplication) -> AXUIElement {
        let r = AXUIElementCreateApplication(a.processIdentifier)
        AXUIElementSetMessagingTimeout(r, 0.4)
        AXUIElementSetAttributeValue(r, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if AXScreen.isChromium(a.bundleIdentifier ?? "") { AXUIElementSetAttributeValue(r, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
        return r
    }
    private static func windows(_ r: AXUIElement) -> [AXUIElement] {
        let main = [AX.element(r, kAXFocusedWindowAttribute), AX.element(r, kAXMainWindowAttribute)].compactMap { $0 }, all = AX.elements(r, kAXWindowsAttribute)
        return main.prefix(1) + all.filter { w in !main.prefix(1).contains { CFEqual($0, w) } }
    }
    private static func page(_ w: AXUIElement) -> AXUIElement? {
        var q = [w], i = 0
        while i < q.count, i < 600 { let e = q[i]; i += 1; if AX.string(e, kAXRoleAttribute) == "AXWebArea" { return e }; q += AX.elements(e, kAXChildrenAttribute) }
        return nil
    }

    // MARK: Reading

    /// What is new since the last time. `working`: Kinetika itself is working on the screen, so the more expensive reading waits in order not to disturb it.
    public func poll(_ wants: Set<FeedPlace>, working: Bool = false) -> [FeedPlace: [String]] {
        sources = sources.filter { wants.contains($0.key) }
        cost = cost.filter { wants.contains($0.key) }
        var out: [FeedPlace: [String]] = [:]
        for p in wants {
            let now = Date()
            if let s = sources[p], now < s.next { continue }
            guard let s = sources[p] ?? open(p) else { continue }
            sources[p] = s
            if s.root == nil { find(s, p) }
            // The same tab may have opened another page: a different chat is not read.
            if !p.page.isEmpty, let a = s.root, now.timeIntervalSince(s.checked) > 4 { s.checked = now; if let u = AX.url(a), FeedPlace.page(u) != p.page { s.root = nil; s.log = nil; s.counts = nil } }
            guard s.root != nil else { s.next = now.addingTimeInterval(4); if s.lost == nil { s.lost = now }; continue }
            if working, s.log == nil { s.next = now.addingTimeInterval(1); s.counts = nil; continue }
            let t = Date(), new = s.log == nil ? whole(s, now) : tail(s), took = Date().timeIntervalSince(t)
            cost[p] = took
            // What was already seen is remembered: when the chat is found again, go on from the same place.
            guard let new else { s.root = nil; s.log = nil; s.counts = nil; s.next = now.addingTimeInterval(1); continue }
            s.lost = nil
            // No more than a twentieth of the time is spent on reading.
            s.next = now.addingTimeInterval(max(s.log == nil ? 2.5 : 0.9, min(12, took * 20)))
            if !new.isEmpty { out[p] = new }
        }
        return out
    }

    private func open(_ p: FeedPlace) -> Source? {
        guard let a = Lookout.apps().first(where: { Rule.same(p.app, $0.localizedName ?? "") }), !Risk.isForbidden(bundleID: a.bundleIdentifier ?? "") else { return nil }
        return Source(Self.root(a), a.processIdentifier)
    }

    private func find(_ s: Source, _ p: FeedPlace) {
        if NSRunningApplication(processIdentifier: s.pid)?.isTerminated ?? true { sources[p] = nil; return }
        for w in Self.windows(s.app) {
            var at = w
            if !p.page.isEmpty { guard let a = Self.page(w), FeedPlace.page(AX.url(a)) == p.page else { continue }; at = a }
            s.root = at
            s.log = Self.log(in: at)
            return
        }
    }

    /// The biggest chat marked by the app itself (ARIA "log").
    private static func log(in root: AXUIElement) -> AXUIElement? {
        var q = [root], i = 0, best: (AXUIElement, Int)?
        let end = Date().addingTimeInterval(1)
        while i < q.count, i < 8_000, Date() < end {
            let e = q[i]
            i += 1
            let x = Self.look(e)
            if x.sub == "AXApplicationLog" { if x.kids.count > best?.1 ?? -1 { best = (e, x.kids.count) }; continue }
            q += x.kids
        }
        return best?.0
    }

    private static let wanted = [kAXRoleAttribute, kAXSubroleAttribute, kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXChildrenAttribute] as CFArray
    /// All the properties needed in one call: several times faster than one by one.
    private static func look(_ e: AXUIElement) -> (role: String, sub: String, value: String, title: String, about: String, kids: [AXUIElement]) {
        var v: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(e, wanted, AXCopyMultipleAttributeOptions(), &v) == .success, let a = v as? [AnyObject], a.count == 6 else { return ("", "", "", "", "", []) }
        func s(_ i: Int) -> String { a[i] as? String ?? "" }
        return (s(0), s(1), s(2), s(3), s(4), a[5] as? [AXUIElement] ?? [])
    }

    /// The end of the chat. nil: it is gone.
    private func tail(_ s: Source) -> [String]? {
        guard let log = s.log else { return nil }
        var n: CFIndex = 0
        // A busy app does not answer in time: that does not mean the chat is gone, try the next time.
        let r = AXUIElementGetAttributeValueCount(log, kAXChildrenAttribute as CFString, &n)
        if r == .cannotComplete { return [] }
        guard r == .success else { return nil }
        guard n > 0 else { return [] }
        var fresh: [AXUIElement] = [], end = n, met = s.known.isEmpty
        // Read backwards until a message seen before is found.
        search: while end > 0, n - end < 240 {
            let from = max(0, end - 25)
            var part: CFArray?
            guard AXUIElementCopyAttributeValues(log, kAXChildrenAttribute as CFString, from, end - from, &part) == .success, let kids = part as? [AXUIElement] else { return [] }
            if s.known.isEmpty { fresh = kids.suffix(6); break }
            for e in kids.reversed() { if s.known.contains(where: { CFEqual($0, e) }) { met = true; break search }; fresh.insert(e, at: 0) }
            end = from
        }
        let first = s.known.isEmpty, texts = fresh.map { Self.line($0) }
        if !fresh.isEmpty { s.known = Array((s.known + fresh).suffix(6)) }
        // The first time we see what was already written: that is not news.
        if first { s.last = Array(texts.suffix(6)); return [] }
        // The chat was drawn anew: go on from the last equal line.
        var new = texts
        if !met {
            guard let i = texts.lastIndex(where: { !$0.isEmpty && $0 == s.last.last }) else { s.last = Array(texts.suffix(6)); return [] }
            new = Array(texts[(i + 1)...])
        }
        s.last = Array((s.last + new).suffix(6))
        return new.filter { !$0.isEmpty }
    }

    /// One message: either its ready label ("name: text") or all its text in order.
    private static func line(_ e: AXUIElement) -> String {
        var parts: [String] = [], stack = [(e, 0)], n = 0
        while let (x, deep) = stack.popLast(), n < 60 {
            n += 1
            let l = look(x)
            if deep < 5, !l.kids.isEmpty, l.about.contains(": ") { return Text.collapse(l.about) }
            if l.kids.isEmpty { let t = l.value.isEmpty ? l.role == kAXImageRole ? l.about : l.title : l.value; if !t.isEmpty { parts.append(t) } } else { stack += l.kids.reversed().map { ($0, deep + 1) } }
        }
        return Text.collapse(parts.joined(separator: " ")).replacingOccurrences(of: " : ", with: ": ")
    }

    /// The whole page when the chat is not marked: new is what was not there the last time. nil: the window is gone.
    private func whole(_ s: Source, _ now: Date) -> [String]? {
        guard let root = s.root else { return nil }
        var role: CFTypeRef?
        let r = AXUIElementCopyAttributeValue(root, kAXRoleAttribute as CFString, &role)
        if r == .cannotComplete { return [] }
        guard r == .success else { return nil }
        // `item`: a part of a long list; its texts are one message.
        var stack = [(root, 0)], leaves: [(text: String, item: Int)] = [], n = 0, items = 0
        let end = Date().addingTimeInterval(0.6)
        while let (e, item) = stack.popLast(), n < 7_000, Date() < end {
            n += 1
            let l = Self.look(e)
            // The chat appeared after the reading had begun.
            if l.sub == "AXApplicationLog", l.kids.count > 2 { s.log = e; s.known = []; s.counts = nil; return [] }
            // What the person types themselves is not read.
            if [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, kAXMenuBarRole, kAXToolbarRole].contains(l.role) || l.sub == kAXSecureTextFieldSubrole { continue }
            if l.kids.isEmpty { let t = Text.collapse(l.value.isEmpty ? l.title.isEmpty ? l.role == kAXImageRole ? "" : l.about : l.title : l.value); if !t.isEmpty { leaves.append((Text.clip(t, 400), item)) }; continue }
            let list = l.kids.count >= 8
            for k in l.kids.reversed() { if list { items += 1 }; stack.append((k, list ? items : item)) }
        }
        let had = s.counts, counts = Dictionary(leaves.map { ($0.text, 1) }, uniquingKeysWith: +)
        s.counts = counts
        guard let had else { return [] }
        func plain(_ t: String) -> String { t.filter { !$0.isNumber } }
        // A clock or a counter: text in the same place replaced by another number. The third time in a minute it is no longer news.
        let replaced = Set(had.filter { (counts[$0.key] ?? 0) < $0.value && $0.key.contains(where: \.isNumber) }.map { plain($0.key) })
        s.noisy = s.noisy.mapValues { $0.filter { now.timeIntervalSince($0) < 60 } }.filter { !$0.value.isEmpty }
        var seen: [String: Int] = [:], rows: [String] = [], run: [String] = [], at = -1, fresh = 0
        func flush() { if run.contains(where: { $0.contains(where: \.isLetter) || $0.contains(where: \.isNumber) }) { rows.append(Text.clip(run.joined(separator: " ").replacingOccurrences(of: " : ", with: ": "), 400)) }; run = [] }
        for (i, l) in leaves.enumerated() {
            seen[l.text, default: 0] += 1
            guard seen[l.text]! > had[l.text] ?? 0 else { continue }
            fresh += 1
            if l.item != at { flush(); at = l.item }
            let bare = !l.text.contains(where: \.isLetter), key = plain(l.text)
            if l.text.contains(where: \.isNumber), replaced.contains(key) {
                let where_ = key + "|" + (bare && i > 0 ? plain(leaves[i - 1].text) : "")
                s.noisy[where_, default: []].append(now)
                if s.noisy[where_]!.count > 3 { continue }
            }
            // A number alone says nothing: add what is written before it.
            run.append(bare && run.isEmpty && i > 0 && l.text.contains(where: \.isNumber) ? leaves[i - 1].text + " " + l.text : l.text)
            if run.count >= 14 { flush() }
        }
        flush()
        // A completely different page was opened: those are not new lines.
        return fresh * 2 < max(12, leaves.count) ? rows : []
    }
}
