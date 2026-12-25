import Foundation

/// Messages that send the user to Kinetika's settings: the pointer then shows where they are.
public enum Waymark {
    /// Is the message about Kinetika's own settings, in the chosen language?
    public static func isAboutSettings(_ message: String) -> Bool {
        let gap = "\u{1}"
        return [
            Trust.advice,
            L("This task needs an AI. Add one or choose a model in Settings."),
            L("I need permission to see the screen: allow it in Kinetika's settings."),
            L("\(gap) is not connected. Connect it in Kinetika's settings."),
            L("The \(gap) key was not accepted. Check it in Kinetika's settings."),
            L("Only Google understands this language. Add a Google key in Settings and turn on the more accurate voice. For now you can type."),
            L("The voice isn't ready yet: download it in Settings. For now you can type."),
        ].contains { known in
            guard let g = known.range(of: gap) else { return message == known }
            let before = known[..<g.lowerBound], after = known[g.upperBound...]
            return message.count > before.count + after.count && message.hasPrefix(before) && message.hasSuffix(after)
        }
    }
}
