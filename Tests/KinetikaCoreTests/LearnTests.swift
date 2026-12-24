import CoreGraphics
import Foundation
import Testing
@testable import KinetikaCore

/// An invented list that behaves like real apps: it is late, moves further than asked and shows only the visible lines.
final class FakeList {
    let names: [String], row: CGFloat, height: CGFloat
    var y: CGFloat = 0, gain: CGFloat = 1, late = 0, sticky = false, seen: Set<String> = [], steps = 0
    private var waiting: [(CGFloat, Int)] = []
    init(_ n: Int, row: CGFloat = 34, height: CGFloat = 658) { names = (0..<n).map { "channel \($0)" }; self.row = row; self.height = height }
    var bottom: CGFloat { max(0, CGFloat(names.count) * row - height) }
    func scroll(_ by: CGFloat) { steps += 1; if late > 0 { late -= 1; waiting.append((by, 2)) } else { y = min(max(0, y + by * gain), bottom) } }
    func rows() -> [Row] {
        waiting = waiting.compactMap { by, n in if n > 1 { return (by, n - 1) }; y = min(max(0, y + by * gain), bottom); return nil }
        var out = sticky ? [Row("Server", top: 0, bottom: 20), Row("Search", top: 0, bottom: 20)] : []
        for (i, n) in names.enumerated() { let t = CGFloat(i) * row - y; if t + row / 2 > 4, t + row / 2 < height - 4 { out.append(Row(n, top: t, bottom: t + row)) } }
        return out
    }
    func walk() async -> (all: [String], whole: Bool) {
        var way = Stepper(height: height), here = rows(), all = here.map(\.name), gaps = 0
        for _ in 0..<200 {
            let r = await way.go(from: here, scroll: { by, _ in self.scroll(by); return true }, calm: {}, rows: { self.rows() })
            switch r {
            case .moved(let n): here = n
            case .gap(let n): here = n; gaps += 1
            case .end(let n): Rows.join(&all, n.map(\.name)); return (all, gaps == 0)
            case .stopped: return (all, false)
            }
            Rows.join(&all, here.map(\.name))
        }
        return (all, false)
    }
}

