import CoreGraphics
import Carbon.HIToolbox
import Foundation
import Testing
@testable import KinetikaCore
@testable import KinetikaKit

@Suite struct WhiteboardTests {
    static let json = ##"{"type":"excalidraw/clipboard","elements":[{"id":"A","type":"rectangle","x":0,"y":0,"width":200,"height":90,"strokeColor":"#1971c2","backgroundColor":"#a5d8ff"},{"id":"t","type":"text","containerId":"A","text":"Sta\nrt","originalText":"Start","x":1,"y":1,"width":9,"height":9},{"id":"B","type":"ellipse","x":400,"y":0,"width":200,"height":90,"strokeColor":"#1e1e1e","backgroundColor":"transparent"},{"id":"R","type":"arrow","x":205,"y":45,"width":190,"height":0,"points":[[0,0],[190,0]],"startBinding":{"elementId":"A"},"endBinding":{"elementId":"B"},"strokeColor":"#1e1e1e"}]}"##
    let board = BoardRead(place: "x", items: BoardRead.items(json)!, chosen: ["B"])

    @Test func readsBoardAsLines() {
        #expect(board.lines == ["3 things, they take up x 0 to 600, y 0 to 90", "1 box 0 0 200 90 blue fill | Start", "2 oval 400 0 200 90 (selected by the user)", "3 arrow 1 > 2"])
        #expect(BoardRead.items("hello") == nil && BoardRead(place: "", items: []).lines.count == 1)
    }
    @Test func newThingsAndArrows() {
        let p = BoardPlan("a box 0 200 200 90 green fill | New\nb diamond 400 200 200 120 | Ok?\narrow a > b | yes\narrow 1 > a red\ntext 100 -50 36 | Heading\nnonsense", on: board)
        #expect(p.shapes.count == 3 && p.links == [.init(from: .new(0), to: .new(1), arrow: true, tint: .black, text: "yes"), .init(from: .old("A"), to: .new(0), arrow: true, tint: .red, text: "")] && p.bad == ["nonsense"])
        let e = BoardPlan("box 0 0 200 90 | A\nbox 300 0 200 90 | B\narrow 1 > 2", on: BoardRead(place: "", items: []))
        #expect(e.links == [.init(from: .new(0), to: .new(1), arrow: true, tint: .black, text: "")] && e.bad.isEmpty)
        #expect(BoardPlan.paste(p.shapes[0]).contains("excalidraw-api/clipboard") && BoardPlan.paste(p.shapes[0]).contains("New"))
    }
    @Test func changesTouchOnlyWhatChanges() {
        let p = BoardPlan("1 box 50 0 200 90 blue fill | Start\n2 red\n2 | Word\n- 3", on: board)
        #expect(p.changes == [.init(id: "A", origin: CGPoint(x: 50, y: 0)), .init(id: "B", tint: .red), .init(id: "B", text: "Word")] && p.delete == ["R"] && !p.wipes(board))
        #expect(BoardPlan("1 box 0 0 200 90 blue fill | Start", on: board).isEmpty)
        #expect(BoardPlan("- all", on: board).wipes(board) && BoardPlan("- 1 2 3", on: board).wipes(board) && BoardPlan.deletes("- 1") && !BoardPlan.deletes("box 0 0 1 1 | a - b"))
        #expect(BoardPlan("3 arrow 2 > 1", on: board).delete == ["R"] && BoardPlan("9 red", on: board).bad == ["9 red"])
    }
    @Test func shapesGrowForLongWords() {
        #expect(BoardPlan.fitted(CGRect(x: 0, y: 0, width: 100, height: 40), "A very long name that does not fit", .box).height > 80)
        #expect(BoardPlan.fitted(CGRect(x: 0, y: 0, width: 200, height: 90), "Short", .box) == CGRect(x: 0, y: 0, width: 200, height: 90))
        let (a, b) = BoardPlan.edges(CGRect(x: 0, y: 0, width: 100, height: 50), CGRect(x: 300, y: 0, width: 100, height: 50)); #expect(a == CGPoint(x: 105, y: 25) && b == CGPoint(x: 295, y: 25))
    }
    @Test func checksTheResult() {
        let p = BoardPlan("- 3\n1 | Other", on: board)
        #expect(p.missing(before: board, after: board).count == 2)
        var after = board; after.items.removeLast(); after.items[0].text = "Other"
        #expect(p.missing(before: board, after: after).isEmpty)
    }
    @Test func arrowWithoutAHeadIsALine() {
        let i = BoardRead.items(BoardPlan.headless(.red).replacingOccurrences(of: "excalidraw-api/clipboard", with: "excalidraw/clipboard"))
        #expect(i?.first?.kind == .line && i?.first?.stroke == BoardInk.stroke(.red))
    }
    /// An arrow that did not stick is found, so that it can be drawn again.
    @Test func looseArrowIsFound() {
        let p = BoardPlan("arrow 1 > 2 | yes", on: board); var after = board
        after.items.append(BoardItem(id: "N", kind: .arrow, rect: CGRect(x: 205, y: 45, width: 190, height: 0), text: "yes", from: "A"))
        let x = p.review(before: board, after: after); #expect(x.broken == [0] && x.extra.map(\.id) == ["N"])
        after.items[after.items.count - 1].to = "B"; #expect(p.review(before: board, after: after) == ([], [], []))
    }
    /// An outline of our own that was not erased is noticed, and a free line that was asked for is not taken for a leftover.
    @Test func leftoversAreNoticed() {
        let none = BoardRead(place: "", items: []), p = BoardPlan("a box 0 0 200 90 blue fill | House\npath M 0 200 L 100 100 L 200 200 Z red", on: none)
        guard case .path(let l) = p.shapes[1].form else { Issue.record("not a line"); return }
        let r = l[0].reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        let house = BoardItem(id: "A", kind: .box, rect: p.shapes[0].rect, text: "House", stroke: "#1971c2"), roof = BoardItem(id: "B", kind: .drawing, rect: r, text: "", stroke: "#e03131")
        #expect(p.review(before: none, after: BoardRead(place: "", items: [house, roof])) == ([], [], []))
        let rest = BoardItem(id: "C", kind: .box, rect: p.shapes[0].rect, text: "", stroke: "#1e1e1e")
        let x = p.review(before: none, after: BoardRead(place: "", items: [rest, house, roof]))
        #expect(x.extra.map(\.id) == ["C"] && x.missing.count == 1)
        #expect(p.review(before: none, after: BoardRead(place: "", items: [house])).missing.count == 1)
    }
}

