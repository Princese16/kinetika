import Foundation
import Testing
@testable import KinetikaCore

@Suite struct RuleTests {
    init() { Lang.now = .en }
    /// Wednesday, 2026-12-23 14:00.
    let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 14))!

    @Test func readsRules() throws {
        let r = try #require(Rule.parse("when message Discord | Alex\ndo open the conversation\ntell Alex wrote\nfor once", now: now))
        #expect(r.when == .message(app: "Discord", words: "Alex") && r.act == "open the conversation" && r.tell == "Alex wrote" && r.once)
        #expect(Rule.parse("when download", now: now)?.when == .download(""))
        #expect(Rule.parse("when message any |", now: now)?.when == .message(app: "", words: ""))
        #expect(Rule.parse("when time 09:00 weekdays", now: now)?.when == .clock(hour: 9, minute: 0, days: Set(2...6)))
        #expect(Rule.parse("when time 18:30 mon, wed", now: now)?.when == .clock(hour: 18, minute: 30, days: [2, 4]))
        let a = try #require(Rule.parse("when after 20", now: now))
        #expect(a.when == .date(now.addingTimeInterval(1_200)) && a.once)
        #expect(Rule.parse("when time 2026-12-24 18:00", now: now)?.when == .date(now.addingTimeInterval(28 * 3_600)))
        #expect(Rule.parse("when battery below 20", now: now)?.when == .battery(below: true, 20))
        #expect(Rule.parse("when open Mail\nfor today", now: now)?.until == Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 24)))
        #expect(Rule.parse("when open Mail\nfor until 2026-12-31 18:00", now: now)?.until == Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 18)))
    }

    @Test func refusesNonsense() {
        for s in ["", "do something", "when", "when text Discord |", "when text | hello", "when time 25:00", "when time 9:00 xyz", "when time 2020-01-01 10:00", "when after -5", "when after x", "when battery below 200", "when snap", "when open", "when time 09:00\nfor until 2020-01-01"] { #expect(Rule.parse(s, now: now) == nil, "\(s)") }
    }

    private func senses(_ t: Double, _ f: (inout Senses) -> Void) -> Senses { var s = Senses(now: now.addingTimeInterval(t)); f(&s); return s }
    private func rule(_ s: String, _ id: Int = 1) -> Rule { var r = Rule.parse(s, now: now)!; r.id = id; return r }

    @Test func waitsForTheWholeFile() {
        var w = RuleWatch()
        let r = [rule("when download")]
        #expect(w.step(r, senses(0) { $0.files = ["old.pdf": 9] }).isEmpty)
        #expect(w.step(r, senses(1) { $0.files = ["old.pdf": 9, "a.zip.crdownload": 5] }).isEmpty)
        #expect(w.step(r, senses(2) { $0.files = ["old.pdf": 9, "b.zip": 0, "b.zip.part": 5] }).isEmpty)
        #expect(w.step(r, senses(3) { $0.files = ["old.pdf": 9, "a.zip": 50] }).isEmpty)
        #expect(w.step(r, senses(4) { $0.files = ["old.pdf": 9, "a.zip": 70] }).isEmpty)
        #expect(w.step(r, senses(5) { $0.files = ["old.pdf": 9, "a.zip": 70] }).map(\.detail) == ["a.zip"])
        #expect(w.step(r, senses(60) { $0.files = ["old.pdf": 9, "a.zip": 70] }).isEmpty)
    }

    @Test func fileNameMustFit() {
        var w = RuleWatch()
        let r = [rule("when download receipt|invoice")]
        _ = w.step(r, senses(0) { $0.files = [:] })
        for t in 1...2 { #expect(w.step(r, senses(Double(t)) { $0.files = ["kitten.png": 5] }).isEmpty) }
        _ = w.step(r, senses(3) { $0.files = ["Invoice-7.pdf": 5] })
        #expect(w.step(r, senses(4) { $0.files = ["Invoice-7.pdf": 5] }).count == 1)
    }

    @Test func messagesFireOnce() {
        var w = RuleWatch()
        let r = [rule("when message Discord | Alex"), rule("when message Discord |", 2)]
        #expect(w.step(r, senses(0) { $0.banners = ["Discord, Alex, old"]; $0.badges = ["Discord": 1] }).isEmpty)
        #expect(w.step(r, senses(20) { $0.banners = ["Mail, Alex, hello"]; $0.badges = ["Discord": 1] }).isEmpty)
        #expect(w.step(r, senses(21) { $0.banners = ["Discord, Alex, hello"] }).count == 2)
        #expect(w.step(r, senses(22) { $0.banners = ["Discord, Alex, hello"]; $0.badges = ["Discord": 2] }).isEmpty)
        // Only the number on the icon: it is not known who wrote.
        #expect(w.step(r, senses(60) { $0.badges = ["Discord": 3] }).map(\.rule.id) == [2])
        // After reading, the number goes down.
        #expect(w.step(r, senses(90) { $0.badges = ["Discord": 0] }).isEmpty)
        // The notification centre is open: old messages.
        #expect(w.step(r, senses(200) { $0.banners = (1...6).map { "Discord, Alex, old \($0)" } }).isEmpty)
    }

    @Test func textAppearsAndGoes() {
        var w = RuleWatch()
        let r = [rule("when text Claude | finished"), rule("when gone Claude | Loading", 2)]
        #expect(w.step(r, senses(0) { $0.texts = [1: 1, 2: 1] }).isEmpty)
        #expect(w.step(r, senses(5) { $0.texts = [1: 2, 2: 0] }).map(\.rule.id) == [1])
        #expect(w.step(r, senses(6) { _ in }).isEmpty)
        #expect(w.step(r, senses(10) { $0.texts = [1: 2, 2: 0] }).map(\.rule.id) == [2])
        #expect(w.step(r, senses(30) { $0.texts = [1: 2, 2: 0] }).isEmpty)
        // A screen changed by Kinetika itself does not count.
        w.forgetScreen()
        #expect(w.step(r, senses(40) { $0.texts = [1: 9, 2: 0] }).isEmpty)
    }

    @Test func appsAndBattery() {
        var w = RuleWatch()
        let r = [rule("when open Discord"), rule("when quit Mail", 2), rule("when battery below 20", 3)]
        #expect(w.step(r, senses(0) { $0.running = ["Mail"]; $0.battery = (21, false) }).isEmpty)
        #expect(Set(w.step(r, senses(1) { $0.running = ["Discord"]; $0.battery = (20, false) }).map(\.rule.id)) == [1, 2, 3])
        #expect(w.step(r, senses(30) { $0.running = ["Discord"]; $0.battery = (19, false) }).isEmpty)
    }

    @Test func clockAndReminders() {
        var w = RuleWatch()
        var daily = rule("when time 14:10")
        #expect(w.step([daily], senses(500) { _ in }).isEmpty)
        #expect(w.step([daily], senses(601) { _ in }).count == 1)
        daily.last = now.addingTimeInterval(601)
        #expect(w.step([daily], senses(650) { _ in }).isEmpty)
        #expect(w.step([daily], senses(86_400 + 605) { _ in }).count == 1)
        // Turned on an hour later, a daily rule is not late.
        #expect(w.step([rule("when time 14:10", 5)], senses(3_600) { _ in }).isEmpty)
        // A Thursday rule is silent on Wednesday.
        #expect(w.step([rule("when time 14:10 thu", 6)], senses(610) { _ in }).isEmpty)
        let once = rule("when after 20", 7)
        #expect(w.step([once], senses(1_199) { _ in }).isEmpty)
        #expect(w.step([once], senses(1_200) { _ in }).first?.late == false)
        #expect(w.step([rule("when after 20", 8)], senses(9_000) { _ in }).first?.late == true)
    }

    @Test func tooOftenStops() {
        var w = RuleWatch(), halted = 0, fired = 0
        let r = [rule("when text A | hello")]
        for i in 0..<20 { for f in w.step(r, senses(Double(i) * 11) { $0.texts = [1: i] }) { fired += 1; if f.halted { halted += 1; break } }; if halted > 0 { break } }
        #expect(halted == 1 && fired == RuleWatch.most + 1)
    }

    @Test func bookKeepsOrder() {
        var b = RuleBook()
        #expect(b.add(rule("when open Mail"))?.id == 1)
        #expect(b.add(rule("when open Mail"))?.id == 2 && b.all.count == 1)
        #expect(b.add(rule("when open Mail\ndo type password: Hello123")) == nil)
        _ = b.add(rule("when after 5"))
        b.fired(3, now)
        #expect(b.all.count == 1)
        b.fired(2, now)
        #expect(b.all[0].count == 1 && b.all[0].last == now)
        #expect(b.drop(9).isEmpty && b.drop(0).count == 1 && b.all.isEmpty)
        let d = try? JSONDecoder().decode(RuleBook.self, from: JSONEncoder().encode(b))
        #expect(d == b)
    }

    @Test func onlyTheUserMakesRules() {
        for s in ["when the file has downloaded, open it", "remind me at eight", "every morning open the mail", "after twenty minutes tell me", "when Alex writes, tell me"] { #expect(Rule.isAsked(s), "\(s)") }
        for s in ["read this page", "open the mail", "summarize the page"] { #expect(!Rule.isAsked(s), "\(s)") }
        #expect(Recording.isAsked("record the window") && Recording.isAsked("film the screen"))
        #expect(!Recording.isAsked("open the window"))
    }

    @Test func nothingStartsBeforeTheSentenceEnds() {
        for s in ["when the file has downloaded", "in 20 minutes", "after an hour tell me", "in half an hour", "every day"] { #expect(Flow.isLater(s), "\(s)") }
        for s in ["open the mail and write to Emma", "then close the window"] { #expect(!Flow.isLater(s), "\(s)") }
    }

    @Test func recordingWords() {
        #expect(Recording("window") == Recording() && Recording("").window)
        #expect(Recording("screen mic 10s") == Recording(window: false, sound: true, voice: true, seconds: 10))
        #expect(Recording("window silent") == Recording(sound: false))
        for s in ["finish recording", "End the recording.", "stop recording"] { #expect(Instant.parse(s, apps: [], isBrowser: false) == .recordOff, "\(s)") }
        for s in ["record the window", "stop", "enough"] { #expect(Instant.parse(s, apps: [], isBrowser: false) != .recordOff, "\(s)") }
    }

    @Test func enterAsksWhenNobodySaidIt() {
        #expect(Action.press(KeyChord("return")!).maySend && Action.type(1, "a\n").maySend)
        #expect(!Action.press(KeyChord("tab")!).maySend && !Action.type(1, "a").maySend)
    }

    @Test func modelWire() throws {
        let r = try PlannerWire.parse(#"{"say":"","done":true,"look":false,"actions":[{"do":"rule","id":null,"text":"when open Mail\ndo read it","at":null},{"do":"unrule","id":3,"text":null},{"do":"unrule","id":null,"text":"all"},{"do":"record","id":null,"text":"screen"},{"do":"stoprecord","id":null,"text":null}]}"#).actions.map(\.action)
        #expect(r.count == 5)
        guard case .rule(let x) = r[0] else { Issue.record("not a rule"); return }
        #expect(x.when == .opens("Mail") && x.act == "read it")
        #expect(r[1] == .dropRule(3) && r[2] == .dropRule(0) && r[3] == .record(Recording(window: false)) && r[4] == .stopRecord)
    }
}
