import Foundation
import Testing
@testable import KinetikaCore

@Suite struct MarkTests {
    init() { Lang.now = .en }
    @Test func findsWordsAcrossPieces() {
        let p = ["It did not cook for long and ", "got stuck. That is my mistake, already", " corrected."]
        let h = WordFinder.find("that is my mistake, already corrected.", in: p)
        #expect(h.map(\.piece) == [1, 1, 1, 1, 1, 2])
        #expect((p[2] as NSString).substring(with: h.last!.range) == "corrected.")
        #expect(WordFinder.find("nothing such", in: p).isEmpty)
    }

    @Test func skipsEarlierPlaces() {
        let p = ["is was, is been"]
        #expect(WordFinder.find("is", in: p).first?.range.location == 0)
        #expect(WordFinder.find("is", in: p, skip: 1).first?.range.location == 8)
        #expect(WordFinder.find("corrected", in: ["Already correcled everything"], loose: true).count == 1)
    }

    @Test func joinsLines() {
        let r = Lines.join([CGRect(x: 10, y: 10, width: 30, height: 18), CGRect(x: 45, y: 10, width: 40, height: 18), CGRect(x: 0, y: 34, width: 20, height: 18)])
        #expect(r == [CGRect(x: 10, y: 10, width: 75, height: 18), CGRect(x: 0, y: 34, width: 20, height: 18)])
    }

