import Foundation

public enum Verdict: Equatable, Sendable {
    case allow
    case ask(String)
    case deny(String)
}

/// Rules that work without the model and that the model cannot get around.
public enum Risk {
    public enum Origin: Sendable { case user, planner }

    // MARK: Apps

    /// Here the app reads and presses nothing.
    static let forbiddenApps: [String] = [
        "com.apple.passwords", "com.apple.keychainaccess", "com.1password", "com.agilebits", "com.bitwarden", "com.lastpass",
        "com.dashlane", "org.keepassxc", "me.proton.pass", "com.apple.securityagent", "com.apple.localauthentication",
        "com.apple.usernotificationcenter", "com.apple.coreservices.uiagent", "io.github.kinetika-mac.app",
    ]
    /// Here every action is confirmed.
    static let carefulApps: [String] = [
        "com.apple.systempreferences", "com.apple.terminal", "com.googlecode.iterm2", "dev.warp", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "org.alacritty", "com.apple.scripteditor2", "com.apple.shortcuts", "com.apple.automator", "com.apple.diskutility",
        "com.apple.activitymonitor",
    ]

    public static func isForbidden(bundleID: String) -> Bool { has(forbiddenApps, bundleID) }
    /// A question of the system (a password, a permission) and not an app being worked with.
    static let prompts = ["com.apple.securityagent", "com.apple.localauthentication", "com.apple.usernotificationcenter", "com.apple.coreservices.uiagent"]
    public static func isPrompt(bundleID: String) -> Bool { has(prompts, bundleID) }
    /// Why nothing is done here and what to do next.
    static func closed(_ s: ScreenState) -> String {
        if isPrompt(bundleID: s.bundleID) { return L("The Mac is asking something. Answer it and say it again.") }
        if has(["io.github.kinetika-mac.app"], s.bundleID) { return L("My settings are in front. Close them and say it again.") }
        return L("\(s.appName) is in front and I don't touch it. Open another window and say it again.")
    }
    public static func isCareful(bundleID: String) -> Bool { has(carefulApps, bundleID) }
    private static func has(_ list: [String], _ id: String) -> Bool {
        let b = id.lowercased()
        return list.contains { b == $0 || b.hasPrefix($0 + ".") || b.hasPrefix($0 + "-") }
    }

    // MARK: Words

    /// Beginnings of words (without diacritics).
    static let stems: [String] = [
        // other languages: send, delete, pay, buy, post, agree, sign in, install
        // English (longer stems)
        "submit", "publish", "tweet", "delet", "remov", "eras", "uninstall", "purchas", "payment", "checkout", "transfer", "password", "passcode",
        "credential", "unsubscrib", "subscrib", "donat", "authoriz", "authoris", "deactivat", "permanent", "paperplane",
        // other languages that are common on sites
        "senden", "loschen", "kaufen", "bezahl", "bestell", "wyslij", "usun", "zaplac", "zamow", "отправ", "удал", "купит", "оплат", "заказ",
    ]
    static let exact: Set<String> = [
        "send", "sending", "resend", "reply", "forward", "post", "trash", "format", "buy", "pay", "order", "wire", "login", "logout", "signin",
        "signout", "signup", "share", "confirm", "accept", "agree", "allow", "install", "book", "reserve", "discard", "reset", "revoke", "block",
        "invite", "approve", "clear", "empty", "restart", "shutdown", "merge", "deploy", "sell", "trade", "bet", "sign", "kup",
    ]
    static let phrases: [String] = ["log in", "log out", "sign in", "sign out", "sign up", "check out", "shut down", "turn off", "place order", "get started free"]
    static let affirm: Set<String> = ["ok", "yes", "continue", "next", "done", "proceed", "save", "replace", "don t save"]
    static func affirms(_ label: String) -> Bool { let w = Text.words(label); return affirm.contains(w.joined(separator: " ")) || (w.count == 1 && Words.agrees.word(w[0])) }
    /// The model made up the name of the place here, so even one such word is enough.
    private static func affirmsIn(_ w: [String]) -> Bool { !Set(w).isDisjoint(with: affirm) || (w.count <= 2 && w.contains(where: Words.agrees.word)) }
    static let searchWords = ["search", "find", "address", "url", "filter"]

    public static func riskyWord(in label: String) -> String? {
        let words = Text.words(label)
        for w in words where exact.contains(w) || stems.contains(where: { w.hasPrefix($0) }) { return w }
        let joined = " " + words.joined(separator: " ") + " "
        return phrases.first { joined.contains(" \($0) ") } ?? Words.risky.hit(words)
    }

