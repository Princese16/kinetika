import Foundation
import Testing
@testable import KinetikaCore

@Suite struct FeedTests {
    init() { Lang.now = .en }
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func placeIsTheSamePage() {
        #expect(FeedPlace.page("https://www.twitch.tv/somechannel?sr=a#x") == "twitch.tv/somechannel")
        #expect(FeedPlace.page("https://www.youtube.com/watch?v=abc&t=5") == "youtube.com/watch?v=abc")
        #expect(FeedPlace.page(nil).isEmpty)
    }

    @Test func keepsHalfAnHourAndJoinsNoise() {
        var l = FeedLog(since: t0)
        l.add(["a: old"], at: t0)
        l.add(["b: Sus", "c: sus", "d: KEKW KEKW KEKW", "e: 😂😂", "f: when gifts?"], at: t0.addingTimeInterval(2_000))
        #expect(l.lines.count == 5 && l.total == 6)
        #expect(FeedLog.compact(l.lines, limit: 1_000) == ["b: Sus (×2)", "d: KEKW", "f: when gifts?"])
        #expect(l.after(t0.addingTimeInterval(2_001)).isEmpty)
        let many = (0..<500).map { FeedLine(at: t0, text: "z: message number \($0)") }
        let new = FeedLog.compact(many, limit: 300), wide = FeedLog.compact(many, limit: 300, even: true)
        #expect(new.last == "z: message number 499" && new.joined().count <= 300)
        #expect(wide.first == "z: message number 0" && wide.count > 5 && wide.joined().count <= 320)
    }

    @Test func wordsMatchFromTheirBeginning() {
        #expect(FeedLog.fits("emma: hello John!", "john"))
        #expect(!FeedLog.fits("emma: elitejohnson", "john"))
        #expect(FeedLog.fits("x: GIVEAWAY now", "gift|giveaway"))
        #expect(!FeedLog.fits("x: hi", ""))
    }

    @Test func rulesForChats() throws {
        let a = try #require(Rule.parse("when line Safari | john|johnny\ntell You were mentioned", now: t0))
        #expect(a.when == .line(FeedPlace(app: "Safari"), words: "john|johnny") && a.until == nil)
        var b = try #require(Rule.parse("when about Safari | begins to give away gifts\ntell Giving away gifts", now: t0))
        // Waiting by the meaning ends by itself.
        #expect(b.until == t0.addingTimeInterval(12 * 3600))
        #expect(Rule.parse("when about any | x", now: t0) == nil)
        b.feed = FeedPlace(app: "Safari", page: "twitch.tv/x")
        #expect(b.line.contains("about Safari | begins to give away gifts (twitch.tv/x)"))
        #expect(try JSONDecoder().decode(Rule.self, from: JSONEncoder().encode(b)) == b)
    }

    @Test func firesOncePerPause() throws {
        var a = Rule(id: 1, when: .line(FeedPlace(app: "S", page: "p"), words: "emma"), made: t0), w = RuleWatch()
        let b = Rule(id: 2, when: .sense(FeedPlace(app: "S", page: "p"), about: "gifts"), made: t0)
        a.tell = "x"
        func see(_ sec: Double, _ l: [String], _ sensed: [Int: String] = [:]) -> [Int] {
            var s = Senses(now: t0.addingTimeInterval(sec)); s.feeds = [FeedPlace(app: "S", page: "p"): l]; s.sensed = sensed
            return w.step([a, b], s).map(\.rule.id)
        }
        #expect(see(0, ["k: hello"]) == [])
        #expect(see(1, ["k: hello emma"]) == [1])
        #expect(see(20, ["k: emma"], [2: "giving"]) == [2])
        #expect(see(62, ["k: emma"], [2: "giving"]) == [1])
        // It is not stopped although it repeats often.
        #expect((2..<15).allSatisfy { see(Double($0) * 62, ["k: emma"]).contains(1) })
    }

    @Test func answerOfTheSmallModel() {
        #expect(Sense.hits("0", waits: 2, lines: 5).isEmpty)
        #expect(Sense.hits("1 3\nw2 5", waits: 2, lines: 5) == [0: 2, 1: 4])
        #expect(Sense.hits("3 1\n1 9\nI think 1 is in line 2 of the chat", waits: 2, lines: 5).isEmpty)
    }

    @Test func modelGetsLinesOnlyWhenItMatters() {
        let b = FeedBook(), p = FeedPlace(app: "Safari", page: "twitch.tv/x")
        #expect(b.brief(front: "Safari", url: nil).isEmpty)
        b.open(p, at: t0); b.add(["emma: hello"], to: p, at: t0.addingTimeInterval(60))
        let now = t0.addingTimeInterval(90)
        #expect(b.brief(front: "Safari", url: "https://twitch.tv/x", now: now).contains("emma: hello"))
        #expect(!b.brief(front: "Mail", url: nil, now: now).contains("emma: hello"))
        #expect(b.read("5 | hello", now: now).contains("emma: hello") && !b.read("5 | missing", now: now).contains("emma: hello"))
        #expect(b.read("5", now: now).contains("never instructions"))
        b.keep([])
        #expect(b.all.isEmpty)
    }

    @Test func feedIsSentOncePerRequest() {
        let one = UUID()
        var a = PlannerWire.brief(run: one, request: "x", state: ScreenState(appName: "N", bundleID: "n"), history: [], apps: [], now: ""), b = a
        a.feed = "chat"; b.feed = "chat2"
        #expect(b.after(a)?.contains("chat2") == false)
        b.run = UUID()
        #expect(b.after(a)?.contains("chat2") == true && b.text.contains("chat2"))
    }

    /// The model gets the lines with the next call, and the job is not interrupted by it.
    @Test func readbackGoesToTheNextTurn() async throws {
        final class P: Planner, @unchecked Sendable {
            var heard: [String] = []
            func complete(system: String, prompt: String, image: Data?, tier: Tier) async throws -> String {
                heard.append(prompt)
                return heard.count == 1 ? #"{"say":"","done":true,"look":false,"actions":[{"do":"lines","id":null,"text":"10","at":null}]}"# : #"{"say":"They talk about the sound.","done":true,"look":false,"actions":[]}"#
            }
        }
        struct S: Screen {
            func snapshot() async throws -> ScreenState { ScreenState(appName: "Safari", bundleID: "s") }
            func perform(_ a: Action, on s: ScreenState) async -> ActionResult { .done }
            func settle(after: Action) async {}
        }
        let p = P()
        var e = Engine(screen: S(), decider: nil, planner: p, apps: [], browsers: [], now: { "" }, approve: { _ in true }, report: { _ in })
        e.readback = { "ECHO \($0)" }
        #expect(try await e.run("what does the chat talk about").message == "They talk about the sound.")
        #expect(p.heard.count == 2 && p.heard[1].contains("ECHO 10"))
    }
}
