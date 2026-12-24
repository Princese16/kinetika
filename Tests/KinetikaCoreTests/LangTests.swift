import Testing
@testable import KinetikaCore

@Suite struct LangTests {
    init() { Lang.now = .en }
    let apps = ["Safari", "Notes", "Calendar", "System Settings", "Calculator", "Discord", "Google Chrome"]
    func parse(_ s: String, browser: Bool = false) -> Instant? { Instant.parse(s, apps: apps, isBrowser: browser, browser: "Google Chrome") }

    @Test func languageIsSwitchedByVoice() {
        for s in ["switch to English", "Switch to the English language.", "change the language to English, please", "speak English", "speak English please"] { #expect(parse(s) == .language(.en), "\(s)") }
        for s in ["switch to Spanish", "Please switch the language to Spanish.", "change language to Spanish", "speak Spanish"] { #expect(parse(s) == .language(.es), "\(s)") }
        // A translation, the keyboard and text are not the language of the app.
        for s in ["translate it into English", "translate it to English", "switch my keyboard to English", "switch the keyboard to English", "write a letter in English", "change the text to English", "find an English teacher", "switch from the Spanish to the English keyboard"] {
            if case .language? = parse(s) { Issue.record("\(s)") }
        }
    }

    @Test func englishCommandsNeedNoModel() {
        #expect(parse("Open Safari") == .action(.openApp("Safari")))
        #expect(parse("Could you open the calendar app, please?") == .action(.openApp("Calendar")))
        #expect(parse("I want you to open my notes") == .action(.openApp("Notes")))
        #expect(parse("Open YouTube") == .action(.openURL("https://www.youtube.com")))
        #expect(parse("Close this tab", browser: true) != nil)
        #expect(parse("Close the last fifteen tabs", browser: true) == .action(.closeTabs(.last(15))))
        #expect(parse("Close the last tab", browser: true) == .action(.closeTabs(.last(1))))
        #expect(parse("Close the last tabs", browser: true) == nil)
        #expect(parse("Click the send button") == .clickNamed("send"))
        #expect(parse("Scroll down a bit") == .action(.scroll(.down, pages: 0.18)))
        #expect(parse("Move the pointer to the left") == .aside(.left))
        #expect(parse("Make the text bigger") == .text(.bigger))
        #expect(parse("hold on") == .pause)
        #expect(parse("Find me a good laptop") == nil)
        #expect(!Instant.soundsLikeStop("store hours"))
    }

    @Test func englishWorkStartsWhileSpeaking() {
        #expect(Flow.parts("open Safari and find cheap flights to Rome, then write an email to Emma") == ["open Safari", "find cheap flights to Rome", "write an email to Emma"])
        #expect(Flow.opening("I want you to find a good", paused: false) == nil)
        #expect(Flow.opening("I want you to find a good laptop under", paused: false) == "find a good laptop")
        #expect(Flow.replaces("actually, open Notes", "open Safari"))
        #expect(!Flow.replaces("and open Notes", "open Safari"))
        #expect(Dictation.text("Type hello, I will be late") == "hello, I will be late")
        #expect(Dictation.text("Type it in the search field") == nil)
    }

    @Test func englishAnswersToTheCard() {
        let what = "Press: button “Send”"
        #expect(Consent.judge("yes, send it", what: what) == .yes)
        #expect(Consent.judge("yes", what: what) == .unsure)
        #expect(Consent.judge("don't send it", what: what) == .no)
        #expect(Consent.judge("no", what: what) == .no)
        #expect(Consent.judge("yes, delete it", what: what) == .unsure)
        #expect(Consent.judge("no, send it to Emma instead", what: what) == .change)
        #expect(Consent.judge("yes, send", what: "Press: button “Send”") == .yes)
    }

    @Test func instructionsFollowTheLanguage() {
        let en = PlannerWire.system(.vital, in: .en)
        #expect(en.contains("The user talks to you in English.") && !en.contains("This overrides every mention"))
        #expect(PlannerWire.system(.vital) == en)
        for l in Lang.allCases where l != .en {
            let s = PlannerWire.system(.vital, in: l)
            #expect(s.contains("The user talks to you in \(l.english).") && s.contains("The user has chosen \(l.english).") && !s.contains("The user talks to you in English."), "\(l)")
        }
    }

    @Test func workingWordsAreKnown() {
        for s in ["Searching for “laptop”", "Opening Safari", "Reading the page", "Waiting until you finish"] { #expect(Activity.worth(s) == s) }
        #expect(Activity.worth("Pressing “OK”") == nil)
    }
}