    // MARK: What really matters

    /// Sending, posting, deleting, buying, paying, transferring: this cannot be undone.
    static let vitalStems: [String] = [
        "submit", "publish", "tweet", "delet", "remov", "eras", "uninstall", "purchas", "payment", "checkout", "transfer", "donat", "permanent", "paperplane", "deactivat",
        "senden", "loschen", "kaufen", "bezahl", "bestell", "wyslij", "usun", "zaplac", "zamow", "отправ", "удал", "купит", "оплат", "заказ",
    ]
    static let vitalExact: Set<String> = ["send", "sending", "resend", "post", "trash", "format", "buy", "pay", "order", "wire", "book", "reserve", "discard", "sell", "trade", "bet", "confirm", "deploy", "merge", "sign", "kup", "wyslij"]

    static func isVital(_ label: String) -> Bool {
        let w = Text.words(label)
        if w.contains(where: { x in vitalExact.contains(x) || vitalStems.contains { x.hasPrefix($0) } }) {
            // "Sign in", "Download" and the like are not irreversible actions.
            return !(w.count <= 3 && w.first == "sign" && ["in", "up", "out"].contains(w.dropFirst().first ?? ""))
        }
        return (" " + w.joined(separator: " ") + " ").contains(" check out ") || Words.vital.hit(w) != nil
    }

    static func isTrash(_ l: String) -> Bool { Text.words(l).contains { ["trash", "bin"].contains($0) || Words.trash.contains($0) } }
    /// A double click would run such a file.
    static func opensProgram(_ l: String) -> Bool { l.range(of: "(?i)\\.(app|command|sh|zsh|pkg|mpkg|dmg|scpt|applescript|jar|tool|workflow|terminal|py|exe|msi)\\b", options: .regularExpression) != nil }

    // MARK: Files and tables

    static let fileEnds = "xlsx|xlsm|xls|csv|tsv|numbers|ods|docx|doc|pages|odt|rtf|txt|md|pdf|pptx|ppt|key|png|jpg|jpeg|zip"
    /// The name of a file says nothing about what a button does: "Book.xlsx" is not a booking.
    static func withoutFiles(_ s: String) -> String {
        s.replacingOccurrences(of: "(?i)(\\bbook\\s*\\(?\\d*\\)?|[^\\s„“\"/]+)\\.(\(fileEnds))\\b", with: " ", options: .regularExpression)
    }
    /// A spreadsheet or document app: here "book" is a file and "format" is the look of the cells.
    public static func isOffice(_ s: ScreenState) -> Bool {
        let b = s.bundleID.lowercased(), h = URLComponents(string: s.url)?.host?.lowercased() ?? ""
        return ["com.microsoft.excel", "com.apple.numbers", "com.apple.iwork.numbers", "org.libreoffice"].contains { b.hasPrefix($0) }
            || ["excel.cloud.microsoft", "docs.google.com", "sheets.google.com", "onedrive.live.com"].contains(h)
            || ["sharepoint.com", "officeapps.live.com", "office.com", "microsoft365.com", "cloud.microsoft"].contains { h == $0 || h.hasSuffix("." + $0) }
    }
    /// An open Excalidraw board. The paid version (plus.) has other pages around it.
    public static func isBoard(_ s: ScreenState) -> Bool { let h = URLComponents(string: s.url)?.host?.lowercased() ?? ""; return h == "excalidraw.com" || h.hasSuffix(".excalidraw.com") && !h.hasPrefix("plus.") }
    /// The name of an element without the parts that show no risk.
    static func plainName(_ label: String, on s: ScreenState) -> String {
        let t = withoutFiles(label)
        return isOffice(s) ? Text.words(t).filter { !["book", "books", "format"].contains($0) }.joined(separator: " ") : t
    }
    /// A browser tab only switches the page, whatever its name is. Tabs drawn inside a page are not trusted this way.
    static func onlySwitches(_ e: ScreenElement) -> Bool { e.kind == .tab && !e.inPage }