@Suite struct BoardEditTests {
    /// A box with two texts inside, next to it another one with a word; an arrow joins them.
    static let raw = ##"{"type":"excalidraw/clipboard","files":{"f":1},"elements":[{"id":"P","type":"rectangle","x":0,"y":0,"width":400,"height":200,"strokeColor":"#1971c2","backgroundColor":"transparent"},{"id":"T","type":"text","x":150,"y":20,"width":100,"height":25,"fontSize":20,"text":"What is","originalText":"What is"},{"id":"U","type":"text","x":100,"y":80,"width":200,"height":20,"fontSize":16,"text":"Long sentence","originalText":"Long sentence"},{"id":"B","type":"rectangle","x":600,"y":60,"width":200,"height":80,"strokeColor":"#1e1e1e","backgroundColor":"#a5d8ff","boundElements":[{"id":"L","type":"text"}]},{"id":"L","type":"text","containerId":"B","x":660,"y":87,"width":80,"height":25,"fontSize":20,"text":"Finish","originalText":"Finish"},{"id":"A","type":"arrow","x":405,"y":100,"width":190,"height":0,"points":[[0,0],[190,0]],"strokeColor":"#1e1e1e","endArrowhead":"arrow","startBinding":{"elementId":"P","fixedPoint":[1.01,0.5]},"endBinding":{"elementId":"B","fixedPoint":[-0.02,0.5]}}]}"##
    let board = BoardRead(place: "x", items: BoardRead.items(raw)!)
    func edit(_ s: String) -> [String: BoardItem] { let e = BoardEdit(BoardPlan(s, on: board), Self.raw)!; return Dictionary(uniqueKeysWithValues: e.items.map { ($0.id, $0) }) }

