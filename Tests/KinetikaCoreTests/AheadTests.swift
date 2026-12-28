import Foundation
import Testing
@testable import KinetikaCore
@testable import KinetikaKit

/// Screens in order: every action leads to the next one.
@Suite struct AheadTests {
    init() { Lang.now = .en }
    func win(_ l: [(ElementKind, String)], dialog: Bool = false) -> ScreenState { state(l.enumerated().map { ScreenElement(id: $0 + 1, kind: $1.0, label: $1.1, inDialog: dialog) }) }
    func reply(_ then: String, done: Bool = true) -> String { #"{"actions":[{"do":"click","id":1}],"then":[\#(then)],"done":\#(done)}"# }
    var a: ScreenState { win([(.button, "Sound"), (.button, "Network")]) }
    var b: ScreenState { win([(.button, "Back"), (.tab, "Output"), (.tab, "Input")]) }
    var c: ScreenState { win([(.button, "Back"), (.row, "Headphones"), (.row, "Speakers")]) }
    let ask = "switch the sound of the computer to the headphones"

    @Test func aKnownWayIsWalkedWithOneAnswer() async throws {
        let s = FakeScreen([a, b, c, win([(.text, "Selected")])]), p = FakePlanner([reply(#"{"do":"click","text":"Ausgabe|Output"},{"do":"click","text":"Headphones"}"#)])
        #expect(try await engine(s, p).run(ask).ok)
        #expect(s.done == [.click(1), .click(2), .click(2)])
        #expect(p.prompts.count == 1)
    }
    @Test func aMissingButtonGoesBackToTheModel() async throws {
        let s = FakeScreen([a, b, c, win([(.text, "Selected")])]), p = FakePlanner([reply(#"{"do":"click","text":"Speakers"}"#), say("", done: true, a: #"{"do":"click","id":4}"#)]) // New elements of the screen get new numbers: the second one here is 4.
        #expect(try await engine(s, p).run(ask).ok)
        #expect(s.done == [.click(1), .click(2)])
        #expect(p.prompts.count == 2)
        #expect(p.prompts[1].contains("there is no such element"))
    }
    @Test func twoAlikeAreNotGuessed() async throws {
        let twins = win([(.button, "Open"), (.button, "Open")])
        let s = FakeScreen([a, twins]), p = FakePlanner([reply(#"{"do":"click","text":"Open"}"#), say("Which one?", done: true)])
        _ = try await engine(s, p).run(ask)
        #expect(s.done == [.click(1)])
        #expect(p.prompts[1].contains("there are 2 elements"))
    }
    @Test func importantStepsAreNeverForeseen() async throws {
        for name in ["Send", "Delete", "Buy now", "Pay"] {
            let log = Log(), s = FakeScreen([a, win([(.button, name)])]), p = FakePlanner([reply(#"{"do":"click","text":"\#(name)"}"#), say("", done: true)])
            _ = try await engine(s, p, yes: true, log: log).run(ask)
            #expect(s.done == [.click(1)]); #expect(log.asked.isEmpty)
            #expect(p.prompts[1].contains("this one is important"))
        }
    }
    @Test func aDialogIsAnsweredByTheModel() async throws {
        let s = FakeScreen([a, win([(.button, "Output")], dialog: true)]), p = FakePlanner([reply(#"{"do":"click","text":"Output"}"#), say("", done: true)])
        _ = try await engine(s, p).run(ask)
        #expect(s.done == [.click(1)])
        #expect(p.prompts[1].contains("a dialog has opened"))
    }
    @Test func switchesPasswordsAndFullFieldsAreLeftAlone() {
        var f = ScreenElement(id: 1, kind: .field, label: "Name"); f.value = "Emma"
        var k = ScreenElement(id: 2, kind: .field, label: "Password"); k.secure = true
        let s = state([f, k, .init(id: 3, kind: .checkbox, label: "Wi-Fi"), .init(id: 4, kind: .field, label: "Search")])
        #expect(Foreseen.click(["Wi-Fi"]).place(in: s) == .absent)
        #expect(Foreseen.type(field: ["Password"], text: "x").place(in: s) == .absent)
        #expect(Foreseen.type(field: ["Name"], text: "x").place(in: s) == .unsure("there is already text in that field"))
        #expect(Foreseen.type(field: ["Suchen", "Search"], text: "x").place(in: s) == .ready(.replace(4, "x")))
    }
    @Test func badStepsEndTheListAndTheJobIsNotFinished() throws {
        let r = try PlannerWire.parse(reply(#"{"do":"click","text":"Sound"},{"do":"press","text":"cmd+w"},{"do":"click","text":"Next"}"#))
        #expect(r.then == [.click(["Sound"])]); #expect(!r.done)
        #expect(try PlannerWire.parse(reply("")).done)
        #expect(Foreseen(["do": "press", "text": "delete"]) == nil)
        #expect(Foreseen(["do": "quit", "text": "Safari"]) == nil)
    }
    @Test func nothingIsForeseenAfterAFailedStep() async throws {
        let s = FakeScreen([a, b], results: [.failed("no")]), p = FakePlanner([reply(#"{"do":"click","text":"Output"}"#), say("", done: true)])
        _ = try await engine(s, p).run(ask)
        #expect(s.done == [.click(1)])
    }
    /// Only Claude is told about it, and only while the switch is on.
    @Test func onlyClaudeIsTold() {
        var p = ModelPick(.claude, "sonnet", "low")
        #expect(p.isBriskable && !ModelPick(.claude, "opus", "low").isBriskable && !ModelPick(.chatgpt, "gpt-6-luna", "low").isBriskable && !ModelPick(.claude, "sonnet", "medium").isBriskable)
        #expect(p.isForesighted && !ModelPick(.claude, "haiku", "low").isForesighted && !ModelPick(.chatgpt, "gpt-6-luna", "low").isForesighted)
        #expect(p.whole("x") == "x")
        let plain = p.key
        p.ahead = true; p.brisk = true
        #expect(p.key != plain && p.whole("x").contains("Steps ahead") && p.whole("x").contains("minimal thinking"))
        // What is saved and shown stays the same.
        #expect(p.rawValue == "claude|sonnet|low")
    }
}
