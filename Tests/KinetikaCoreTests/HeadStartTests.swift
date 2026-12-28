import Foundation
import Testing
@testable import KinetikaCore

/// Notes what was asked and when, and answers after a short pause.
final class CountingPlanner: Planner, @unchecked Sendable {
    private let lock = NSLock()
    private var _asked: [Brief] = [], _dropped: [UUID] = [], _stopped = 0, answers: [String]
    let wait: Int
    var asked: [Brief] { lock.withLock { _asked } }
    var dropped: [UUID] { lock.withLock { _dropped } }
    var stopped: Int { lock.withLock { _stopped } }
    init(_ a: [String], wait: Int = 200) { answers = a; self.wait = wait }
    func complete(system: String, prompt: String, image: Data?, tier: Tier) async throws -> String { "" }
    func follow(system: String, brief: Brief, image: Data?, tier: Tier, partial: @escaping @Sendable (String) -> Void) async throws -> String {
        let a = lock.withLock { () -> String in _asked.append(brief); return answers.count > 1 ? answers.removeFirst() : answers[0] }
        do { try await Task.sleep(for: .milliseconds(wait)) } catch { lock.withLock { _stopped += 1 }; throw error }
        partial(a)
        return a
    }
    func drop(_ run: UUID) async { lock.withLock { _dropped.append(run) } }
}

@Suite struct HeadStartTests {
    init() { Lang.now = .en }
    let click = #"{"actions":[{"do":"click","id":4}],"done":true}"#
    func eng(_ s: FakeScreen, _ p: (any Planner)?) -> Engine { Engine(screen: s, decider: nil, planner: p, apps: [], approve: { _ in true }, report: { _ in }) }
    let ask = "comfortably put together everything we need"

