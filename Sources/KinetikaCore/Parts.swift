import CoreGraphics
import Foundation

/// Parts of the window that scroll separately: a side list, a conversation, a list of members.
public enum Parts {
    /// Which of the lists found are real parts of the window, from left to right. Empty: the window is not divided.
    public static func choose(_ all: [CGRect], in window: CGRect) -> [Int] {
        guard window.width > 200, window.height > 200, window.width < 100_000 else { return [] }
        let clipped = all.map { $0.intersection(window) }
        func fits(_ c: CGRect) -> Bool { !c.isNull && c.width >= 48 && c.height >= window.height * 0.45 && c.width < window.width * 0.92 }
        func beside(_ a: CGRect, _ b: CGRect) -> Bool { min(a.maxX, b.maxX) - max(a.minX, b.minX) < min(a.width, b.width) * 0.2 }
        var left = all.indices.filter { fits(clipped[$0]) }
        // A frame that holds several parts side by side is not a part itself.
        left = left.filter { i in
            let inner = left.filter { $0 != i && clipped[i].insetBy(dx: -2, dy: -2).contains(clipped[$0]) }
            return !inner.contains { a in inner.contains { b in a != b && beside(clipped[a], clipped[b]) } }
        }
        var out: [Int] = []
        for i in left.sorted(by: { clipped[$0].width * clipped[$0].height > clipped[$1].width * clipped[$1].height }) where out.allSatisfy({ beside(clipped[$0], clipped[i]) }) { out.append(i) }
        // One wide list is simply the whole window.
        if out.count == 1, clipped[out[0]].width > window.width * 0.4 { return [] }
        return out.sorted { clipped[$0].minX < clipped[$1].minX }
    }

    /// Whether this is the thing itself ("Tester Vc1 (voice channel)") and not only a mention of it ("Joey, In voice (Tester Vc1)").
    public static func names(_ name: String, _ wants: [String]) -> Bool {
        let t = Text.words(name).joined(separator: " ")
        // A channel can have a prefix: "unread, general (text channel)".
        let own = Text.words(name.replacingOccurrences(of: "unread, ", with: "")).joined(separator: " ")
        return wants.contains { w in
            let w = Text.words(w).joined(separator: " ")
            guard !w.isEmpty else { return false }
            return t.hasPrefix(w) || own.hasPrefix(w) || (t.contains(w) && ["voice channel", "text channel", "stage channel", "forum channel", "category"].contains { t.contains($0) })
        }
    }

    static func label(_ i: Int, of n: Int, _ r: CGRect, in w: CGRect) -> String {
        let size = r.width < w.width * 0.3 ? ", narrow" : r.width > w.width * 0.45 ? ", wide" : ""
        return (n == 1 ? (r.midX < w.midX ? "column on the left" : "column on the right") : "column \(i + 1) of \(n) from the left") + size
    }

    /// Adds the parts as separate elements and marks what is in which. Returns the new numbers and the list they belong to.
    public static func mark(_ elements: inout [ScreenElement], columns: [CGRect], in window: CGRect) -> [(id: Int, column: Int)] {
        let chosen = choose(columns, in: window)
        var out: [(id: Int, column: Int)] = []
        let first = elements.count
        for (n, i) in chosen.enumerated() {
            let r = columns[i].intersection(window), id = elements.count + 1
            var e = ScreenElement(id: id, kind: .part, label: label(n, of: chosen.count, r, in: window), x: Int(r.minX), y: Int(r.minY))
            e.width = Int(r.width); e.height = Int(r.height)
            elements.append(e)
            for k in 0..<first where elements[k].width > 0 && r.contains(CGPoint(x: elements[k].frame.midX, y: elements[k].frame.midY)) { elements[k].part = id }
            out.append((id, i))
        }
        return out
    }
}

/// What is drawn over the screen now.
public struct Drawn: Equatable, Sendable {
    public var shape: Mark.Shape
    public var rect: CGRect
    /// The label next to a mark.
    public var note: String?
    /// The whole diagram, if that is what it is.
    public var sketch: String?
    public init(_ shape: Mark.Shape, _ rect: CGRect, note: String? = nil, sketch: String? = nil) { self.shape = shape; self.rect = rect; self.note = note; self.sketch = sketch }

