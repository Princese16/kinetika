import Foundation
import Testing
@testable import KinetikaCore

@Suite struct SheetTests {
    init() { Lang.now = .en }
    /// A real case: the "Book.xlsx" tab was taken for a booking, and the app asked whether to buy.
    @Test func workbookIsNotAPurchase() async throws {
        var s = state([.init(id: 1, kind: .tab, label: "Book.xlsx"), .init(id: 2, kind: .tab, label: "Book 3.xlsx - Microsoft Excel Online"), .init(id: 3, kind: .tab, label: "Buy a Dell laptop – Shop"),
                       .init(id: 4, kind: .link, label: "Book.xlsx"), .init(id: 5, kind: .button, label: "Buy"), .init(id: 6, kind: .button, label: "Book now"), .init(id: 7, kind: .button, label: "Delete Book.xlsx")],
                      app: "com.apple.Safari", url: "https://www.shop.example/x")
        s.elements[6].inPage = true
        for (id, asks) in [(1, false), (2, false), (3, false), (4, false), (5, true), (6, true), (7, true)] {
            let log = Log()
            var e = engine(FakeScreen([s, state()]), FakePlanner([say("", done: true, a: act("click", id: id))]), log: log)
            e.caution = .vital
            _ = try await e.run("Go back to my table and continue")
            #expect(log.asked.isEmpty == !asks, "\(id)")
        }
    }
}

final class ReadingScreen: Screen, @unchecked Sendable {
    let base: FakeScreen; var read: [String] = []
    init(_ b: FakeScreen) { base = b }
    func snapshot() async throws -> ScreenState { try await base.snapshot() }
    func perform(_ a: Action, on s: ScreenState) async -> ActionResult { await base.perform(a, on: s) }
    func settle(after: Action) async {}
    func readThrough() async -> [String]? { let u = try! await snapshot().url; read.append(u); return ["Weight · 1.38 kg \(u)"] }
}

@Suite struct ReadAndWriteTests {
    init() { Lang.now = .en }
    func page(_ u: String) -> ScreenState { var s = state([.init(id: 1, kind: .text, label: String(repeating: "a", count: 300))], app: "com.apple.Safari", url: u); s.appName = "Safari"; return s }