    @Test func theSameSentenceIsAskedOnce() async throws {
        let s = FakeScreen([mail]), p = CountingPlanner([#"{"actions":[{"do":"type","id":3,"text":"Hello"}],"done":true}"#])
        let h = HeadStart(eng(s, nil), request: ask, planner: p)
        try await Task.sleep(for: .milliseconds(80))
        // While the sentence is not finished, nothing is done on the screen.
        #expect(p.asked.count == 1 && s.done.isEmpty)
        let e = Eager(p, h)
        // The final text differs only in punctuation.
        #expect(try await eng(s, e).run("Comfortably, put together everything we need.").ok)
        await e.finish()
        #expect(p.asked.count == 1 && s.done == [.type(3, "Hello")] && p.dropped.isEmpty)
    }
    @Test func nothingIsDoneFromAGuessAlone() async throws {
        let s = FakeScreen([mail]), p = CountingPlanner([click], wait: 10)
        let h = HeadStart(eng(s, nil), request: ask, planner: p)
        try await Task.sleep(for: .milliseconds(150))
        #expect(p.asked.count == 1 && s.done.isEmpty)
        await h.drop()
        // It was answered but not needed: that conversation is forgotten.
        #expect(p.dropped == [p.asked[0].run] && s.done.isEmpty && !h.covers(ask))
    }
    @Test func aLongerSentenceStartsAnew() async throws {
        let s = FakeScreen([mail]), p = CountingPlanner([click, say("Okay", done: true)])
        let h = HeadStart(eng(s, nil), request: ask, planner: p)
        try await Task.sleep(for: .milliseconds(80))
        #expect(h.covers("Comfortably put together everything we need!") && !h.covers(ask + " but press nothing"))
        _ = try await eng(s, Eager(p, h)).run(ask + " but press nothing")
        #expect(p.asked.count == 2 && p.stopped == 1 && s.done.isEmpty)
        #expect(p.asked[1].request.contains("press nothing") && p.asked[1].run != p.asked[0].run)
    }
    @Test func aChangedScreenStartsAnew() async throws {
        let a = FakeScreen([mail]), p = CountingPlanner([click, say("Okay", done: true)])
        var other = mail; other.elements[0].label = "Something quite different"
        let h = HeadStart(eng(a, nil), request: ask, planner: p), b = FakeScreen([other])
        try await Task.sleep(for: .milliseconds(80))
        _ = try await eng(b, Eager(p, h)).run(ask)
        #expect(p.asked.count == 2 && b.done.isEmpty)
    }
    @Test func laterStepsStayInTheSameTalk() async throws {
        let s = FakeScreen([mail]), p = CountingPlanner([#"{"actions":[{"do":"type","id":3,"text":"Hello"}],"done":false}"#, say("Okay", done: true)], wait: 60)
        let h = HeadStart(eng(s, nil), request: ask, planner: p)
        try await Task.sleep(for: .milliseconds(20))
        _ = try await eng(s, Eager(p, h)).run(ask)
        #expect(p.asked.count == 2 && p.asked[0].run == p.asked[1].run && !p.asked[1].history.isEmpty)
    }
    @Test func aFailedGuessIsAskedAgain() async throws {
        final class Once: Planner, @unchecked Sendable {
            var n = 0
            func complete(system: String, prompt: String, image: Data?, tier: Tier) async throws -> String { n += 1; if n == 1 { throw PlannerError.unreadable("") }; return say("Okay", done: true) }
        }
        let s = FakeScreen([mail]), p = Once(), h = HeadStart(eng(s, nil), request: ask, planner: p)
        try await Task.sleep(for: .milliseconds(80))
        #expect(try await eng(s, Eager(p, h)).run(ask).ok && p.n == 2)
    }
    @Test func someThingsAreNotGuessed() async throws {
        let s = FakeScreen([mail])
        #expect(await eng(s, nil).firstQuestion(ask) != nil)
        // It needs thought, the mouse is showing something, a clear command, a password app.
        for q in ["what would you advise me to choose here", "press this button here", "scroll down"] { #expect(await eng(s, nil).firstQuestion(q) == nil, "\(q)") }
        var secret = mail; secret.bundleID = "com.apple.Passwords"
        #expect(await eng(FakeScreen([secret]), nil).firstQuestion(ask) == nil && s.done.isEmpty)
    }
    @Test func unfinishedSentences() {
        for s in ["write a letter about", "open the mail and", "find me,", ""] { #expect(Flow.hangs(s), "\(s)") }
        for s in ["find the cheapest flight to Rome", "how much does it cost"] { #expect(!Flow.hangs(s), "\(s)") }
    }
}

/// The end from the Mac, the beginning from Google.
@Suite struct JoinedHearingTests {
    init() { Lang.now = .en }
    @Test func theMacFinishesWhatGoogleHasNotSentYet() {
        #expect(Flow.joined(live: "What is written in this window", mac: "What is written in this window at the bottom?") == "What is written in this window at the bottom")
        #expect(Flow.joined(live: "Open the browser and find a good notebook", mac: "Open the browser and fine a good notebooks under 1000 euros.") == "Open the browser and find a good notebook under 1000 euros")
        // Everything has been heard already: the more accurate text of Google stays.
        #expect(Flow.joined(live: "Tell Thomas that tomorrow I'll be late", mac: "Tellthomas that tomorrow I'll be late") == "Tell Thomas that tomorrow I'll be late")
    }
    @Test func unclearPlacesAreLeftAlone() {
        #expect(Flow.joined(live: "Look at the second", mac: "Look at this unpleasant.") == nil)
        #expect(Flow.joined(live: "", mac: "What is written here") == nil)
        #expect(Flow.joined(live: "What", mac: "What is written here") == nil)
        // Similar numbers are not the same number.
        #expect(Flow.joined(live: "I want a phone under 10000", mac: "I want a phone under 10001 euros") == nil)
    }
    @Test func bothMustHearTheSameWords() {
        #expect(Flow.agree("Close the last three pages.", "close the last three pages"))
        #expect(!Flow.agree("Underline the important sentences", "Underline the important sentence"))
        #expect(!Flow.agree("Yes", "Yes"))
        #expect(HeadStart.key("Ouvre le café !") == HeadStart.key("ouvre le cafe"))
    }
    /// Languages that are written together: the signs are compared instead of the words.
    @Test func wordsWrittenTogether() {
        #expect(Flow.joined(live: "打开浏览器搜索", mac: "打开浏览器搜索便宜的机票。") == "打开浏览器搜索便宜的机票")
        #expect(Flow.joined(live: "この画面に何が書いて", mac: "この画面に何が書いてありますか？") == "この画面に何が書いてありますか")
        #expect(Flow.joined(live: "打开浏览器搜索", mac: "关闭窗口") == nil)
        #expect(Flow.agree("打开邮件，写信。", "打开邮件写信") && !Flow.agree("打开邮件", "打开文件"))
    }
    /// The last word shows that more will follow, in the language chosen.
    @Test(arguments: [(Lang.de, "Schreib einen Brief über", "Mach das Licht an"), (.fr, "Ouvre la page et", "Montre les images de Rome"), (.es, "Busca un vuelo a", "Busca un vuelo barato"), (.pl, "Otwórz stronę i", "Pokaż ostatnie zdjęcia")])
    func brokenOff(_ l: Lang, _ open: String, _ whole: String) {
        Lang.now = l; defer { Lang.now = .en }
        #expect(Flow.hangs(open)); #expect(!Flow.hangs(whole))
    }
}