    @Test func sizesAreRead() {
        #expect(board.lines[2] == "2 text 200 32 20 wide 100 | What is" || board.lines[2].hasPrefix("2 text 200 33 20 wide 100"), "\(board.lines[2])")
        #expect(board.faults.isEmpty && BoardPlan("2 text 200 33 20 wide 100 | What is", on: board).isEmpty)
    }
    @Test func scalingKeepsTheLayout() {
        let x = edit("scale 1.5 all")
        #expect(x["P"]!.rect.width == 600 && x["B"]!.rect.width == 300 && x["B"]!.size == 30 && x["T"]!.size == 30 && x["U"]!.size == 24 && x["A"]!.b.x - x["A"]!.a.x == 285)
        #expect(BoardRead(place: "", items: BoardEdit(BoardPlan("scale 1.5 all", on: board), Self.raw)!.items).faults.isEmpty)
    }
    /// The size and the middle count, not the corner.
    @Test func biggerWordsStayInTheMiddle() {
        let x = edit("2 200 40 28"), y = edit("2 size 28"), z = edit("2 text 200 40 28 wide 100")
        #expect(x["T"]!.size == 28 && abs(x["T"]!.rect.midX - 200) < 0.1 && abs(x["T"]!.rect.midY - 40) < 0.1 && x == z)
        #expect(abs(y["T"]!.rect.midX - 200) < 0.1 && abs(y["T"]!.rect.width - 140) < 0.1)
        #expect(BoardPlan("4 size 60", on: board).changes == [.init(id: "B", font: 60)] && edit("4 size 60")["B"]!.rect.width > 260)
    }
    @Test func whatIsInsideMovesAlong() {
        let x = edit("1 0 300\n1 size 28\n4 600 360\n2 size 22")
        #expect(x["A"]!.a.y == 400, "\(x)")
        #expect(x["P"]!.rect.minY == 300 && abs(x["T"]!.rect.midY - 332) < 1 && abs(x["U"]!.rect.minY - 380) < 1 && x["A"]!.a.y > 380 && x["A"]!.b.x == 595)
        #expect(edit("move 10 0 1 2 3")["T"]!.rect.minX == 160 && edit("4 size 24\n4 red")["B"]!.stroke == BoardInk.stroke(.red))
    }
    @Test func faultsAreSeen() {
        var b = board; b.items[1].rect.origin.x = -50; b.items[2].rect.origin = CGPoint(x: -40, y: 30)
        #expect(b.faults.contains("text 2 sticks out of box 1") && b.faults.contains("texts 2 and 3 overlap"))
        #expect(b.lines.contains { $0.hasPrefix("Looks wrong now: ") })
        b = board; b.items[3].rect = CGRect(x: 250, y: 60, width: 200, height: 80); #expect(b.faults.contains("4 sticks out of box 1"), "\(b.faults)")
        b = board; b.items[3].rect.origin.x = 410; #expect(b.faults == ["no room for arrow 5: move its two ends apart"], "\(b.faults)")
        // A text that sticks out goes back into the box if it fits.
        let e = BoardEdit(BoardPlan("3 60 90 16\n2 size 21", on: board), Self.raw)!; #expect(BoardRead(place: "", items: e.items).faults.isEmpty)
    }
}

@Suite struct BoardRuleTests {
    init() { Lang.now = .en }
    static func open(_ url: String = "https://excalidraw.com/") -> ScreenState { ScreenState(appName: "Safari", bundleID: "com.apple.Safari", windowTitle: "Excalidraw", url: url) }

