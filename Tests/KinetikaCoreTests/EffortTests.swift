import Testing
@testable import KinetikaCore

@Suite struct EffortTests {
    init() { Lang.now = .en }
    @Test func neverLeavesTheRange() {
        for a in 0..<5 { for b in a..<5 { for set in EffortRange.levels { for t in [Tier.light, .fast, .strong, .deep, .most] {
            let e = EffortRange.levels.firstIndex(of: EffortRange(EffortRange.levels[a], EffortRange.levels[b]).effort(set, t))!
            #expect(e >= a && e <= b, "\(a)-\(b) \(set) \(t)")
        } } } }
    }
    @Test func changesWithTheWork() {
        let r = EffortRange("low", "max")
        #expect([Tier.light, .fast, .strong, .deep, .most].map { r.effort("medium", $0) } == ["low", "medium", "medium", "high", "max"])
        #expect([Tier.light, .fast, .deep, .most].map { EffortRange("low", "high").effort("low", $0) } == ["low", "low", "medium", "high"])
        #expect(EffortRange("medium", "medium").effort("low", .most) == "medium")
    }
    @Test func respectsTheModel() {
        #expect(EffortRange("low", "xhigh").effort("low", .most, allowed: ["low", "medium", "high", "max"]) == "high")
        #expect(EffortRange().effort("", .most) == "" && EffortRange().effort("low", .most, allowed: []) == "low")
    }
    @Test func limitsMoveTogether() {
        #expect(EffortRange("low", "medium").with(least: "xhigh") == EffortRange("xhigh", "xhigh"))
        #expect(EffortRange("high", "max").with(most: "low") == EffortRange("low", "low"))
        #expect(EffortRange("max", "low") == EffortRange("low", "max"))
    }
    /// Simple steps with less, and if the model asks, up to the very limit and then back.
    @Test func engineMovesUpAndDown() async throws {
        let hard = #"{"say":"","done":false,"hard":true,"actions":[]}"#, click = say("", a: act("click", id: 2))
        let p = ShakyPlanner([click, click, hard, hard, hard, click, click, say("", done: true)])
        var e = Engine(screen: FakeScreen(pages(12)), decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in })
        e.lighter = true; e.raises = true
        #expect(try await e.run("Do one small thing in this window").ok)
        #expect(p.tiers == [.fast, .light, .light, .strong, .deep, .most, .light, .light])
    }

    static func click(_ i: Int) -> String { say("", a: #"{"do":"click","id":\#(i),"text":null,"risky":false}"#) }
    static func hard() -> String { #"{"say":"","done":false,"hard":true,"actions":[]}"# }

    /// The difficult place is behind: the fast one works again; after a new failure the strong one comes back at once.
    @Test func fastModelReturnsAfterStrongOneSucceeds() async throws {
        let c = Self.click
        let s = FakeScreen([mail], results: [.failed("a"), .failed("b"), .done, .failed("c"), .done, .done])
        let p = FakePlanner([c(1), c(2), c(3), c(1), c(2), c(3), say("Done", done: true)])
        #expect(try await engine(s, p).run("Write to Alex").ok)
        #expect(p.tiers == [.fast, .fast, .strong, .fast, .strong, .fast, .fast])
    }

    /// While the strong one does not succeed either, it stays.
    @Test func strongModelStaysWhileItFails() async throws {
        let c = Self.click
        let s = FakeScreen([mail], results: [.failed("a"), .failed("b"), .failed("c"), .done, .done])
        let p = FakePlanner([c(1), c(2), c(3), c(1), c(2), say("Done", done: true)])
        #expect(try await engine(s, p).run("Write to Alex").ok)
        #expect(p.tiers == [.fast, .fast, .strong, .strong, .fast, .fast])
    }

    /// Scrolling alone does not mean that the difficult place is behind.
    @Test func scrollingIsNotSuccess() async throws {
        let c = Self.click, scroll = say("", a: #"{"do":"scroll","text":"down"}"#)
        let s = FakeScreen([mail], results: [.failed("a"), .failed("b"), .done, .done, .done])
        let p = FakePlanner([c(1), c(2), scroll, c(3), say("Done", done: true)])
        #expect(try await engine(s, p).run("Write to Alex").ok)
        #expect(p.tiers == [.fast, .fast, .strong, .strong, .fast])
    }

    /// If it is still too hard for the fast one, the models do not change forever: the third time the strong one stays.
    @Test func modelsDoNotSwapForever() async throws {
        let c = Self.click, h = Self.hard()
        let p = FakePlanner([h, c(1), h, c(2), h, c(3), c(1), c(2), say("Done", done: true)])
        #expect(try await engine(FakeScreen([mail]), p).run("Write to Alex").ok)
        #expect(p.tiers == [.fast, .strong, .fast, .strong, .fast, .strong, .strong, .strong, .strong])
    }

    /// The difficulties are still counted in total: it does not try without end.
    @Test func stillGivesUpInTheEnd() async throws {
        let c = Self.click
        let s = FakeScreen([mail], results: (0..<40).map { $0 % 2 == 0 ? .failed("x\($0)") : .done })
        let p = FakePlanner((0..<40).map { c($0 % 3 + 1) })
        #expect(try await !engine(s, p).run("Write to Alex").ok)
        #expect(s.done.count < 14)
    }
}
