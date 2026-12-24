import AppKit
import ApplicationServices
import KinetikaCore

extension SelfTest {
    /// In the real Finder, in an own temporary folder: a file is dragged into a folder, a menu is opened, a folder is opened with a double click.
    static func files(_ screen: AXScreen) async -> [CheckResult] {
        var out: [CheckResult] = []
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("Kinetika test " + String(UUID().uuidString.prefix(4)))
        try? fm.createDirectory(at: dir.appendingPathComponent("Work"), withIntermediateDirectories: true)
        try? Data("test-letter".utf8).write(to: dir.appendingPathComponent("contract.txt"))
        try? Data("test-letter".utf8).write(to: dir.appendingPathComponent("plan.txt"))
        defer { try? fm.removeItem(at: dir) }
        let c = NSWorkspace.OpenConfiguration(); c.activates = true
        guard let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder"), let app = try? await NSWorkspace.shared.open([dir], withApplicationAt: finder, configuration: c) else { return [CheckResult(name: "Finder", ok: false, detail: "did not open")] }
        func mine() -> AXUIElement? { AX.elements(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute).first { [dir.lastPathComponent, "Work"].contains(AX.string($0, kAXTitleAttribute) ?? "") } }
        defer { if let x = mine().flatMap({ AX.element($0, kAXCloseButtonAttribute) }) { AXUIElementPerformAction(x, kAXPressAction as CFString) } }
        for _ in 0..<30 where mine() == nil { try? await Task.sleep(for: .milliseconds(100)) }
        app.activate(from: .current, options: [])
        if let w = mine() { AXUIElementPerformAction(w, kAXRaiseAction as CFString); AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue) }
        func look() async -> ScreenState { (try? await screen.snapshot()) ?? ScreenState(appName: "", bundleID: "") }
        func item(_ n: String, _ s: ScreenState) -> ScreenElement? { s.elements.first { $0.kind != .text && $0.name.hasPrefix(n) } ?? s.elements.first { $0.name.hasPrefix(n) } ?? s.elements.first { $0.value.hasPrefix(n) } }
        var s = await look()
        for _ in 0..<40 where s.windowTitle != dir.lastPathComponent || item("contract", s) == nil { try? await Task.sleep(for: .milliseconds(100)); s = await look() }
        guard s.bundleID == "com.apple.finder", s.windowTitle == dir.lastPathComponent, let a = item("contract", s) else {
            return [CheckResult(name: "Finder", ok: false, detail: "\(s.bundleID == "com.apple.finder" ? "Finder “\(s.windowTitle)” \(s.elements.count): \(s.elements.filter { [.row, .field, .image, .text].contains($0.kind) }.suffix(16).map { "\($0.kind.rawValue) n=\($0.name) v=\($0.value) \($0.x),\($0.y)" })" : "Finder is not in front"), open: \(mine() != nil), elements: \(s.bundleID == "com.apple.finder" ? s.elements.map { $0.kind.rawValue + " " + $0.name + "=" + $0.value }.filter { $0.contains("contract") || $0.contains("Work") } : [])")]
        }
        let m = await screen.perform(.mouse(.right, .element(a.id)), on: s)
        try? await Task.sleep(for: .milliseconds(500))
        let items = await look().elements.filter { $0.kind == .menuItem }.map(\.name)
        out.append(CheckResult(name: "Finder: menu of a file", ok: m == .done && items.count > 5, detail: "\(m) \(items.count) items, \(items.prefix(3))"))
        if !items.isEmpty { _ = Keyboard.press(KeyChord("escape")!); try? await Task.sleep(for: .milliseconds(400)) }
        for (view, key, file) in [("icons", "cmd+1", "contract"), ("list", "cmd+2", "plan")] {
            _ = Keyboard.press(KeyChord(key)!)
            try? await Task.sleep(for: .milliseconds(700))
            s = await look()
            guard let a2 = item(file, s), let b2 = item("Work", s) else { out.append(CheckResult(name: "Finder: \(view)", ok: false, detail: "cannot see the files: \(s.elements.suffix(8).map { $0.kind.rawValue + " " + $0.name })")); continue }
            let r = await screen.perform(.drag(.element(a2.id), .element(b2.id)), on: s)
            var moved = false
            for _ in 0..<20 where !moved { try? await Task.sleep(for: .milliseconds(100)); moved = fm.fileExists(atPath: dir.appendingPathComponent("Work/\(file).txt").path) }
            out.append(CheckResult(name: "Finder: a file dragged into a folder (\(view))", ok: r == .done && moved, detail: "\(r) \(a2.kind.rawValue) “\(a2.name)” → \(b2.kind.rawValue)"))
        }
        // Finder would open other new windows with the last view, so icons are restored.
        _ = Keyboard.press(KeyChord("cmd+1")!)
        try? await Task.sleep(for: .milliseconds(700))
        s = await look()
        if let b2 = item("Work", s) {
            let r = await screen.perform(.mouse(.double, .element(b2.id)), on: s)
            var t = ""
            for _ in 0..<20 where t != "Work" { try? await Task.sleep(for: .milliseconds(100)); t = await look().windowTitle }
            out.append(CheckResult(name: "Finder: a folder opened with a double click", ok: r == .done && t == "Work", detail: "\(r) “\(t)”"))
        }
        return out
    }

    /// A check of the new mouse and text actions in the test window. Does not use the model.
    public static func mouse(app url: URL, catalog: AppCatalog, point: @escaping @Sendable (Cue) async -> Void = { _ in }) async -> [CheckResult] {
        if CommandLine.arguments.contains("--only-files") { return await files(AXScreen(catalog: catalog, point: point)) }
        var out: [CheckResult] = []
        func add(_ n: String, _ ok: Bool, _ d: String = "") { out.append(CheckResult(name: n, ok: ok, detail: d)) }
        let c = NSWorkspace.OpenConfiguration()
        c.createsNewApplicationInstance = true; c.arguments = ["--mouse"]
        guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else { return [CheckResult(name: "Mouse", ok: false, detail: "Did not open.")] }
        defer { app.terminate() }
        let screen = AXScreen(catalog: catalog, point: point), pid = app.processIdentifier
        for _ in 0..<60 {
            if let s = try? await screen.snapshot(), s.bundleID == bundleID, s.elements.contains(where: { $0.name == "Letter on the page" }) { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        func look() async -> ScreenState { (try? await screen.snapshot()) ?? ScreenState(appName: "", bundleID: "") }
        func id(_ n: String, _ s: ScreenState) -> Int { s.elements.first { $0.name == n }?.id ?? -9 }
        func log() async -> String { for _ in 0..<3 { if let t = await look().elements.first(where: { $0.label.hasPrefix("Happened") })?.label { return t }; try? await Task.sleep(for: .milliseconds(80)) }; return "" }
        func did(_ name: String, _ want: String, _ make: (ScreenState) -> Action) async {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { add(name, false, "the window is no longer in front"); return }
            let s = await look(), a = make(s), mouse = Hand.mouse, t = Date()
            let r = await screen.perform(a, on: s), took = Date().timeIntervalSince(t)
            try? await Task.sleep(for: .milliseconds(250))
            let now = await log(), home = Hand.mouse
            add(name, r == .done && now.contains(want), String(format: "%.1f s, ", took) + "\(r), \(now)" + (mouse.flatMap { m in home.map { hypot($0.x - m.x, $0.y - m.y) < 1.5 } } == true ? "" : " MOUSE MOVED \(mouse.map { "\($0)" } ?? "") → \(home.map { "\($0)" } ?? "")"))
        }
        await did("Double-clicked", "double") { .mouse(.double, .element(id("Card", $0))) }
        // A menu: it is opened, read and an item is chosen.
        do {
            let s = await look(), r = await screen.perform(.mouse(.right, .element(id("Card", s))), on: s)
            try? await Task.sleep(for: .milliseconds(300))
            let m = await look(), items = m.elements.filter { $0.kind == .menuItem }.map(\.name)
            add("The right-click menu is seen", r == .done && items.contains("Rename"), "\(r) \(items)")
            if items.contains("Rename") {
                let k = await screen.perform(.click(id("Rename", m)), on: m)
                try? await Task.sleep(for: .milliseconds(700))
                let now = await log()
                add("A menu item is pressed", now.contains("menu Rename"), "\(k) \(now)")
            } else { _ = Keyboard.press(KeyChord("escape")!); try? await Task.sleep(for: .milliseconds(300)) }
        }
        await did("Dragged in the app", "; dragged") { .drag(.element(id("Card", $0)), .element(id("Done", $0))) }
        await did("Slider", "volume 70") { .slide(id("Volume", $0), 70) }
        func style(_ name: String, _ field: String, _ text: String, _ l: [KinetikaCore.Style], at n: Int = 0) async {
            let s = await look(), i = id(field, s)
            guard let e = await screen.current?.refs[i]?.element else { add(name, false, "no field"); return }
            let was = AXScreen.written(e) ?? "", t = Date(), r = await screen.perform(.select(i, text, l), on: s), took = Date().timeIntervalSince(t)
            let p = Passage(text), places = p.places(in: AXScreen.written(e) ?? ""), at = places.isEmpty ? nil : places[min(places.count, p.nth ?? 1) - 1]
            let on = at.map { a in l.map { AXScreen.has($0, e, a) } } ?? []
            let other = AXScreen.has(l.first ?? .bold, e, NSRange(location: 0, length: 4))
            if l.isEmpty { add(name, r == .done && AX.string(e, kAXSelectedTextAttribute) == p.words, String(format: "%.1f s, ", took) + "\(r) selected “\(AX.string(e, kAXSelectedTextAttribute) ?? "")”") } else {
                var k = CFRange(location: at?.location ?? 0, length: at?.length ?? 0), v: CFTypeRef?
                AXUIElementCopyParameterizedAttributeValue(e, kAXAttributedStringForRangeParameterizedAttribute as CFString, AXValueCreate(.cfRange, &k)!, &v)
                let font = (v as? NSAttributedString).flatMap { $0.length > 0 ? $0.attribute(.init("AXFont"), at: 0, effectiveRange: nil) as? [String: Any] : nil }?["AXFontName"] as? String ?? "?"
                add(name, r == .done && on.allSatisfy { $0 == true } && other == false && AXScreen.written(e) == was, String(format: "%.1f s, ", took) + "\(r) has \(on), elsewhere \(other.map { "\($0)" } ?? "?"), \(font)")
            }
        }
        await style("Bold in the letter", "Letter", "6 pm", [.bold])
        await style("Once more – stays bold", "Letter", "6 pm", [.bold])
        await style("The second such word", "Letter", "tomorrow|2", [.italic, .underline])
        await style("Selected in the letter", "Letter", "by the river", [])
        await style("Bold on the page", "Letter on the page", "10:30", [.bold])
        await style("Italic and underlined on the page", "Letter on the page", "in the cafe", [.italic, .underline])
        await did("Dragged on the page", "dragged on the page") { .drag(.element(id("Task A", $0)), .element(id("Finished", $0))) }
        await did("Double-clicked on the page", "double on the page") { .mouse(.double, .element(id("Task A", $0))) }
        await did("Page text selected", "selected sentence cannot be changed") { _ in .select(nil, "sentence cannot be changed") }
        if !AXScreen.canSee { add("Picture", false, "no permission to see the screen") } else {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("kinetika-mouse-" + UUID().uuidString)
            try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmp) }
            await screen.save(to: tmp)
            let clip = NSPasteboard.general.string(forType: .string)
            _ = await screen.perform(.screenshot(.window), on: await look())
            await did("Picture put into the page", "picture on the page") { .attach(id("Letter on the page", $0)) }
            let s = await look(), i = id("Letter", s), e = await screen.current?.refs[i]?.element, r = await screen.perform(.attach(i), on: s)
            try? await Task.sleep(for: .milliseconds(300))
            let v = e.flatMap(AXScreen.written) ?? ""
            add("Picture put into the letter", r == .done && v.contains("\u{FFFC}") && v.contains("Hello, we meet"), "\(r) \(v.suffix(12).debugDescription)")
            add("The clipboard is restored", NSPasteboard.general.string(forType: .string) == clip)
        }
        app.terminate()
        out += await files(screen)
        return out
    }
}
