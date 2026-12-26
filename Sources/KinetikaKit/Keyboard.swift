import AppKit
import Carbon.HIToolbox
import KinetikaCore

enum Keyboard {
    static func source() -> CGEventSource? {
        let s = CGEventSource(stateID: .privateState)
        s?.userData = AXScreen.eventMark
        return s
    }

    static let codes: [String: Int] = [
        "return": kVK_Return, "escape": kVK_Escape, "tab": kVK_Tab, "space": kVK_Space, "delete": kVK_Delete, "forwarddelete": kVK_ForwardDelete,
        "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
        "home": kVK_Home, "end": kVK_End,
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H,
        "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P,
        "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y, "z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5,
        "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9, "=": kVK_ANSI_Equal, "-": kVK_ANSI_Minus, "[": kVK_ANSI_LeftBracket,
        "]": kVK_ANSI_RightBracket, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash, ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote,
        "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave,
    ]

    /// `hold`: how long to wait after each half of the press, in microseconds.
    static func press(_ k: KeyChord, hold: UInt32 = 12_000) -> Bool {
        guard let usual = codes[k.key] else { return false }
        // Letters are pressed where this keyboard has them: on a French one the place of A is Q, and ⌘Q would quit the app.
        let letter = k.key.count == 1 && k.key.first!.isLetter && !k.modifiers.contains("option"), own = letter ? KeyPlaces.of(k.key, command: k.modifiers.contains("cmd")) : usual, code = own ?? usual
        var flags: CGEventFlags = []
        if k.modifiers.contains("cmd") { flags.insert(.maskCommand) }
        if k.modifiers.contains("shift") { flags.insert(.maskShift) }
        if k.modifiers.contains("option") { flags.insert(.maskAlternate) }
        if k.modifiers.contains("ctrl") { flags.insert(.maskControl) }
        let src = source()
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: down) else { return false }
            e.flags = flags
            // A keyboard without this letter (Greek, Russian): the letter itself is sent along.
            if own == nil, k.modifiers.isEmpty { let u = Array(k.key.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
            e.setIntegerValueField(.eventSourceUserData, value: AXScreen.eventMark)
            e.post(tap: .cghidEventTap)
            usleep(hold)
        }
        return true
    }

    /// Puts text on the clipboard for a moment and then restores what was there.
    struct Clipboard {
        private let old: [[NSPasteboard.PasteboardType: Data]]
        private let mine: Int
        init(_ text: String) { self.init { $0.setString(text, forType: .string) } }
        init(_ text: String, html: String) { self.init { $0.setString(html, forType: .html); $0.setString(text, forType: .string) } }
        init(png: Data) { self.init { $0.setData(png, forType: .png) } }
        private init(_ fill: (NSPasteboardItem) -> Void) {
            let p = NSPasteboard.general
            old = (p.pasteboardItems ?? []).map { i in Dictionary(uniqueKeysWithValues: i.types.compactMap { t in i.data(forType: t).map { (t, $0) } }) }
            p.clearContents()
            let item = NSPasteboardItem()
            fill(item)
            // Clipboard history apps do not collect such text.
            item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
            p.writeObjects([item])
            mine = p.changeCount
        }
        func restore(force: Bool = false) {
            let p = NSPasteboard.general
            // If the user copied something in the meantime, leave it alone.
            guard force || p.changeCount == mine else { return }
            p.clearContents()
            p.writeObjects(old.map { d in let i = NSPasteboardItem(); for (t, v) in d { i.setData(v, forType: t) }; return i })
        }
    }

    /// How to go to a new line without sending the message.
    enum Line { case shift, paste, space }

    /// Types letter by letter. `ok` is checked before every letter: the text must not go into another window.
    static func flow(_ text: String, line: Line, ok: () -> Bool) async -> Bool {
        let begun = ContinuousClock.now
        var clip: Clipboard?
        defer { clip?.restore() }
        for b in Typing.beats(text) {
            try? await Task.sleep(until: begun + .seconds(b.at))
            guard !Task.isCancelled, ok() else { return false }
            guard b.text == "\n" else { if await type(b.text) { continue }; return false }
            switch line {
            case .space: guard await type(" ") else { return false }
            case .shift: guard press(KeyChord("shift+return")!) else { return false }
            case .paste:
                if clip == nil { clip = Clipboard("\n") }
                guard press(KeyChord("cmd+v")!) else { return false }
            }
        }
        if clip != nil { try? await Task.sleep(for: .milliseconds(250)) }
        return !Task.isCancelled
    }

    /// Erases this many letters backwards.
    static func erase(_ n: Int, ok: () -> Bool) async -> Bool {
        let src = source()
        for i in 0..<n {
            if i % 8 == 0, Task.isCancelled || !ok() { return false }
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_Delete), keyDown: down) else { return false }
                e.flags = []
                e.setIntegerValueField(.eventSourceUserData, value: AXScreen.eventMark)
                e.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: .milliseconds(4))
        }
        return true
    }

    /// Goes left with the arrow key and selects this many characters before that place.
    static func walk(left n: Int, marking m: Int) async -> Bool {
        let src = source()
        for i in 0..<(n + m) {
            if i % 8 == 0, Task.isCancelled { return false }
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_LeftArrow), keyDown: down) else { return false }
                e.flags = i < n ? [.maskNumericPad, .maskSecondaryFn] : [.maskNumericPad, .maskSecondaryFn, .maskShift]
                e.setIntegerValueField(.eventSourceUserData, value: AXScreen.eventMark)
                e.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: .milliseconds(3))
        }
        return true
    }

    /// Types the characters directly, so it does not matter which keyboard layout is on.
    static func type(_ text: String) async -> Bool {
        let src = source()
        var units: [[UniChar]] = [[]]
        for ch in text {
            let u = Array(String(ch).utf16)
            if units[units.count - 1].count + u.count > 16 { units.append([]) }
            units[units.count - 1] += u
        }
        for chunk in units where !chunk.isEmpty {
            if Task.isCancelled { return false }
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down) else { return false }
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                e.setIntegerValueField(.eventSourceUserData, value: AXScreen.eventMark)
                e.post(tap: .cghidEventTap)
            }
            if units.count > 1 { try? await Task.sleep(for: .milliseconds(8)) }
        }
        return true
    }
}
