import CoreGraphics
import Foundation

public enum ElementKind: String, Sendable, Codable {
    case button, link, field, checkbox, radio, tab, menu, menuItem, slider, text, image, row, other
    /// A part of the window that scrolls separately.
    case part

    public var clickable: Bool { self != .text && self != .part }

    public var title: String {
        switch self {
        case .button: L("button")
        case .link: L("link")
        case .field: L("field")
        case .checkbox: L("checkbox")
        case .radio: L("option")
        case .tab: L("tab")
        case .menu: L("menu")
        case .menuItem: L("menu item")
        case .slider: L("slider")
        case .text: L("text")
        case .image: L("image")
        case .row: L("row")
        case .other: L("element")
        case .part: L("part of the window")
        }
    }
}

public struct ScreenElement: Equatable, Sendable, Identifiable {
    public var id: Int
    public var kind: ElementKind
    public var label: String
    public var value: String
    public var hint: String
    public var focused: Bool
    public var enabled: Bool
    public var secure: Bool
    public var multiline: Bool
    public var inDialog: Bool
    /// The value was cut off, so the whole field must not be rewritten.
    public var clipped = false
    /// The element is on the page itself and not in the frame of the app (the tab bar, the menu).
    public var inPage = false
    public var x: Int
    public var y: Int
    public var width = 0, height = 0
    /// Which separately scrolling part of the window it is in (its number). 0: none.
    public var part = 0
    /// Which edge is cut off: "cut-top", "cut-bottom" or both.
    public var cut = ""
    public var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    public init(id: Int, kind: ElementKind, label: String, value: String = "", hint: String = "", focused: Bool = false,
                enabled: Bool = true, secure: Bool = false, multiline: Bool = false, inDialog: Bool = false, x: Int = 0, y: Int = 0) {
        self.id = id; self.kind = kind; self.label = label; self.value = value; self.hint = hint
        self.focused = focused; self.enabled = enabled; self.secure = secure; self.multiline = multiline
        self.inDialog = inDialog; self.x = x; self.y = y
    }

    /// The name for a person.
    public var name: String {
        if !label.isEmpty { return label }
        return hint
    }
}

public struct ScreenState: Equatable, Sendable {
    public var appName: String
    public var bundleID: String
    public var windowTitle: String
    public var url: String
    public var elements: [ScreenElement]
    public var truncated: Bool
    /// The selected text in the active field or on the page.
    public var selection = ""
    /// The app does not show its buttons: only the picture is visible and the text was read from it.
    public var opaque = false

    public init(appName: String, bundleID: String, windowTitle: String = "", url: String = "", elements: [ScreenElement] = [], truncated: Bool = false) {
        self.appName = appName; self.bundleID = bundleID; self.windowTitle = windowTitle
        self.url = url; self.elements = elements; self.truncated = truncated
    }

    public func element(_ id: Int) -> ScreenElement? { elements.first { $0.id == id } }
    public var focused: ScreenElement? { elements.first { $0.focused } }

    /// What is visible on the screen, without numbers: for comparing "before" and "after".
    public var signature: String {
        windowTitle + "|" + url + "|" + elements.map { "\($0.kind.rawValue):\($0.label):\($0.value):\($0.focused):\($0.enabled)" }.joined(separator: ";")
    }
}

/// `all`: looks through the whole part from start to end and collects what is in it.
public enum ScrollDirection: String, Sendable, Codable { case up, down, top, bottom, all }

/// Everything found after looking through the whole list. `whole`: the end was reached and nothing was skipped.
public struct Gathered: Equatable, Sendable {
    public var area: CGRect, items: [String], whole: Bool
    public init(area: CGRect, items: [String], whole: Bool) { self.area = area; self.items = items; self.whole = whole }
}

public struct KeyChord: Equatable, Sendable {
    public var modifiers: Set<String>  // cmd, shift, option, ctrl
    public var key: String

