import CoreGraphics
import Foundation
import Testing
@testable import KinetikaCore

@Suite struct SketchTests {
    init() { Lang.now = .en }
    @Test func readsADiagram() throws {
        let s = try #require(Sketch("box 0 0 260 110 | You\nbox 420 0 260 110 blue fill | Kinetika\narrow 1 > 2 | you say\ntext 340 200 45 red | The end"))
        #expect(s.items.count == 4)
        #expect(s.items[0].text == "You" && s.items[0].tint == .green && !s.items[0].filled)
        #expect(s.items[1].tint == .blue && s.items[1].filled)
        guard case .line(let a, let b, let arrow) = s.items[2].form else { Issue.record("not an arrow"); return }
        // Straight, from the edge of one box to the other, with a gap.
        #expect(arrow && a == CGPoint(x: 268, y: 55) && b == CGPoint(x: 412, y: 55))
        #expect(s.items[3].form == .text(CGPoint(x: 340, y: 200), size: 45))
        #expect(s.bounds.width >= 680 && s.bounds.height > 200)
    }

    @Test func skipsWhatItCannotRead() {
        #expect(Sketch("") == nil)
        #expect(Sketch("good morning\nbox 1 2\nbox a b c d | x\nbox 0 0 -5 10") == nil)
        #expect(Sketch("arrow 1 > 2") == nil)
        #expect(Sketch("box 0 0 10 10 | a\narrow 1 > 9\narrow 1 > 1\nstar 1 1")?.items.count == 1)
        #expect(Sketch("box 0 0 nan inf | a") == nil)
        #expect(Sketch((0..<500).map { "box \($0) 0 10 10" }.joined(separator: "\n"))?.items.count == Sketch.most)
    }

    @Test func joinsShapesAnyWay() {
        let a = CGRect(x: 0, y: 0, width: 100, height: 50)
        let down = Sketch.join(a, CGRect(x: 20, y: 200, width: 100, height: 50))
        #expect(down.0.x == down.1.x && down.0.y == 58 && down.1.y == 192)
        let left = Sketch.join(CGRect(x: 300, y: 0, width: 100, height: 50), a)
        #expect(left.0 == CGPoint(x: 292, y: 25) && left.1 == CGPoint(x: 108, y: 25))
        let slant = Sketch.join(a, CGRect(x: 400, y: 400, width: 100, height: 50))
        #expect(!a.contains(slant.0) && slant.0.x < slant.1.x && slant.0.y < slant.1.y)
    }

    @Test func readsFreeLines() {
        let p = Sketch.path("M 10 10 L 50 10 l 0,20 H 5 V 0 Z M100-20c10 0 20 0 30 10")
        #expect(p.count == 2)
        #expect(p[0] == [CGPoint(x: 10, y: 10), CGPoint(x: 50, y: 10), CGPoint(x: 50, y: 30), CGPoint(x: 5, y: 30), CGPoint(x: 5, y: 0), CGPoint(x: 10, y: 10)])
        #expect(p[1].first == CGPoint(x: 100, y: -20))
        #expect(abs((p[1].last ?? .zero).x - 130) < 0.01 && abs((p[1].last ?? .zero).y + 10) < 0.01)
        #expect(Sketch.path("M 0 0 Q 50 100 100 0 T 200 0")[0].last == CGPoint(x: 200, y: 0))
        // A broken line stops nothing.
        for bad in ["", "M", "L", "M 1", "M 0 0 C 1 2 3", "Z Z Z", "M 0 0 L 5 5 X 9", "5 5 5", "M 0 0 Z 5 5"] { _ = Sketch.path(bad) }
        #expect(Sketch.path("M 0 0 L 5 5 L 9")[0].count == 2)
    }

    @Test func marksTakeColourAndLabel() {
        #expect(Mark.split("Dark mode || red || Turn on here").text == "Dark mode")
        #expect(Mark.split("Dark mode || red || Turn on here").tint == .red)
        #expect(Mark.split("Dark mode || Turn on here").note == "Turn on here")
        #expect(Mark.split("|| blue").text == nil && Mark.split("|| blue").tint == .blue)
        #expect(Mark.split("a | b").text == "a | b")
        #expect(Mark.split(nil).text == nil)
    }

