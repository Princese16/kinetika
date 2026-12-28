import Foundation

/// A step on a screen that cannot be seen yet: the model foresees it, and the app does it only when such an element really appears.
public enum Foreseen: Equatable, Sendable {
    /// The words the button may have ("Ton" or "Sound").
    case click([String])
    /// A folder or a file is opened with a double click.
    case double([String])
    case type(field: [String], text: String)
    case press(KeyChord)

    public static let most = 4

    static func names(_ s: Any?) -> [String]? {
        let n = (s as? String ?? "").split(separator: "|").map { Text.collapse(String($0)) }.filter { !Text.words($0).isEmpty && $0.count <= 80 }
        return n.isEmpty ? nil : Array(n.prefix(3))
    }
    init?(_ r: [String: Any]) {
        switch r["do"] as? String {
        case "click": guard let n = Self.names(r["text"]) else { return nil }; self = .click(n)
        case "double": guard let n = Self.names(r["text"]) else { return nil }; self = .double(n)
        case "type", "replace":
            guard let n = Self.names(r["field"]), let t = r["text"] as? String, !t.isEmpty, t.count <= 2_000 else { return nil }
            self = .type(field: n, text: t)
        case "press":
            guard let k = (r["text"] as? String).flatMap({ KeyChord($0) }), !k.closes, !["delete", "forwarddelete"].contains(k.key) else { return nil }
            self = .press(k)
        default: return nil
        }
    }

    var about: String {
        switch self {
        case .click(let n): "click " + PlannerWire.quote(n[0])
        case .double(let n): "double " + PlannerWire.quote(n[0])
        case .type(let f, _): "type into " + PlannerWire.quote(f[0])
        case .press(let k): "press " + k.text
        }
    }

    enum Place: Equatable { case ready(Action), absent, unsure(String) }

    /// Whether this step has only one meaning on the present screen.
    func place(in s: ScreenState) -> Place {
        switch self {
        case .press(let k): return .ready(.press(k))
        case .click(let n):
            // A field or a switch depends on what it is set to now: the model decides that when it sees the screen.
            return Self.only(n, s.elements.filter { $0.kind.clickable && ![.field, .checkbox, .slider].contains($0.kind) }) { .click($0.id) }
        case .double(let n):
            return Self.only(n, s.elements.filter { [.row, .image, .button, .link, .other].contains($0.kind) }) { .mouse(.double, .element($0.id)) }
        case .type(let f, let t):
            return Self.only(f, s.elements.filter { $0.kind == .field && !$0.secure }) { Habit.isSearch($0) ? .replace($0.id, t) : $0.value.isEmpty ? .type($0.id, t) : nil }
        }
    }
    private static func only(_ names: [String], _ all: [ScreenElement], _ act: (ScreenElement) -> Action?) -> Place {
        func plain(_ x: String) -> String { Text.words(Habit.clean(x)).joined(separator: " ") }
        for n in names {
            let hits = all.filter { plain($0.name) == plain(n) }
            guard !hits.isEmpty else { continue }
            guard hits.count == 1 else { return .unsure("there are \(hits.count) elements with that name") }
            guard hits[0].enabled else { return .unsure("it is disabled") }
            return act(hits[0]).map { .ready($0) } ?? .unsure("there is already text in that field")
        }
        return .absent
    }
}

extension PlannerWire {
    /// Added to the instructions only when several steps at once are turned on in the settings.
    public static let ahead = """


    Steps ahead. This adds to the rule about several actions. Every reply costs the user a second or more, so when you already know for certain which steps come on the screens after your actions, send them too, in the key "then", right after "actions":
    "then":[{"do":"click","text":"Ton|Sound"},{"do":"type","field":"Suchen|Search","text":"..."},{"do":"press","text":"cmd+f"}]
    At most 4, in order. double works like click, for folders and files. text of click = the words on that button as they will stand there; if you are unsure in which language, give both with | between them. After every step the app looks at the screen, does the next one only if exactly one such element is there, and otherwise comes back to you and tells you what was done. "done" then says whether the request is finished after the last step in "then".
    - Use it when the way is known: the user named the places themselves, or every Mac, program or well-known site is built that way (menus, settings, folders).
    - What is already in the list goes into "actions" with its id, never into "then". "then" is never sent without actions.
    - Never in "then": anything risky; a switch or checkbox; a choice that depends on what will be written there (a result, a price, who is online, an amount); an answer you have to read first: then leave done=false.
    - Not sure what the next screen looks like: leave "then" out. A wrong guess takes longer than asking.
    """
}
