import CoreGraphics
import Testing
@testable import KinetikaCore

@Suite struct PartsTests {
    init() { Lang.now = .en }
    let window = CGRect(x: 54, y: 56, width: 1330, height: 795)
    // The real places of the lists in a Discord window.
    let lists = [CGRect(x: 54, y: 89, width: 72, height: 712), CGRect(x: 126, y: 139, width: 191, height: 658), CGRect(x: 318, y: 139, width: 785, height: 662), CGRect(x: 1120, y: 139, width: 264, height: 712)]
    func row(_ id: Int, _ name: String, _ x: Int, _ y: Int, _ kind: ElementKind = .button) -> ScreenElement {
        var e = ScreenElement(id: id, kind: kind, label: name, x: x, y: y); e.width = 100; e.height = 30; return e
    }

    @Test func discordHasFourColumns() {
        #expect(Parts.choose(lists, in: window) == [0, 1, 2, 3])
        // A frame around everything and a repeated inner list do not count.
        #expect(Parts.choose([window.insetBy(dx: 70, dy: 0)] + lists + [lists[1].insetBy(dx: 4, dy: 4)], in: window) == [1, 2, 3, 4])
        // A simple page with one wide list is not divided.
        #expect(Parts.choose([CGRect(x: 300, y: 100, width: 800, height: 700)], in: window).isEmpty)
    }

    @Test func modelSeesPartsGuideAndDrawings() {
        var e = [row(1, "Void Spell", 60, 200), row(2, "Staff VC 1 (voice channel)", 134, 350), row(3, "Hello", 400, 300, .text), row(4, "Message #staff-chat", 390, 815, .field)]
        #expect(Parts.mark(&e, columns: lists, in: window).map(\.id) == [5, 6, 7, 8])
        #expect(e.map(\.part) == [5, 6, 7, 0, 0, 0, 0, 0])
        let s = ScreenState(appName: "Discord", bundleID: "com.hnc.Discord", elements: e)
        let drawn = Drawn.lines([Drawn(.circle, CGRect(x: 134, y: 350, width: 100, height: 30)), Drawn(.circle, lists[1].insetBy(dx: 3, dy: 3))], on: s)
        #expect(drawn[0].contains("2 button") && drawn[0].contains("in part 6"))
        #expect(drawn[1].contains("part 6"))
        let p = PlannerWire.prompt(request: "find voice", state: s, drawn: drawn, history: [], apps: [], now: "")
        #expect(p.contains("[part 6: column 2 of 4 from the left, narrow]\n2 button"))
        #expect(p.contains("[outside the parts]\n4 field") && p.contains("[part 8:") && p.contains("voice channel joins it") && p.contains("drawings"))
        #expect(!PlannerWire.prompt(request: "x", state: ScreenState(appName: "Mail", bundleID: "com.apple.mail"), history: [], apps: [], now: "").contains("Discord"))
        #expect(Risk.assess(.click(6), on: s, origin: .planner, request: "x") != .allow)
    }

    /// The changes are applied from the end, as the app does it.
    func apply(_ h: [Hunk], _ s: String) -> String {
        var u = Array(s.utf16)
        for x in h.reversed() { #expect(String(decoding: u[x.at..<x.at + x.old.utf16.count], as: UTF16.self) == x.old); u.replaceSubrange(x.at..<x.at + x.old.utf16.count, with: Array(x.new.utf16)) }
        return String(decoding: u, as: UTF16.self)
    }

    @Test func onlyTheDifferenceIsTyped() throws {
        let add = try #require(Hunk.between("Hello", "Hello, come tomorrow\nKisses"))
        #expect(add.count == 1 && add[0].old.isEmpty && add[0].after == 0)
        let fix = try #require(Hunk.between("Hello, mum, tomorrow comming 😀 later.", "Hello, mum, tomorrow coming 😀 later."))
        #expect(fix.map(\.old) == ["comming"] && fix[0].new == "coming" && fix[0].after == 9 && fix[0].lead == "tomorrow ")
        for (a, b) in [("one two three four", "one three four"), ("Hello, mum. Coming", "Hi, mum! Coming later"), ("a b c d e f g", "a X c d Y f g h"), ("line\nsecond 👨‍👩‍👧 third", "line\nnew second 👨‍👩‍👧 third")] {
            #expect(apply(try #require(Hunk.between(a, b)), a) == b)
        }
        #expect(Hunk.between("tas pats", "tas pats") == [])
        #expect(Hunk.between("", "Hello") == nil && Hunk.between(" \n", "Hello") == nil)
        #expect(Hunk.between("a completely different old sentence about weather", "Good morning, I am writing because of our contract") == nil)
    }
}

@Suite struct FindingTests {
    init() { Lang.now = .en }
    @Test func aMentionIsNotTheThingItself() {
        for s in ["Tester Vc1 (voice channel), 2 members", "Tester Vc1", "unread, tester vc1 (voice channel)", "🔊 | Tester Vc1 (voice channel)"] { #expect(Parts.names(s, ["Tester Vc1"]), "\(s)") }
        for s in ["In voice (Tester Vc1)", "joey, Online In voice (Tester Vc1) Tester Vc1", "VC 1 (voice channel), Kamick"] { #expect(!Parts.names(s, ["Tester Vc1"]), "\(s)") }
    }

    @Test func theSameSearchIsNotRepeatedBlindly() async throws {
        let find = #"{"do":"find","id":null,"text":"Tester Vc1"}"#
        // It does not do the same a second time but tells the model, which finds another way.
        var p = FakePlanner([say("", a: find), say("", a: find), say("", a: #"{"do":"find","id":1,"text":"Tester Vc1"}"#), say("Here.", done: true)])
        var s = FakeScreen([mail])
        var e = Engine(screen: s, decider: nil, planner: p, apps: [], browsers: [], now: { "2026-12-23" }, approve: { _ in true }, report: { _ in })
        #expect(try await e.run("Find Tester Vc1").ok)
        #expect(s.done.count == 2)
        #expect(p.prompts.contains { $0.contains("it cannot help") })
        // It still cannot find it: it stops after several attempts instead of searching without end.
        p = FakePlanner([say("", a: find)])
        s = FakeScreen([mail], results: Array(repeating: .failed("Not found"), count: 50))
        e = Engine(screen: s, decider: nil, planner: p, apps: [], browsers: [], now: { "2026-12-23" }, approve: { _ in true }, report: { _ in })
        #expect(try await !e.run("Find Tester Vc1").ok)
        #expect(s.done.count <= 3 && p.prompts.count <= 5)
    }
}