@Suite struct ScrollTests {
    init() { Lang.now = .en }
    @Test func nothingIsSkipped() async {
        for (gain, late, sticky) in [(1.0, 0, false), (1, 0, true), (2.6, 0, false), (4, 0, true), (0.4, 0, false), (1, 1, false), (1.7, 2, true)] {
            let l = FakeList(180); l.gain = gain; l.late = late; l.sticky = sticky
            let r = await l.walk(), got = r.all.filter { $0.hasPrefix("channel") }
            #expect(got == l.names && r.whole, "speed \(gain), delay \(late): \(got.count) of 180")
            #expect(l.steps < (gain < 1 ? 60 : 45), "steps \(l.steps)")
        }
    }
    @Test func shortAndPlainLists() async {
        let l = FakeList(5), r = await l.walk()
        #expect(r.all.count == 5 && r.whole && l.steps <= 2)
        #expect(Rows.shift([Row("a", top: 0, bottom: 9), Row("b", top: 9, bottom: 18)], [Row("c", top: 0, bottom: 9), Row("d", top: 9, bottom: 18)]) == .gap)
        #expect(Rows.shift([Row("a", top: 0, bottom: 9), Row("a", top: 9, bottom: 18)], [Row("a", top: 3, bottom: 9)]) == .unknown)
    }
    @Test func modelGetsTheWholeList() async throws {
        final class S: Screen, @unchecked Sendable {
            func snapshot() async throws -> ScreenState { mail }
            func perform(_ a: Action, on: ScreenState) async -> ActionResult { .done }
            func settle(after: Action) async {}
            func gatheredItems() async -> Gathered? { Gathered(area: .zero, items: ["General (voice channel)", "Tester Vc1 (voice channel), Emma"], whole: true) }
        }
        let p = FakePlanner([say("", a: #"{"do":"scroll","id":1,"text":"all"}"#), say("Emma is in Tester Vc1.", done: true)])
        let e = Engine(screen: S(), decider: nil, planner: p, apps: [], browsers: [], now: { "" }, approve: { _ in true }, report: { _ in })
        #expect(try await e.run("Find a voice channel with people").ok)
        #expect(p.prompts[1].contains("nothing skipped (2 items)") && p.prompts[1].contains("Tester Vc1 (voice channel), Emma"))
    }
}

@Suite struct LearnTests {
    init() { Lang.now = .en }
    let list = state([.init(id: 1, kind: .button, label: "Voice channels (category)"), .init(id: 2, kind: .link, label: "Tester Vc1 (voice channel), Emma"), .init(id: 3, kind: .field, label: "Search"), .init(id: 4, kind: .button, label: "Send")])

    @Test func wanderingIsNotRemembered() {
        var r = Route()
        let q = "find Tester Vc1 in Discord"
        r.did(.openApp("Safari"), on: list, request: q, seen: true)
        r.failed()
        r.did(.openApp("Discord"), on: list, request: q, seen: true)
        r.did(.click(1), on: list, request: q, seen: false)
        r.did(.scroll(.down, pages: 0.8), on: list, request: q, seen: true)
        r.did(.mark(Mark(.circle, id: 2)), on: list, request: q, seen: true)
        #expect(!r.open && r.steps == [.open("Discord"), .find("Tester Vc1 (voice channel)"), .mark(shape: "circle", kind: "link", name: "Tester Vc1 (voice channel)")])
        // The text of a message is not written from memory: the way ends at the field.
        r = Route()
        r.did(.openApp("Discord"), on: mail, request: "write to Emma hello", seen: true)
        r.did(.type(3, "hello"), on: mail, request: "write to Emma hello", seen: true)
        r.did(.press(KeyChord("return")!), on: mail, request: "write to Emma hello", seen: true)
        #expect(r.open && r.steps == [.open("Discord")])
        // A search with the same words is repeated with Enter.
        r = Route()
        r.did(.type(3, "Tester"), on: list, request: q, seen: true)
        r.did(.press(KeyChord("return")!), on: list, request: q, seen: true)
        #expect(r.steps.count == 2 && !r.open)
    }
    @Test func knowsTheSameRequestInOtherWords() {
        var h = Habits()
        h.learn("Open Discord and find Tester Vc1", [.open("Discord"), .find("Tester Vc1")])
        for s in ["open Discord for me, find tester vc1", "Please open Discord, then find Tester Vc1!"] { #expect(h.find(s) != nil, "\(s)") }
        for s in ["Open Discord and find Tester Vc2", "Close Discord and find Tester Vc1", "find Tester Vc1"] { #expect(h.find(s) == nil, "\(s)") }
        // What depends on the circumstances is only opened, and then the model looks.
        h.learn("find in Discord the channel with people", [.open("Discord"), .click(kind: "link", name: "VC 1")])
        #expect(h.find("find in discord the channel with people")?.steps == [.open("Discord")])
        #expect(h.find("find in discord the channel with people")?.asks == true)
        h.learn("delete all letters", [.open("Mail")]); #expect(h.find("delete all letters") == nil)
        // Jobs learned earlier stay.
        let old = #"{"all":[{"key":"show the weather in boston","steps":[{"url":{"_0":"https://a.example"}}],"place":"","at":0}]}"#
        #expect((try? JSONDecoder().decode(Habits.self, from: Data(old.utf8)))?.find("show the weather in boston") != nil)
    }
    @Test func silenceIsConsent() {
        for s in ["Wrong", "that is wrong", "not there", "it's not that channel", "incorrect, it should be another", "That's wrong"] { #expect(Habit.scolds(s), "\(s)") }
        for s in ["fine", "not bad", "open Discord", "write that everything went another way and ended well because we all came home yesterday", "not now"] { #expect(!Habit.scolds(s), "\(s)") }
    }
    @Test func learnedNavigationLeavesTheAnswerToTheModel() async throws {
        final class Box: @unchecked Sendable { var habits = Habits() }
        let box = Box(), page = state([.init(id: 1, kind: .link, label: "Weather")]), after = state([.init(id: 1, kind: .text, label: "Boston 3 degrees")])
        let p = FakePlanner([say("", a: #"{"do":"click","id":1}"#), say("It is 3 degrees in Boston, no rain, a light wind.", done: true)])
        func run(_ s: FakeScreen) async throws -> Outcome {
            var e = Engine(screen: s, decider: nil, planner: p, apps: [], browsers: [], now: { "" }, approve: { _ in true }, report: { _ in })
            e.recall = { box.habits.find($0) }
            e.learned = { r, h in if let h { box.habits.learn(r, h.steps, place: h.place, asks: h.asks == true) } else { box.habits.forget(r) } }
            return try await e.run("Tell me the weather in Boston")
        }
        #expect(try await run(FakeScreen([page, after])).ok)
        #expect(box.habits.all.first?.asks == true)
        let n = p.prompts.count, s = FakeScreen([page, after])
        let out = try await run(s)
        // One call instead of two, and the answer is fresh.
        #expect(out.message.contains("degrees") && p.prompts.count == n + 1 && s.done == [.click(1)])
    }
}