    static let modifierNames: [String: String] = [
        "cmd": "cmd", "command": "cmd", "meta": "cmd", "shift": "shift", "option": "option", "alt": "option",
        "ctrl": "ctrl", "control": "ctrl",
    ]
    static let keyNames: [String: String] = [
        "return": "return", "enter": "return", "esc": "escape", "escape": "escape", "tab": "tab", "space": "space",
        "delete": "delete", "backspace": "delete", "forwarddelete": "forwarddelete", "up": "up", "down": "down",
        "left": "left", "right": "right", "pageup": "pageup", "pagedown": "pagedown", "home": "home", "end": "end",
        "plus": "=", "minus": "-",
    ]
    public static let single = Set("abcdefghijklmnopqrstuvwxyz0123456789=-[],./;'\\`".map(String.init))

    public init?(_ s: String) {
        let parts = s.lowercased().replacingOccurrences(of: " ", with: "").split(separator: "+").map(String.init)
        guard let last = parts.last else { return nil }
        var mods: Set<String> = []
        for p in parts.dropLast() {
            guard let m = Self.modifierNames[p] else { return nil }
            mods.insert(m)
        }
        if let k = Self.keyNames[last] { key = k } else if Self.single.contains(last) { key = last } else { return nil }
        modifiers = mods
    }

    /// Closes a tab or a window.
    public var closes: Bool { ["cmd+w", "shift+cmd+w"].contains(text) }

    public var text: String {
        (["ctrl", "option", "shift", "cmd"].filter(modifiers.contains) + [key]).joined(separator: "+")
    }

    public var pretty: String {
        let sym = ["ctrl": "⌃", "option": "⌥", "shift": "⇧", "cmd": "⌘"]
        let k = ["return": "Enter", "escape": "Esc", "delete": "⌫", "space": "Space", "tab": "Tab"][key] ?? key.uppercased()
        return ["ctrl", "option", "shift", "cmd"].filter(modifiers.contains).compactMap { sym[$0] }.joined() + k
    }
}

/// What to take a picture of.
public enum Shot: Equatable, Sendable {
    case screen, window
    case part(id: Int?, text: String?, box: [Int]?)
}

/// Where to move Kinetika's pointer.
public enum Aside: Equatable, Sendable { case away, left, right, up, down; case element(Int)
    /// To the user's mouse: to show that it is seen.
    case mouse
}

