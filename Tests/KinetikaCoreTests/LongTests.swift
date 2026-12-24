import Foundation
import Testing
@testable import KinetikaCore

final class Seen: @unchecked Sendable { var questions: [Question] = []; var notes: [Notes] = []; var jobs: [String] = [] }
/// Some of the answers are errors: this checks that a long job is not frightened by them.
/// Like a real model: takes the number from the newest list, because every new page has new numbers.
func current(_ reply: String, _ prompt: String) -> String {
    guard let line = prompt.components(separatedBy: "\n").last(where: { $0.contains(" link \"Page ") }), let first = Int(line.prefix { $0.isNumber }), first > 1 else { return reply }
    return [2, 1].reduce(reply) { $0.replacingOccurrences(of: "\"id\":\($1),", with: "\"id\":\($1 + first - 1),") }
}

final class ShakyPlanner: Planner, @unchecked Sendable {
    var replies: [String?]; var tiers: [Tier] = []; var prompts: [String] = []
    init(_ r: [String?]) { replies = r }
    func complete(system: String, prompt: String, image: Data?, tier: Tier) async throws -> String {
        prompts.append(prompt); tiers.append(tier)
        try await Task.sleep(for: .milliseconds(3))
        guard let r = replies.count > 1 ? replies.removeFirst() : replies[0] else { throw DecisionError.malformed }
        return current(r, prompt)
    }
}
func act(_ d: String, _ t: String? = nil, id: Int? = nil) -> String { #"{"do":"\#(d)","id":\#(id.map(String.init) ?? "null"),"text":\#(t.map { "\"\($0)\"" } ?? "null"),"at":null,"risky":false}"# }
func pages(_ n: Int) -> [ScreenState] { (0..<n).map { state([.init(id: 1, kind: .link, label: "Page \($0)"), .init(id: 2, kind: .button, label: "Further \($0)")]) } }

@Suite struct LongTests {
    init() { Lang.now = .en }
    @Test func notesKeepTablesAndLines() {
        var n = Notes()
        n.add("Model | Price\n|---|---|\nA | 900\nB | 800")
        n.add("| a | 850 |")
        #expect(n.table == [["Model", "Price"], ["a", "850"], ["B", "800"]]); #expect(n.count == 2)
        #expect(n.sheet == "Model\tPrice\na\t850\nB\t800")
        var m = Notes()
        m.add("Answered Emma\nAnswered Emma\nAlex remains")
        #expect(m.table.isEmpty); #expect(m.count == 2); #expect(m.sheet == "Answered Emma\nAlex remains")
        var f = Notes(); f.add("=HYPERLINK(1) | b")
        #expect(f.sheet.hasPrefix("'="))
    }

    @Test func questionIsShort() {
        #expect(Question("Where to write?|Numbers|In the browser")?.options == ["Numbers", "In the browser"])
        #expect(Question("How many?")?.options.isEmpty == true); #expect(Question("  ") == nil)
    }

    /// A long job without any table: many steps, an error in the middle, and it still finishes.
    @Test func longJobWithoutATable() async throws {
        var r: [String?] = [say("", a: act("long", "Read all letters and pick the important ones"))]
        for i in 0..<30 { r.append(say("", a: act("click", id: 2) + "," + act("note", "Letter \(i)"))); if i == 12 { r.append(nil) } }
        r += [say("Picked 30.", done: true), say("Picked 30.", done: true)]
        let p = ShakyPlanner(r), s = FakeScreen(pages(60)), seen = Seen()
        var e = Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in })
        e.noted = { seen.notes.append($0) }
        let out = try await e.run("Go through all my letters and tell me which ones matter")
        #expect(out.ok); #expect(out.message == "Picked 30."); #expect(s.done.count == 30)
        #expect(seen.notes.last?.count == 30); #expect(seen.notes.last?.table.isEmpty == true)
        // The first notes stay before the model's eyes although old steps disappear.
        #expect(p.prompts.last?.contains("Letter 0") == true); #expect(p.prompts.last?.contains("THIS IS A LONG JOB") == true)
    }

    @Test func ordinaryJobIsUntouched() async throws {
        let p = ShakyPlanner([say("", a: act("click", id: 2)), say("", done: true)]), s = FakeScreen(pages(5))
        _ = try await Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in }).run("Do one small thing in this window")
        #expect(p.prompts.count == 2); #expect(p.tiers == [.fast, .fast]); #expect(!p.prompts.contains { $0.contains("LONG JOB") || $0.contains("notes") })
        // In a simple task an error stays an error.
        await #expect(throws: DecisionError.self) { try await Engine(screen: FakeScreen(pages(5)), decider: nil, planner: ShakyPlanner([nil]), apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in }).run("Do one small thing in this window") }
    }

    @Test func raisesEffortAndComesBack() async throws {
        let hard = #"{"say":"","done":false,"hard":true,"actions":[]}"#
        let p = ShakyPlanner([say("", a: act("long", "x")), say("", a: act("click", id: 2)), hard, say("", a: act("click", id: 2)), say("", a: act("click", id: 2)), say("Done", done: true)])
        _ = try await Engine(screen: FakeScreen(pages(9)), decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in }).run("Handle all of these pages one by one")
        // The plan, a difficult place and the end are thought through; clicks stay fast.
        #expect(p.tiers == [.fast, .deep, .fast, .deep, .fast, .fast, .deep])
    }

    @Test func asksAndUsesTheAnswer() async throws {
        let p = ShakyPlanner([say("", a: act("ask", "Where to write?|Numbers|In the browser")), say("Fine", done: true)]), seen = Seen()
        var e = Engine(screen: FakeScreen(pages(4)), decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in })
        e.askUser = { seen.questions.append($0); return "In the browser" }
        #expect(try await e.run("Put everything into an Excel sheet").ok)
        #expect(seen.questions.first?.text == "Where to write?"); #expect(p.prompts.last?.contains("The user answered: \"In the browser\"") == true)
    }

    @Test func backgroundLeavesTheScreen() async throws {
        let p = ShakyPlanner([say("", a: act("long", "Find tickets", id: 1))]), seen = Seen(), s = FakeScreen(pages(4))
        var e = Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in })
        e.background = { seen.jobs.append($0); return true }
        #expect(try await e.run("In the background find the cheapest tickets to Rome").quiet)
        #expect(seen.jobs == ["Find tickets"]); #expect(s.done.isEmpty)
    }

    @Test func backgroundNeverOpensAnything() async throws {
        for reply in [act("long", "Find tickets", id: 1), act("long", "Find tickets"), act("url", "https://www.google.com/search?q=x"), act("open", "Safari")] {
            for works in [true, false] {
                let s = FakeScreen(pages(4))
                var e = Engine(screen: s, decider: nil, planner: ShakyPlanner([say("", a: reply)]), apps: apps, browsers: [], now: { "" }, approve: { _ in true }, report: { _ in })
                e.background = { _ in works }
                let out = try await e.run("Find the cheapest tickets to Rome in the background")
                #expect(s.done.isEmpty); #expect(out.ok == works); if !works { #expect(out.message == Background.refusal) }
            }
        }
        #expect(!Background.wanted("Change the colour in the background of the photo")); #expect(!Background.wanted("Call me on the phone")); #expect(Background.wanted("find it in the background")); #expect(!Background.wanted("Steam is still running in the background, quit it"))
    }

    @Test func timeRunsOutWithoutLosingNotes() async throws {
        let p = ShakyPlanner([say("", a: act("long", "x")), say("", a: act("note", "Found A"))])
        var e = Engine(screen: FakeScreen(pages(4)), decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in })
        e.longest = 0.3
        let out = try await e.run("Collect everything you find about this topic")
        #expect(!out.ok); #expect(out.message.contains("kept")); #expect(p.prompts.last?.contains("Time is almost up") == true)
    }

    @Test func fillPastesNotesButNeverIntoATerminal() async throws {
        let p = ShakyPlanner([say("", a: act("long", "x")), say("", a: act("note", "A | 1")), say("", a: act("fill")), say("Written in", done: true)]), s = FakeScreen(pages(9))
        #expect(try await Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in }).run("Collect and put everything here").ok)
        #expect(s.done == [.fill("A\t1")])
        var t = state(); t.bundleID = "com.apple.Terminal"
        if case .deny = Risk.assess(.fill("rm\n"), on: t, origin: .planner, request: "") {} else { Issue.record("Terminal must deny") }
    }

    @Test func movesOnlyThePointer() {
        for (s, a) in [("Move the cursor", Aside.away), ("move the cursor to the right", .right), ("The cursor covers the text", .away), ("move aside", .away), ("Move the pointer up", .up)] {
            #expect(Instant.parse(s, apps: apps, isBrowser: false) == .aside(a), "\(s)")
        }
        for s in ["move the window to the right", "draw an arrow", "move the cursor next to the send button", "cursor"] {
            if case .aside = Instant.parse(s, apps: apps, isBrowser: false) { Issue.record("\(s)") }
        }
    }

    @Test func startsFromFirstWords() {
        #expect(Flow.opening("Write a letter to San", paused: false) == "Write a letter")
        #expect(Flow.opening("Find a good light laptop under", paused: false) == "Find a good light laptop")
        #expect(Flow.opening("Write a letter about", paused: true) == "Write a letter")
        #expect(Flow.opening("Delete this letter", paused: true) == nil)
        for s in ["Try to turn on Wi-Fi", "Turn on the VPN now", "Turn off the sound on the computer", "Press the button further"] { #expect(Flow.opening(s, paused: true) == nil, "\(s)") }
        #expect(Flow.opening("Send the letter to Alex now", paused: false) == nil)
        #expect(Flow.opening("What time is it in Tokyo", paused: true) == nil)
    }
}

