import CoreGraphics
import Testing
@testable import KinetikaCore

@Suite struct AmountTests {
    init() { Lang.now = .en }
    func pages(_ s: String) -> Double? {
        guard case .action(.scroll(let d, let p, _))? = Instant.parse(s, apps: ["Safari"], isBrowser: true) else { return nil }
        return d == .up ? -p : p
    }
    @Test func hearsHowMuch() {
        for (s, p) in [("Scroll down a little", 0.18), ("scroll a bit", 0.18), ("Scroll the page up a little", -0.18), ("scroll down a tiny bit", 0.07), ("scroll half a screen down", 0.5),
                       ("scroll down a bit", 0.18), ("scroll up a little", -0.18), ("scroll down", 0.75), ("scroll down 20 percent", 0.2), ("scroll two screens down", 2), ("can you scroll a bit lower", 0.18)] { #expect(pages(s) == p, "\(s): \(pages(s) ?? 0)") }
        // There is a goal here, so the model decides by what it sees.
        for s in ["scroll a little so that the thumbnail and the title are visible", "scroll to the comments", "scroll down and open the first one", "too far", "a bit more"] { #expect(pages(s) == nil, "\(s)") }
    }
    @Test func correctsTheLastScroll() {
        #expect(Amount.followUp("Too far", last: 0.75) == -0.375)
        #expect(Amount.followUp("a little too far", last: 0.4) == -0.1)
        #expect(Amount.followUp("more", last: -0.2) == -0.2)
        #expect(Amount.followUp("a bit more", last: 0.75) == 0.18)
        #expect(Amount.followUp("higher", last: 0.2) == -0.2)
        #expect(Amount.followUp("put it back", last: 0.2) == -0.2 && Amount.followUp("go back", last: 0.2) == nil)
        #expect(Amount.followUp("too much", last: 0.2) == -0.1)
        #expect(Amount.followUp("not enough", last: 0.2).map { abs($0 - 0.14) < 0.001 } == true)
        for s in ["now open Safari", "fine", "no", "write to Emma"] { #expect(Amount.followUp(s, last: 0.3) == nil, "\(s)") }
        for p in [0.18, -0.07, 1.5] { #expect(pages(Amount.phrase(p)).map { abs($0 - p) < 0.006 } == true) }
    }
    @Test func modelChoosesTheDistance() throws {
        func a(_ j: String) throws -> Action? { try PlannerWire.parse(#"{"say":"","done":true,"actions":["# + j + "]}").actions.first?.action }
        #expect(try a(#"{"do":"scroll","id":null,"text":"down 0.12"}"#) == .scroll(.down, pages: 0.12))
        #expect(try a(#"{"do":"scroll","id":4,"text":"up 25%"}"#) == .scroll(.up, pages: 0.25, near: 4))
        #expect(try a(#"{"do":"scroll","id":null,"text":"down"}"#) == .scroll(.down, pages: 0.75))
        #expect(try a(#"{"do":"fit","id":3,"at":[4,7],"text":"Title|Author"}"#) == .fit([3, 4, 7], ["Title", "Author"]))
    }
    @Test func movesOnlyAsMuchAsNeeded() {
        let area = CGRect(x: 0, y: 100, width: 800, height: 700)
        #expect(Amount.fit(CGRect(x: 0, y: 300, width: 300, height: 260), in: area) == 0)
        #expect(Amount.fit(CGRect(x: 0, y: 650, width: 300, height: 260), in: area) == 130)
        #expect(Amount.fit(CGRect(x: 0, y: 40, width: 300, height: 260), in: area) == -144)
        #expect(Amount.fit(CGRect(x: 0, y: 200, width: 300, height: 900), in: area) == 100)
    }
    @Test func measuresAndCorrects() async {
        // The app scrolls differently from what was asked, is late, or the page ends.
        for (gain, late, want, room) in [(1.0, 0, 120.0, 9000.0), (3, 0, 120, 9000), (0.3, 0, -200, 9000), (1, 1, 60, 9000), (6, 0, 25, 9000), (1, 0, 300, 90)] {
            var y = 5000.0, held = 0.0, late = late, seen = 5000.0
            let end = 5000 + room
            let got = await Amount.go(want, scroll: { by, _ in if late > 0 { late -= 1; held = by * gain } else { y = min(end, y + by * gain + held); held = 0 }; return true }, moved: { defer { seen = y }; return y - seen })
            #expect(abs(y - 5000 - min(want, room)) <= max(5, abs(want) * 0.05) + 1, "speed \(gain): \(y - 5000) instead of \(want)")
            #expect(got.map { abs($0 - (y - 5000)) < 0.01 } == true)
        }
    }
    @Test func smallMoveIsNotTheEnd() async throws {
        final class S: Screen, @unchecked Sendable {
            func snapshot() async throws -> ScreenState { mail }
            func perform(_ a: Action, on: ScreenState) async -> ActionResult { .done }
            func settle(after: Action) async {}
            func scrolled() async -> Scrolled? { Scrolled(pages: 0.1) }
        }
        let nudge = #"{"do":"scroll","id":null,"text":"down 0.1"}"#, p = FakePlanner([say("", a: nudge), say("", a: nudge), say("", a: nudge), say("", a: nudge), say("", done: true)])
        let e = Engine(screen: S(), decider: nil, planner: p, apps: [], browsers: [], now: { "" }, approve: { _ in true }, report: { _ in })
        #expect(try await e.run("Scroll so that the picture is visible").ok)
        #expect(p.prompts.count == 5 && p.prompts[1].contains("moved down by 0.10") && !p.prompts.joined().contains("moved nothing"))
        var s = mail; s.elements[0].cut = "cut-bottom"
        #expect(PlannerWire.line(s.elements[0]).hasSuffix("cut-bottom"))
    }
}
