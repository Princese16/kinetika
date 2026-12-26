import Foundation

/// A range of cells: "B2", "A1:D9", "C:C", "3:5", "Sheet2!B2". Counted from 1.
public struct Area: Hashable, Sendable {
    public static let columns = 16_384, rows = 1_048_576
    public var c0: Int, r0: Int, c1: Int, r1: Int
    public init(_ c0: Int, _ r0: Int, _ c1: Int, _ r1: Int) { self.c0 = min(c0, c1); self.r0 = min(r0, r1); self.c1 = max(c0, c1); self.r1 = max(r0, r1) }

    public init?(_ s: String) {
        let t = s.split(separator: "!").last.map(String.init) ?? s
        let p = t.uppercased().filter { $0 != "$" && !$0.isWhitespace && $0 != "‎" }.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard (1...2).contains(p.count), let a = Self.end(p[0]), let b = p.count == 2 ? Self.end(p[1]) : a else { return nil }
        // "C:C" is a whole column and "3:3" a whole row, but "C" or "3" alone is not an address.
        guard (a.c == nil) == (b.c == nil), (a.r == nil) == (b.r == nil), p.count == 2 || a.c != nil && a.r != nil else { return nil }
        self.init(a.c ?? 1, a.r ?? 1, b.c ?? Self.columns, b.r ?? Self.rows)
    }
    private static func end(_ s: String) -> (c: Int?, r: Int?)? {
        let l = s.prefix { $0.isASCII && $0.isLetter }, d = s.dropFirst(l.count)
        guard !s.isEmpty, l.count <= 3, d.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let c = l.isEmpty ? nil : l.unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 }, r = d.isEmpty ? nil : Int(d)
        guard c.map({ $0 <= columns }) ?? true, r.map({ $0 >= 1 && $0 <= rows }) ?? true, d.isEmpty || r != nil else { return nil }
        return (c, r)
    }
    public static func letters(_ c: Int) -> String { var c = c, s = ""; while c > 0 { s = String(UnicodeScalar(UInt8(65 + (c - 1) % 26))) + s; c = (c - 1) / 26 }; return s }
    public static func name(_ c: Int, _ r: Int) -> String { letters(c) + String(r) }
    public var first: String { Self.name(c0, r0) }
    public var width: Int { c1 - c0 + 1 }
    public var height: Int { r1 - r0 + 1 }
    public var isOne: Bool { width == 1 && height == 1 }
    public var text: String {
        if isOne { return first }
        if height == Self.rows { return Self.letters(c0) + ":" + Self.letters(c1) }
        if width == Self.columns { return "\(r0):\(r1)" }
        return first + ":" + Self.name(c1, r1)
    }
    public func contains(_ c: Int, _ r: Int) -> Bool { (c0...c1).contains(c) && (r0...r1).contains(r) }
}

/// The look of a new table: a clear header, thin lines, numbers on the right. Only as much colour as the eye needs to find what matters.
public struct TableLook: Equatable, Sendable {
    public var total: Bool
    public init(total: Bool = false) { self.total = total }

