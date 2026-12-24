import Foundation
import Testing
@testable import KinetikaCore

final class Inbox: @unchecked Sendable { var parts: [[String]]; init(_ p: [[String]]) { parts = p }; func next() -> [String] { parts.isEmpty ? [] : parts.removeFirst() } }

@Suite struct AgendaTests {
    init() { Lang.now = .en }
    /// The user speaks for several minutes while the work is already going on: no word is lost and the parts that are not done are reminded of.
    @Test func fiveMinutesOfTalking() async throws {
        let talk = (0..<40).map { "and also do the thing number \($0), it is very important to me, because yesterday I talked about it with a colleague \($0)" }
        let box = Inbox([[]] + talk.map { [$0] })
        var r: [String?] = []
        for _ in 0..<41 { r.append(say("", a: act("click", id: 2))) }
        r += [say("", a: act("todo", #"[x] first\n[ ] thing number 7"#) + "," + act("click", id: 2)), say("Done", done: true), say("", a: act("todo", #"[x] first\n[x] thing number 7"#) + "," + act("click", id: 2)), say("Done", done: true), say("Done", done: true)]
        let p = ShakyPlanner(r), s = FakeScreen(pages(80))
        var e = Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in })
        e.inbox = { box.next() }
        let out = try await e.run("Open me such a page and begin tidying")
        #expect(out.message == "Done"); #expect(s.done.count == 43)
        let last = p.prompts.last ?? ""
        for i in 0..<40 { #expect(last.contains("number \(i),"), "\(i)") }
        #expect(p.prompts.contains { $0.contains("not marked done") && $0.contains("thing number 7") }); #expect(last.contains("Your checklist"))
    }

    @Test func changeOfMindKeepsTheRest() async throws {
        let box = Inbox([[], ["find the weather in Boston"], ["then write Emma a letter"], ["then find the tickets"], ["no, better the weather in Chicago"]])
        let p = ShakyPlanner((0..<5).map { _ in say("", a: act("click", id: 2)) } + [say("Done", done: true)])
        var e = Engine(screen: FakeScreen(pages(20)), decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in })
        e.inbox = { box.next() }
        _ = try await e.run("Open my page and begin tidying")
        #expect(p.prompts.contains { $0.contains("everything else they asked for stays") }); #expect(!p.prompts.contains { $0.contains("drop the old request") })
    }

    @Test func smallRequestStaysSmall() {
        var a = Agenda("Open Gmail"); a.add("and write to Emma"); #expect(!a.isBig); #expect(a.full == "Open Gmail / and write to Emma")
        var b = Agenda(String(repeating: "x", count: 9_000)); b.add(String(repeating: "y", count: 4_000)); b.add(String(repeating: "z", count: 4_000)); #expect(b.full.count <= Agenda.room + 5); #expect(b.full.hasSuffix("zzz"))
    }

    @Test func stopIsNotSearch() {
        for s in ["Stop", "stopp", "Stop stop", "stop it"] { #expect(Instant.soundsLikeStop(s), "\(s)") }
        for s in ["Shop for tickets", "store", "and also"] { #expect(!Instant.soundsLikeStop(s), "\(s)") }
    }

    @Test func breathCutsLongSpeech() {
        var g = Segmenter(), out: Int?
        for i in 0..<100 where out == nil { if let x = g.feed([0], probability: i == 70 ? 0.1 : 0.9) { out = x.count } }
        #expect(out == 70 || out == 71)
    }
}
