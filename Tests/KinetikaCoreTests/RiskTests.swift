import Testing
@testable import KinetikaCore

func state(_ els: [ScreenElement] = [], app: String = "com.apple.mail", url: String = "") -> ScreenState {
    ScreenState(appName: "Test", bundleID: app, windowTitle: "Window", url: url, elements: els)
}
func asks(_ v: Verdict) -> Bool { if case .ask = v { return true }; return false }
func denies(_ v: Verdict) -> Bool { if case .deny = v { return true }; return false }
func risk(_ a: Action, _ s: ScreenState, _ o: Risk.Origin = .planner, request: String = "", flagged: Bool = false) -> Verdict {
    Risk.assess(a, on: s, origin: o, request: request, plannerSaysRisky: flagged)
}

@Suite struct RiskTests {
    init() { Lang.now = .en }
    @Test(arguments: [
        "Send", "SEND", "Resend", "Send letter", "Delete", "Delete all", "Remove", "Pay", "Checkout", "Pay 20 €", "Buy",
        "Order", "Publish", "Tweet", "Confirm", "I agree", "Sign in", "Log out", "Subscribe", "Install", "Allow", "Share",
        "Transfer", "Erase", "Discard", "Pay now", "Purchase", "Place order", "Log in", "Sign out", "Submit", "Post", "Unsubscribe", "Move to Trash", "Empty Trash",
        "Accept all", "Allow", "Löschen", "Senden", "Удалить", "Usuń", "paperplane.fill",
    ])
    func asksForRiskyButtons(_ label: String) {
        for origin in [Risk.Origin.user, .planner] {
            #expect(asks(risk(.click(1), state([.init(id: 1, kind: .button, label: label)]), origin)), "\(label)")
        }
    }

    @Test(arguments: ["New letter", "Find", "Drafts", "Back", "Settings", "New message", "Inbox", "Search", "Postcard", "Payload", "School", "Country", "Next", "Show more", "Calendar"])
    func allowsPlainButtons(_ label: String) {
        #expect(risk(.click(1), state([.init(id: 1, kind: .button, label: label)])) == .allow, "\(label)")
    }

    @Test func longHeadlinesAreContent() {
        let long = "Salaries of teachers: how much everyone will have to pay next year"
        #expect(risk(.click(1), state([.init(id: 1, kind: .link, label: long)])) == .allow)
        #expect(asks(risk(.click(1), state([.init(id: 1, kind: .button, label: long)]))))
    }

    @Test func dialogsAndUnnamed() {
        #expect(asks(risk(.click(1), state([.init(id: 1, kind: .button, label: "OK", inDialog: true)]))))
        #expect(asks(risk(.click(1), state([.init(id: 1, kind: .button, label: "Continue"), .init(id: 2, kind: .text, label: "All files will be deleted")]))))
        #expect(risk(.click(1), state([.init(id: 1, kind: .button, label: "Continue")])) == .allow)
        #expect(asks(risk(.click(1), state([.init(id: 1, kind: .button, label: "")]))))
        #expect(denies(risk(.click(9), state())))
    }

    @Test func secretsAreNeverTyped() {
        #expect(denies(risk(.type(1, "x"), state([.init(id: 1, kind: .field, label: "Key", secure: true)]))))
        #expect(denies(risk(.type(nil, "x"), state([.init(id: 1, kind: .field, label: "", focused: true, secure: true)]))))
        for l in ["Password", "Card number", "CVV", "PIN", "Verification code"] {
            #expect(denies(risk(.type(1, "x"), state([.init(id: 1, kind: .field, label: l)]), .user)), "\(l)")
        }
        #expect(risk(.type(1, "x"), state([.init(id: 1, kind: .field, label: "Shipping")])) == .allow)
    }

    @Test func newlineCanSend() {
        #expect(asks(risk(.type(1, "hello\n"), state([.init(id: 1, kind: .field, label: "Message")]))))
    }

    @Test func enter() {
        let enter = Action.press(KeyChord("return")!)
        #expect(asks(risk(enter, state([.init(id: 1, kind: .field, label: "Message", focused: true)]))))
        #expect(asks(risk(enter, state())))
        #expect(risk(enter, state([.init(id: 1, kind: .field, label: "Search", focused: true)])) == .allow)
        #expect(asks(risk(.press(KeyChord("cmd+return")!), state([.init(id: 1, kind: .field, label: "Search", focused: true)]))))
    }

    @Test func chords() {
        #expect(risk(.press(KeyChord("cmd+t")!), state()) == .allow)
        for k in ["cmd+q", "cmd+w", "cmd+delete", "cmd+v", "cmd+shift+delete", "ctrl+c", "delete", "space"] {
            #expect(asks(risk(.press(KeyChord(k)!), state())), "\(k)")
        }
        #expect(risk(.press(KeyChord("cmd+w")!), state(), .user) == .allow)
    }

    @Test func apps() {
        for a in ["com.apple.Passwords", "com.1password.1password", "com.apple.keychainaccess", "io.github.kinetika-mac.app", "com.bitwarden.desktop"] {
            #expect(denies(risk(.click(1), state([.init(id: 1, kind: .button, label: "X")], app: a), .user)), "\(a)")
            #expect(denies(risk(.press(KeyChord("cmd+c")!), state(app: a), .user)))
        }
        for a in ["com.apple.Terminal", "com.apple.systempreferences", "dev.warp.Warp-Stable"] {
            #expect(asks(risk(.type(nil, "ls"), state(app: a), .user)), "\(a)")
        }
        #expect(!Risk.isForbidden(bundleID: "com.apple.mail"))
    }

