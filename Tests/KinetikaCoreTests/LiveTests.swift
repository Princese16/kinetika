import Foundation
import Testing
@testable import KinetikaCore

@Suite(.serialized) struct LiveTests {
    init() { Lang.now = .en }
    let apps = ["Claude", "Google Chrome", "Discord", "Spotify", "Safari"]
    func opens(_ s: String) -> Bool { if case .action(let a)? = Instant.parse(s, apps: apps, isBrowser: false) { return a.needsNoScreen }; return false }
    func longer(_ s: String) -> Bool { let w = Text.words(s).dropFirst().joined(separator: " "); return apps.contains { Text.words($0).joined(separator: " ").hasPrefix(w) } }

    @Test func opensBeforeTheSentenceEnds() {
        #expect(Flow.openNow("open Claude and", opens: opens, longer: longer) == "open Claude")
        #expect(Flow.openNow("Open Claude and make me", opens: opens, longer: longer) == "Open Claude")
        #expect(Flow.openNow("open Claude write hello", opens: opens, longer: longer) == "open Claude")
        #expect(Flow.openNow("open Claude", opens: opens, longer: longer) == nil)
        #expect(Flow.openNow("open Google Chrome", opens: opens, longer: longer) == nil)
        #expect(Flow.openNow("open Discord, no, Spotify", opens: opens, longer: longer) == nil)
        #expect(Flow.openNow("close Claude and", opens: opens, longer: longer) == "close Claude")
    }
    @Test func opensMailFromMemory() {
        Instant.mail = Instant.mail(in: ["Mail: “Gmail” in the browser (https://mail.google.com)."])
        #expect(Instant.mail == "https://mail.google.com")
        defer { Instant.mail = nil }
        for s in ["open the mail", "open mail", "Open email", "open my email", "open up my mail"] {
            #expect(Instant.parse(s, apps: apps, isBrowser: false) == .action(.openURL("https://mail.google.com")), "\(s)")
        }
        #expect(Flow.openNow("Open my mail, write a letter", opens: opens) == "Open my mail")
    }
    @Test func givesFreshWordsButNotOrdersToSend() {
        #expect(Flow.fresh("that tomorrow wont", paused: false) == "that tomorrow")
        #expect(Flow.fresh("that tomorrow I stay", paused: true) == "that tomorrow I stay")
        #expect(Flow.fresh("that tomorrow I stay and send it", paused: true) == "that tomorrow I stay")
        #expect(Flow.fresh("and", paused: true) == nil)
        #expect(Flow.fresh("that tomorrow", paused: false, least: 2) == nil)
    }
    @Test func startsWritingJobsEarly() {
        #expect(Flow.opening("write a letter to mum that", paused: false) == "write a letter to mum")
        #expect(Flow.opening("make me a pretty table about the weather in Boston", paused: false) != nil)
        #expect(Flow.opening("Find me a good laptop", paused: false) == nil)
        #expect(Flow.opening("Find me a good light laptop under", paused: false) == "Find me a good light laptop")
        #expect(Flow.opening("make me", paused: true) == nil)
        #expect(Flow.opening("delete this letter right now", paused: true) == nil)
    }
    @Test func knowsDictation() {
        #expect(Dictation.text("Type hello, how are you") == "hello, how are you")
        #expect(Dictation.text("write: we meet on Saturday") == "we meet on Saturday")
        #expect(Dictation.text("write good morning") == "good morning")
        for s in ["write a letter to mum", "type them into Excel", "type the results", "type milk into the sheet", "type password", "open Claude", "type"] { #expect(Dictation.text(s) == nil, "\(s)") }
        #expect(Instant.parse("type them into Excel", apps: apps, isBrowser: false) == nil)
    }
    @Test func splitsTheOrderFromTheText() {
        #expect(Dictation.split("hello, how are you, and send it").body == "hello, how are you")
        #expect(Dictation.split("hello, how are you, and send it").tail == "send it")
        #expect(Dictation.split("good morning and press enter").tail == "press enter")
        #expect(Dictation.split("hello, get some milk and bread").tail == nil)
    }
    @Test func writesOnlySteadyWords() {
        #expect(Dictation.live("good morning mu", paused: false) == "good morning")
        #expect(Dictation.live("good morning mum", paused: true) == "good morning mum")
        #expect(Dictation.live("good morning and send it", paused: true) == "good morning")
        #expect(Dictation.live("hello", paused: false) == "")
        let e = Dictation.edit("good marning", "good morning mum")
        #expect(e.erase == 6 && e.add == "orning mum")
        #expect(Dictation.calm("good morning, mum", "good morning, dad") == "good morning, dad")
        let long = "good morning, mum, today I am going to town and will be back late"
        #expect(Dictation.calm(long, "Good morning, mum, today I am going to town and will be back late tonight") == long + " tonight")
    }
    @Test func continuesDictationButNotCommands() {
        #expect(Dictation.goesOn("and also buy you a present", apps: apps) == false)
        #expect(Dictation.goesOn("in the evening I will be at home", apps: apps))
        for s in ["open Claude", "stop", "no, not like that", "delete that word"] { #expect(!Dictation.goesOn(s, apps: apps), "\(s)") }
    }
    @Test func writesUnderTheBubbleOnlyWhenItHelps() {
        #expect(Activity.worth("Opening “Claude”") == "Opening “Claude”")
        for s in ["Thinking", "Looking at the screen", "Pressing “Send”", "Scrolling"] { #expect(Activity.worth(s) == nil) }
        #expect(Activity.long("find me a laptop", thinking: "Thinking", big: true) == "Searching")
        #expect(Activity.long("tidy the files", thinking: "Working, found 3 already", big: true) == "Working")
        #expect(Activity.long("what is here", thinking: "Thinking", big: false) == "Thinking")
    }
    @Test func understandsGoogleMessages() {
        func p(_ s: String) -> [LiveWire.Heard] { LiveWire.parse(Data(s.utf8)) }
        #expect(p(#"{"setupComplete":{}}"#) == [.ready])
        #expect(p(#"{"serverContent":{"interimInputTranscription":{"text":"Open"}}}"#) == [.guess("Open")])
        #expect(p(#"{"serverContent":{"inputTranscription":{"text":"Open Claude."},"turnComplete":true}}"#) == [.said("Open Claude."), .complete])
        #expect(p("ne json") == [])
        #expect(LiveWire.setup(["Kinetika"]).contains("en-US"))
    }
    @Test func ignoresInventedWords() {
        var t = LiveText()
        #expect(t.guess("    *   **Step 2: The \"Why\"") == nil)
        #expect(t.guess("Open") == nil)
        #expect(t.guess("Open Claude") == "Open Claude")
        t.say("Open Claude.")
        #expect(t.text == "Open Claude.")
        #expect(Dictation.text("Type \"Hello, mum, I have a lot of work\" and also") == "Hello, mum, I have a lot of work and also")
    }
    @Test func learnsOnlyLastingJobs() {
        var h = Habits()
        h.learn("Please show the Boston weather", [.url("https://a.example")])
        #expect(h.find("show the boston weather!")?.steps == [.url("https://a.example")])
        #expect(h.starts(with: "show the boston"))
        for s in ["close this window", "open the newest letter", "buy milk in the shop", "show"] { h.learn(s, [.url("https://a.example")]); #expect(h.find(s) == nil, "\(s)") }
        h.forget("show the Boston weather")
        #expect(h.all.isEmpty)
    }

    final class Box: @unchecked Sendable { var fresh: [String] = []; var talking = false; var habits = Habits(); var asked = 0 }

    @Test func repeatsALearnedJobWithoutTheModel() async throws {
        let box = Box(), p = FakePlanner([#"{"say":"","done":false,"actions":[{"do":"click","id":1,"text":null}]}"#, #"{"say":"","done":true,"actions":[]}"#])
        let screens = [state([.init(id: 1, kind: .link, label: "Contact")]), state([.init(id: 1, kind: .link, label: "Address")])]
        func engine(_ s: FakeScreen) -> Engine {
            var e = Engine(screen: s, decider: nil, planner: p, apps: [], approve: { _ in true }, report: { _ in })
            e.recall = { box.habits.find($0) }
            e.learned = { r, h in if let h { box.habits.learn(r, h.steps, place: h.place, asks: h.asks == true) } else { box.habits.forget(r) } }
            return e
        }
        #expect(try await engine(FakeScreen(screens)).run("show the contact page of the company").ok)
        #expect(box.habits.all.count == 1)
        let before = p.prompts.count, again = FakeScreen(screens)
        #expect(try await engine(again).run("Show the contact page of the company.").ok)
        #expect(p.prompts.count == before)
        #expect(again.done == [.click(1)])
    }
    @Test func pullsNewWordsAndWaitsBeforeSending() async throws {
        let box = Box(), p = FakePlanner([
            #"{"say":"","done":false,"actions":[{"do":"type","id":1,"text":"Hello"}]}"#,
            #"{"say":"","done":true,"actions":[{"do":"press","id":null,"text":"return"}]}"#,
            #"{"say":"","done":true,"actions":[]}"#])
        let s = FakeScreen([state([.init(id: 1, kind: .field, label: "Message", focused: true)]), state([.init(id: 1, kind: .field, label: "Message", value: "Hello", focused: true)])])
        var e = Engine(screen: s, decider: nil, planner: p, apps: [], approve: { _ in true }, report: { _ in })
        e.earlyStart = true
        box.talking = true
        box.fresh = []
        e.inbox = { defer { box.fresh = [] }; return box.fresh }
        e.speaking = { box.talking }
        e.more = { if box.talking { box.talking = false; box.fresh = [Flow.goesOn + "how are you"]; return true }; return false }
        _ = try await e.run("write a message to Emma")
        #expect(!s.done.contains { if case .press = $0 { return true }; return false })
        #expect(p.prompts.last?.contains("how are you") == true)
    }
}