public enum Action: Equatable, Sendable {
    case click(Int)
    /// Press a place in the picture (x0, y0, x1, y1 in thousandths) when the button is not in the list. The text says what it is.
    case tap([Int], String)
    /// A double click or a right click.
    case mouse(Press, Aim)
    /// Takes and drags to another place in the same app.
    case drag(Aim, Aim)
    /// Sets a slider to that many percent.
    case slide(Int, Double)
    /// Selects words (in a field or on a page) and, if asked, makes them bold, italic or underlined in the text itself.
    case select(Int?, String, [Style] = [])
    /// Puts the last screenshot made by Kinetika into the field.
    case attach(Int?)
    case type(Int?, String)
    /// Replaces the whole text of a field with a new one.
    case replace(Int, String)
    case press(KeyChord)
    case openApp(String)
    /// Presses the red cross of a window; `quit`: then also quits the app itself. An empty name: the one in front.
    case closeApp(String, quit: Bool)
    /// An icon in the bar at the top of the screen, on the right.
    case bar(String)
    /// Closes several browser tabs in one go and checks after each.
    case closeTabs(TabPick)
    case openURL(String)
    case scroll(ScrollDirection, pages: Double, near: Int? = nil)
    case wait(Double)
    /// Scrolls through the whole page or list by itself until it finds the text (variants are separated by "|").
    /// `near`: an element in the part of the window that has to be scrolled.
    case find(String, near: Int? = nil)
    /// Scrolls so that all the given elements and texts are visible together.
    case fit([Int], [String])
    case mark(Mark)
    /// A sketch or a drawing: on a separate card or right on that place of the screen (in thousandths of the picture).
    case sketch(Sketch, at: [Int]?)
    /// Adds to what is already drawn: only new lines; "- line" erases it.
    case addSketch(String)
    case clearMarks
    /// Long-term memory: remember a fact or forget an existing one.
    /// `days`: for how many days after today to keep it; nil: forever.
    case remember(String, days: Int? = nil)
    case forget(Int)
    /// A standing rule "when X, do Y"; `dropRule` 0: delete all.
    case rule(Rule)
    case dropRule(Int)
    /// Starts or ends a video recording.
    case record(Recording)
    case stopRecord
    /// Saves a picture of the screen, a window or a part of it on the desktop.
    case screenshot(Shot = .screen)
    /// Moves Kinetika's pointer itself; presses nothing in the app.
    case aside(Aside)
    /// Changes Kinetika's own text on the screen: its size, its place, or takes it away.
    case mytext(OwnText)
    /// Asks the user briefly and waits for the answer.
    case ask(String)
    /// Starts a long job: many steps until the set time ends. `background`: in the background, without taking the screen.
    case long(String, background: Bool, reads: Bool = true)
    /// Finds a place in a video or a recording by its meaning, and turns it there.
    case moment(MomentJob)
    /// Read the open page to its end.
    case readPage
    /// Turns on the camera so that the user can show a sheet or an object.
    case camera(Camera.Use)
    /// What the user wants to do with the job itself: pause it, go back to a shelved one or drop it.
    case job(JobWord)
    /// Notes down what it found or did.
    case note(String)
    /// Read the text of an app (nil: the one in front) continuously, or stop reading it.
    case follow(String?), unfollow(String?)
    /// What is written there: "minutes | words".
    case lines(String)
    /// What was on the screen lately, or the switch of this memory.
    case seen(SeenWord)
    /// The list of a request with several parts: what was asked and what is already done.
    case todo(String)
    /// Pastes a table or a long text where the cursor is now. nil: the whole collected table.
    case fill(String?)
    /// Cells of a table from the given address; the address can be on another sheet too.
    /// `look`: this is a new table with a header, so it is given a tidy look at once.
    case cells(String, String, look: TableLook? = nil)
    /// Selects a range of cells and, if asked, deletes what is in it or fits the width of the columns.
    case range(String, clear: Bool, fit: Bool = false)

    /// Draws and edits on an open Excalidraw board: one thing per line (`BoardPlan`).
    case board(String)

    /// It is only drawn over the screen or a picture is saved: nothing changes in the app.
    public var isFind: Bool { if case .find = self { true } else { false } }
    public var isOverlay: Bool { switch self { case .mark, .follow, .unfollow, .seen, .sketch, .addSketch, .clearMarks, .rule, .dropRule, .record, .stopRecord, .screenshot, .remember, .forget, .aside, .mytext, .ask, .long, .readPage, .moment, .camera, .job, .note, .todo: true; default: false } }