    @Test func readsEveryPageToTheEnd() async throws {
        let u = { (s: String) in say("", a: act("url", s)) }
        let p = ShakyPlanner([say("", a: act("long", "x")), u("https://www.google.com/search?q=x"), u("https://a.example/1"), u("https://b.example/2"), say("Here", done: true), u("https://c.example/3"), say("Here", done: true), say("Here", done: true)])
        let s = ReadingScreen(FakeScreen([page("https://start.example/"), page("https://www.google.com/search?q=x"), page("https://a.example/1"), page("https://b.example/2"), page("https://c.example/3")]))
        var e = Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: ["com.apple.Safari"], now: { "" }, approve: { _ in false }, report: { _ in })
        e.caution = .vital
        #expect(try await e.run("Find and compare everything about these things").message == "Here")
        // The search page and the start page are not read, the others once each.
        #expect(s.read == ["https://a.example/1", "https://b.example/2", "https://c.example/3"])
        #expect(p.prompts.contains { $0.contains("page \"Weight · 1.38 kg https://a.example/1\"") })
        #expect(p.prompts.contains { $0.contains("2 page(s) read to the end") })
    }

    /// The page of a video is never scrolled to its end: its text is read in the background.
    @Test(arguments: ["Read the transcript of this video and describe it", "Summarize this video", "What is this video about?", "Summary"])
    func videoPageIsNeverScrolledThrough(_ q: String) async throws {
        let v = "https://www.youtube.com/watch?v=-g2z2gm1_2s"
        let p = ShakyPlanner([say("", a: act("moment", "read")), say("Here", done: true)]), s = ReadingScreen(FakeScreen([page(v)]))
        var e = Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: ["com.apple.Safari"], now: { "" }, approve: { _ in false }, report: { _ in })
        e.moments = { _ in MomentResult(ok: true, "in=\(v)", text: "0:00 hello") }
        e.caution = .vital
        #expect(try await e.run(q).message == "Here")
        #expect(s.read.isEmpty)
        #expect(p.prompts.contains { $0.contains("0:00 hello") })
    }
    /// Without the model asking, a page is not scrolled, and a video page not even then.
    @Test func onlyTheModelStartsReading() async throws {
        func go(_ url: String, _ r: [String]) async throws -> (ReadingScreen, ShakyPlanner) {
            let p = ShakyPlanner(r), s = ReadingScreen(FakeScreen([page(url)]))
            var e = Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: ["com.apple.Safari"], now: { "" }, approve: { _ in false }, report: { _ in })
            e.caution = .vital
            _ = try await e.run("Read this article"); return (s, p)
        }
        #expect(try await go("https://a.example/1", [say("Here", done: true)]).0.read.isEmpty)
        let r = try await go("https://a.example/1", [say("", a: act("readpage")), say("Here", done: true)])
        #expect(r.0.read == ["https://a.example/1"] && r.1.prompts.last?.contains("page \"Weight · 1.38 kg") == true)
        // Also when it is sent together with done=true, the answer waits for the text.
        #expect(try await go("https://a.example/1", [say("", done: true, a: act("readpage")), say("Here", done: true)]).0.read.count == 1)
        let v = try await go("https://www.youtube.com/watch?v=-g2z2gm1_2s", [say("", a: act("readpage")), say("Here", done: true)])
        #expect(v.0.read.isEmpty && v.1.prompts.last?.contains("Use moment with read") == true)
        // The same page is not scrolled a second time.
        #expect(try await go("https://a.example/1", [say("", a: act("readpage")), say("", a: act("readpage")), say("Here", done: true)]).0.read.count == 1)
    }
    /// Nor are the video pages opened in a long job.
    @Test func videosInLongJobsAreNotScrolled() async throws {
        let u = { (s: String) in say("", a: act("url", s)) }, v = "https://www.youtube.com/watch?v=-g2z2gm1_2s"
        let p = ShakyPlanner([say("", a: act("long", "x")), u(v), u("https://a.example/1"), say("Here", done: true), say("Here", done: true)])
        let s = ReadingScreen(FakeScreen([page("https://start.example/"), page(v), page("https://a.example/1")]))
        var e = Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: ["com.apple.Safari"], now: { "" }, approve: { _ in false }, report: { _ in })
        e.caution = .vital
        _ = try await e.run("Find and compare everything about these things")
        #expect(!s.read.contains(v) && s.read.contains("https://a.example/1"))
    }

    /// When a clip is wanted, pages are not read to the end and nothing pushes for it; after a change of mind they are read.
    @Test func thingsAreFoundWithoutReading() async throws {
        let u = { (s: String) in say("", a: act("url", s)) }
        let pages = { [self] in [page("https://start.example/"), page("https://a.example/1"), page("https://b.example/2")] }
        let p = ShakyPlanner([say("", a: act("long", "Find a clip", id: 2)), u("https://a.example/1"), u("https://b.example/2"), say("Here", done: true), say("Here", done: true)])
        let s = ReadingScreen(FakeScreen(pages()))
        var e = Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: ["com.apple.Safari"], now: { "" }, approve: { _ in false }, report: { _ in })
        e.caution = .vital
        #expect(try await e.run("Find me a good clip for editing").message == "Here")
        #expect(s.read.isEmpty); #expect(!p.prompts.contains { $0.contains("only looked at search results") })

        let q = ShakyPlanner([say("", a: act("long", "x", id: 2)), u("https://a.example/1"), say("", a: act("long", "x")), u("https://b.example/2")] + (0..<6).map { _ in say("Here", done: true) })
        let z = ReadingScreen(FakeScreen(pages()))
        var e2 = Engine(screen: z, decider: nil, planner: q, apps: apps, browsers: ["com.apple.Safari"], now: { "" }, approve: { _ in false }, report: { _ in })
        e2.caution = .vital
        _ = try await e2.run("Find and compare everything about these things")
        #expect(z.read.contains("https://b.example/2"))
    }

    @Test func endlessPagesAreNotReadThrough() {
        var t = Trail(); _ = t.fresh(page("https://start.example/"))
        #expect(t.fresh(page("https://www.youtube.com/watch?v=1")) == nil && t.fresh(page("https://www.tiktok.com/@a")) == nil)
        #expect(t.fresh(page("https://netflix.com/a")) != nil && t.fresh(page("https://a.example/1")) != nil)
    }

    @Test func toolsAreNotScrolled() {
        for u in ["https://mail.google.com/mail/u/0/", "https://x-my.sharepoint.com/a", "https://excel.cloud.microsoft/", "https://docs.google.com/spreadsheets/d/1"] { #expect(Trail.isTool(page(u)), "\(u)") }
        #expect(!Trail.isTool(page("https://www.shop.example/a")))
    }

    /// A real case: it found the data, and after "write it into Excel" the notes must stay, and it must not finish without writing.
    @Test func writesWhatWasFoundEarlier() async throws {
        var n = Notes(about: "Find laptops"); n.add("Model | Price\nDell | 791"); let kept = n
        for long in [true, false] {
            let start = long ? [say("", a: act("long", "Write in"))] : []
            let p = ShakyPlanner(start + [say("Written in", done: true), say("", a: act("fill")), say("", done: true), say("", done: true)]), s = FakeScreen(pages(6))
            var e = Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in })
            e.notes = kept
            #expect(try await e.run("Write those laptops into Excel").ok)
            #expect(s.done == [.fill("Model\tPrice\nDell\t791")]); #expect(p.prompts.contains { $0.contains("nothing has been written there") })
        }
    }

    @Test func knowsWhatIsAsked() {
        for s in ["Write the laptops you found into Excel", "write it into a spreadsheet", "put everything into the sheet", "List those you found in Excel"] { #expect(Sheet.wanted(s) && Sheet.usesNotes(s), "\(s)") }
        #expect(Sheet.wanted("Find a Dell laptop and write the prices into Excel")); #expect(!Sheet.usesNotes("Find a Dell laptop and write the prices into Excel"))
        #expect(!Sheet.wanted("Open Excel")); #expect(!Sheet.wanted("Write a letter to Emma"))
        #expect(Sheet.holds("Model\tPrice\nDell 14\t791,99 €", "Model\tPrice\r\nDell 14\t791,99 €\r\n")); #expect(!Sheet.holds("Model\tPrice\nDell\t791", "Modelis")); #expect(!Sheet.holds("a\tb", ""))
    }

    @Test func oneNoDoesNotEndTheJob() async throws {
        let s = FakeScreen([mail]), log = Log()
        let p = FakePlanner([say("", a: act("long", "x")), say("", a: act("click", id: 4)), say("The remaining part is ready", done: true), say("The remaining part is ready", done: true)])
        #expect(try await engine(s, p, log: log).run("Handle all letters one by one and prepare the replies").message == "The remaining part is ready")
        #expect(log.asked.count == 1); #expect(s.done.isEmpty)
    }
}

