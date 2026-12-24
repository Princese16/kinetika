import Foundation

/// How to read a page like a person: open hidden text and stop where other offers begin.
public enum Reader {
    private static let more = ["more", "all", "full"]
    private static let opens = ["show", "read", "see", "view", "expand", "display"]
    private static let details = ["description", "specification", "specs", "detail", "feature", "review", "overview"]
    /// This is no longer the text of this page but a way to somewhere else.
    private static let elsewhere = ["photo", "image", "video", "products", "offers", "deals", "stores", "categor", "brands", "cookie", "partner", "setting"]

    /// Is this a button that shows more text on this page?
    /// `closed`: the app itself says that the part is folded.
    public static func expands(_ label: String, closed: Bool = false) -> Bool {
        let w = Text.words(label)
        guard !w.isEmpty, w.count <= 10, label.count <= 90 else { return false }
        func has(_ stems: [String]) -> Bool { w.contains { x in stems.contains { x.hasPrefix($0) } } }
        // "Leave a review", "Ask for information": these are forms and not text.
        guard !has(["leave", "write", "add", "ask", "request"]), !has(elsewhere), !w.contains(where: { ["less", "collapse"].contains($0) }), Risk.riskyWord(in: label) == nil else { return false }
        // "Full product description" is about this product, "Show all products" is about others.
        if w.contains(where: { ["products", "items"].contains($0) }), !has(details) { return false }
        if closed, w.count <= 6, has(details) || has(more) { return true }
        let wide = w.contains(where: more.contains)
        if ["expand", "more"].contains(w.joined(separator: " ")) { return true }
        if wide, has(opens) || has(details) { return !has(details) || w.count <= 7 }
        return false
    }

    /// A heading followed by what is looked for: a description, properties, reviews.
    public static func isDetail(_ line: String) -> Bool {
        let w = Text.words(line)
        guard (1...6).contains(w.count), line.count <= 60 else { return false }
        return w.contains { x in details.contains { x.hasPrefix($0) } } && !w.contains { x in elsewhere.contains { x.hasPrefix($0) } }
    }

    private static let tails = [
        "related products", "related articles", "related items", "you may also", "you might also", "customers also", "people also", "recommended for", "similar products", "similar items", "recently viewed", "more from", "more offers", "other offers", "read next", "newsletter",
    ]
    /// A heading from which the page shows other things.
    public static func isTail(_ line: String) -> Bool {
        let w = Text.words(line)
        guard (1...9).contains(w.count), line.count <= 80 else { return false }
        let t = " " + w.joined(separator: " ")
        return tails.contains { t.contains(" " + $0) }
    }

    /// Where the content itself ends. nil: at the very end. If a description or properties come after "similar products", reading goes on.
    public static func end(_ lines: [String]) -> Int? {
        let from = (lines.lastIndex(where: isDetail) ?? -1) + 1
        guard from < lines.count, let i = lines[from...].firstIndex(where: isTail) else { return nil }
        // At the very beginning such words are in the menu.
        return lines[..<i].reduce(0) { $0 + $1.count } >= 400 ? i : nil
    }

    /// Is it about what is already open ("read this article") and not about another place ("read the news from…")?
    public static func here(_ request: String) -> Bool {
        let w = Text.words(request)
        return w.count <= 3 || w.contains { ["this", "here", "page"].contains($0) }
    }

    /// Is it asked to read?
    public static func wanted(_ request: String) -> Bool {
        let w = Text.words(request)
        if w.contains(where: { $0.hasPrefix("summar") }) || w.first(where: { !Instant.polite.contains($0) }) == "read" { return true }
        let t = " " + w.joined(separator: " ") + " "
        return [" read this ", " what does this say ", " what does it say ", " what is this about ", " what s this about "].contains { t.contains($0) } && w.count <= 10
    }
}