    public func describe(on state: ScreenState?) -> String {
        switch self {
        case .click(let id):
            guard let e = state?.element(id) else { return L("Press an element") }
            return L("Press: \(e.kind.title) “\(Text.clip(e.name.isEmpty ? "unnamed" : e.name, 60))”")
        case .tap(_, let t): return L("Press: “\(Text.clip(t.isEmpty ? "a place in the picture" : t, 60))”")
        case .mouse(let p, let s):
            let n = Text.clip(s.name(on: state), 60)
            return p == .double ? L("Double-click: “\(n)”") : L("Right-click: “\(n)”")
        case .drag(let a, let b): return L("Drag: “\(Text.clip(a.name(on: state), 50))” → “\(Text.clip(b.name(on: state), 50))”")
        case .slide(let i, let p): return L("Set “\(Text.clip(state?.element(i)?.name ?? "", 40))” to \(Int(p))%")
        case .select(_, let t, let l):
            let w = Text.clip(t, 80)
            return l.isEmpty ? L("Select “\(w)”") : L("Format (\(l.map(\.rawValue).joined(separator: ", "))) “\(w)”")
        case .attach: return L("Insert the picture")
        case .type(let id, let t):
            let place = id.flatMap { state?.element($0)?.name }.flatMap { $0.isEmpty ? nil : L(" into “\(Text.clip($0, 40))”") } ?? ""
            return L("Type\(place): “\(Text.clip(t, 120))”")
        case .replace(let id, let t):
            let place = (state?.element(id)?.name).flatMap { $0.isEmpty ? nil : L(" “\(Text.clip($0, 40))”") } ?? ""
            return L("Rewrite the field\(place): “\(Text.clip(t, 120))”")
        case .press(let k): return L("Press the key \(k.pretty)")
        case .openApp(let n): return L("Open \(n)")
        case .closeApp(let n, let q): return (q ? L("Turn off") : L("Close")) + L(" \(n.isEmpty ? state?.appName ?? "the app" : n)")
        case .closeTabs: return L("Close tabs")
        case .openURL(let u): return L("Open the page \(Text.clip(u, 90))")
        case .find(let t, _): return L("Find “\(Text.clip(t, 60))”")
        case .fit: return L("Scroll so that everything is visible")
        case .scroll(let d, let pages, _):
            let bit = pages < 0.45 ? L(" a little") : ""
            switch d {
            case .up: return L("Scroll up\(bit)")
            case .down: return L("Scroll down\(bit)")
            case .all: return L("Look through the whole list")
            case .top: return L("Scroll to the top")
            case .bottom: return L("Scroll to the bottom")
            }
        case .wait: return L("Wait")
        case .mark(let m):
            let what = m.text.map { L(" “\(Text.clip($0, 60))”") } ?? m.id.flatMap { state?.element($0)?.name }.map { L(" “\(Text.clip($0, 60))”") } ?? ""
            switch m.shape { case .underline: return L("Underline") + what; case .circle: return L("Circle") + what; case .arrow: return L("Show") + what
            case .check: return L("Tick") + what; case .cross: return L("Cross") + what; case .highlight: return L("Highlight") + what; case .outline: return L("Trace the outline") }
        case .sketch: return L("Draw a sketch")
        case .addSketch: return L("Add to the drawing")
        case .board(let t): return BoardPlan.deletes(t) ? L("Erase on the board") : L("Draw on the board")
        case .clearMarks: return L("Clear the drawings")
        case .bar(let n): return L("Press “\(n)” in the menu bar")
        case .aside: return L("Move Kinetika's pointer")
        case .mytext: return L("Change Kinetika's text on the screen")
        case .ask: return L("Ask")
        case .moment(let j): return j.name
        case .readPage: return L("Read the page")
        case .camera(.close): return L("Turn the camera off")
        case .camera: return L("Look through the camera")
        case .long: return L("Start a long job")
        case .job(let j): return j == .pause ? L("Pause the job") : j == .drop ? L("Drop the job") : j == .teach(true) ? L("Show it step by step") : j == .teach(false) ? L("Do it myself") : L("Go on with the job set aside")
        case .note(let t): return L("Note: \(Text.clip(t, 120))")
        case .todo: return L("Make a list")
        case .follow(let a): return L("Read along") + (a.map { ": " + $0 } ?? "")
        case .unfollow: return L("Stop reading along")
        case .seen(let w):
            switch w {
            case .find(let q): return L("Recall what was on the screen") + (q.isEmpty ? "" : ": " + q)
            case .on: return L("Remember what was on the screen")
            case .off: return L("Stop remembering the screen")
            case .forget: return L("Forget what was on the screen")
            }
        case .lines(let q): return L("Look through the lines") + ": " + q
        case .fill(let t): return t == nil ? L("Write the collected table") : L("Write: “\(Text.clip(t ?? "", 80))”")
        case .cells(let a, let t, _): return L("Write to \(a): “\(Text.clip(t.replacingOccurrences(of: "\t", with: ", "), 80))”")
        case .range(let a, let clear, let fit): return fit ? L("Fit the width of \(a)") : clear ? L("Clear \(a)") : L("Select \(a)")
        case .remember(let t, _): return L("Remember: “\(Text.clip(t, 160))”")
        case .rule(let r): return L("Rule: ") + r.title + (r.act.isEmpty ? "" : L(" – ") + Text.clip(r.act, 120))
        case .dropRule(let i): return i == 0 ? L("Delete all rules") : L("Delete rule r\(i)")
        case .record(let r): return (r.window ? L("Record the window") : L("Record the screen")) + (r.voice ? L(" with the microphone") : "")
        case .stopRecord: return L("Stop recording")
        case .forget(let i): return L("Forget m\(i)")
        case .screenshot(let s): return s == .screen ? L("Save a screenshot") : s == .window ? L("Save a window screenshot") : L("Save a picture of part of the screen")
        }
    }

