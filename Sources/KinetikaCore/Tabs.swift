import Foundation

/// Which browser tabs to close.
public enum TabPick: Equatable, Sendable {
    case last(Int), first(Int)
    /// All except the open one.
    case others
    /// The numbers of elements from the list.
    case ids([Int])

    /// In the model's words: "last 15", "first 2", "others".
    public init?(_ s: String) {
        let w = Text.words(s)
        switch w.first {
        case "others"?, "other"?: self = .others
        case "last"?: self = .last(w.dropFirst().first.flatMap(Int.init) ?? 1)
        case "first"?: self = .first(w.dropFirst().first.flatMap(Int.init) ?? 1)
        default: return nil
        }
        if case .last(let n) = self, !(1...200).contains(n) { return nil }
        if case .first(let n) = self, !(1...200).contains(n) { return nil }
    }

    private static let tabs: Set<String> = ["tab", "tabs", "pages", "page"]
    private static let fill: Set<String> = ["in", "the", "my", "browser", "open", "all", "this", "these", "of", "window"]
    private static let units: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
    ]
    private static let teens: [String: Int] = [
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
    ]

    /// "close the last 15 pages in the browser". nil: something else is said too, let the model decide.
    static func spoken(_ w: [String]) -> TabPick? {
        guard let v = w.first, Instant.isVerb(v, Instant.closeVerbs), w.count <= 10 else { return nil }
        var number: Int?, end: String?, noun = false, many = false, others = false, plural = false
        for x in w.dropFirst() {
            if let n = Int(x) ?? teens[x] ?? units[x] {
                // "twenty-five"
                if let was = number { guard was >= 20, was % 10 == 0, n < 10, units[x] != nil else { return nil }; number = was + n } else { number = n }
            } else if x == "last" { guard end == nil else { return nil }; end = "last"; many = false }
            else if x == "first" { guard end == nil else { return nil }; end = "first"; many = false }
            else if tabs.contains(x) { noun = true; plural = ["tabs", "pages"].contains(x) }
            else if ["other", "others"].contains(x) { others = true }
            else if ["safari", "chrome"].contains(x) || fill.contains(x) { continue }
            else { return nil }
        }
        guard noun else { return nil }
        if others { return number == nil && end == nil ? .others : nil }
        // "The last tabs" without a number: it is not clear how many.
        guard let end, number != nil || !(many || plural), let n = Optional(number ?? 1), (1...200).contains(n) else { return nil }
        return end == "last" ? .last(n) : .first(n)
    }
}
