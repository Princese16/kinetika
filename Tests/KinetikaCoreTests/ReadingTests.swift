import Foundation
import Testing
@testable import KinetikaCore

@Suite struct TabTests {
    init() { Lang.now = .en }
    @Test func spoken() {
        let c: [(String, TabPick)] = [("Close the last 15 pages in the browser", .last(15)), ("close the last fifteen tabs", .last(15)), ("Close the last twenty three pages", .last(23)),
                                      ("close the first two tabs", .first(2)), ("close the last tab", .last(1)), ("close all other tabs", .others), ("Close the last 3 tabs", .last(3)), ("close my last 5 tabs", .last(5))]
        for (s, w) in c { #expect(inst(s, browser: true) == .action(.closeTabs(w)), "\(s)") }
        // Unclear, or something else is asked for: the model decides.
        for s in ["close the last tabs", "close the last 3 tabs about computers", "close the last 15 letters", "close 3 tabs"] {
            if case .action(.closeTabs)? = inst(s, browser: true) { Issue.record("\(s)") }
        }
        if case .action(.closeTabs)? = inst("close the last 15 pages") { Issue.record("not a browser") }
        #expect(inst("close the tab", browser: true) == .action(.press(KeyChord("cmd+w")!)))
    }
    @Test func fromModel() throws {
        #expect(try PlannerWire.parse(say("", a: act("tabs", "last 15"))).actions.first?.action == .closeTabs(.last(15)))
        #expect(try PlannerWire.parse(say("", a: act("tabs", "others"))).actions.first?.action == .closeTabs(.others))
        #expect(try PlannerWire.parse(#"{"say":"","done":true,"hard":false,"actions":[{"do":"tabs","id":null,"text":null,"at":[4,7,9],"risky":false}]}"#).actions.first?.action == .closeTabs(.ids([4, 7, 9])))
        #expect(TabPick("last 0") == nil && TabPick("everything") == nil)
        #expect(!Risk.stillAsks(.closeTabs(.last(3)), on: state()))
    }
    /// As on a user's screen: several ⌘W in one answer are not "repeating without a result".
    @Test func manyPressesInOneReply() async throws {
        let w = act("press", "cmd+w"), s = FakeScreen(pages(9))
        let p = ShakyPlanner([say("", a: [w, w, w, w, w].joined(separator: ",")), say("", done: true)])
        let o = try await Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in true }, report: { _ in }).run("Do one small thing in this window")
        #expect(o.ok); #expect(s.done.count == 5)
    }
}

@Suite struct ReaderTests {
    init() { Lang.now = .en }
    @Test func opensHiddenText() {
        for s in ["Read more", "Show more", "If you want to read more, press here", "More", "Expand", "See more", "Show full description", "Full product description", "View all specifications", "Show more details", "View more", "See all specifications", "Show more reviews", "See all features"] { #expect(Reader.expands(s), "\(s)") }
        for s in ["Show all products", "More offers", "All categories", "Buy", "Add to basket", "Read less", "Show less", "More news", "Show all photos", "Subscribe and read more", "Cookie settings: show more", "Specifications", "Contact"] { #expect(!Reader.expands(s), "\(s)") }
        for s in ["Specifications", "Description", "Technical details", "Reviews (12)"] { #expect(Reader.expands(s, closed: true), "\(s)") }
        for s in ["Account", "Categories", "Basket", "Cookie details", "Leave a review", "Write a review", "Add a review"] { #expect(!Reader.expands(s, closed: true), "\(s)") }
    }
    @Test func stopsAtOtherOffers() {
        let body = (1...12).map { "Paragraph number \($0) of the description, which tells about the computer itself." }
        #expect(Reader.end(body + ["Similar products", "Another computer 500 €"]) == 12)
        // The properties come after the offers: read on.
        #expect(Reader.end(body + ["Customers also bought", "Mouse 20 €", "Technical specifications", "Weight 1.3 kg", "You may also like", "Another"]) == 16)
        #expect(Reader.end(["Newsletter", "Menu"] + body) == nil)
        #expect(Reader.end(body) == nil)
    }
    @Test func knowsWhenAskedToRead() {
        for s in ["Read this article and tell me the main point", "Summarize this page", "What is this about?"] { #expect(Reader.wanted(s) && Reader.here(s), "\(s)") }
        #expect(Reader.wanted("Read the news from the bbc website") && !Reader.here("Read the news from the bbc website"))
        for s in ["Open Gmail", "Write to Emma that I am reading a book", "Close the page"] { #expect(!Reader.wanted(s), "\(s)") }
    }
    /// After a button is pressed on a page that was read, the new text reaches the model.
    @Test func revealedTextIsAdded() {
        var t = Trail(), a = state([], url: "https://shop.example/a"), e = ScreenElement(id: 1, kind: .text, label: "The battery lasts 18 h")
        t.finished("shop.example/a", ["Lenovo 749 €"])
        e.inPage = true; a.elements = [e, .init(id: 2, kind: .text, label: "Lenovo 749 €")]
        t.reveal(["belowWeight 1.3 kg", "aboveLenovo 749 €"], a)
        #expect(t.text(a) == ["Lenovo 749 €", "The battery lasts 18 h", "Weight 1.3 kg"])
    }
}