    @Test func onlyOnAnOpenBoard() {
        #expect(Risk.isBoard(Self.open()) && Risk.isBoard(Self.open("https://excalidraw.com/#room=1")) && !Risk.isBoard(Self.open("https://plus.excalidraw.com/")) && !Risk.isBoard(Self.open("https://notexcalidraw.com")))
        guard case .deny = Risk.assess(.board("box 0 0 200 90 | A"), on: Self.open("https://example.com"), origin: .planner, request: "draw") else { Issue.record("not refused"); return }
        #expect(Risk.assess(.board("box 0 0 200 90 | A"), on: Self.open(), origin: .planner, request: "draw") == .allow)
        #expect(AppGuide.lines(Self.open()).contains("This is Excalidraw") && AppGuide.lines(Self.open("https://example.com")).isEmpty)
    }
    private final class BoardScreen: Screen, @unchecked Sendable {
        var sent: [String] = []
        let read = BoardRead(place: "x", items: BoardRead.items(WhiteboardTests.json)!)
        func snapshot() async throws -> ScreenState { BoardRuleTests.open() }
        func settle(after a: KinetikaCore.Action) async {}
        func whiteboard(fresh: Bool) async -> [String]? { read.lines }
        func undoDrawing() async -> Bool? { sent.append("undo"); return true }
        func ownsWhat(_ a: KinetikaCore.Action, on s: ScreenState) async -> Bool { if case .board(let t) = a { !BoardPlan(t, on: read).wipes(read) } else { false } }
        func perform(_ a: KinetikaCore.Action, on s: ScreenState) async -> ActionResult { if case .board(let t) = a { sent.append(t) }; return .done }
    }
    private func run(_ s: BoardScreen, _ texts: [String], _ request: String, agree: Bool) async throws -> (Outcome, [String], FakePlanner) {
        func say(_ t: String, _ done: Bool) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: ["title": "Board", "say": "", "done": done, "hard": false, "look": false, "actions": [["do": "board", "id": NSNull(), "text": t, "at": NSNull(), "risky": false] as [String: Any]]] as [String: Any]), as: UTF8.self) }
        final class Asked: @unchecked Sendable { var all: [String] = [] }
        let asked = Asked(), p = FakePlanner(texts.enumerated().map { say($1, $0 == texts.count - 1) })
        var e = Engine(screen: s, decider: nil, planner: p, apps: ["Safari"], browsers: ["com.apple.Safari"], now: { "2026-12-26 12:00" }, approve: { asked.all.append($0.what); return agree }, report: { _ in })
        e.caution = .vital
        return (try await e.run(request), asked.all, p)
    }
    /// It asks only before the whole board is emptied; erasing everything to draw it again is sent back to the model.
    @Test func asksOnlyBeforeEmptying() async throws {
        var s = BoardScreen(), r = try await run(s, ["- 3\n1 red"], "drop the arrow and make the first one red", agree: false)
        #expect(r.1.isEmpty && s.sent == ["- 3\n1 red"] && r.0.ok)
        s = BoardScreen(); r = try await run(s, ["- all"], "clear the board", agree: false)
        #expect(r.1 == ["Erase on the board"] && s.sent.isEmpty)
        s = BoardScreen(); r = try await run(s, ["- all\nbox 0 0 300 120 | Start", "1 size 28"], "make the words bigger", agree: false)
        #expect(r.1.isEmpty && s.sent == ["1 size 28"] && r.2.prompts.last?.contains("in place, by its numbers") == true)
        #expect(r.2.prompts[0].contains("board \"1 box 0 0 200 90 blue fill | Start\"\nboard \"2 oval") && r.2.prompts[0].contains("board \"3 things"))
        #expect(BoardPlan("arrow 1 › 2 | yes", on: s.read).links.count == 1)
    }
    /// Three different corrections one after another are not "nothing changes".
    @Test func severalCorrections() async throws {
        let s = BoardScreen(), r = try await run(s, ["1 red", "1 size 24", "2 green", "2 size 24", "1 0 20"], "tidy up the board", agree: false)
        #expect(s.sent.count == 5 && r.0.ok, "\(r.0) \(s.sent)")
    }
    /// The model may draw, look and repair several times in one request: "undo" takes back all of it, but not what the user drew in between.
    @Test func undoTakesBackAllRepairs() {
        func b(_ x: CGFloat) -> BoardRead { BoardRead(place: "x", items: [BoardItem(id: "a", kind: .box, rect: CGRect(x: x, y: 0, width: 200, height: 90))]) }
        var w = BoardPast.Work()
        w.begin(b(0)); _ = w.end(b(10), steps: 2)
        w.begin(b(10)); var d = w.end(b(20), steps: 3)
        #expect(d.before == b(0) && d.after == b(20) && d.steps == 5)
        // This one stopped half way.
        w.begin(b(20)); w.begin(b(25)); d = w.end(b(30), steps: 1)
        #expect(d.before == b(0) && d.after == b(30))
        // The user moved it.
        w.begin(b(50)); d = w.end(b(60), steps: 1)
        #expect(d.before == b(50) && d.steps == 1)
    }
    @Test func undoTakesBackTheDrawing() async throws {
        let s = BoardScreen(), r = try await run(s, ["1 red"], "undo", agree: false)
        #expect(s.sent == ["undo"] && r.0.ok && r.0.message == "Put everything back.")
    }
    /// The words of Chinese, Japanese and Korean may break anywhere, so the box grows down and not endlessly to the side.
    @Test func eastWordsFit() {
        let r = BoardPlan.fitted(CGRect(x: 0, y: 0, width: 200, height: 90), "注文を受け付けて在庫があるかどうかを確認してから発送する", .box)
        #expect(r.width == 200 && r.height > 90)
        #expect(BoardPlan.fitted(CGRect(x: 0, y: 0, width: 200, height: 90), "在庫確認", .box) == CGRect(x: 0, y: 0, width: 200, height: 90))
    }
    /// Shortcuts go by the letter: on a French keyboard the place of A types Q.
    @MainActor @Test func keysOfOtherKeyboards() throws {
        func layout(_ id: String) -> Data? {
            guard let l = TISCreateInputSourceList([kTISPropertyInputSourceID as String: "com.apple.keylayout." + id] as CFDictionary, true)?.takeRetainedValue() as? [TISInputSource], let s = l.first, let p = TISGetInputSourceProperty(s, kTISPropertyUnicodeKeyLayoutData) else { return nil }
            return Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        }
        let us = try #require(layout("US")), fr = try #require(layout("French")), de = try #require(layout("German")), ru = try #require(layout("Russian"))
        for c in [false, true] {
            let u = KeyPlaces.letters(us, command: c), f = KeyPlaces.letters(fr, command: c), g = KeyPlaces.letters(de, command: c)
            #expect(u.count == 26 && u.allSatisfy { Keyboard.codes[$0.key] == $0.value })
            #expect(f["a"] == kVK_ANSI_Q && f["q"] == kVK_ANSI_A && f["z"] == kVK_ANSI_W && f["v"] == kVK_ANSI_V)
            #expect(g["z"] == kVK_ANSI_Y && g["y"] == kVK_ANSI_Z && g["a"] == kVK_ANSI_A)
        }
        #expect(KeyPlaces.letters(ru, command: false).isEmpty && KeyPlaces.letters(ru, command: true)["z"] ?? kVK_ANSI_Z == kVK_ANSI_Z)
    }
}