@Suite struct CellTests {
    init() { Lang.now = .en }
    @Test func seesFilledCells() {
        #expect(Sheet.size("a\tb\tc\n1\t2\t3") == (2, 3)); #expect(!Sheet.hasData("\t\t\r\n\t\t")); #expect(Sheet.hasData("\t\r\nMano"))
    }
    @Test func enterInASheetIsNotSending() {
        let s = state([.init(id: 1, kind: .field, label: "Name Box", focused: true), .init(id: 2, kind: .text, label: "Buy a laptop")], app: "com.apple.Safari", url: "https://x-my.sharepoint.com/a")
        #expect(!Risk.stillAsks(.press(KeyChord("return")!), on: s))
        let c = state([.init(id: 1, kind: .field, label: "Comment", focused: true)], app: "com.apple.Safari", url: "https://x-my.sharepoint.com/a")
        #expect(!Risk.stillAsks(.press(KeyChord("return")!), on: c))
        let m = state([.init(id: 1, kind: .field, label: "Message", focused: true, multiline: true)], app: "com.apple.Safari", url: "https://web.example.com")
        #expect(!Risk.stillAsks(.press(KeyChord("return")!), on: m))
    }
    @Test func officeWordsAreNotPurchases() {
        let s = state(app: "com.apple.Numbers")
        #expect(!Risk.isVital(Risk.plainName("Format", on: s))); #expect(Risk.isVital(Risk.plainName("Delete Table", on: s)))
        #expect(Consent.phrase("Press: tab “Book.xlsx”") == "yes, confirm")
    }
}