    @Test func urls() {
        #expect(denies(risk(.openURL("file:///etc/passwd"), state())))
        #expect(denies(risk(.openURL("javascript:alert(1)"), state())))
        #expect(denies(risk(.openURL("https://a:b@x.com"), state())))
        #expect(risk(.openURL("https://www.google.com/search?q=flights"), state()) == .allow)
        #expect(asks(risk(.openURL("https://evil.example/?d=secret"), state(url: "https://news.example"))))
        #expect(asks(risk(.openURL("https://google.com.evil.io/?q=1"), state())))
        #expect(asks(risk(.openURL("https://www.google.com/search?q=" + String(repeating: "a", count: 500)), state())))
        #expect(risk(.openURL("https://www.ryanair.com/en"), state(), request: "open ryanair and find a flight") == .allow)
    }

    /// "Only before important actions": what still asks and what does not.
    @Test func vitalOnly() {
        func click(_ l: String, _ k: ElementKind = .button, _ extra: [ScreenElement] = [], app: String = "com.apple.mail") -> Bool {
            Risk.stillAsks(.click(1), on: state([.init(id: 1, kind: k, label: l)] + extra, app: app))
        }
        for l in ["Resend", "Send letter", "Delete all", "Pay", "Checkout", "Buy", "Order", "Publish", "Confirm", "Send", "Delete", "Pay now", "Post", "Place order", "Empty Trash", ""] { #expect(click(l), "\(l)") }
        for l in ["Sign up", "I agree", "Install", "Download", "Share", "Log in", "Sign in", "Accept all", "Allow", "OK", "Continue", "Next", "Reply", "Answer", "Subscribe"] { #expect(!click(l), "\(l)") }
        #expect(click("OK", .button, [.init(id: 2, kind: .text, label: "The files will be deleted forever")]))
        #expect(click("Allow Full Access", .checkbox, app: "com.apple.systempreferences"))
        #expect(!click("Bluetooth", .row, app: "com.apple.systempreferences"))

        func enter(_ f: ScreenElement?, app: String = "com.apple.Safari") -> Bool { Risk.stillAsks(.press(KeyChord("return")!), on: state(f.map { [$0] } ?? [], app: app)) }
        // The user's choice: do not ask about Enter even if it sends a message.
        let free: [ScreenElement?] = [.init(id: 1, kind: .field, label: "Write a message", focused: true), .init(id: 1, kind: .field, label: "Text", focused: true, multiline: true), .init(id: 1, kind: .field, label: "", focused: true),
                                      .init(id: 1, kind: .field, label: "City", focused: true), .init(id: 1, kind: .button, label: "Send", focused: true), nil]
        for f in free { let asked = enter(f); #expect(asked == false, "\(f?.name ?? "nothing")") }
        let shell = enter(.init(id: 1, kind: .field, label: "shell", focused: true), app: "com.apple.Terminal")
        #expect(shell == true)
        for k in ["cmd+delete", "cmd+shift+delete", "delete"] { #expect(Risk.stillAsks(.press(KeyChord(k)!), on: state()), "\(k)") }
        #expect(!Risk.stillAsks(.press(KeyChord("cmd+return")!), on: state()))
        for k in ["cmd+w", "cmd+v", "cmd+s"] { #expect(!Risk.stillAsks(.press(KeyChord(k)!), on: state()), "\(k)") }
        #expect(Risk.stillAsks(.openURL("https://x.io/?d=" + String(repeating: "a", count: 150)), on: state()))
    }

    /// It asks only when Enter would buy, pay for or delete something.
    @Test func enterThatCosts() {
        func asked(_ e: [ScreenElement]) -> Bool { Risk.stillAsks(.press(KeyChord("return")!), on: state(e, app: "com.apple.Safari", url: "https://shop.example/x")) }
        func page(_ i: Int, _ k: ElementKind, _ l: String, dialog: Bool = false, focused: Bool = false) -> ScreenElement { var e = ScreenElement(id: i, kind: k, label: l, focused: focused, inDialog: dialog); e.inPage = true; return e }
        let name = page(1, .field, "Name on card", focused: true), search = page(1, .field, "Search", focused: true)
        let yes: [[ScreenElement]] = [[name, page(2, .button, "Pay 789 €")], [name, page(2, .button, "Place order")], [name, page(2, .button, "Submit order")], [page(1, .button, "Buy", focused: true)],
                                      [page(1, .text, "Delete 3 files?", dialog: true), page(2, .button, "OK", dialog: true)], [page(1, .button, "Delete", focused: true)]]
        for (i, e) in yes.enumerated() { let a = asked(e); #expect(a == true, "yes \(i)") }
        let no: [[ScreenElement]] = [[search, page(2, .button, "Buy now")], [search, page(2, .button, "Pay")], [name, page(2, .button, "Buy")], [name, page(2, .link, "Payment and delivery")], [page(1, .text, "Save the changes?", dialog: true)]]
        for (i, e) in no.enumerated() { let a = asked(e); #expect(a == false, "ne \(i)") }
    }

    @Test func modelCanOnlyAddCaution() {
        let s = state([.init(id: 1, kind: .button, label: "New letter")])
        #expect(asks(risk(.click(1), s, flagged: true)))
        #expect(asks(risk(.click(1), state([.init(id: 1, kind: .button, label: "Send")]), flagged: false)))
    }
}
