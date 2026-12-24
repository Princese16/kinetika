import Foundation

/// What happened while the model was still writing its answer.
enum Thought: Sendable {
    case answer(String, [Early.Did])
    /// The user said something new.
    case interrupted([Early.Did])
    /// The screen changed while thinking: the answer would be out of date.
    case changed
    /// A step that was begun failed: do not wait for the rest of the answer.
    case stopped([Early.Did])
    /// The model broke off; what was done until then must not be lost.
    case broken(any Error, [Early.Did])
}

/// Actions that can be begun before the answer is written to the end.
enum Early {
    struct Did: Sendable { var action: PlannedAction; var step: Engine.Step; var quiet: Bool }

    /// The next action that can already be done. nil: there is none, it is not suitable, or the model has started to write something else.
    static func next(_ reply: PlannerReply, after did: [Did]) -> PlannedAction? {
        guard matches(reply, did), reply.actions.count > did.count else { return nil }
        let p = reply.actions[did.count]
        guard !p.risky else { return nil }
        switch p.action {
        case .click, .type, .replace, .openApp, .openURL: return p
        case .press(let k): return k.key == "return" ? nil : p
        // Everything else (questions, notes, drawing, closing, tables) waits for the whole answer.
        default: return nil
        }
    }

    /// Whether the answer begins with exactly the actions that were already done.
    static func matches(_ reply: PlannerReply, _ did: [Did]) -> Bool { Array(reply.actions.prefix(did.count)) == did.map(\.action) }

    /// Whether the screen is essentially different from the one the model sees: another app, page, a window that popped up or other content.
    static func moved(_ a: ScreenState, _ b: ScreenState) -> Bool {
        if a.bundleID != b.bundleID { return true }
        // Numbers in the title ("(3) Inbox", a clock) are not another window yet.
        func plain(_ s: String) -> String { s.filter { !$0.isNumber && $0 != "(" && $0 != ")" && $0 != " " } }
        func page(_ s: String) -> String { String(s.prefix { $0 != "?" && $0 != "#" }) }
        if plain(a.windowTitle) != plain(b.windowTitle), page(a.url) != page(b.url) || a.url.isEmpty { return true }
        if a.elements.contains(where: \.inDialog) != b.elements.contains(where: \.inDialog) { return true }
        let x = Set(a.elements.map { $0.kind.rawValue + $0.label }), y = Set(b.elements.map { $0.kind.rawValue + $0.label })
        guard max(x.count, y.count) >= 6 else { return false }
        return Double(x.symmetricDifference(y).count) > 0.5 * Double(x.union(y).count)
    }
}
