import Foundation

/// What to write under the bubble. Mostly nothing: the result can be seen anyway.
public enum Activity {
    /// Actions that are worth naming. Others ("Clicking", "Scrolling", "Thinking") would only distract.
    private static let telling = ["Opening", "Closing", "Quitting", "Typing", "Rewriting", "Filling in", "Reading", "Searching", "Refreshing", "Going back", "Waiting until", "Waiting for", "Taking a picture", "Underlining", "Circling", "Showing"]
    public static func worth(_ s: String) -> String? { telling.contains { s.hasPrefix($0) } ? s : nil }

    /// After how many seconds it is said that thinking or working really takes long.
    public static let patience = 3.0
    /// How long a finished action stays visible at most.
    public static let linger = 0.9

    /// A word for a longer job.
    public static func long(_ request: String, thinking: String, big: Bool) -> String {
        if let s = worth(thinking) { return s }
        if Text.words(request).contains(where: { w in ["find", "search", "lookup"].contains { w.hasPrefix($0) } }) { return L("Searching") }
        return big ? L("Working") : L("Thinking")
    }
}
