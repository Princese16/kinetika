import Foundation

/// When it is worth thinking harder. Small things stay fast, and where judgement is needed, one step is done more carefully.
public enum Mind {
    private static let judgement = ["advice", "recommend", "compare", "should", "best", "worth", "plan", "suggest", "choose", "pick", "decide", "opinion", "better", "why"]
    /// Whether the request needs an opinion, a choice or a plan and not only a click.
    public static func needsThought(_ request: String) -> Bool {
        let w = Text.words(request)
        return w.count >= 4 && w.contains { x in judgement.contains { x.hasPrefix($0) } }
    }
    /// Whether the answer sounds like giving up.
    public static func givesUp(_ say: String) -> Bool {
        let s = " " + Text.words(say).joined(separator: " ")
        return [" i could not", " i can t", " i cannot", " couldn t", " i did not find", " i didn t find", " not able to", " unable to"].contains { s.contains($0) }
    }
}
