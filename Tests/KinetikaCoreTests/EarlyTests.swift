import Foundation
import Testing
@testable import KinetikaCore

/// Writes the answer piece by piece and notes what was done on the screen before its end.
final class SlowPlanner: Planner, @unchecked Sendable {
    var parts: [[String]]; var asked: [String] = []; var tiers: [Tier] = []; var fails = false
    let screen: FakeScreen; var early: [Int] = []
    init(_ s: FakeScreen, _ p: [[String]]) { screen = s; parts = p }
    func complete(system: String, prompt: String, image: Data?, tier: Tier) async throws -> String { "" }
    func complete(system: String, prompt: String, image: Data?, tier: Tier, partial: @escaping @Sendable (String) -> Void) async throws -> String {
        asked.append(prompt); tiers.append(tier)
        let p = parts.count > 1 ? parts.removeFirst() : parts[0]
        for x in p.dropLast() { partial(x); try await Task.sleep(for: .milliseconds(120)) }
        early.append(screen.done.count)
        if fails { fails = false; throw PlannerError.unreadable("") }
        return p.last!
    }
}

@Suite struct EarlyTests {
    init() { Lang.now = .en }
    let head = #"{"say":"","done":true,"hard":false,"look":false,"actions":["#
    let a = #"{"do":"type","id":2,"text":"Emma {and} \"]}\" John"}"#, b = #"{"do":"type","id":3,"text":"Hello"}"#, send = #"{"do":"click","id":4,"text":null,"risky":true}"#
    let ab: [Action] = [.type(2, "Emma {and} \"]}\" John"), .type(3, "Hello")]
    func eng(_ s: FakeScreen, _ p: SlowPlanner, yes: Bool = false, log: Log = Log()) -> Engine {
        Engine(screen: s, decider: nil, planner: p, apps: [], approve: { log.asked.append($0); return yes }, report: { _ in })
    }

    @Test func actionsMayComeFirst() throws {
        // The new order: actions first, empty fields left out.
        let raw = #"{"actions":[{"do":"click","id":5},{"do":"type","id":2,"text":"Hello"}],"title":"Letter","done":true}"#
        #expect(PlannerWire.partial(#"{"actions":[{"do":"click","id":5}"#)?.actions.map(\.action) == [.click(5)])
        #expect(PlannerWire.partial(#"{"actions":[{"do":"click","id":5"#) == nil)
        #expect(PlannerWire.partial(#"{"look":true,"actions":[{"do":"click","id":5}"#) == nil)
        let r = try PlannerWire.parse(raw)
        // The kind of the element instead of "click" means the same; with text it is not clear what was meant.
        #expect(try PlannerWire.parse(#"{"actions":[{"do":"row","id":2}],"done":true}"#).actions.map(\.action) == [.click(2)])
        #expect(PlannerWire.action(["do": "row", "id": 2, "text": "Hello"]) == nil && PlannerWire.action(["do": "row"]) == nil)
        #expect(r.done && !r.hard && !r.look && r.say.isEmpty && r.title == "Letter" && PlannerWire.partial(raw)?.actions == r.actions)
        // A whole answer without "done" will not do.
        #expect(throws: PlannerError.self) { try PlannerWire.parse(#"{"actions":[{"do":"click","id":5}]}"#) }
    }