    private func plan(_ actions: String) throws -> [Action] {
        try PlannerWire.parse(#"{"say":"","done":true,"look":false,"actions":[\#(actions)]}"#).actions.map(\.action)
    }

    @Test func modelCanTickCrossAndDraw() throws {
        #expect(try plan(#"{"do":"check","id":3,"text":null,"at":null}"#) == [.mark(Mark(.check, id: 3))])
        #expect(try plan(#"{"do":"cross","id":null,"text":"Insurance || not yet","at":null}"#) == [.mark(Mark(.cross, text: "Insurance", note: "not yet"))])
        #expect(try plan(#"{"do":"circle","id":null,"text":"240 € || red","at":null}"#) == [.mark(Mark(.circle, text: "240 €", tint: .red))])
        #expect(try plan(#"{"do":"sketch","id":null,"text":"box 0 0 100 50 | A","at":null}"#) == [.sketch(Sketch("box 0 0 100 50 | A")!, at: nil)])
        #expect(try plan(#"{"do":"sketch","id":null,"text":"box 0 0 100 50 | A","at":[100,100,500,500]}"#) == [.sketch(Sketch("box 0 0 100 50 | A")!, at: [100, 100, 500, 500])])
    }

    @Test func drawingNeverAsks() {
        let s = ScreenState(appName: "Notes", bundleID: "com.apple.Notes")
        for a in [Action.sketch(Sketch("box 0 0 9 9 | Delete all")!, at: nil), .mark(Mark(.check, text: "Buy now"))] { #expect(a.isOverlay); #expect(Risk.assess(a, on: s, origin: .planner, request: "draw") == .allow) }
    }

    @Test func modelSeesItsOwnSketch() {
        let s = ScreenState(appName: "Notes", bundleID: "com.apple.Notes")
        #expect(Drawn.lines([Drawn(.highlight, .zero, sketch: "box 0 0 9 9 | A")], on: s)[0].contains("box 0 0 9 9 | A"))
        #expect(Drawn.lines([Drawn(.circle, CGRect(x: 0, y: 0, width: 9, height: 9), note: "here")], on: s)[0].contains("here"))
    }

    @Test func labelledUnderlinesStayApart() {
        let s = ScreenState(appName: "Notes", bundleID: "x", elements: [.init(id: 1, kind: .text, label: "good morning")])
        func u(_ t: String, _ n: String? = nil, _ c: Tint? = nil) -> PlannedAction { PlannedAction(action: .mark(Mark(.underline, text: t, tint: c, note: n)), risky: false) }
        #expect(Mark.joined([u("good"), u("morning")], on: s).count == 1)
        #expect(Mark.joined([u("good", "a"), u("morning")], on: s).count == 2)
        #expect(Mark.joined([u("good", nil, .red), u("morning")], on: s).count == 2)
    }

    @Test func addsWithoutTouchingTheRest() throws {
        let grid = "line 200 0 200 600\nline 400 0 400 600\nline 0 200 600 200\nline 0 400 600 400"
        let next = try #require(Sketch.revised(grid, changed: "line 230 230 370 370 red\nline 370 230 230 370 red\noval 30 30 140 140"))
        let a = try #require(Sketch(grid)), b = try #require(Sketch(next))
        #expect(next.hasPrefix(grid + "\n"))
        #expect(b.same(as: a) == [0, 1, 2, 3, nil, nil, nil] && b.continues(a))
        // Even if the model sends everything again, the rest is recognised.
        #expect(try #require(Sketch("oval 30 30 140 140\n" + grid)).same(as: a) == [nil, 0, 1, 2, 3])
        #expect(!(try #require(Sketch("box 0 0 9 9\nbox 20 0 9 9"))).continues(a))
        #expect(Sketch.revised(grid, changed: "line 200 0 200 600") == nil)
        #expect(Sketch.revised(grid, changed: "- star 9") == nil)
        #expect(Sketch.revised("box 0 0 9 9", changed: "- box 0 0 9 9") == "")
    }

    @Test func rubbingOutKeepsArrowsRight() throws {
        let old = "box 0 0 260 110 | You\nbox 420 0 260 110 | Kinetika\narrow 1 > 2 | you say"
        #expect(Sketch.revised(old, changed: "box 840 0 260 110 | Base\narrow 2 > 3") == old + "\nbox 840 0 260 110 | Base\narrow 2 > 3")
        // When the first shape is erased its arrows go away and the others are numbered again.
        #expect(Sketch.revised(old + "\nbox 840 0 260 110 | Base\narrow 2 > 3", changed: "- box 0 0 260 110") == "box 420 0 260 110 | Kinetika\nbox 840 0 260 110 | Base\narrow 1 > 2")
        #expect(Sketch.revised(old, changed: "- box 420 0\nbox 420 0 260 110 red | Kinetika\narrow 1 > 3 | you say") == "box 0 0 260 110 | You\nbox 420 0 260 110 red | Kinetika\narrow 1 > 2 | you say")
        // A repainted door does not cover the handle.
        #expect(Sketch.revised("box 0 0 50 90 purple fill\noval 40 40 5 5\nbox 90 0 9 9\narrow 1 > 3", changed: "- box 0 0 50 90\nbox 0 0 50 90 red fill") == "box 0 0 50 90 red fill\noval 40 40 5 5\nbox 90 0 9 9\narrow 1 > 3")
    }

    @Test func engineAddsToWhatIsDrawn() async throws {
        final class Hand: Planner, @unchecked Sendable {
            func complete(system: String, prompt: String, image: Data?, tier: Tier) async throws -> String { #"{"say":"","done":true,"look":false,"actions":[{"do":"sketchadd","id":null,"text":"oval 0 0 9 9","at":null}]}"# }
        }
        final class Page: Screen, @unchecked Sendable {
            var did: [Action] = []
            func snapshot() async throws -> ScreenState { ScreenState(appName: "Notes", bundleID: "com.apple.Notes", windowTitle: "x", elements: []) }
            func perform(_ a: Action, on s: ScreenState) async -> ActionResult { did.append(a); return .done }
            func settle(after: Action) async {}
        }
        for (on, want) in [("box 0 0 50 50", "box 0 0 50 50\noval 0 0 9 9"), (nil, "oval 0 0 9 9")] as [(String?, String)] {
            let page = Page()
            var e = Engine(screen: page, decider: nil, planner: Hand(), apps: [], browsers: [], now: { "" }, approve: { _ in true }, report: { _ in })
            e.drawn = { on.map { [Drawn(.highlight, .zero, sketch: $0)] } ?? [] }
            #expect(try await e.run("I put a nought in the corner").ok)
            #expect(page.did == [.sketch(Sketch(want)!, at: nil)])
        }
    }
}