@Suite struct ReadingTests {
    init() { Lang.now = .en }
    func page(_ u: String, _ n: Int = 300, app: String = "com.apple.Safari") -> ScreenState {
        var s = state([.init(id: 1, kind: .text, label: String(repeating: "a", count: n)), .init(id: 2, kind: .link, label: u)], app: app, url: u); s.appName = app == "com.apple.Safari" ? "Safari" : "Other"; return s
    }
    @Test func searchPageIsNotASource() {
        for u in ["https://www.google.com/search?q=x", "https://www.google.de/search?q=x", "https://duckduckgo.com/?q=x", "https://www.bing.com/search?q=x"] { #expect(Trail.isSearch(u), "\(u)") }
        for u in ["https://mail.google.com/mail/u/0/?q=x#search", "https://www.shop.example/search?q=x", "https://en.wikipedia.org/wiki/Boston"] { #expect(!Trail.isSearch(u), "\(u)") }
        var t = Trail(); t.add(page("https://www.google.com/search?q=x")); #expect(t.shallow)
        t.add(page("https://a.example/1", 20)); #expect(t.read.isEmpty)
        t.add(page("https://a.example/1")); t.add(page("https://a.example/1#x")); #expect(t.read == ["a.example/1"]); #expect(t.shallow)
        t.add(page("https://b.example/2")); #expect(!t.shallow)
    }

    @Test func refusesToFinishFromHeadlines() async throws {
        let u = { (s: String) in act("url", s) }
        let p = ShakyPlanner([say("", a: act("long", "x")), say("", a: u("https://www.google.com/search?q=x")), say("Here", done: true), say("", a: u("https://a.example/1")), say("", a: u("https://b.example/2")), say("Here", done: true), say("Here", done: true)])
        let s = FakeScreen([page("https://start.example/"), page("https://www.google.com/search?q=x"), page("https://a.example/1"), page("https://b.example/2")])
        var e = Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: ["com.apple.Safari"], now: { "" }, approve: { _ in false }, report: { _ in })
        e.caution = .vital
        let out = try await e.run("Find and compare everything about these things")
        #expect(out.message == "Here"); #expect(s.done.count == 3); #expect(p.prompts.contains { $0.contains("only looked at search results") })
    }

    @Test func comesBackToItsWindow() async throws {
        let p = ShakyPlanner([say("", a: act("long", "x")), say("", a: act("url", "https://a.example/1")), say("", a: act("scroll", "down")), say("Here", done: true)])
        let s = FakeScreen([page("https://start.example/"), page("https://a.example/1"), page("https://claude.ai/", app: "other.app"), page("https://a.example/1")])
        _ = try await Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: ["com.apple.Safari"], now: { "" }, approve: { _ in false }, report: { _ in }).run("Find and compare everything about these things")
        #expect(s.done.last == .openApp("Safari"))
    }
}
