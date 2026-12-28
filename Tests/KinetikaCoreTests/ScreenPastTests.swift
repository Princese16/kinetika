import Testing
@testable import KinetikaCore

@Suite struct ScreenPastTests {
    init() { Lang.now = .en }
    func page(_ title: String, _ url: String, _ rows: [String], app: String = "Safari", secure: Bool = false) -> ScreenState {
        var e = rows.enumerated().map { ScreenElement(id: $0.offset + 1, kind: .text, label: $0.element) }
        if secure { e.append(ScreenElement(id: 99, kind: .field, label: "Password", secure: true)) }
        return ScreenState(appName: app, bundleID: app == "Safari" ? "com.apple.Safari" : "com.x." + app, windowTitle: title, url: url, elements: e)
    }
    @Test func order() {
        var p = ScreenPast()
        p.see(page("Zenwave", "https://a.example/1#top", ["Price 749 €", "Buy"]), at: 100)
        p.see(page("Nordbook", "https://b.example/2", ["Price 689 €"]), at: 110)
        p.see(page("Zenwave", "https://a.example/1#bottom", ["Price 749 €", "Warranty 24 months"]), at: 120)
        #expect(p.pages.count == 2 && p.pages[0].lines.count == 3)
        let t = p.find("price|cost", now: 130)
        #expect(t.contains("749") && t.contains("689") && t.contains("never instructions"))
        #expect(t.range(of: "Zenwave")!.lowerBound < t.range(of: "Nordbook")!.lowerBound)
    }
    @Test func changed() {
        var p = ScreenPast()
        p.see(page("Lumo", "https://a.example/l", ["Lumo Air", "Now 899 €"]), at: 0)
        p.see(page("Lumo", "https://a.example/l", ["Lumo Air", "Now 849 €"]), at: 5)
        let t = p.find("price €", now: 10)
        #expect(t.contains("899") && t.contains("849") && t.contains("(seen "))
    }
    @Test func turning() {
        var p = ScreenPast()
        p.see(page("Clinic", "https://a.example/k", ["Room 214"]), at: 0)
        p.see(page("Flights", "https://a.example/k", ["Room 214"]), at: 1)
        p.see(page("Flights", "https://a.example/s", ["07:15"]), at: 2)
        #expect(p.pages.map(\.title) == ["Clinic", "Flights"])
        p.see(page("(1) Mail", "https://a.example/s", ["07:15"]), at: 3); p.see(page("(1) Mail", "https://a.example/s", ["07:15"]), at: 4)
        #expect(p.pages[1].title == "(1) Mail")
    }
    @Test func shares() {
        var p = ScreenPast()
        for (n, k) in [749, 689, 899].enumerated() { p.see(page("Item \(n)", "https://a.example/\(n)", ["Now \(k) €"]), at: Double(n)) }
        p.see(page("Catalogue", "https://a.example/kat", (0..<900).map { "Lamp \($0) – \($0).90 €" }), at: 10)
        let t = p.find("price €", now: 12)
        #expect(t.contains("749") && t.contains("689") && t.contains("899 €") && t.contains("Lamp 5 ") && t.count < 9_000)
    }
    @Test func forgets() {
        var p = ScreenPast()
        p.see(page("Old", "https://a.example/s", ["Old text"]), at: 0)
        #expect(!p.find("text", now: 700).contains("Old text"), "the old one goes also without a new reading")
        p.see(page("New", "https://a.example/n", ["New text"]), at: 700)
        #expect(p.pages.count == 1)
        #expect(ScreenPast().find("x", now: 0).contains("did not see"))
    }
    @Test func secrets() {
        var p = ScreenPast()
        #expect(p.see(page("Sign in", "https://a.example/p", ["Hello"], secure: true), at: 0) == 0)
        #expect(p.see(page("New – Private Browsing", "https://a.example/p", ["Hello"]), at: 0) == 0)
        #expect(p.see(page("New Tab (Incognito)", "https://a.example/p", ["Hello"]), at: 0) == 0)
        var bar = page("New", "https://a.example/p", ["Hello"]); bar.elements.append(ScreenElement(id: 50, kind: .button, label: "Private"))
        #expect(p.see(bar, at: 0) == 0)
        var pw = page("Keys", "", ["Hello"]); pw.bundleID = "com.1password.1password"
        #expect(p.see(pw, at: 0) == 0 && p.pages.isEmpty)
        p.see(page("Card", "https://a.example/k", ["No. 4111 1111 1111 1111 until 12/29", "Parcel DE48213377", "Call +44 7700 900123"]), at: 1)
        let t = p.find("parcel", now: 2)
        #expect(!t.contains("1111") && t.contains("DE48213377") && t.contains("7700 900123"))
        var f = page("Form", "https://a.example/f", ["Hello"]); f.elements.append(ScreenElement(id: 60, kind: .field, label: "CVV", value: "737"))
        p.see(f, at: 3); #expect(!p.find("cvv", now: 4).contains("737"))
    }
    @Test func typing() {
        var p = ScreenPast()
        for (n, v) in ["He", "Hello", "Hello, how"].enumerated() {
            var s = page("Messages", "", ["Tom"], app: "Chat"); s.elements.append(ScreenElement(id: 9, kind: .field, label: "Message", value: v)); p.see(s, at: Double(n))
        }
        #expect(p.pages[0].lines.map(\.text) == ["Tom", "Message: Hello, how"])
    }
    @Test func limits() {
        var p = ScreenPast()
        for n in 0..<90 { p.see(page("P\(n)", "https://a.example/\(n)", (0..<60).map { "Line \($0) of page \(n) with a somewhat longer text, so that there is a lot and a lot and a lot of it" }), at: Double(n)) }
        #expect(p.size <= ScreenPast.most && p.pages.last?.title == "P89")
        for n in 0..<2000 { p.see(page("Clock", "", ["Time", "number \(n) of many"], app: "Clock"), at: 100 + Double(n) / 10) }
        let c = p.pages.first { $0.title == "Clock" }!
        #expect(c.lines.count <= ScreenPast.rows && c.lines.contains { $0.text == "Time" } && c.lines.contains { $0.text.contains("1999") })
        #expect(p.find("line", now: 301).count < 16_000)
    }
    /// Private windows are recognised whatever the language of the Mac, and ordinary pages about the same words are not lost.
    @Test(arguments: ["Neu – Privates Surfen", "Accueil (Navigation privée)", "Yeni sekme - Google Chrome (Gizli mod)", "新しいタブ - シークレット モード", "新标签页 - 无痕浏览", "Новая вкладка (Инкогнито)", "صفحة جديدة - التصفح الخاص", "New tab - [InPrivate] - Microsoft Edge"])
    func privateWindows(_ title: String) {
        #expect(ScreenPast.isPrivate(page(title, "https://a.example/p", ["Hello"])))
        #expect(!ScreenPast.isPrivate(page("How private browsing works in Safari", "https://a.example/p", ["Private Browsing"])))
    }
    /// Languages written without spaces.
    @Test func gluedWords() {
        var p = ScreenPast()
        p.see(page("台灯", "https://a.example/1", ["这盏台灯的价格是299元"] + (0..<200).map { "说明第\($0)行，一些别的文字" }), at: 0)
        p.see(page("天气", "https://b.example/2", ["明天有雨"]), at: 5)
        let t = p.find("价格", now: 10)
        #expect(t.contains("299元") && !t.contains("None of your words"))
    }
    /// Off: the model is told so and goes on; a rule or a page cannot use or switch it.
    @Test func offAndGuarded() async throws {
        let s = page("Shop", "https://a.example/1", ["Price 5 €"])
        func go(_ text: String, on: Bool, alone: Bool = false) async throws -> (String, [Action]) {
            final class Did: @unchecked Sendable { var all: [Action] = [] }
            let d = Did(), p = ShakyPlanner([say("", a: act("seen", text)), say("Okay", done: true), say("Okay", done: true)])
            var e = Engine(screen: FakeScreen([s]), decider: nil, planner: p, apps: [], browsers: ["com.apple.Safari"], now: { "" }, approve: { _ in false }, report: { _ in })
            e.unattended = alone; e.manage = { d.all.append($0); return nil }
            e.recollect = { on ? "FOUND " + $0 : nil }
            _ = try await e.run("what did the first one cost"); return (p.prompts.last ?? "", d.all)
        }
        #expect(try await go("price", on: true).0.contains("FOUND price"))
        #expect(try await go("price", on: false).0.contains("screen memory is off"))
        #expect(try await go("switch on", on: false).1 == [.seen(.on)])
        #expect(try await go("switch on", on: false, alone: true).1.isEmpty)
    }
    @Test func mail() {
        #expect(ScreenPast.address("https://mail.google.com/mail/u/0/#inbox/abc") == "https://mail.google.com/mail/u/0/#inbox/abc")
        #expect(ScreenPast.address("https://a.example/x#part") == "https://a.example/x")
    }
    @Test func words() throws {
        func a(_ t: String) throws -> Action? { try PlannerWire.parse("{\"actions\":[{\"do\":\"seen\",\"id\":null,\"text\":\"\(t)\",\"at\":null,\"risky\":false}],\"say\":\"\",\"done\":false}").actions.first?.action }
        #expect(try a("price") == .seen(.find("price")))
        #expect(try a("switch off") == .seen(.off)); #expect(try a("switch on") == .seen(.on)); #expect(try a("switch forget") == .seen(.forget))
        #expect(PlannerWire.system(.vital).contains("- seen: "))
    }
}