    private static let payStems = ["purchas", "payment", "checkout", "transfer", "donat"]
    private static let payExact: Set<String> = ["pay", "buy", "order"]
    private static let wipeStems = ["delet", "remov", "eras", "uninstall"]
    private static func pays(_ l: String) -> Bool { let w = Text.words(l); return w.contains { x in payExact.contains(x) || payStems.contains { x.hasPrefix($0) } } || Words.buys.hit(w) != nil }
    private static func wipes(_ l: String) -> Bool { let w = Text.words(l); return w.contains { x in ["trash", "discard"].contains(x) || wipeStems.contains { x.hasPrefix($0) } } || Words.deletes.hit(w) != nil }
    /// Would Enter pressed here buy, pay for or delete something?
    static func costs(_ s: ScreenState) -> Bool {
        func bad(_ e: ScreenElement) -> Bool { let n = plainName(e.name, on: s); return pays(n) || wipes(n) }
        let f = s.focused
        if let f, f.kind != .field { return bad(f) }
        // A dialog: Enter presses its main button.
        if s.elements.contains(where: { $0.inDialog && $0.kind != .field && bad($0) }) { return true }
        // In a payment form Enter confirms it. The buttons of a shop do not get in the way of a search field or of typed text.
        guard let f, !isSearch(f, state: s), !f.multiline else { return false }
        return s.elements.contains { e in
            guard e.kind == .button, e.inPage else { return false }
            let w = Text.words(e.name)
            return w.contains { x in ["payment", "purchas"].contains { x.hasPrefix($0) } || x == "pay" } || pays(e.name) && w.contains { ["place", "confirm", "submit", "complete"].contains($0) || Words.confirms.word($0) || Words.buys.word($0) }
        }
    }

    /// Ask even when "Only before important actions" is chosen?
    static func stillAsks(_ action: Action, on s: ScreenState) -> Bool {
        let id = s.bundleID.lowercased()
        let settings = id.hasPrefix("com.apple.systempreferences") || id.hasPrefix("com.apple.diskutility")
        let terminal = isCareful(bundleID: s.bundleID) && !settings
        let vitalAround = s.elements.contains { $0.kind == .text && isVital($0.label) }
        switch action {
        case .click(let i):
            guard let e = s.element(i) else { return true }
            if onlySwitches(e) { return false }
            if e.name.isEmpty { return true }
            // The system settings can be browsed freely, but the user confirms switches and buttons.
            if settings { return [.button, .checkbox, .radio, .menuItem, .other].contains(e.kind) }
            let isContent = [.link, .row, .image].contains(e.kind) && Text.size(e.name) > 5
            if e.kind == .menuItem, isTrash(e.name) { return true }
            if !isContent, e.kind != .field, isVital(plainName(e.name, on: s)) { return true }
            return affirms(e.name) && vitalAround
        case .tap(_, let label):
            // The model said the name of the button, and we read the words in that place ourselves.
            let w = Text.words(label)
            return settings || w.isEmpty || isVital(plainName(label, on: s)) || (vitalAround && affirmsIn(w))
        case .mouse(let p, let spot): return p == .right ? terminal : opensProgram(spot.name(on: s)) || stillAsks(spot.pressed, on: s)
        case .drag(let a, let b):
            let n = [a, b].map { plainName($0.name(on: s), on: s) }
            return terminal || settings || n.contains { $0.isEmpty } || n.contains(where: isTrash) || n.contains(where: isVital)
        case .slide(let i, _): return settings || s.element(i).map { isVital($0.name) } ?? true
        case .select(_, _, let l): return terminal && !l.isEmpty
        case .type(_, let t): return terminal && t.contains(where: \.isNewline)
        case .replace, .fill, .cells: return terminal
        case .range(_, let clear, _): return clear
        case .board(let t): return BoardPlan.deletes(t)
        case .press(let k):
            if k.key == "return" {
                // The user's choice: never ask about Enter, even if it sends a message.
                // Only what costs money or deletes something remains, and the command line, where it cannot be seen from outside what a command will do.
                return terminal || costs(s)
            }
            if k.key == "delete" || k.key == "forwarddelete" { return s.focused?.kind != .field || !k.modifiers.isEmpty }
            if k.key == "space" { return (s.focused.map { $0.name.isEmpty || isVital($0.name) }) ?? false }
            return terminal && k.modifiers.contains("ctrl")
        case .openURL(let u):
            // Long addresses made up by the model could carry the user's data away.
            return u.count > 200 || (URLComponents(string: u)?.query ?? "").count > 100
        default: return false
        }
    }

    // MARK: Keys

    static let safeChords: Set<String> = [
        "cmd+t", "cmd+l", "cmd+f", "cmd+r", "cmd+n", "cmd+a", "cmd+c", "cmd+z", "cmd+=", "cmd+-", "cmd+0", "cmd+[", "cmd+]", "cmd+,",
        "cmd+g", "ctrl+tab", "ctrl+shift+tab", "tab", "shift+tab", "escape", "up", "down", "left", "right", "pageup", "pagedown", "home", "end",
        "cmd+up", "cmd+down", "cmd+left", "cmd+right", "shift+up", "shift+down", "shift+left", "shift+right", "cmd+1", "cmd+2", "cmd+3",
    ]