    /// A short label next to the pointer. The text being typed is not shown here.
    public func brief(on state: ScreenState?) -> String {
        switch self {
        case .click(let id):
            let n = Text.collapse(state?.element(id)?.name ?? "")
            return n.isEmpty ? L("Pressing") : L("Pressing “\(Text.clip(n, 20))”")
        case .tap: return L("Pressing")
        case .mouse(let p, _): return p == .double ? L("Double-clicking") : L("Opening the menu")
        case .drag: return L("Dragging")
        case .slide: return L("Adjusting")
        case .select(_, _, let l): return l.first.map { l.count > 1 ? L("Formatting") : $0 == .bold ? L("Making bold") : $0 == .italic ? L("Making italic") : L("Underlining") } ?? L("Selecting")
        case .attach: return L("Inserting the picture")
        case .type: return L("Typing")
        case .replace: return L("Rewriting")
        case .press(let k):
            switch k.text {
            case "cmd+w", "shift+cmd+w": return L("Closing")
            case "cmd+t": return L("New tab")
            case "cmd+[", "cmd+left": return L("Going back")
            case "cmd+]", "cmd+right": return L("Going forward")
            case "cmd+r": return L("Refreshing")
            case "cmd+m": return L("Minimising")
            case "ctrl+tab", "ctrl+shift+tab": return L("Switching tabs")
            default: return L("Pressing \(k.pretty)")
            }
        case .openApp(let n): return L("Opening \(Text.clip(n, 20))")
        case .bar: return L("Pressing")
        case .closeApp(_, let q): return q ? L("Quitting") : L("Closing")
        case .closeTabs: return L("Closing tabs")
        case .openURL(let u): return L("Opening \(Text.clip(URLComponents(string: u)?.host ?? "the page", 22))")
        case .find: return L("Searching")
        case .scroll, .fit: return L("Scrolling")
        case .wait: return L("Waiting")
        case .mark(let m): switch m.shape { case .underline: return L("Underlining"); case .circle: return L("Circling"); case .arrow: return L("Showing"); case .check, .cross, .highlight: return L("Marking"); case .outline: return L("Tracing") }
        case .sketch, .addSketch, .board: return L("Drawing")
        case .clearMarks: return L("Clearing")
        case .aside, .mytext: return ""
        case .ask: return L("Asking")
        case .moment(let j): return Text.clip(j.name, 32)
        case .readPage: return L("Reading the page")
        case .camera: return L("Looking through the camera")
        case .long: return L("Starting")
        case .note, .todo: return L("Taking notes")
        case .follow, .unfollow, .lines: return L("Reading")
        case .seen: return L("Recalling")
        case .fill, .cells: return L("Filling in")
        case .range(_, let clear, let fit): return fit ? L("Fitting columns") : clear ? L("Clearing") : L("Selecting")
        case .rule: return L("Setting a rule")
        case .dropRule: return L("Deleting a rule")
        case .record, .stopRecord, .job: return ""
        case .remember: return L("Remembering")
        case .forget: return L("Forgetting")
        case .screenshot: return L("Taking a picture")
        }
    }
}