    /// What it is drawn next to, for the model: so that it understands "where the circle is".
    public static func lines(_ all: [Drawn], on s: ScreenState) -> [String] {
        func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
        return all.prefix(12).map { d in
            if let k = d.sketch { return "your sketch, line by line (add to it or change it with sketchadd): " + PlannerWire.quote(k) }
            return line(d) + (d.note.map { ", labelled " + PlannerWire.quote($0) } ?? "")
        }
        func line(_ d: Drawn) -> String {
            let around = d.rect.insetBy(dx: -3, dy: -3)
            if let p = s.elements.first(where: { $0.kind == .part && area($0.frame.intersection(d.rect)) > 0.6 * max(area($0.frame), area(d.rect)) }) { return "\(d.shape.rawValue): part \(p.id) (\(p.label))" }
            let hit = s.elements.filter { $0.kind != .part && $0.width > 0 && (area($0.frame.intersection(around)) > 0.5 * area($0.frame) || area($0.frame.intersection(around)) > 0.5 * area(around)) }
            let near = hit.sorted { abs(area($0.frame) - area(d.rect)) < abs(area($1.frame) - area(d.rect)) }.prefix(3)
            guard let first = near.first else { return "\(d.shape.rawValue): a place without readable text" }
            return "\(d.shape.rawValue): " + near.map { ($0.kind == .text ? "" : "\($0.id) ") + "\($0.kind.rawValue) \(PlannerWire.quote(Text.clip($0.name, 80)))" }.joined(separator: ", ") + (first.part > 0 ? " in part \(first.part)" : "")
        }
    }
}

/// A short guide to an app: what is where and what not to press unless asked. Sent only when that app is in front.
enum AppGuide {
    static func lines(_ s: ScreenState) -> String {
        let host = URLComponents(string: s.url)?.host?.lowercased() ?? ""
        if Risk.isOffice(s), !host.contains("docs.google.com") || s.url.contains("/spreadsheets/") { return sheet }
        return s.bundleID.lowercased().hasPrefix("com.hnc.discord") || host == "discord.com" || host.hasSuffix(".discord.com") ? discord : ""
    }

    static let sheet = """
    - The "cells" lines below are the whole sheet, read for you: "12: B Price | C 40" is row 12. Work from them; you need no picture, no scrolling and no clicking on cells.
    - Speed matters most. Do the whole request in ONE reply whenever you can: all cells actions, then range with its button, done=true. A table goes in one cells action, also a long one.
    - Change only the cells that must change. A correction is one small cells action, not the whole table again. Add new rows in the first empty row, in the same columns and the same style as the rows above.
    - Count with formulas, not in your head, so that the numbers stay right when something changes (=SUM(C2:C9), =AVERAGE(...), =C2*D2). Function names in English. If a formula with several arguments fails, use ; instead of , between them. Write numbers as plain numbers in the decimal style already used in the sheet, with the unit or currency in the header, so that they can be counted.
    - Looks: range, then in the same reply press cmd+b (bold), cmd+i, or click a button of the ribbon in the list (fill colour, borders, number format). A new table always goes with "| table", so its looks need no extra steps. For a table that was already there: "Format As Table", or a bold header with a light fill, and range with fit; keep the user's own style and colours. Sorting: range over the data with its header, then the "Sort & Filter" menu. A chart: range over the data, then the tab "Insert" and a chart button. Columns for comparing, a line for change over time, a pie only for parts of a whole and at most 5 of them. One clear title that says what is shown, no 3D, placed beside or below the data, never over it.
    - Design so that a person takes it in at a glance: only the columns that matter, the most important first, links and long notes last; headers of one to three words with the unit in them ("Price, €"); cells short, a few words and not sentences; the same number of decimals in a whole column; rows in a sensible order (best, cheapest or newest first); no empty rows or columns inside a table; one empty row between two tables. Colours sparingly, always with a meaning. Do not repeat a title above the table unless there are several tables.
    - If the user asks something about the data, answer from the cells lines without touching the sheet.
    - After a wrong step press cmd+z instead of repairing by hand.
    """

    static let discord = """
    - Columns from the left: servers (round icons); then the channels of the open server, or friends and private chats on the home page; then the messages of the open channel; members on the right, if shown.
    - Channels are only in the channel column, never among the messages. To look for one, use find with id = the number of that part. The list is long and split into categories; voice channels are usually far down. To find a channel by what it is like (with people in it, empty, another one), use scroll "all" with that part.
    - A voice channel reads "name (voice channel)" in the list, so to find them search for "voice channel" or the name. The user may say voice, VC or "voice chat". Names after "(voice channel)" in the same line are the people who are in it now; no names means it is empty.
    - A category (its button says "(category)") can be closed and then hides its channels. If a channel is not found, open the category that fits, then look again.
    - Clicking a voice channel joins it at once and other people see it. Click it only when the user asked to join or go in ("join", "go in", "connect me"); then find it and click it. When they asked only to find or show voice channels, scroll until they are visible, circle them and do not click.
    - Another server: click its icon in the first column; scroll that column if it is not visible. cmd+k searches servers, channels and people: type the name and choose from the list (choosing a voice channel joins it).
    - A message goes into the field at the bottom of the messages; return sends it. The button "Disconnect" at the bottom left leaves the voice channel.
    """
}
