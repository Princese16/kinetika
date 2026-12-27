import Foundation

/// Whether it is time to look at the screen after a click: something has happened and has settled.
public enum Calm: Equatable, Sendable {
    case wait, go, giveUp

    /// What the app itself said after the action.
    public struct News: Equatable, Sendable {
        /// A window, menu or page opened or closed, or a choice changed. Focus alone does not count: the real change only comes after it.
        public var solid = false
        /// How many seconds ago it last said something.
        public var ago = Double.infinity
        public init(solid: Bool = false, ago: Double = .infinity) { self.solid = solid; self.ago = ago }
    }

    /// `still`: for how many seconds the picture has not moved; `patience`: how long to wait when nothing happens.
    /// When the app says nothing, the wait is exactly what it used to be.
    public static func judge(passed: Double, change: Change, still: Double, news: News, patience: Double) -> Calm {
        if change == .none { return passed > patience ? .giveUp : .wait }
        // The app itself said what happened and went quiet: no extra caution is needed.
        if news.solid, news.ago >= 0.06, still >= 0.07 { return .go }
        // A small change may be only the colour of a button: the real one is still coming.
        return still >= 0.15 && (change == .big || passed > 0.35) ? .go : .wait
    }
}