    @Test func readsOnlyFinishedActions() {
        let whole = head + a + "," + b + "]}"
        #expect(PlannerWire.partial(head) == nil)
        for n in 0...whole.count {
            let got = PlannerWire.partial(String(whole.prefix(n)))?.actions.map(\.action) ?? []
            #expect(got == Array(ab.prefix(got.count)))
            if n < head.count + a.count { #expect(got.isEmpty) }
        }
        #expect(PlannerWire.partial(whole)?.actions.count == 2)
        #expect(PlannerWire.partial(#"{"say":"","done":false,"hard":true,"look":false,"actions":["# + a) == nil)
        #expect(PlannerWire.partial(head + #"{"do":"nonsense"},"# + a) == nil)
    }
    @Test func startsBeforeTheAnswerEnds() async throws {
        let s = FakeScreen([mail]), p = SlowPlanner(s, [[head + a, head + a + "," + b, head + a + "," + b + "]}"]])
        #expect(try await eng(s, p).run("neatly fill in everything that is needed").ok)
        #expect(p.early == [2]); #expect(s.done == ab); #expect(p.asked.count == 1)
    }
    @Test func sendingWaitsForTheWholeAnswerAndAsks() async throws {
        let s = FakeScreen([mail]), log = Log(), p = SlowPlanner(s, [[head + a, head + a + "," + send, head + a + "," + send + "]}"]])
        _ = try await eng(s, p, log: log).run("neatly fill in everything that is needed")
        #expect(p.early == [1]); #expect(s.done == [ab[0]]); #expect(log.asked.count == 1)
    }
    @Test func anotherAnswerNeverRunsTwice() async throws {
        let s = FakeScreen([mail]), p = SlowPlanner(s, [[head + a, head + b, head + b + "]}"], [say("Done", done: true)]])
        #expect(try await eng(s, p).run("neatly fill in everything that is needed").ok)
        #expect(s.done == [ab[0]]); #expect(p.asked.count == 2); #expect(p.asked[1].contains("→ ok"))
    }
    @Test func aFailedStepStopsTheRest() async throws {
        let s = FakeScreen([mail], results: [.failed("missing")]), p = SlowPlanner(s, [[head + a, head + a + "," + b, head + a + "," + b + "]}"], [say("Done", done: true)]])
        _ = try await eng(s, p).run("neatly fill in everything that is needed")
        #expect(s.done == [ab[0]]); #expect(p.asked.last!.contains("failed: missing"))
    }
    @Test func aBrokenAnswerKeepsWhatWasDone() async throws {
        let s = FakeScreen([mail]), p = SlowPlanner(s, [[head + a, ""], [say("Done", done: true)]])
        p.fails = true
        #expect(try await eng(s, p).run("neatly fill in everything that is needed").ok)
        #expect(s.done == [ab[0]]); #expect(p.asked.count == 2)
    }
    final class Moving: Screen, @unchecked Sendable {
        var now = mail; var done: [Action] = []
        func snapshot() async throws -> ScreenState { now }
        func peek() async -> ScreenState? { now }
        func perform(_ a: Action, on: ScreenState) async -> ActionResult { done.append(a); return .done }
        func settle(after: Action) async {}
        func change() async -> Change? { now == mail ? Change.none : .big }
    }
    final class Late: Planner, @unchecked Sendable {
        let s: Moving; var n = 0; init(_ s: Moving) { self.s = s }
        func complete(system: String, prompt: String, image: Data?, tier: Tier) async throws -> String {
            n += 1
            if n == 1 { s.now.bundleID = "other.app"; try await Task.sleep(for: .seconds(20)) }
            return say("Done", done: true)
        }
    }
    @Test func thinksAgainWhenTheScreenChanges() async throws {
        let s = Moving(), p = Late(s), t = Date()
        let e = Engine(screen: s, decider: nil, planner: p, apps: [], approve: { _ in true }, report: { _ in })
        #expect(try await e.run("neatly handle that matter in the form").ok)
        #expect(p.n == 2); #expect(Date().timeIntervalSince(t) < 5)
    }
    @Test func smallThingsAreNotAChangeOfScreen() {
        var x = mail; x.windowTitle = "(3) Inbox"; var y = mail; y.windowTitle = "(4) Inbox"
        #expect(!Early.moved(x, y))
        y.bundleID = "other"; #expect(Early.moved(x, y))
    }

    /// If something fails before the whole answer has come, the strong one comes too, and after the obstacle it gives way to the fast one.
    @Test func earlyFailuresAlsoCallTheStrongModel() async throws {
        func parts(_ i: Int) -> [String] {
            let head = #"{"say":"","done":false,"hard":false,"look":false,"actions":["# , a = #"{"do":"click","id":\#(i),"text":null,"risky":false}"#
            return [head + a + ",", head + a + "]}"]
        }
        let s = FakeScreen([mail], results: [.failed("a"), .failed("b"), .done, .done])
        let p = SlowPlanner(s, [parts(1), parts(2), parts(3), parts(1), [say("Done", done: true)]])
        let e = Engine(screen: s, decider: nil, planner: p, apps: [], approve: { _ in true }, report: { _ in })
        #expect(try await e.run("Write to Alex").ok)
        #expect(p.tiers == [.fast, .fast, .strong, .fast, .fast], "\(p.early) \(p.tiers)")
    }
}
