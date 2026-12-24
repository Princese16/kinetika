import Foundation

/// An answer by voice to the confirmation card. "Yes" alone is not enough: a television can say it too.
public enum Consent: Equatable, Sendable {
    case yes, no
    /// It sounds like consent, but it was not said what to do.
    case unsure
    /// "No, to Emma", "change the ending": do not do this one, and pass the words on as a new request.
    case change
    case other

    struct Group { var say: String; var spoken: [String]; var label: [String] }
    static let groups: [Group] = [
        Group(say: "delete", spoken: ["delet", "remove"], label: ["delet", "remov", "eras", "trash", "discard"]),
        Group(say: "buy", spoken: ["buy", "pay", "order"],
              label: ["buy", "pay", "order", "purchas", "checkout", "transfer", "book", "reserve"]),
        Group(say: "post", spoken: ["post", "publish"], label: ["post", "tweet", "publish"]),
        Group(say: "send", spoken: ["send"], label: ["send", "resend", "paperplane"]),
    ]
    private static let agree: Set<String> = ["yes", "ok", "okay", "yeah", "yep", "yup", "sure"]
    private static let general = ["confirm", "press", "click", "proceed", "ahead"]
    private static let soft: Set<String> = ["to", "it", "that", "please", "now", "thanks", "don", "t", "do", "need"]

    static func group(_ what: String) -> Group? {
        // Look at the name of the button itself, not at the word "Press".
        let w = Text.words(Risk.withoutFiles(what))
        return groups.first { g in w.contains { x in g.label.contains { x.hasPrefix($0) } } } ?? groups.first { g in Words.all.values.contains { l in w.contains(where: words(g, l).contains) } }
    }
    /// The words of the same group in another language.
    private static func words(_ g: Group, _ l: Words) -> Words.List {
        switch g.say { case "delete": l.delete; case "buy": l.buy; case "post": l.post; default: l.send }
    }
    private static func say(_ g: Group?, _ l: Words) -> String {
        l.say[g.map { ["send": 1, "delete": 2, "buy": 3, "post": 4][$0.say] ?? 5 } ?? 5]
    }

    /// What to say to confirm.
    public static func phrase(_ what: String) -> String {
        let g = group(what)
        if let l = Words.now { return l.say[0] + Lang.now.comma + say(g, l) }
        return L("yes, \(g?.say ?? "confirm")")
    }

    /// The question on the card: "Press: button “Send”" → "Press “Send”?" Every language has its own quotation marks.
    public static func question(_ what: String) -> String {
        guard what.hasPrefix(L("Press: ")), let q = what.firstIndex(where: { "„“”«‘「\"".contains($0) }) else { return Lang.now.asking(what) }
        // In these languages the verb stands in a different place.
        switch Lang.now {
        case .ja: return what[q...] + "を押しますか？"
        case .ko: return what[q...] + " 누를까요?"
        case .zh: return "要按下" + what[q...] + "吗？"
        default: return Lang.now.asking(L("Press ") + what[q...])
        }
    }

    /// "はい、送信して", "네, 보내 줘", "是的，发送". The words are joined here, so it is consent only if nothing is said besides "yes" and the action:
    /// "送信しないで" (do not send) and "送信する前に見せて" (show me before sending) are not consent.
    private static func glued(_ s: String, _ l: Words, _ own: Group?) -> Consent {
        func rest(_ lists: [Words.List]) -> String { lists.reduce(s) { Words.without($1, $0) ?? $0 } }
        let extra = [l.thanks, l.small], acts = groups.map { words($0, l) } + [l.confirm]
        if Words.without(l.but, s) != nil { return .change }
        if Words.without(l.no, s) != nil || l.stop.contains(s) { return rest([l.no, l.stop] + acts + extra).count <= 1 ? .no : .change }
        let agreed = l.yes.parts.contains(where: s.hasPrefix)
        let meant = (own.map { [words($0, l)] } ?? groups.map { words($0, l) }) + [l.confirm]
        if meant.contains(where: { Words.without($0, s) != nil }) {
            guard rest(meant + [l.yes] + extra).isEmpty else { return agreed ? .change : .unsure }
            return agreed ? .yes : .unsure
        }
        if acts.contains(where: { Words.without($0, s) != nil }) { return .unsure }
        return agreed && rest([l.yes] + extra).isEmpty ? .unsure : .other
    }

    public static func judge(_ raw: String, what: String) -> Consent {
        let w = Text.words(raw)
        guard let f = w.first else { return .other }
        if Lang.now.glued, let l = Words.now, w.contains(where: Text.isGlued) { return glued(w.joined(), l, group(what)) }
        let all = groups.flatMap(\.spoken) + general, l = Words.now
        let refuses: Set<String> = ["no", "cancel", "nope", "never", "wait"]
        func refusal(_ x: String) -> Bool { refuses.contains(x) || l?.no.contains(x) == true }
        // The chosen language: "ja, senden", "oui, envoie".
        func meant(_ g: Group?, _ x: String) -> Bool {
            guard let l else { return false }
            return l.confirm.contains(x) || (g.map { [$0] } ?? groups).contains { words($0, l).contains(x) }
        }
        // "Don't send it", "do not delete", "yes, don't send".
        let dont = w.count <= 6 && w.contains(where: { ["don", "dont", "never", "not"].contains($0) }) && !w.contains(where: { ["but", "change", "instead"].contains($0) })
        if dont { return .no }
        if w.contains(where: { ["but", "change"].contains($0) || l?.but.contains($0) == true }) { return .change }
        if refusal(f) || Instant.soundsLikeStop(raw) {
            return w.allSatisfy({ refusal($0) || soft.contains($0) || l?.thanks.contains($0) == true || l?.small.contains($0) == true }) || w.count == 1 || Instant.soundsLikeStop(raw) ? .no : .change
        }
        guard w.count <= 6, !w.contains(where: refusal) else { return w.contains(where: refusal) && w.count <= 4 ? .no : .other }
        let own = group(what), agreed = agree.contains(f) || l?.yes.contains(f) == true
        let verbs = (own?.spoken ?? groups.flatMap(\.spoken)) + general
        if w.contains(where: { x in verbs.contains { x.hasPrefix($0) } || meant(own, x) }) { return agreed ? .yes : .unsure }
        if w.contains(where: { x in all.contains { x.hasPrefix($0) } || meant(nil, x) }) { return .unsure }
        return agreed && w.count <= 3 ? .unsure : .other
    }
}
