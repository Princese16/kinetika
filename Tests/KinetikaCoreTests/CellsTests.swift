import Testing
@testable import KinetikaCore

@Suite struct CellsTests {
    init() { Lang.now = .en }
    @Test func addresses() {
        #expect(Area("b2")?.text == "B2" && Area("$B$2:D9")?.text == "B2:D9" && Area("D9:B2")?.text == "B2:D9")
        #expect(Area("Sheet 2!AA10")?.first == "AA10" && Area("B:C")?.text == "B:C" && Area("3:5")?.text == "3:5")
        for bad in ["", "B", "3", "A0", "ABCD1", "A1:B", "hello", "A1:B2:C3"] { #expect(Area(bad) == nil, "\(bad)") }
    }
    @Test func copiedCells() {
        #expect(Cells.grid("a\tb\r\n1\t2\r\n") == [["a", "b"], ["1", "2"]])
        #expect(Cells.grid("\"two\nlin\"\"é\"\"\"\tb") == [["two\nlin\"é\"", "b"]])
        #expect(Cells.grid("17\" screen\tb\n\"not\" quotes\tc") == [["17\" screen", "b"], ["\"not\" quotes", "c"]])
        let g = [["a\nb", "c"], ["\"x\"", "1"]]
        #expect(Cells.grid(Cells.text(g)) == g)
    }
    @Test func checks() {
        let a = Area("B2")!
        #expect(Cells.check([["5,50", "2026-12-24", "Dell"]], [["5.5", "12/24/2026", "Dell"]], at: a) == Cells.Check())
        #expect(Cells.check([["Dell", "7"]], [["Dell Pro", ""]], at: a).wrong == ["B2", "C2"])
        let f = Cells.check([["=SUM(A1:A2)", "=X()", "=A1"]], [["3", "#NAME?", "=A1"]], at: a)
        #expect(f.results == ["B2 = 3"] && f.bad == ["C2 #NAME?"] && f.wrong == ["D2"])
    }
    @Test func separators() {
        #expect(Cells.separated("=ROUND(B2*1.5,0)", semicolon: true) == "=ROUND(B2*1,5;0)")
        #expect(Cells.separated("=ROUND(B2*1,5;0)", semicolon: false) == "=ROUND(B2*1.5,0)")
        #expect(Cells.separated("=IF(A1=\"a,b\",1,2)", semicolon: true) == "=IF(A1=\"a,b\";1;2)")
        #expect(Cells.separated("=SUM(A1:A3)", semicolon: true) == "=SUM(A1:A3)" && Cells.separated("5,5", semicolon: true) == "5,5")
        #expect(SheetRead(place: "x", cells: [["1,5", "2"]]).decimalComma == true && SheetRead(place: "x", cells: [["a"]]).decimalComma == nil)
    }
    @Test func readSheet() {
        var s = SheetRead(place: "x", cells: [["Item", "", ""], ["Cheese", "7"], ["", ""]], chosen: Area("A1"))
        #expect(s.lines.contains("cells 2: A Cheese | B 7") && s.lines[0].contains("First empty row below the data: 3"))
        s.put([["x"]], at: Area("C4")!)
        #expect(s.value(3, 4) == "x" && s.used?.text == "A1:C4" && s.filled(Area("B:C")!).count == 2)
        let long = SheetRead(place: "x", cells: (1...400).map { ["\($0)"] })
        #expect(long.lines.count < 130 && long.lines.last == "cells 400: A 400")
    }
    /// Only what it wrote itself and the user has not changed may be deleted without asking.
    @Test func ownCells() {
        let o = OwnCells(), a = Area("A2")!
        o.wrote([["Dell", "5"], ["HP", "6"]], at: a, in: "x")
        var s = SheetRead(place: "x", cells: [["Mine"], ["Dell", "5"], ["HP", "6"]])
        #expect(o.covers(Area("A2:B3")!, s) && !o.covers(Area("A1:B3")!, s) && !o.covers(Area("A:A")!, s))
        #expect(o.covers(Area("2:2")!, s))
        s.put([["9"]], at: Area("B2")!)
        #expect(!o.covers(Area("A2:B2")!, s) && o.covers(Area("A3:B3")!, s))
        o.cut(Area("A1")!, rows: true, in: "x")
        #expect(o.covers(Area("A2:B2")!, SheetRead(place: "x", cells: [["Dell", "5"], ["HP", "6"]])))
        s.place = "other"
        #expect(!o.covers(Area("A3:B3")!, s))
    }
    @Test func actions() throws {
        func one(_ k: String, _ t: String) throws -> Action? { let t = t.replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\t", with: "\\t"); return try PlannerWire.parse(#"{"say":"","done":false,"actions":[{"do":"\#(k)","text":"\#(t)"}]}"#).actions.first?.action }
        #expect(try one("cells", "B2\nPrice\tAmount\n5\t3") == .cells("B2", "Price\tAmount\n5\t3"))
        #expect(try one("cells", "A1 | table total\na\tb") == .cells("A1", "a\tb", look: TableLook(total: true)))
        #expect(try one("range", "A1:C2 | clear") == .range("A1:C2", clear: true) && one("range", "A:C | fit") == .range("A:C", clear: false, fit: true))
        #expect(throws: PlannerError.self) { try one("cells", "hello\n5") }
        #expect(throws: PlannerError.self) { try one("range", "everything") }
    }
    @Test func design() {
        let g = [["Item", "Price, €"], ["Cheese <3", "6,90"], ["Milk", "1,50"], ["Total", "=SUM(B2:B3)"]], h = TableLook(total: true).html(g, from: 0, of: g)
        #expect(h.contains("<b>Item</b>") && h.contains("Cheese &lt;3") && h.contains("text-align:right;border-bottom:0.5pt solid #e1e5e9;mso-number-format:'0\\.00';\">6,90") && h.contains("<b>=SUM(B2:B3)</b>"))
        #expect(!TableLook().html(Array(g[1...2]), from: 1, of: g).contains("font-weight:bold"))
        #expect(TableLook.isNumeric("14 €") && !TableLook.isNumeric("Pixel 10") && !TableLook.isNumeric("https://a.example/1"))
    }
}