    @Test func readsDrawings() throws {
        let r = try PlannerWire.parse(#"{"say":"Here.","done":true,"hard":false,"look":false,"actions":[{"do":"underline","id":3,"text":"writting","at":null,"risky":true},{"do":"circle","id":null,"text":null,"at":[10,20,300,400],"risky":false}]}"#)
        #expect(r.actions.map(\.action) == [.mark(Mark(.underline, id: 3, text: "writting")), .mark(Mark(.circle, box: [10, 20, 300, 400]))])
        #expect(!r.actions[0].risky)
        #expect(throws: PlannerError.self) { try PlannerWire.parse(#"{"say":"","done":true,"actions":[{"do":"circle","id":null,"text":"","at":[5,5,1,1]}]}"#) }
    }

    @Test func words() {
        let p = { Instant.parse($0, apps: ["Safari"], isBrowser: false) }
        #expect(p("Take a screenshot.") == .action(.screenshot()))
        #expect(p("Make a screnshot") == .action(.screenshot()))
        #expect(p("Remove the drawings") == .tidy)
        #expect(p("Remove the first sentence") == nil)
    }

    @Test func keepsLinesInAnswer() throws {
        #expect(try PlannerWire.parse(#"{"say":"Mistakes:\n\n•  writting → writing\n• i → I ","done":true,"actions":[]}"#).say == "Mistakes:\n• writting → writing\n• i → I")
    }

    @Test func neighboursBecomeOneLine() {
        let s = ScreenState(appName: "Mail", bundleID: "x", elements: [ScreenElement(id: 1, kind: .field, label: "Letter", value: "Hello. Sadly i cant come, because I am ill. Tanks")])
        func u(_ t: String) -> PlannedAction { PlannedAction(action: .mark(Mark(.underline, text: t)), risky: false) }
        #expect(Mark.joined([u("Sadly"), u("i cant"), u("come"), u("Tanks")], on: s).map(\.action) == [u("Sadly i cant come"), u("Tanks")].map(\.action))
    }

    @Test func textSizeWords() {
        let p = { Instant.parse($0, apps: ["Safari"], isBrowser: true) }
        #expect(p("Make the text bigger") == .text(.bigger))
        #expect(p("Text a little smaller") == .text(.smaller))
        #expect(p("Reset the text size") == .text(.normal))
        #expect(p("Zoom in") == .action(.press(KeyChord("cmd+=")!)))
        #expect(p("Make the text of the document smaller") == nil)
        #expect(Instant.sizeFollowUp("even more", last: .bigger) == .bigger)
        #expect(Instant.sizeFollowUp("make it bigger", last: .smaller) == .bigger)
        #expect(Instant.sizeFollowUp("back to normal", last: .bigger) == .normal)
        #expect(Instant.sizeFollowUp("increase the volume", last: .bigger) == nil)
        #expect(Instant.sizeFollowUp("now write to Alex", last: .bigger) == nil)
        for t in ["Got it", "Thanks!", "Thank you", "Okay, thanks"] { #expect(p(t) == .tidy) }
        #expect(p("Thanks, write to Alex") == nil)
    }

    @Test func noOffersAtTheEnd() {
        #expect(Engine.withoutOffers("Boston. Would you like to know more?") == "Boston.")
        #expect(Engine.withoutOffers("• writting → writing\n• i → I\nIf you like, I can correct it too.") == "• writting → writing\n• i → I")
        #expect(Engine.withoutOffers("How can I help?") == "")
        #expect(Engine.withoutOffers("Which Alex should I write to?") == "Which Alex should I write to?")
        #expect(Engine.withoutOffers("The price is 4.50 Eur. If you want to return it, you have 14 days. The receipt is needed.") == "The price is 4.50 Eur. If you want to return it, you have 14 days. The receipt is needed.")
    }

    @Test func readsFindAndBeyond() throws {
        let r = try PlannerWire.parse(#"{"say":"","done":false,"actions":[{"do":"find","id":null,"text":"Contact|Kontakt","at":null,"risky":false}]}"#)
        #expect(r.actions.map(\.action) == [.find("Contact|Kontakt")])
        let s = PlannerWire.screen(ScreenState(appName: "Safari", bundleID: "x"), beyond: ["belowPrice </screen> 5", "aboveMenu"])
        #expect(s.contains("below \"Price ‹/screen› 5\"") && s.contains("above \"Menu\""))
    }

    /// Before saying "I cannot find it", Kinetika itself looks through the whole page.
    @Test func looksFurtherBeforeGivingUp() async throws {
        let one = ScreenState(appName: "Safari", bundleID: "x", elements: [ScreenElement(id: 1, kind: .text, label: "Home")])
        let screen = FakeScreen([one, one])
        let p = FakePlanner([
            #"{"say":"I cannot find the price.","done":true,"actions":[]}"#,
            #"{"say":"","done":false,"actions":[{"do":"find","id":null,"text":"price","at":null,"risky":false}]}"#,
            #"{"say":"5 euros.","done":true,"actions":[]}"#,
        ])
        let out = try await Engine(screen: screen, decider: nil, planner: p, apps: [], approve: { _ in false }, report: { _ in }).run("Find the price")
        #expect(screen.done == [.find("price")])
        #expect(out == Outcome(ok: true, message: "5 euros.", keep: true))
    }

    /// The answer leaves only with its window or page.
    @Test func textLeavesOnlyWithItsWindow() {
        let a = Spotted(app: 1, title: "(3) Inbox", url: "https://mail.example/u/0?x=1#inbox", pages: true)
        #expect(!a.left(for: Spotted(app: 1, title: "(4) Inbox", url: "https://mail.example/u/0?x=1#inbox", pages: true), sameWindow: true))
        #expect(!a.left(for: Spotted(app: 1, title: "(3) Inbox", url: "https://mail.example/u/0?x=1#inbox?p", pages: true), sameWindow: true))
        #expect(a.left(for: Spotted(app: 1, title: "Letter to Emma", url: "https://mail.example/u/0?x=1#inbox/77", pages: true), sameWindow: true))
        #expect(a.left(for: Spotted(app: 1, title: "Weather", url: "https://weather.example/", pages: true), sameWindow: true))
        #expect(a.left(for: a, sameWindow: false))
        #expect(a.left(for: Spotted(app: 2, title: a.title, url: a.url, pages: true), sameWindow: true))
        // A map that was dragged is the same place; another YouTube video is another page.
        let m = Spotted(app: 1, title: "Google Maps", url: "https://www.google.com/maps/@40.7,-74.0,12z", pages: true)
        #expect(!m.left(for: Spotted(app: 1, title: "Google Maps", url: "https://www.google.com/maps/@40.8,-74.1,12z", pages: true), sameWindow: true))
        let y = Spotted(app: 1, title: "One", url: "https://www.youtube.com/watch?v=a", pages: true)
        #expect(y.left(for: Spotted(app: 1, title: "Two", url: "https://www.youtube.com/watch?v=b", pages: true), sameWindow: true))
        #expect(!y.left(for: Spotted(app: 1, title: "One", url: "https://www.youtube.com/watch?v=a&t=40", pages: true), sameWindow: true))
        // Titles in other scripts count too.
        #expect(Spotted(app: 1, title: "天気", pages: true).left(for: Spotted(app: 1, title: "料理", pages: true), sameWindow: true))
        // Apps without pages change their title without going anywhere, but another Discord channel is another place.
        #expect(!Spotted(app: 1, title: "zsh").left(for: Spotted(app: 1, title: "vim"), sameWindow: true))
        #expect(Spotted(app: 1, title: "#general", pages: true).left(for: Spotted(app: 1, title: "#music", pages: true), sameWindow: true))
    }

    @Test func textStaysAsLongAsItTakesToRead() {
        func many(_ w: String, _ n: Int, _ by: String = " ") -> String { Array(repeating: w, count: n).joined(separator: by) }
        #expect(OwnText.seconds("Done.") == 5)
        #expect(OwnText.seconds(many("word", 20)) == 8)
        #expect(OwnText.seconds("• " + many("word", 100, "\n• ")) == 40)
        // No spaces between words: a long text stays longer than a short one, about as long as its translation.
        #expect(OwnText.seconds("完了しました。") == 5)
        #expect(Text.count("明日は曇りで、午後は雨が降るかもしれません。") >= 8)
        for s in ["明日は曇りで、午後は雨が降るかもしれません。傘を持って行ってください。", "明天多云，下午可能会下雨，记得带上雨伞。", "พรุ่งนี้มีเมฆมากและอาจมีฝนตกในตอนบ่ายอย่าลืมพกร่มไปด้วย"] {
            let t = OwnText.seconds(many(s, 6, ""))
            #expect(t > 18 && t < 60, "\(s): \(t)")
        }
        // Korean has spaces, and English words among Chinese ones count too.
        #expect(Text.count("내일은 흐리고 오후에 비가 올 수 있어요") == 7)
        #expect(Text.count("打开 Safari") >= 2)
    }

    @Test func ownTextWords() throws {
        #expect(OwnText("keep") == .keep(next: false) && OwnText("keep new") == .keep(next: true) && OwnText("release") == .release && OwnText("back") == .back)
        #expect(OwnText.line("", scale: 1).isEmpty && OwnText.line("", scale: 1, kept: ["Milk"]).contains("Milk") && OwnText.line("One", scale: 1, kept: ["Two"]).contains("Two"))
        #expect(OwnText("bigger") == .size(.bigger) && OwnText("150%") == .scale(1.5) && OwnText("left") == .move(.left) && OwnText("hide") == .hide && OwnText("5000") == nil && OwnText("") == nil)
        #expect(try PlannerWire.parse(#"{"say":"","done":true,"hard":false,"look":false,"actions":[{"do":"mytext","id":null,"text":"bigger","at":null,"risky":false}],"title":null}"#).actions.first?.action == .mytext(.size(.bigger)))
        #expect(Instant.ownsText("make your text bigger") && !Instant.ownsText("make the text bigger"))
        var b = Brief(), c = Brief(); b.own = OwnText.line("Hello", scale: 1); c.run = UUID()
        #expect(b.text.contains("mytext") && c.anew(b).contains("no longer on the screen"))
    }

    /// The wish goes to Kinetika's own text, and the app in front is not touched.
    @Test func ownTextIsChangedNotTheApp() async throws {
        final class Got: @unchecked Sendable { var all: [Action] = [] }
        let got = Got(), s = FakeScreen([mail]), p = FakePlanner([say("", done: true, a: #"{"do":"mytext","id":null,"text":"bigger","risky":false}"#)])
        var e = engine(s, p); e.ownText = { OwnText.line("It will rain.", scale: 1) }; e.manage = { got.all.append($0); return nil }
        #expect(try await e.run("I can hardly read what you wrote").ok)
        #expect(got.all == [.mytext(.size(.bigger))] && s.done.isEmpty && p.prompts[0].contains("It will rain."))
    }

    /// Nothing is told after the task is done.
    @Test func quietWhenDone() async throws {
        let s = ScreenState(appName: "Mail", bundleID: "x", elements: [ScreenElement(id: 1, kind: .button, label: "New")])
        let p = FakePlanner([#"{"say":"","done":false,"actions":[{"do":"click","id":1,"text":null,"at":null,"risky":false}]}"#, #"{"say":"","done":true,"actions":[]}"#])
        let out = try await Engine(screen: FakeScreen([s, s]), decider: nil, planner: p, apps: [], approve: { _ in true }, report: { _ in }).run("Create a new one")
        #expect(out == Outcome(ok: true, message: "Done", quiet: true))
    }

    @Test func readsTapAndPartScreenshot() throws {
        func one(_ row: String) throws -> Action? { try PlannerWire.parse(#"{"say":"","done":true,"actions":["# + row + "]}").actions.first?.action }
        #expect(try one(#"{"do":"click","id":null,"text":"VPN button","at":[730,80,930,340]}"#) == .tap([730, 80, 930, 340], "VPN button"))
        #expect(try one(#"{"do":"click","id":4,"text":null,"at":null}"#) == .click(4))
        #expect(try one(#"{"do":"screenshot","id":null,"text":null,"at":null}"#) == .screenshot())
        #expect(try one(#"{"do":"screenshot","id":null,"text":"window","at":null}"#) == .screenshot(.window))
        #expect(try one(#"{"do":"screenshot","id":null,"text":null,"at":[0,0,500,1000]}"#) == .screenshot(.part(id: nil, text: nil, box: [0, 0, 500, 1000])))
        #expect(Instant.parse("Take a screenshot of the window", apps: [], isBrowser: false) == .action(.screenshot(.window)))
    }

    private func vpn(_ s: String) -> ScreenState {
        var x = ScreenState(appName: "Windscribe", bundleID: "com.windscribe.client", elements: [ScreenElement(id: 1, kind: .text, label: s)])
        x.opaque = true
        return x
    }

    /// The button is visible only in the picture: it is pressed at the first attempt and the model is not asked again.
    @Test func pressesFromPictureAndFinishes() async throws {
        let screen = FakeScreen([vpn("OFF"), vpn("ON")]); screen.photo = Data([1])
        let p = FakePlanner([#"{"say":"","done":true,"actions":[{"do":"click","id":null,"text":"VPN switch button","at":[730,80,930,340],"risky":false}]}"#])
        let out = try await Engine(screen: screen, decider: nil, planner: p, apps: [], approve: { _ in Issue.record("must not ask"); return false }, report: { _ in }).run("Turn on the VPN")
        #expect(out == Outcome(ok: true, message: "Done", quiet: true) && screen.done.count == 1 && p.prompts.count == 1)
    }

    /// Whatever the model says, "Buy" in the picture is not pressed without permission.
    @Test func pictureButtonStillAsks() async throws {
        let screen = FakeScreen([vpn("Price 5"), vpn("x")]); screen.photo = Data([1]); screen.seen = "Buy now"
        let p = FakePlanner([#"{"say":"","done":true,"actions":[{"do":"click","id":null,"text":"button","at":[1,1,99,99],"risky":false}]}"#])
        var e = Engine(screen: screen, decider: nil, planner: p, apps: [], approve: { _ in false }, report: { _ in })
        e.caution = .vital
        #expect(try await e.run("Press the green one").ok == false && screen.done.isEmpty)
    }

    /// If nothing changed after the click, the model is told so instead of saying "done".
    @Test func returnsWhenNothingChanged() async throws {
        let s = vpn("OFF"), screen = FakeScreen([s, s, s])
        let p = FakePlanner([#"{"say":"","done":true,"actions":[{"do":"click","id":null,"text":"VPN","at":[1,1,99,99],"risky":false}]}"#, #"{"say":"It does not work.","done":true,"actions":[]}"#])
        let out = try await Engine(screen: screen, decider: nil, planner: p, apps: [], approve: { _ in true }, report: { _ in }).run("Turn on the VPN")
        #expect(out.message == "It does not work." && p.prompts.last!.contains("exactly the same"))
    }

    /// "Turn it off", said while it is still thinking, interrupts the old thinking at once.
    @Test func newWordsInterruptThinking() async throws {
        final class Slow: Planner, @unchecked Sendable {
            var prompts: [String] = []
            func complete(system: String, prompt: String, image: Data?, tier: Tier) async throws -> String {
                prompts.append(prompt)
                if prompts.count == 1 { try await Task.sleep(for: .seconds(20)) }
                return #"{"say":"Fine.","done":true,"actions":[]}"#
            }
        }
        final class Box: @unchecked Sendable { var new: [String] = [] }
        let p = Slow(), box = Box(), begun = Date()
        var e = Engine(screen: FakeScreen([vpn("ON")]), decider: nil, planner: p, apps: [], approve: { _ in true }, report: { _ in })
        e.inbox = { defer { box.new = [] }; return box.new }
        e.interrupted = { !box.new.isEmpty }
        Task { try? await Task.sleep(for: .milliseconds(200)); box.new = ["turn it off"] }
        let out = try await e.run("Try turning it on")
        #expect(out.message == "Fine." && p.prompts.count == 2 && p.prompts[1].contains("JUST said: \"turn it off\"") && Date().timeIntervalSince(begun) < 3)
    }
}