    // MARK: The decision

    public static func assess(_ action: Action, on state: ScreenState, origin: Origin, request: String, plannerSaysRisky: Bool = false) -> Verdict {
        let local = base(action, on: state, origin: origin, request: request)
        if case .deny = local { return local }
        if case .wait = action { return .allow }
        switch action { case .scroll, .fit: return local; default: break }
        if case .find = action { return local }
        if local == .allow, plannerSaysRisky { return .ask(L("The model marked this action as important.")) }
        return local
    }

    static func base(_ action: Action, on state: ScreenState, origin: Origin, request: String) -> Verdict {
        switch action {
        case .openApp(let name):
            _ = name
            return .allow
        case .openURL(let u): return url(u, origin: origin, request: request, browsing: !state.url.isEmpty)
        case .wait: return .allow
        default: break
        }
        if isForbidden(bundleID: state.bundleID) { return .deny(closed(state)) }
        switch action { case .scroll, .fit: return .allow; default: break }
        if case .find = action { return .allow }
        // What is not seen is not touched.
        for spot in action.spots { if case .element(let i) = spot, state.element(i).map({ $0.kind == .part }) ?? true { return .deny(L("There is no such element on the screen.")) } }
        if case .attach = action, isCareful(bundleID: state.bundleID) { return .deny(L("I don't insert pictures here.")) }
        // In a command line a new line would run a command, so it is forbidden here before all other rules.
        if action.isCells, isCareful(bundleID: state.bundleID) { return .deny(L("There is no spreadsheet here.")) }
        if case .fill = action, isCareful(bundleID: state.bundleID) { return .deny(L("I don't paste text here: the app could run it.")) }
        if case .replace(let id, _) = action {
            guard let t = state.element(id), t.kind == .field else { return .deny(L("I can't type here: it is not a field.")) }
            if t.clipped { return .deny(L("The text is too long to rewrite whole: part of it would be lost.")) }
        }
        if isCareful(bundleID: state.bundleID) { return .ask(L("In \(state.appName) you confirm every action yourself.")) }

        switch action {
        case .click(let id):
            guard let e = state.element(id), e.kind != .part else { return .deny(L("There is no such element on the screen.")) }
            if onlySwitches(e) { return .allow }
            if e.name.isEmpty { return .ask(L("This button has no name, so I don't know what it does.")) }
            let count = Text.size(e.name)
            let isContent = (e.kind == .link || e.kind == .row || e.kind == .image) && count > 5
            if !isContent, e.kind != .field, riskyWord(in: plainName(e.name, on: state)) != nil || e.kind == .menuItem && isTrash(e.name) {
                return .ask(L("This action may send, delete, pay for or confirm something."))
            }
            if affirms(e.name) {
                if e.inDialog { return .ask(L("This confirms a dialog.")) }
                let around = state.elements.filter { $0.kind == .text }.contains { riskyWord(in: $0.label) != nil }
                if around, e.kind == .button { return .ask(L("The window is about sending, deleting, paying or agreeing.")) }
            }
            return .allow
        case .tap(_, let label):
            let w = Text.words(label)
            if w.isEmpty { return .ask(L("I don't know what this button does.")) }
            if riskyWord(in: plainName(label, on: state)) != nil || affirmsIn(w) { return .ask(L("This action may send, delete, pay for or confirm something.")) }
            return .allow
        case .mouse(.right, _): return .allow
        case .mouse(.double, let spot):
            if opensProgram(spot.name(on: state)) { return .ask(L("This would run a program or an installer.")) }
            return base(spot.pressed, on: state, origin: origin, request: request)
        case .drag(let a, let b):
            let n = [a, b].map { plainName($0.name(on: state), on: state) }
            if n.contains(where: { $0.isEmpty }) { return .ask(L("I don't know exactly what would be dragged.")) }
            if n.contains(where: { isTrash($0) || riskyWord(in: $0) != nil }) { return .ask(L("Dragging may delete, send or confirm something.")) }
            return .allow
        case .slide(let i, _):
            guard let e = state.element(i), e.kind == .slider else { return .deny(L("This is not a slider.")) }
            return riskyWord(in: e.name) == nil ? .allow : .ask(L("This action may send, delete, pay for or confirm something."))
        case .select(let id, _, _), .attach(let id):
            if let t = id.flatMap(state.element) ?? state.focused, t.secure || looksSecret(t.name) && t.kind == .field { return .deny(L("I don't touch password fields. Enter it yourself.")) }
            return .allow
        case .replace(let id, let text): return base(.type(id, text), on: state, origin: origin, request: request)
        case .type(let id, let text):
            let target = id.flatMap(state.element) ?? state.focused
            if let t = target, t.secure { return .deny(L("I don't touch password fields. Enter it yourself.")) }
            if let t = target, looksSecret(t.name) { return .deny(L("I don't enter passwords, codes or card details. Enter them yourself.")) }
            if text.count > 12_000 { return .deny(L("The text is too long.")) }
            // Text of several lines is pasted, so it does not send a message. But in a command line a new line runs a command.
            if text.contains(where: \.isNewline), isCareful(bundleID: state.bundleID) || !(target?.multiline ?? false) { return .ask(L("The text has a line break: in chat apps it may send the message at once.")) }
            return .allow
        case .fill(let t):
            if let f = state.focused, f.secure || looksSecret(f.name) { return .deny(L("I don't touch password fields. Enter it yourself.")) }
            return (t ?? "").count > 60_000 ? .deny(L("The text is too long.")) : .allow
        case .cells(_, let t, _): return t.count > 60_000 ? .deny(L("The text is too long.")) : .allow
        case .range(_, let clear, _): return clear ? .ask(L("This would clear cells you filled in.")) : .allow
        case .board(let t):
            guard isBoard(state) else { return .deny("No Excalidraw board is open here. Open https://excalidraw.com first.") }
            return BoardPlan.deletes(t) ? .ask(L("This would erase everything on the board.")) : t.count > 60_000 ? .deny(L("The text is too long.")) : .allow
        case .closeApp: return origin == .user ? .allow : .ask(L("This will close the app's window."))
        case .press(let k):
            if k.key == "return" {
                if k.modifiers.isEmpty, let f = state.focused, isSearch(f, state: state) { return .allow }
                return .ask(L("Enter may send a message or submit a form."))
            }
            if k.key == "space", k.modifiers.isEmpty {
                return state.focused?.kind == .field ? .allow : .ask(L("Space may press the selected button."))
            }
            if k.key == "delete", k.modifiers.isEmpty, state.focused?.kind == .field { return .allow }
            if safeChords.contains(k.text) { return .allow }
            if ["cmd+w", "shift+cmd+w"].contains(k.text), origin == .user { return .allow }
            return .ask(L("This shortcut may change or close your work."))
        default: return .allow
        }
    }

