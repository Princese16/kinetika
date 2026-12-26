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
        if Risk.isBoard(s) { return board }
        return s.bundleID.lowercased().hasPrefix("com.hnc.discord") || host == "discord.com" || host.hasSuffix(".discord.com") ? discord : ""
    }

    static let board = """
    - This is Excalidraw. The "board" lines below are the whole board, read for you: "3 box 100 50 200 90 blue fill | Words" is thing number 3 with its left, top, width, height, colour and words. You need no picture, no scrolling and no clicking on the canvas or its tools. If the user asks about the board, answer from these lines.
    - Change it only with the action board: it takes the tools and draws by itself, fast, and checks the result. text = one thing per line, whole numbers, x to the right, y down:
      a box x y width height [colour] [fill] | words    (also oval and diamond; "a" is a short name you give so that arrows can use it)
      arrow a > b | words    (names of new things or numbers of old ones; "line a > b" has no head; it is attached to both, so it follows them)
      arrow x1 y1 x2 y2, line x1 y1 x2 y2, text x y size | words (centred there; 20 is normal, 28 a heading, 36 a title), path M 0 0 C ... (SVG path with M L C Q Z, for free drawing)
      To change an old thing, begin with its number and write only what changes: "3 red fill", "3 | New words", "3 400 50" (new left and top; its arrows follow), "3 400 50 260 90" (also a new size), "3 nofill", "3 size 28" (bigger or smaller words inside it; the box grows if it must). A text is always placed by its middle: "8 245 100 24" puts the middle of text 8 at 245 100 with words of size 24. What lies inside a box moves along with the box. Never send a thing that does not change.
      Many at once: "scale 1.4 all" or "scale 1.4 3 4 5" (things, words and gaps together bigger or smaller, the layout stays), "move 0 60 3 4 5" (moves them by that much).
      "- 3 5" erases those, "- all" everything. Colours: red, orange, yellow, green, blue, purple, pink, black, white; without one it is black.
      Example: "a box 0 0 200 90 blue fill | Order\nb diamond 340 -15 220 120 yellow fill | In stock?\narrow a > b\nc box 700 0 200 90 green fill | Ship\narrow b > c | yes".
    - Do the whole request in ONE board action with done=true and say="" unless words are needed.
    - A good diagram: boxes about 200 by 90 and all of one kind the same size; 1 to 5 words in a box; 120 or more empty between boxes (180 if the arrow between them has words); the flow goes one way, left to right or top to bottom, on a straight grid, in at most 5 columns; arrows do not cross boxes or each other; colours mean something (start, decision, problem, result), at most four of them; a title only if it helps. A mind map: the topic in the middle, branches around it. A decision is a diamond. A picture: a few simple shapes and paths with fill, the big ones first.
    - Words on the board are in the language the user speaks or the one already used there.
    - On a board that already has things, put new ones into the empty place next to what they belong to, in the same sizes and colours as there, never on top of anything. "Selected by the user" is what they mean by "this".
    - Bigger, smaller, easier to read: this always means the things on the board, so change them with size and scale. The zoom of the view is only for "come closer", "show all of it". Never erase and draw again what can be changed in place. Bigger means clearly bigger, so that the user sees the difference at once: words at least 1.4 times (16 becomes 23 or more, 20 becomes 28 or more). What the user sees is size times zoom, so scaling a board that already fills the window changes nothing for the eye. Therefore make the words bigger inside their boxes and use the empty room there; where they do not fit, make the boxes bigger too and move the others away. All words of the same kind keep one size. Scale all only if the window still has much empty room around the board.
    - "wide" after a text is how much room its words take; it grows with the size. Every text must fit inside its box with at least 12 free on each side and must not touch another text; lines of text in one box stand under each other, at least 1.5 sizes apart, in the middle of the box. If they do not fit, make the box bigger and move the others away.
    - "Looks wrong now" lists what a person would see at once. When asked to fix or tidy the board, repair all of it in one action, and check that no new such faults appear.
    - Tidying up: move things to a common grid, equal sizes and gaps, the same colour for the same kind; keep the words and the connections. Move only what is really out of place.
    - "Draw", "add", "connect", "move", "colour", "erase" about this board, in any language, all mean the action board, never sketch.
    """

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