    /// A column is numeric if at least most of its cells are.
    static func isNumeric(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        if Cells.isFormula(t) { return true }
        guard t.contains(where: \.isNumber), t.count <= 16 else { return false }
        return !t.contains { $0.isLetter } || t.range(of: "^[-+]?[\\d\\s.,]+ ?(€|%|eur|eu|kg|g|pcs|h|min|km|cm|mm|l)\\.?$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The rows of the same table with their looks. `from`: which row of the whole table is the first of `rows`.
    public func html(_ rows: [[String]], from: Int, of all: [[String]]) -> String {
        let n = Cells.size(all).columns, body = all.dropFirst().dropLast(total ? 1 : 0)
        let numeric = (0..<n).map { c in let v = body.compactMap { c < $0.count && !$0[c].isEmpty ? $0[c] : nil }; return !v.isEmpty && v.filter(Self.isNumeric).count * 3 >= v.count * 2 }
        let places = (0..<n).map { c in body.compactMap { r -> Int? in c < r.count && !Cells.isFormula(r[c]) ? r[c].range(of: "[.,]\\d{1,2}$", options: .regularExpression).map { r[c].distance(from: $0.lowerBound, to: $0.upperBound) - 1 } : nil }.max() ?? 0 }
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\n", with: "<br>") }
        var s = "<meta charset=\"utf-8\"><table style=\"border-collapse:collapse;font-family:Calibri,Arial,sans-serif;font-size:11pt\">"
        for (i, r) in rows.enumerated() {
            let at = from + i, head = at == 0, sum = total && at == all.count - 1
            s += "<tr>"
            for c in 0..<n {
                let v = c < r.count ? r[c] : ""
                var css = "vertical-align:middle;white-space:nowrap;color:#1f2933;text-align:\(numeric[c] ? "right" : "left");"
                if head { css += "font-weight:bold;background-color:#dcefe3;border-bottom:1.5pt solid #2f7d55;" }
                else if sum { css += "font-weight:bold;border-top:1pt solid #2f7d55;" }
                else { css += "border-bottom:0.5pt solid #e1e5e9;" }
                // The same number of decimals in the whole column.
                if numeric[c], !head, places[c] > 0 { css += "mso-number-format:'0\\." + String(repeating: "0", count: places[c]) + "';" }
                s += "<td style=\"\(css)\">\(head || sum ? "<b>\(esc(v))</b>" : esc(v))</td>"
            }
            s += "</tr>"
        }
        return s + "</table>"
    }
}

/// The cells of a table as text: columns are separated by a tab, rows by a new line.
public enum Cells {
    /// Spreadsheet apps copy cells with a new line or quotes inside quotes.
    public static func grid(_ s: String) -> [[String]] {
        var out: [[String]] = [[]], cell = "", quoted = false, i = s.startIndex
        func close() { out[out.count - 1].append(cell); cell = "" }
        while i < s.endIndex {
            let c = s[i], next = s.index(after: i)
            if quoted {
                if c == "\"" { if next < s.endIndex, s[next] == "\"" { cell.append("\""); i = s.index(after: next); continue }; quoted = false } else { cell.append(c) }
            } else if c == "\"", cell.isEmpty, closes(s, from: next) { quoted = true }
            else if c == "\t" { close() }
            else if c.isNewline { close(); out.append([]) }
            else { cell.append(c) }
            i = next
        }
        close()
        while let l = out.last, l.allSatisfy(\.isEmpty), out.count > 1 { out.removeLast() }
        return out
    }
    /// Whether the quotes really surround the whole cell ("17"" screen" and the like do not).
    private static func closes(_ s: String, from: String.Index) -> Bool {
        var i = from
        while i < s.endIndex {
            if s[i] == "\"" {
                let n = s.index(after: i)
                if n == s.endIndex || s[n] == "\t" || s[n].isNewline { return true }
                guard s[n] == "\"" else { return false }
                i = s.index(after: n)
            } else { i = s.index(after: i) }
        }
        return false
    }
    public static func size(_ g: [[String]]) -> (rows: Int, columns: Int) { (g.count, max(1, g.map(\.count).max() ?? 1)) }

    /// Text for pasting. A cell with a new line or quotes is put into quotes.
    public static func text(_ g: [[String]]) -> String {
        g.map { $0.map { $0.contains(where: { $0.isNewline || $0 == "\t" }) || $0.hasPrefix("\"") ? "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : $0 }.joined(separator: "\t") }.joined(separator: "\n")
    }

    public static func isFormula(_ s: String) -> Bool { s.count > 1 && s.hasPrefix("=") }
    static func plain(_ s: String) -> String { String(Text.fold(s).filter { $0.isLetter || $0.isNumber }) }
    /// Whether the app shows in the cell what was written. It rewrites numbers, dates and currency in its own way ("5,50" → "5.5").
    static func same(_ want: String, _ got: String) -> Bool {
        let a = plain(want), b = plain(got)
        if a == b { return true }
        guard want.contains(where: \.isNumber) else { return false }
        if want.filter(\.isLetter).count > 6 { return false }
        // A number or a date is shown differently: it is enough that the cell has a number too, or that its column is too narrow (####).
        return got.contains(where: \.isNumber) || got.contains("##")
    }

    /// The same formula for a table in another language: "=ROUND(B2*1.5,0)" ↔ "=ROUND(B2*1,5;0)". Text in quotes is not changed.
    public static func separated(_ f: String, semicolon: Bool) -> String {
        guard isFormula(f) else { return f }
        let c = Array(f)
        // There are semicolons already: the formula is written with them. If there are neither those nor several parts, there is nothing to change.
        var quoted = false, has = false
        for x in c { if x == "\"" { quoted.toggle() } else if !quoted, x == ";" { has = true } }
        guard has != semicolon else { return f }
        var out = ""; quoted = false
        for (i, x) in c.enumerated() {
            if x == "\"" { quoted.toggle() }
            if quoted { out.append(x); continue }
            let inNumber = i > 0 && i + 1 < c.count && c[i - 1].isNumber && c[i + 1].isNumber
            switch x {
            case "," where semicolon: out.append(";")
            case "." where semicolon && inNumber: out.append(",")
            case "," where !semicolon && inNumber: out.append(".")
            case ";" where !semicolon: out.append(",")
            default: out.append(x)
            }
        }
        return out
    }
    static let errors = ["#NAME?", "#VALUE!", "#REF!", "#DIV/0!", "#N/A", "#NUM!", "#NULL!", "#SPILL!", "#CALC!"]
    public struct Check: Equatable, Sendable {
        /// Cells that do not have what was written, and those that show an error.
        public var wrong: [String] = [], bad: [String] = []
        /// What the formulas showed.
        public var results: [String] = []
        public init() {}
    }
    /// Compares what was written with what the cells have now.
    public static func check(_ want: [[String]], _ got: [[String]], at a: Area) -> Check {
        var out = Check()
        for (i, row) in want.enumerated() {
            for (j, w) in row.enumerated() where !w.isEmpty {
                let g = i < got.count && j < got[i].count ? got[i][j] : "", n = Area.name(a.c0 + j, a.r0 + i)
                if errors.contains(where: g.hasPrefix) { out.bad.append("\(n) \(g)") } else if isFormula(w) {
                    if g.isEmpty || g == w { out.wrong.append(n) } else { out.results.append("\(n) = \(g)") }
                } else if !same(w.hasPrefix("'") ? String(w.dropFirst()) : w, g) { out.wrong.append(n) }
            }
        }
        return out
    }
}

/// What the sheet has now: read in one go, so the model does not need a picture.
public struct SheetRead: Equatable, Sendable {
    public var place: String
    /// The cells from A1.
    public var cells: [[String]]
    /// What the user had selected.
    public var chosen: Area?
    /// false: the sheet is bigger than what was read.
    public var whole: Bool
    public init(place: String, cells: [[String]], chosen: Area? = nil, whole: Bool = true) { self.place = place; self.cells = Self.trimmed(cells); self.chosen = chosen; self.whole = whole }

    static func trimmed(_ g: [[String]]) -> [[String]] {
        var g = g.map { r in var r = r; while r.last?.isEmpty == true { r.removeLast() }; return r }
        while g.last?.isEmpty == true { g.removeLast() }
        return g
    }
    public func value(_ c: Int, _ r: Int) -> String { r >= 1 && r <= cells.count && c >= 1 && c <= cells[r - 1].count ? cells[r - 1][c - 1] : "" }
    /// The filled cells of a range.
    public func filled(_ a: Area) -> [(c: Int, r: Int)] {
        guard a.r0 <= cells.count else { return [] }
        var out: [(c: Int, r: Int)] = []
        for r in a.r0...min(a.r1, cells.count) { let n = cells[r - 1].count; guard a.c0 <= n else { continue }; for c in a.c0...min(a.c1, n) where !value(c, r).isEmpty { out.append((c, r)) } }
        return out
    }
    public mutating func put(_ g: [[String]], at a: Area) {
        for (i, row) in g.enumerated() {
            let r = a.r0 + i
            while cells.count < r { cells.append([]) }
            for (j, v) in row.enumerated() { let c = a.c0 + j; while cells[r - 1].count < c { cells[r - 1].append("") }; cells[r - 1][c - 1] = v }
        }
        cells = Self.trimmed(cells)
    }
    /// Numbers with a comma ("1,5"): in such a table the parts of a formula are separated by a semicolon.
    public var decimalComma: Bool? {
        var comma = 0, dot = 0
        for v in cells.joined() where v.count <= 14 { if v.range(of: "^-?\\d+,\\d{1,2}( ?[€%])?$", options: .regularExpression) != nil { comma += 1 } else if v.range(of: "^-?[€$£]?\\d+\\.\\d{1,2}( ?[€%])?$", options: .regularExpression) != nil { dot += 1 } }
        return comma == dot ? nil : comma > dot
    }
    public var used: Area? { cells.isEmpty ? nil : Area(1, 1, max(1, cells.map(\.count).max() ?? 1), cells.count) }

    /// The rows for the model. The middle of a very long sheet is left out, but the start and the end stay.
    public var lines: [String] {
        guard let used else { return ["cells The sheet is empty." + (chosen.map { " Selected: \($0.text)." } ?? "")] }
        var out = ["cells Data in \(used.text)" + (whole ? "." : ", and the sheet goes on further.") + (chosen.map { " Selected: \($0.text)." } ?? "") + " First empty row below the data: \(used.r1 + 1). Values as the cells show them; formulas are not visible."]
        let head = cells.count > 130 ? 100 : cells.count
        for r in 1...cells.count where r <= head || r > cells.count - 20 {
            if r == cells.count - 19, head < r - 1 { out.append("cells (rows \(head + 1) to \(r - 1) are left out here)") }
            let row = cells[r - 1].enumerated().filter { !$0.element.isEmpty }.map { "\(Area.letters($0.offset + 1)) \(Text.clip(Text.collapse($0.element), 90))" }
            if !row.isEmpty { out.append("cells \(r): " + row.joined(separator: " | ")) }
        }
        return out
    }
}

/// The cells that Kinetika itself wrote since it was started: it may delete them without asking.
public final class OwnCells: @unchecked Sendable {
    public static let shared = OwnCells()
    private struct Spot: Hashable { var c: Int, r: Int }
    /// The result of a formula changes by itself, so it is not compared.
    public static let counted = "\u{1}"
    private let lock = NSLock()
    private var all: [String: [Spot: String]] = [:]
    public init() {}
    /// `got`: how the cells look right after writing. A cell changed later no longer counts as its own.
    public func wrote(_ g: [[String]], at a: Area, in place: String) {
        lock.withLock { for (i, r) in g.enumerated() { for (j, v) in r.enumerated() where !v.isEmpty { all[place, default: [:]][Spot(c: a.c0 + j, r: a.r0 + i)] = v } } }
    }
    public func forget(_ a: Area, in place: String) { lock.withLock { all[place] = all[place]?.filter { !a.contains($0.key.c, $0.key.r) } } }
    /// Deleted rows or columns: the remaining cells move.
    public func cut(_ a: Area, rows: Bool, in place: String) {
        lock.withLock {
            var new: [Spot: String] = [:]
            for (s, v) in all[place] ?? [:] {
                let at = rows ? s.r : s.c, lo = rows ? a.r0 : a.c0, hi = rows ? a.r1 : a.c1
                if (lo...hi).contains(at) { continue }
                let by = at > hi ? hi - lo + 1 : 0
                new[rows ? Spot(c: s.c, r: s.r - by) : Spot(c: s.c - by, r: s.r)] = v
            }
            all[place] = new
        }
    }
    /// Are all the filled cells of the range Kinetika's own and unchanged since then?
    public func covers(_ a: Area, _ s: SheetRead) -> Bool {
        let f = s.filled(a)
        guard !f.isEmpty else { return s.whole && a.r1 <= max(s.cells.count, 1) }
        guard s.whole || a.r1 <= s.cells.count else { return false }
        return lock.withLock { let mine = all[s.place] ?? [:]; return f.allSatisfy { let v = mine[Spot(c: $0.c, r: $0.r)]; return v == s.value($0.c, $0.r) || v == Self.counted } }
    }
}

public extension Action {
    /// Whether this is an action with the cells of a table or with a board.
    var isCells: Bool { switch self { case .cells, .range, .board: true; default: false } }
    /// Whether an action in a table would delete something. `rows`: a whole row, `columns`: a whole column.
    func wipes(on s: ScreenState) -> (rows: Bool, columns: Bool)? {
        func of(_ l: String) -> (Bool, Bool)? {
            let w = Text.words(l)
            guard w.count <= 5, w.contains(where: { x in ["delet", "remov", "clear"].contains { x.hasPrefix($0) } }), !w.contains(where: { x in ["sheet", "file", "workbook", "table"].contains { x.hasPrefix($0) } }) else { return nil }
            return (w.contains { $0.hasPrefix("row") }, w.contains { $0.hasPrefix("column") })
        }
        switch self {
        case .range(_, clear: true, _): return (false, false)
        case .board(let t): return BoardPlan.deletes(t) ? (false, false) : nil
        case .press(let k) where ["delete", "forwarddelete"].contains(k.key) && k.modifiers.isEmpty: return Risk.isOffice(s) ? (false, false) : nil
        case .click(let i): return Risk.isOffice(s) ? s.element(i).flatMap { of($0.name) } : nil
        case .tap(_, let l): return Risk.isOffice(s) ? of(l) : nil
        default: return nil
        }
    }
}