    static func isSearch(_ f: ScreenElement, state: ScreenState) -> Bool {
        guard f.kind == .field, !f.secure else { return false }
        let t = Text.fold(f.label + " " + f.hint)
        return searchWords.contains { t.contains($0) } || Words.searches.hit(Text.words(t)) != nil
    }

    public static func looksSecret(_ label: String) -> Bool {
        let t = Text.fold(label)
        if ["password", "passcode", "cvv", "cvc", "iban", "card number", "pin code", "one-time", "security code", "verification code"].contains(where: t.contains) { return true }
        return Words.secret(t) || Text.words(label).contains("pin")
    }

    /// Sites whose search addresses are usual.
    static let searchHosts = [
        "google.com", "bing.com", "duckduckgo.com", "youtube.com", "wikipedia.org", "maps.google.com", "maps.apple.com",
    ]

    static func url(_ s: String, origin: Origin, request: String, browsing: Bool) -> Verdict {
        guard let c = URLComponents(string: s), let scheme = c.scheme?.lowercased(), let host = c.host?.lowercased(), !host.isEmpty else {
            return .deny(L("The address is not valid."))
        }
        guard scheme == "https" || scheme == "http" else { return .deny(L("I only open web pages.")) }
        if c.user != nil || c.password != nil { return .deny(L("The address contains sign-in details.")) }
        if origin == .user { return .allow }
        if searchHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return s.count <= 400 ? .allow : .ask(L("A very long address: it may contain your data."))
        }
        // Only the start page of a site without extra data carries nothing away.
        let bare = (c.query ?? "").isEmpty && (c.fragment ?? "").isEmpty && c.path.count <= 1
        let site = host.split(separator: ".").dropLast().last.map(String.init) ?? host
        let named = Text.words(request).contains { $0.count >= 3 && ($0.hasPrefix(site) || site.hasPrefix($0)) }
        if named && (c.query ?? "").count <= 200 { return .allow }
        if bare && !browsing { return .allow }
        return .ask(L("You did not mention this address, the model came up with it."))
    }
}
