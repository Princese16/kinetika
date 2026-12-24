import Testing
@testable import KinetikaCore

@Suite struct FlowTests {
    init() { Lang.now = .en }
    @Test func splitsIntoParts() {
        #expect(Flow.parts("Open Gmail and write a letter to Santa") == ["Open Gmail", "write a letter to Santa"])
        #expect(Flow.parts("Open Safari, find the weather in Boston, then make a screenshot.") == ["Open Safari", "find the weather in Boston", "make a screenshot."])
        #expect(Flow.parts("Open Gmail and then write to Emma") == ["Open Gmail", "write to Emma"])
        // The text of a letter is not divided.
        #expect(Flow.parts("Write to Alex, open the door and close the window").count == 1)
        #expect(Flow.parts("Open Gmail and write to Alex that they should come and open the door").count == 2)
        // The name of a button and a plain "and" are not a new part.
        #expect(Flow.parts("Press, open").count == 1)
        #expect(Flow.parts("Find bread and milk").count == 1)
        #expect(Flow.parts("Open Gmail and").count == 1)
        #expect(Flow.parts("").isEmpty)
        // This is how the Mac hears it while the user is still speaking.
        #expect(Flow.parts("Open Gmail and searchforflights to Rome.").count == 2)
        #expect(Flow.parts("Open browser find weather") { $0 == "Open browser" } == ["Open browser", "find weather"])
    }

    @Test func beginsOnlySafeParts() {
        for s in ["Open Gmail", "find the weather in Boston"] { #expect(Flow.canBegin(s)) }
        for s in ["Open Gmail, oh no", "delete this letter", "send it to Alex", "buy a ticket", "when Gmail opens", ""] { #expect(!Flow.canBegin(s), "\(s)") }
    }

    @Test func leavesTheRest() {
        #expect(Flow.rest("Open Gmail and write a letter to Santa", after: ["Open Gmail"]).map(Flow.trimmed) == "write a letter to Santa")
        #expect(Flow.rest("Open G’mail, and write to Emma.", after: ["Open gmial"]).map(Flow.trimmed) == "write to Emma.")
        #expect(Flow.rest("Open Gmail.", after: ["Open Gmail"]) == "")
        #expect(Flow.rest("Open Safari, find the weather and close the window", after: ["Open Safari", "find the weather"]).map(Flow.trimmed) == "close the window")
        #expect(Flow.rest("What time is it in Tokyo", after: ["Open Gmail"]) == nil)
        #expect(Flow.rest("Hello", after: []) == "Hello")
    }

    @Test func knowsAChangeOfMind() {
        for (n, o) in [("no, to Emma", "Write to Alex"), ("oh no, rather Safari", "Open Chrome"), ("Turn off the VPN", "Turn on the VPN"), ("close it", "Open Discord"), ("turn it off", "Try turning on the sound"), ("wait", "Open Discord")] { #expect(Flow.replaces(n, o), "\(n)") }
        for (n, o) in [("and write a letter", "Open Gmail"), ("open Spotify", "Write to Alex"), ("then close Gmail", "Open Gmail"), ("close Spotify", "Open Gmail"), ("turn off the lights", "Turn on the VPN"), ("that I want a bicycle", "Write a letter to Santa")] { #expect(!Flow.replaces(n, o), "\(n)") }
    }

    @Test func spokenConsent() {
        let send = "Press: button “Send”", del = "Press: button “Delete”", buy = "Press: button “Buy now”", key = "Press the key ⏎"
        #expect(Consent.phrase(send) == "yes, send"); #expect(Consent.phrase(del) == "yes, delete"); #expect(Consent.phrase(buy) == "yes, buy"); #expect(Consent.phrase(key) == "yes, confirm")
        for (s, w) in [("Yes, send", send), ("yes send it", send), ("Yes, delete.", del), ("yes delete it", del), ("Yes, buy", buy), ("yes, I confirm", send), ("Yes, confirm", key), ("yes, send", key), ("okay, send it", send)] { #expect(Consent.judge(s, what: w) == .yes, "\(s)") }
        // "Yes" alone, the action alone or the wrong action is not consent yet.
        for (s, w) in [("Yes", send), ("yes yes", del), ("send", send), ("Yes, delete", send), ("Yes, send", del), ("confirm", send)] { #expect(Consent.judge(s, what: w) == .unsure, "\(s)") }
        for s in ["No", "no, no need", "don't send", "Yes, don't send", "yes, do not send", "stop", "no thanks", "cancel", "wait"] { #expect(Consent.judge(s, what: send) == .no, "\(s)") }
        for s in ["No, to Emma", "yes, but change the ending"] { #expect(Consent.judge(s, what: send) == .change, "\(s)") }
        for s in ["The weather is nice today", "Yes, they said that they will come to us tomorrow and send", ""] { #expect(Consent.judge(s, what: send) == .other, "\(s)") }
    }
}
