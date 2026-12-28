import AppKit
import AVFoundation
import KinetikaCore
import ScreenCaptureKit

public struct CheckResult: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public var name: String
    public var ok: Bool
    public var detail: String
    public init(name: String, ok: Bool, detail: String) { self.name = name; self.ok = ok; self.detail = detail }
}

/// Checks real reading and control of the screen in the test window.
public enum SelfTest {
    public static let bundleID = "io.github.kinetika-mac.testwindow"

    /// Two invented pages one after the other, then a window with a password field: the pages are remembered, the window is not.
    /// It has its own copy of the memory: the setting of the user stays as it is.
    public static func recall(app: URL, catalog: AppCatalog) async -> CheckResult {
        let name = L("Remember what was on the screen"), c = NSWorkspace.OpenConfiguration()
        c.activates = true; c.createsNewApplicationInstance = true; c.arguments = ["--pages"]
        guard let a = try? await NSWorkspace.shared.openApplication(at: app, configuration: c) else { return CheckResult(name: name, ok: false, detail: "There is no window.") }
        defer { a.terminate() }
        let memory = ScreenMemory()
        await memory.start(catalog)
        func found(_ q: String, _ t: String) async -> Double? {
            let began = Date()
            while Date().timeIntervalSince(began) < 8 { if await memory.find(q)?.contains(t) == true { return Date().timeIntervalSince(began) }; try? await Task.sleep(for: .milliseconds(100)) }
            return nil
        }
        let first = await found("soup", "Soup of the day")
        DistributedNotificationCenter.default().postNotificationName(.init(bundleID + ".next"), object: nil, userInfo: nil, deliverImmediately: true)
        let second = await found("fish", "Fish in the oven"), before = await memory.find("soup")?.contains("Soup of the day") == true
        c.arguments = []
        let b = try? await NSWorkspace.shared.openApplication(at: app, configuration: c)
        for _ in 0..<40 where NSWorkspace.shared.frontmostApplication?.processIdentifier != b?.processIdentifier { try? await Task.sleep(for: .milliseconds(100)) }
        let front = b != nil && NSWorkspace.shared.frontmostApplication?.processIdentifier == b?.processIdentifier
        try? await Task.sleep(for: .seconds(4))
        let secret = await memory.find("letter")?.contains("New letter") == true
        b?.terminate()
        await memory.stop()
        let gone = await memory.find("soup") == nil
        func secs(_ t: Double?) -> String { t.map { String(format: "%.1f s", $0) } ?? "NO" }
        return CheckResult(name: name, ok: first != nil && second != nil && before && front && !secret && gone, detail: "first page \(secs(first)), second \(secs(second)), the first still known \(before), password window in front \(front), remembered \(secret), forgotten when off \(gone)")
    }

    /// Whether sound really comes from the microphone. It is only counted and not recorded.
    public static func microphone() async -> CheckResult {
        let title = L("Microphone") + (Microphone.name.map { " (“\($0)”)" } ?? "")
        guard await Microphone.allowed() else { return CheckResult(name: title, ok: false, detail: L("Permission not granted.")) }
        let mic = Microphone()
        guard let audio = try? mic.start() else { return CheckResult(name: title, ok: false, detail: "Not found.") }
        let count = Task { () -> (Int, Bool) in
            var n = 0, live = false
            for await c in audio { n += 1; if c.contains(where: { $0 != 0 }) { live = true }; if n >= 8 { break } }
            return (n, live)
        }
        let limit = Task { try? await Task.sleep(for: .seconds(8)); mic.stop() }
        let (n, live) = await count.value
        limit.cancel()
        mic.stop()
        return CheckResult(name: title, ok: n >= 8 && live, detail: n >= 8 && live ? "" : n < 8 ? L("No sound is coming in.") : L("Only complete silence: is the microphone muted?"))
    }

    /// Makes a picture and counts how much of the colour of Kinetika's drawing is in it.
    static func ink(_ image: CGImage, name: String) -> Int {
        let r = NSBitmapImageRep(cgImage: image)
        try? r.representation(using: .png, properties: [:])?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("kinetika-\(name).png"))
        var n = 0
        for y in 0..<r.pixelsHigh { for x in 0..<r.pixelsWide {
            guard let c = r.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            if c.greenComponent - c.redComponent > 0.3, c.greenComponent > 0.55, c.blueComponent > 0.45, c.greenComponent > c.blueComponent { n += 1 }
        } }
        return n
    }

    /// Drawing, following it and a screenshot in the test window.
    /// Watching for rules and a video recording in a real window. The files are in a temporary folder, the desktop is not touched.
    static func duty(_ app: NSRunningApplication) async -> [CheckResult] {
        var out: [CheckResult] = []
        let name = app.localizedName ?? "", look = Lookout()
        let n = await look.count("Row 3", in: name), no = await look.count("no such text", in: name)
        out.append(CheckResult(name: L("A rule sees text in a window"), ok: (n ?? 0) > 0 && no == 0, detail: "\(n ?? -1) / \(no ?? -1)"))
        out.append(CheckResult(name: L("A rule sees badges and notifications"), ok: (Lookout.badges()?.count ?? 0) > 0 && Lookout.banners() != nil, detail: "\(Lookout.badges()?.count ?? -1) / \(Lookout.banners()?.count ?? -1)"))
        // Continuous reading of text: an own reader, so that the chats the user reads are not touched.
        let feeds = Feeds()
        if let p = await feeds.place(name) {
            _ = await feeds.poll([p])
            let cost = await feeds.cost[p] ?? -1, lost = await feeds.lost(p)
            out.append(CheckResult(name: L("Reads changing text"), ok: lost == nil && cost > 0 && cost < 0.4, detail: String(format: "%.0f ms", cost * 1000)))
        } else { out.append(CheckResult(name: L("Reads changing text"), ok: false, detail: "no window")) }
        // "This": whether it recognises what the mouse is over (the mouse itself is not moved).
        let own = AXScreen(catalog: AppCatalog())
        if let s = try? await own.snapshot(), let e = s.elements.first(where: { $0.label.hasPrefix("Row 3") && $0.width > 0 }) {
            let t = Date(), u = await Under.look([CGPoint(x: Double(e.x) + 14, y: Double(e.y) + Double(e.height) / 2)]).first
            out.append(CheckResult(name: L("Sees what the mouse is over"), ok: u?.bundleID == bundleID && (u?.what.contains("Row") == true || u?.word.hasPrefix("Row") == true), detail: "“\(u?.what ?? "-")” “\(u?.word ?? "-")” " + String(format: "%.2f s", Date().timeIntervalSince(t))))
        } else { out.append(CheckResult(name: L("Sees what the mouse is over"), ok: false, detail: "no row")) }
        // The user's mouse where it is now, and whether it can be seen in the picture the model gets.
        if let p = CGEvent(source: nil)?.location {
            let t = Date(), u = await Under.now(p), took = Date().timeIntervalSince(t)
            out.append(CheckResult(name: L("Knows where your mouse is"), ok: u?.onScreen.count == 2 && took < 1, detail: "\(u?.app ?? "-") \(u?.onScreen ?? []) \(Int(took * 1000)) ms"))
            if AXScreen.canSee, let c = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true), let d = c.displays.first(where: { $0.frame.contains(p) }) {
                func shot(_ cursor: Bool) async -> [UInt8] {
                    let k = SCStreamConfiguration()
                    k.sourceRect = CGRect(x: p.x - d.frame.minX - 5, y: p.y - d.frame.minY - 5, width: 30, height: 30).intersection(CGRect(origin: .zero, size: d.frame.size))
                    k.width = 60; k.height = 60; k.showsCursor = cursor
                    guard let i = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, excludingApplications: [], exceptingWindows: []), configuration: k), let b = i.dataProvider?.data else { return [] }
                    return [UInt8](b as Data)
                }
                let a = await shot(true), b = await shot(false), n = zip(a, b).filter { abs(Int($0) - Int($1)) > 30 }.count
                out.append(CheckResult(name: L("Your mouse is visible in the picture"), ok: n > 100, detail: "\(n) / \(a.count)"))
            }
        }
        guard AXScreen.canSee else { return out }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kinetika-recording-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for r in [Recording(), Recording(window: false, sound: false)] {
            let rec = await Recorder()
            await MainActor.run { rec.folder = dir }
            let failed = await rec.start(r)
            try? await Task.sleep(for: .milliseconds(1_500))
            await rec.stop()
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [], f = files.first
            var ok = false, detail = failed ?? "\(files.count)"
            if let f {
                let a = AVURLAsset(url: f), long = (try? await a.load(.duration).seconds) ?? 0, v = (try? await a.loadTracks(withMediaType: .video)) ?? [], s = (try? await a.loadTracks(withMediaType: .audio)) ?? []
                let size = (try? await v.first?.load(.naturalSize)) ?? .zero, still = await Recorder.still(f)
                ok = failed == nil && long > 0.8 && size.width > 200 && still != nil && s.isEmpty != r.sound
                detail = String(format: "%.1f s %.0f×%.0f, %d sound tracks", long, size.width, size.height, s.count)
                try? FileManager.default.removeItem(at: f)
            }
            out.append(CheckResult(name: r.window ? L("Window recording") : L("Screen recording"), ok: ok, detail: detail))
        }
        return out
    }

    public static let photoPath = "/Library/User Pictures/Animals/Zebra.heic"
    /// A photo in the test window: the animal in it is traced, and not the whole window. `out`: where to put a picture with the drawing.
    /// The real YouTube page in its own test window: reads what is said, turns the video, sees the small frames.
    /// `early`: only the frames, at once while the page is still loading: that is when an ad starts most often.
    public static func video(app url: URL, catalog: AppCatalog, early: Bool = false, point: @escaping @Sendable (Cue) async -> Void = { _ in }) async -> (checks: [CheckResult], times: String) {
        var out: [CheckResult] = []
        func add(_ n: String, _ ok: Bool, _ d: String = "") { out.append(CheckResult(name: n, ok: ok, detail: ok ? "" : d)) }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = true; c.createsNewApplicationInstance = true; c.arguments = ["--video", "https://www.youtube.com/watch?v=aircAruvnKk"] + ["--beside", "--over"].filter(CommandLine.arguments.contains)
        if let l = ProcessInfo.processInfo.environment["KINETIKA_PAGE_LANGUAGE"] { c.environment = ["KINETIKA_PAGE_LANGUAGE": l] }
        guard let v = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else { add(L("Test window"), false, "Could not open it."); return (out, "") }
        defer { v.terminate() }
        let tube = AXScreen(catalog: catalog, point: point, browsers: [Self.bundleID])
        for _ in 0..<40 { if NSWorkspace.shared.frontmostApplication?.processIdentifier == v.processIdentifier { break }; try? await Task.sleep(for: .milliseconds(100)) }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == v.processIdentifier else { add(L("Test window"), false, "It did not come to the front."); return (out, "") }
        if early {
            let t = Date(), f = await tube.strip([300...360])
            add(L("Sees the small frames of a video"), f.frames.count >= 20, "\(f.frames.count) \(f.why)")
            return (out, String(format: "at once %.1f s", Date().timeIntervalSince(t)))
        }
        // In the background first, as in real work: nothing on the page in front may move.
        let address = "https://www.youtube.com/watch?v=aircAruvnKk", q0 = Date(), quiet = await QuietPage.transcript(address), q1 = Date()
        add(L("Reads what is said in a video"), (quiet.transcript?.lines.count ?? 0) > 50, "in the background: \(quiet.transcript?.lines.count ?? 0)")
        let top = AXScreen.playerTop(v.processIdentifier)
        let t0 = Date(), (w, why) = await tube.watch(), t1 = Date()
        add(L("Reads what is said in a video"), (w?.transcript.lines.count ?? 0) > 50, why)
        let went = w == nil ? why : await tube.turn(to: 670, page: nil), t2 = Date(), stands = await tube.position() ?? 0
        add(L("Turns the video to a moment"), went == nil && abs(stands - 670) < 45, (went ?? "") + " " + Clock.text(stands))
        let f = await tube.strip([300...360]), ok = f.frames.count >= 20 && AXScreen.differ(f.frames[0].1, f.frames[f.frames.count - 1].1) > 1
        add(L("Sees the small frames of a video"), ok, "\(f.frames.count) \(f.why)")
        let still = top == AXScreen.playerTop(v.processIdentifier)
        return (out, String(format: "in the background %.1f s (%d lines, description %d), page still: %@, ", q1.timeIntervalSince(q0), quiet.transcript?.lines.count ?? 0, quiet.transcript?.about?.count ?? 0, "\(still)") + String(format: "text %.1f s (%d lines, last %@), turned %.1f s to %@, 24 frames %.1f s", t1.timeIntervalSince(t0), w?.transcript.lines.count ?? 0, Clock.text(w?.transcript.lines.last?.at ?? 0), t2.timeIntervalSince(t1), Clock.text(stands), Date().timeIntervalSince(t2)))
    }

    public static func contour(app url: URL, catalog: AppCatalog, photo: String = Self.photoPath, point: @escaping @Sendable (Cue) async -> Void = { _ in }, draw: @escaping @Sendable (Drawing) async -> Void, out dir: String? = nil) async -> [CheckResult] {
        guard AXScreen.canSee, FileManager.default.fileExists(atPath: photo) else { return [] }
        let name = L("Traces the edge of a thing"), c = NSWorkspace.OpenConfiguration()
        c.activates = true; c.createsNewApplicationInstance = true; c.arguments = ["--photo", photo]
        guard let a = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else { return [CheckResult(name: name, ok: false, detail: "no window")] }
        defer { a.terminate() }
        final class Kept: @unchecked Sendable { var d: Drawing? }
        let kept = Kept(), screen = AXScreen(catalog: catalog, point: point, draw: { d in kept.d = d; await draw(d) })
        for _ in 0..<40 { if NSWorkspace.shared.frontmostApplication?.processIdentifier == a.processIdentifier { break }; try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(700))
        guard let s = try? await screen.snapshot() else { return [CheckResult(name: name, ok: false, detail: "not read")] }
        let t = Date(), r = await screen.perform(.mark(Mark(.outline)), on: s), took = Date().timeIntervalSince(t)
        let w = await screen.current?.window ?? .zero, q = kept.d?.rects.first ?? .zero
        // The animal takes up a part of the window, the line has many points, and the drawing stays in its place.
        let ok = r == .done && w.contains(CGPoint(x: q.midX, y: q.midY)) && q.width * q.height > 0.3 * w.width * w.height && q.minY > w.minY + 40 && (kept.d?.edge.first?.count ?? 0) > 200 && kept.d?.anchor.check() == .at([q])
        if let dir { try? await Task.sleep(for: .milliseconds(2600)); if let i = await screen.proof(w, pid: a.processIdentifier) { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/contour.png")) } }
        return [CheckResult(name: name, ok: ok, detail: String(format: "%.2f s ", took) + "\(r) window \(w) thing \(q) points \(kept.d?.edge.first?.count ?? 0) \(String(describing: kept.d?.anchor.check()))")]
    }

    public static func drawing(app url: URL, catalog: AppCatalog, point: @escaping @Sendable (Cue) async -> Void, draw: @escaping @Sendable (Drawing) async -> Void, wipe: @escaping @Sendable () async -> Void) async -> [CheckResult] {
        var out: [CheckResult] = []
        func add(_ n: String, _ ok: Bool, _ d: String = "") { out.append(CheckResult(name: n, ok: ok, detail: d)) }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = true
        c.createsNewApplicationInstance = true
        // Like Discord, the window has an invisible extra window: places in the picture must not shift because of it.
        c.arguments = ["--extra"]
        guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else { return [CheckResult(name: L("Drawing"), ok: false, detail: "Could not open the window.")] }
        defer { app.terminate() }
        final class Kept: @unchecked Sendable { var all: [Drawing] = [] }
        let kept = Kept()
        let screen = AXScreen(catalog: catalog, point: point, draw: { d in kept.all.append(d); await draw(d) }, wipe: wipe)
        var state = ScreenState(appName: "", bundleID: "")
        for _ in 0..<50 {
            if let s = try? await screen.snapshot() { state = s }
            if state.bundleID == bundleID, state.elements.count > 5 { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard state.bundleID == bundleID, let field = state.elements.first(where: { $0.multiline }) else { return [CheckResult(name: L("Drawing"), ok: false, detail: "The test window did not appear.")] }
        // The settings check writes its own text into the field, so it comes first.
        for r in await ownWindow(screen) { add(r.name, r.ok, r.detail) }
        state = (try? await screen.snapshot()) ?? state
        _ = await screen.perform(.replace(state.elements.first { $0.multiline }?.id ?? field.id, "Hello, I am writting you a letter."), on: state)
        state = (try? await screen.snapshot()) ?? state

        let t = Date()
        let a = await screen.perform(.mark(Mark(.underline, text: "writting")), on: state)
        let took = Date().timeIntervalSince(t)
        let b = await screen.perform(.mark(Mark(.circle, text: "New letter")), on: state)
        let e = await screen.perform(.mark(Mark(.arrow, text: "Send")), on: state)
        add(L("Underlined, circled, shown"), a == .done && b == .done && e == .done, String(format: "first in %.2f s, ", took) + "\(a) \(b) \(e) " + kept.all.map { "\($0.rects.first ?? .zero)" }.joined(separator: " "))
        let count = kept.all.count
        let c1 = await screen.perform(.mark(Mark(.check, text: "Row 2")), on: state), c2 = await screen.perform(.mark(Mark(.cross, text: "Row 3", note: L("wrong"))), on: state), c3 = await screen.perform(.mark(Mark(.highlight, text: "Row 4", tint: .yellow)), on: state)
        let c4 = await screen.perform(.sketch(Sketch("box 0 0 260 110 | A\nbox 420 0 260 110 blue | B\narrow 1 > 2")!, at: nil), on: state)
        add(L("Tick, cross, highlight, sketch"), [c1, c2, c3, c4].allSatisfy { $0 == .done } && kept.all.count == count + 4 && kept.all.last?.sketch != nil, "\(c1) \(c2) \(c3) \(c4)")
        for r in await duty(app) { add(r.name, r.ok, r.detail) }
        // Discord and similar apps do not say where their words are: the place is read from the picture and must match the real one.
        if AXScreen.canSee {
            if let (real, seen, ms) = await screen.lineCheck("writting") {
                let off = max(abs(real.minX - seen.minX), abs(real.maxX - seen.maxX), abs(real.midY - seen.midY))
                add("Underlines where the app gives no word positions", off < 8, String(format: "off by %.0f, %.0f ms", off, ms))
            } else { add("Underlines where the app gives no word positions", false, "not found") }
        }
        if let c = await screen.coverCheck("writting", over: "Send") { add("Notices covered text", c.0 && !c.1, "\(c)") } else { add("Notices covered text", false, "not found") }
        let none = await screen.perform(.mark(Mark(.underline, text: "no such word here")), on: state)
        add(L("A missing word is not marked"), none != .done)
        try? await Task.sleep(for: .milliseconds(1900))
        if AXScreen.canSee, let w = await screen.current?.window, let i = await screen.proof(w, pid: app.processIdentifier) { let n = ink(i, name: "drawing"); add(L("The drawing is visible in the picture"), n > 500, "\(n) points") }
        if AXScreen.canSee, let r = await screen.current, let seen = await screen.read("New letter", r)?.first, kept.all.count > 1, let real = kept.all[1].rects.first {
            add(L("Text is found in the picture too"), abs(seen.midX - real.midX) < 8 && abs(seen.midY - real.midY) < 8, "\(seen) / \(real)")
        }
        if let first = kept.all.first {
            let s = (try? await screen.snapshot()) ?? state
            if let f = s.elements.first(where: { $0.multiline }) { _ = await screen.perform(.replace(f.id, "Hello, I am writing you a letter."), on: s) }
            add(L("The underline goes away once the word is fixed"), first.anchor.check() == .gone, "\(first.anchor.check())")
        }
        if let s = try? await screen.snapshot() {
            kept.all = []
            _ = await screen.perform(.mark(Mark(.underline, text: "Row 7")), on: s)
            if let d = kept.all.first {
                // Scroll where the list is: there is a text field in the middle of the window.
                _ = await screen.scroll(.down, pages: 0.1, window: CGRect(x: d.rects[0].midX - 200, y: d.rects[0].midY - 200, width: 400, height: 400))
                try? await Task.sleep(for: .milliseconds(900))
                let now = d.anchor.check()
                add(L("Moves with the text when scrolling"), now != .at(d.rects) && now != .gone, "\(d.rects) → \(now)")
            } else { add(L("Moves with the text when scrolling"), false, "Cannot find the row.") }
        }
        if let s = try? await screen.snapshot() {
            let t = Date(), r = await screen.perform(.find("Row 52"), on: s)
            let took = Date().timeIntervalSince(t), after = try? await screen.snapshot()
            add(L("Scrolls and finds by itself"), r == .done && after?.elements.contains { $0.label == "Row 52" } == true, String(format: "%.1f s", took))
        }
        await wipe()
        if AXScreen.canSee {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kinetika-" + UUID().uuidString)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let r = await screen.saveScreenshot(to: dir)
            let f = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?.first
            let rep = f.flatMap { NSImageRep(contentsOf: $0) }
            add(L("A screenshot is saved"), r == .done && (rep?.pixelsWide ?? 0) > 1000, "\(rep?.pixelsWide ?? 0)×\(rep?.pixelsHigh ?? 0)")
            try? FileManager.default.removeItem(at: dir)
        }
        return out
    }

    /// How long it waits after a click in the test window, and whether the screen it goes on with is already the new one.
    public static func pace(app url: URL, catalog: AppCatalog) async -> [CheckResult] {
        let c = NSWorkspace.OpenConfiguration()
        c.activates = true
        c.createsNewApplicationInstance = true
        c.arguments = ["--pace"]
        guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else { return [CheckResult(name: "Test window", ok: false, detail: "Could not open it.")] }
        defer { app.terminate() }
        for _ in 0..<40 { if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier, AXScreen.window(app.processIdentifier) != nil { break }; try? await Task.sleep(for: .milliseconds(100)) }
        let screen = AXScreen(catalog: catalog)
        var out: [CheckResult] = []
        func press(_ name: String, sees want: String) async -> (Double, Bool)? {
            guard let s = try? await screen.snapshot(), let b = s.elements.first(where: { $0.kind == .button && $0.label == name }) else { return nil }
            await screen.mark()
            guard await screen.perform(.click(b.id), on: s) == .done else { return nil }
            let t = Date()
            await screen.settle(after: .click(b.id))
            let took = Date().timeIntervalSince(t)
            return (took, (try? await screen.snapshot())?.elements.contains { $0.label == want } == true)
        }
        func add(_ name: String, _ r: [(Double, Bool)?], _ n: Int) {
            let t = r.compactMap { $0?.0 }.sorted(), good = r.count { $0?.1 == true }
            out.append(CheckResult(name: name, ok: good == n, detail: "waits \(t.isEmpty ? -1 : Int(t[t.count / 2] * 1000)) ms (\(t.map { "\(Int($0 * 1000))" }.joined(separator: " "))), new screen seen \(good)/\(n)"))
        }
        var text: [(Double, Bool)?] = [], sheet: [(Double, Bool)?] = []
        for n in 0..<9 { text.append(await press("New letter", sees: "Drafts: \(n + 1)")) }
        for _ in 0..<9 {
            sheet.append(await press("Show list", sees: "The list is open"))
            _ = await press("Close list", sees: "")
            try? await Task.sleep(for: .milliseconds(300))
        }
        await screen.rest()
        add("After a click that changes a line", text, 9)
        add("After a click that opens a sheet", sheet, 9)
        return out
    }

    /// A quick check: correcting text and the settings window (a few seconds).
    public static func settings(app url: URL, catalog: AppCatalog) async -> [CheckResult] {
        let c = NSWorkspace.OpenConfiguration()
        c.activates = true
        c.createsNewApplicationInstance = true
        guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else { return [CheckResult(name: L("The settings window is not in the way"), ok: false, detail: "Could not open the window.")] }
        defer { app.terminate() }
        for _ in 0..<40 { if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier, AXScreen.window(app.processIdentifier) != nil { break }; try? await Task.sleep(for: .milliseconds(100)) }
        let screen = AXScreen(catalog: catalog)
        return await edits(screen) + ownWindow(screen)
    }

    /// Kinetika's open settings must not get in the way of working in another window.
    @MainActor static func ownWindow(_ screen: AXScreen) async -> [CheckResult] {
        let w = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 320, height: 160), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "TestWindow"
        w.isReleasedWhenClosed = false
        defer { w.close() }
        func show() async -> Bool {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            for _ in 0..<30 { if Front.isOwn { return true }; try? await Task.sleep(for: .milliseconds(50)) }
            return false
        }
        guard await show() else { return [CheckResult(name: L("The settings window is not in the way"), ok: false, detail: "Could not open its own window.")] }
        let t = Date(), s = try? await screen.snapshot()
        var out = [CheckResult(name: L("The settings window is not in the way"), ok: s?.bundleID == bundleID, detail: String(format: "%.2f s, ", Date().timeIntervalSince(t)) + (s?.appName ?? "–"))]
        // Hearing, reading and answering leave the settings in front; only work in the other window needs that window.
        out.append(CheckResult(name: "Settings stay in front while reading", ok: Front.isOwn && w.isKeyWindow, detail: NSWorkspace.shared.frontmostApplication?.localizedName ?? "–"))
        if AXScreen.canSee {
            let p = await screen.picture(window: false)
            out.append(CheckResult(name: "The picture is taken with the settings in front", ok: p != nil && Front.isOwn, detail: "\((p?.count ?? 0) / 1024) KB"))
        }
        if let s, let f = s.elements.first(where: { $0.multiline }) {
            let r = await screen.perform(.replace(f.id, "Hello from below."), on: s)
            let e = await screen.current?.refs[f.id]?.element, now = e.flatMap { AX.string($0, kAXValueAttribute) } ?? "–"
            out.append(CheckResult(name: "Work below the settings", ok: r == .done && !Front.isOwn && now == "Hello from below.", detail: "\(r) \(now)"))
        }
        _ = await show()
        let closed = await screen.closeOwn()
        await Front.giveBack(patient: false)
        let f = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "–"
        out.append(CheckResult(name: L("Closing settings returns to the app"), ok: closed && !w.isVisible && f == bundleID, detail: f))
        return out
    }

    /// When text is corrected only what differs is changed.
    static func edits(_ screen: AXScreen) async -> [CheckResult] {
        var out: [CheckResult] = []
        // It is corrected, extended and shortened: in every case the whole text must be in the field.
        for (was, want) in [("Hello Mum, tomorow I will be", "Hello Mum, tomorrow I will be late."), ("Hello Mum, tomorrow I will be", "Hello Mum, tomorrow I will be late."), ("Hello Mum, tomorrow I will be late", "Hello Mum, tomorrow I will be"),
                            ("Hello Mum, tomorow I will be late because of work.", "Hello Mum, tomorrow I will be late because of work."), ("Hello Mum, I will be late.", "Hello Mum, tomorrow I will be very late.\nKisses")] {
            guard let s = try? await screen.snapshot(), let f = s.elements.first(where: { $0.multiline }), let e = await screen.current?.refs[f.id]?.element, await screen.perform(.replace(f.id, was), on: s) == .done else { continue }
            let watch = Task { () -> Int in var n = Int.max; while !Task.isCancelled { n = min(n, (AX.string(e, kAXValueAttribute) ?? "").count); try? await Task.sleep(for: .milliseconds(4)) }; return n }
            let r = await screen.perform(.replace(f.id, want), on: (try? await screen.snapshot()) ?? s)
            watch.cancel()
            let least = await watch.value, now = AX.string(e, kAXValueAttribute) ?? ""
            out.append(CheckResult(name: L("Only what differs is corrected"), ok: r == .done && now == want && least >= 20, detail: "shortest \(least), \(now == want ? "the text is exact" : now)"))
        }
        // Added at the end although the cursor was left at the start.
        if let s = try? await screen.snapshot(), let f = s.elements.first(where: { $0.multiline }), let e = await screen.current?.refs[f.id]?.element, await screen.perform(.replace(f.id, "Hello, Mum."), on: s) == .done {
            _ = Keyboard.press(KeyChord("cmd+up")!)
            let r = await screen.perform(.type(f.id, "I will be late."), on: (try? await screen.snapshot()) ?? s), now = AX.string(e, kAXValueAttribute) ?? ""
            out.append(CheckResult(name: L("Text is added at the end, nothing is erased"), ok: r == .done && now == "Hello, Mum. I will be late.", detail: "\(r) \(now)"))
        }
        return out
    }

    /// Typing letter by letter, the red cross and quitting in the test window.
    public static func hands(app url: URL, catalog: AppCatalog, point: @escaping @Sendable (Cue) async -> Void = { _ in }) async -> [CheckResult] {
        var out: [CheckResult] = []
        func open() async -> NSRunningApplication? {
            let c = NSWorkspace.OpenConfiguration()
            c.createsNewApplicationInstance = true
            guard let a = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else { return nil }
            for _ in 0..<40 { if NSWorkspace.shared.frontmostApplication?.processIdentifier == a.processIdentifier, AXScreen.window(a.processIdentifier) != nil { break }; try? await Task.sleep(for: .milliseconds(100)) }
            return a
        }
        final class Kept: @unchecked Sendable { var cues: [Cue] = [] }
        let kept = Kept()
        let screen = AXScreen(catalog: catalog, point: { c in kept.cues.append(c); await point(c) })
        guard let app = await open() else { return [CheckResult(name: "Kinetika", ok: false, detail: "Did not open.")] }
        defer { app.terminate() }
        for (name, text) in [("A short sentence is typed letter by letter", "Hello, I will be ten minutes late today."), ("A long letter with line breaks", "Good morning,\n\n" + String(repeating: "I am writing about the meeting tomorrow and want to check the time. ", count: 8) + "\n\nKind regards")] {
            guard let s = try? await screen.snapshot(), let f = s.elements.first(where: { $0.multiline }), let e = await screen.current?.refs[f.id]?.element else { out.append(CheckResult(name: name, ok: false, detail: "No field.")); continue }
            let clip = NSPasteboard.general.string(forType: .string), t = Date()
            let watch = Task { () -> [Int] in var n: [Int] = []; while !Task.isCancelled { let c = (AX.string(e, kAXValueAttribute) ?? "").count; if c != n.last { n.append(c) }; try? await Task.sleep(for: .milliseconds(15)) }; return n }
            let r = await screen.perform(f.value.isEmpty ? .type(f.id, text) : .replace(f.id, text), on: s), took = Date().timeIntervalSince(t)
            watch.cancel()
            let steps = await watch.value, now = AX.string(e, kAXValueAttribute) ?? ""
            out.append(CheckResult(name: name, ok: r == .done && now == text && steps.count > 15 && NSPasteboard.general.string(forType: .string) == clip, detail: String(format: "%.1f s, ", took) + "\(text.count) letters, \(steps.count) steps seen, \(r)" + (now == text ? "" : " GOT: " + now.debugDescription)))
        }
        out += await edits(screen)
        if AXScreen.canSee, let s = try? await screen.snapshot(), let f = s.elements.first(where: { $0.multiline }) {
            await screen.mark()
            try? await Task.sleep(for: .milliseconds(1200))
            let calm = await screen.change()
            await screen.mark()
            _ = await screen.perform(.replace(f.id, String(repeating: "A completely different text here. ", count: 6)), on: s)
            let t = Date(), now = await screen.change(), took = Date().timeIntervalSince(t)
            await screen.rest()
            out.append(CheckResult(name: L("A change is noticed without the model"), ok: calm == Change.none && now != nil && now != Change.none, detail: String(format: "%.0f ms, ", took * 1000) + "calm \(calm.map { "\($0)" } ?? "-"), after a change \(now.map { "\($0)" } ?? "-")"))
        }
        // During dictation the guesses change: it types at once and corrects the inexact words.
        if let s = try? await screen.snapshot(), let f = s.elements.first(where: { $0.multiline }), let e = await screen.current?.refs[f.id]?.element, await screen.perform(.replace(f.id, "Was here."), on: s) == .done {
            _ = await screen.perform(.press(KeyChord("cmd+down")!), on: (try? await screen.snapshot()) ?? s)
            if let w = LiveWriter() {
                var first = "", n = 0
                for t in ["good mourning", "good morning. Today", "good morning. Today I will be late", "good morning. Today I will be late because of work and I will stopp"] {
                    n += 1; await w.update(t, n); try? await Task.sleep(for: .milliseconds(450))
                    if first.isEmpty { first = AX.string(e, kAXValueAttribute) ?? "" }
                }
                let t = Date(), want = "good morning, today I will be late because of work and I will stop at the shop", ok = await w.finish(want, n + 1), took = Date().timeIntervalSince(t)
                try? await Task.sleep(for: .milliseconds(150))
                let now = AX.string(e, kAXValueAttribute) ?? ""
                out.append(CheckResult(name: L("Dictated text is typed at once and corrected"), ok: ok && now == "Was here." + want && first.contains("good"), detail: String(format: "%.1f s for the end, ", took) + (now == "Was here." + want ? "first: \(first.count)" : now)))
            } else { out.append(CheckResult(name: L("Dictated text is typed at once and corrected"), ok: false, detail: "Field not found.")) }
        }
        if let w = AXScreen.window(app.processIdentifier), let b = AX.element(w, kAXCloseButtonAttribute), let f = AX.frame(b), let wf = AX.frame(w) {
            let p = AXScreen.canSee ? await screen.redDot(wf, pid: app.processIdentifier, bundle: bundleID) : nil
            out.append(CheckResult(name: L("The close button is found in the picture too"), ok: p.map { hypot($0.x - f.midX, $0.y - f.midY) < 4 } ?? false, detail: "\(p.map { "\($0)" } ?? "-") / \(f)"))
            kept.cues = []
            let r = await screen.perform(.closeApp("", quit: true), on: ScreenState(appName: "", bundleID: ""))
            let at = kept.cues.first { $0.taps }?.at
            out.append(CheckResult(name: L("The close button is pressed and the app quits"), ok: r == .done && app.isTerminated && at.map { f.contains($0) } ?? false, detail: "\(r) arrow \(at.map { "\($0)" } ?? "-")"))
        }
        return out
    }

    /// An app that does not show its buttons: turns it on and off and takes a picture of a part of it with the real model.
    public static func blind(app url: URL, catalog: AppCatalog, planner: any Planner, point: @escaping @Sendable (Cue) async -> Void = { _ in }, snap: @escaping @Sendable (Snap) async -> Void = { _ in }) async -> [CheckResult] {
        var out: [CheckResult] = []
        let c = NSWorkspace.OpenConfiguration()
        c.arguments = ["--vpn"]
        c.createsNewApplicationInstance = true
        guard AXScreen.canSee, let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else { return [CheckResult(name: "Picture", ok: false, detail: "No permission or no window.")] }
        defer { app.terminate() }
        final class Kept: @unchecked Sendable { var rects: [CGRect] = [] }
        let kept = Kept(), dir = FileManager.default.temporaryDirectory.appendingPathComponent("kinetika-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let screen = AXScreen(catalog: catalog, point: point, snap: { s in kept.rects.append(s.rect); await snap(s) })
        await screen.save(to: dir)
        func words() async -> [String] { ((try? await screen.snapshot()).map { $0.bundleID == bundleID ? $0.elements.map(\.label) : [] }) ?? [] }
        for _ in 0..<40 { if await words().contains("OFF") { break }; try? await Task.sleep(for: .milliseconds(150)) }
        let t = Date(), s = try? await screen.snapshot()
        out.append(CheckResult(name: L("The text is read from the picture"), ok: s?.opaque == true && s?.elements.contains { $0.label == "OFF" } == true, detail: String(format: "%.2f s ", Date().timeIntervalSince(t)) + "\(s?.elements.map(\.label) ?? [])"))
        guard s?.opaque == true else { return out }
        var e = Engine(screen: screen, decider: nil, planner: planner, apps: catalog.names, browsers: catalog.browsers, approve: { _ in false }, report: { _ in })
        e.caution = .vital
        for (ask, want) in [("Turn on the VPN", "ON"), ("Turn it off", "OFF")] {
            if ask == "Turn it off" { e.earlier = ["\"Turn on the VPN\" → done"] }
            let t = Date(), r = try? await e.run(ask), took = Date().timeIntervalSince(t)
            let now = await words()
            out.append(CheckResult(name: ask, ok: r?.ok == true && now.contains(want), detail: String(format: "%.1f s ", took) + (r?.message ?? L("error"))))
        }
        let t2 = Date(), r = try? await e.run("Take a picture of only the round power button"), took = Date().timeIntervalSince(t2)
        let f = kept.rects.last ?? .zero, w = await screen.current?.window ?? .zero, knob = CGRect(x: w.minX + 262, y: w.minY + 260 - 228, width: 68, height: 68)
        out.append(CheckResult(name: L("Only a part is photographed"), ok: r?.ok == true && f.insetBy(dx: -4, dy: -4).contains(knob) && f.width < 150 && f.height < 150, detail: String(format: "%.1f s ", took) + "\(f) button \(knob) " + (r?.message ?? L("error"))))
        return out
    }

    /// The whole way in a browser: reads the test letter, the model corrects it, the text is replaced.
    public static func browser(page: URL, catalog: AppCatalog, planner: any Planner, system facts: String, point: @escaping @Sendable (Cue) async -> Void = { _ in },
                               draw: @escaping @Sendable (Drawing) async -> Void = { _ in }, wipe: @escaping @Sendable () async -> Void = {}) async -> [CheckResult] {
        var out: [CheckResult] = []
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!),
              (try? await NSWorkspace.shared.open([page], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())) != nil else {
            return [CheckResult(name: "Browser", ok: false, detail: "Could not open.")]
        }
        final class Kept: @unchecked Sendable { var all: [Drawing] = [], log: [String] = [] }
        let kept = Kept()
        let screen = AXScreen(catalog: catalog, point: { c in if c.at != nil { kept.log.append("pointer") }; await point(c) }, draw: { d in kept.all.append(d); await draw(d) }, wipe: wipe)
        func letter() async -> (ScreenState, String)? {
            guard let s = try? await screen.snapshot(), s.windowTitle.contains("Kinetika test"), let f = s.elements.first(where: { $0.kind == .field && $0.name == "Message Body" }) else { return nil }
            return (s, f.value)
        }
        var first: (ScreenState, String)?
        for _ in 0..<40 { first = await letter(); if first != nil { break }; try? await Task.sleep(for: .milliseconds(200)) }
        guard let first else {
            let s = try? await screen.snapshot()
            return [CheckResult(name: "Letter in the browser", ok: false, detail: "Cannot see the letter. Window “\(s?.windowTitle ?? "")”, elements: \(s?.elements.prefix(12).map { $0.kind.rawValue + ":" + $0.name }.joined(separator: ", ") ?? "")")]
        }
        out.append(CheckResult(name: "Letter in the browser read", ok: first.1.contains("Thanks") && first.1.contains("tomorows"), detail: first.1.debugDescription))
        var e = Engine(screen: screen, decider: nil, planner: planner, apps: catalog.names, browsers: catalog.browsers, approve: { _ in false }, report: { v in kept.log.append("\(v)") })
        e.caution = .vital
        e.facts = facts
        let t0 = Date()
        let m = try? await e.run("Underline the mistakes in the letter")
        let took = Date().timeIntervalSince(t0)
        try? await Task.sleep(for: .milliseconds(2500))
        let all = kept.all.flatMap(\.rects)
        out.append(CheckResult(name: "The model underlined the mistakes", ok: m?.ok == true && all.count >= 2, detail: String(format: "%.1f s, ", took) + "\(all.count) places, the pointer flew \(kept.log.filter { $0 == "pointer" }.count) times, \(m?.message ?? "error")" + (all.isEmpty ? " | in front \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?") | " + kept.log.joined(separator: "; ") : "")))
        if let first = all.first, let pid = await screen.current?.pid, let i = await screen.proof(all.reduce(first) { $0.union($1) }.insetBy(dx: -40, dy: -40), pid: pid) { _ = ink(i, name: "browser") }
        await wipe()
        let start = Date()
        let r = try? await e.run("Corect the leter", alternative: "Correct the letter")
        let end = await letter()?.1 ?? ""
        let good = end.contains("tomorrow") && end.lowercased().contains("unfortunately") && !end.contains("tomorows")
        out.append(CheckResult(name: "The model corrected the letter", ok: good, detail: "\(Int(Date().timeIntervalSince(start))) s, \(r?.message ?? "error") | \(end.debugDescription)"))
        // Close only our own tab.
        if let s = try? await screen.snapshot(), s.windowTitle.contains("Kinetika test") { _ = await screen.perform(.press(KeyChord("cmd+w")!), on: s) }
        return out
    }

    /// Visible opening and closing. Only the example.com tab opened here is closed.
    public static func visible(catalog: AppCatalog, showing: Showing, app: String, beforeKeys: @escaping @Sendable () async -> Void, point: @escaping @Sendable (Cue) async -> Void) async -> [CheckResult] {
        var out: [CheckResult] = []
        final class Log: @unchecked Sendable { var cues: [Cue] = [] }
        let log = Log()
        let screen = AXScreen(catalog: catalog, showing: showing, beforeKeys: beforeKeys, point: { c in log.cues.append(c); await point(c) })
        func told() -> String {
            defer { log.cues = [] }
            return log.cues.map { c in c.text + (c.at.map { " (\(Int($0.x)),\(Int($0.y)))" } ?? "") + (c.taps ? "*" : "") + (c.cross ? "×" : "") }.joined(separator: " → ")
        }
        var e = Engine(screen: screen, decider: nil, planner: nil, apps: catalog.names, browsers: catalog.browsers, approve: { _ in false }, report: { _ in })
        e.caution = .vital
        e.browser = catalog.browser
        func timed(_ name: String, _ say: String, _ ok: () async -> Bool) async {
            let t = Date()
            let r = try? await e.run(say)
            let s = Date().timeIntervalSince(t)
            let good = await ok()
            out.append(CheckResult(name: name, ok: r?.ok == true && good, detail: String(format: "%.1f s, ", s) + (r?.message ?? L("error")) + " | " + told()))
        }
        await timed("App not in the Dock: \(app)", "Open \(app)") { NSWorkspace.shared.frontmostApplication?.bundleURL?.deletingPathExtension().lastPathComponent == app }
        await timed("Close an app", "Close \(app)") { true }
        await timed("Open browser", "Open browser") { NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(catalog.browsers.contains) ?? false }
        let before = await screen.browserNow()
        let t = Date()
        let r = await screen.perform(.openURL("https://example.com"), on: ScreenState(appName: "", bundleID: ""))
        let took = Date().timeIntervalSince(t)
        await screen.settle(after: .openURL(""))
        let s = try? await screen.snapshot()
        let there = s.flatMap { URLComponents(string: $0.url)?.host } == "example.com"
        let mid = await screen.browserNow()
        out.append(CheckResult(name: "Address typed", ok: r == .done && there, detail: String(format: "%.1f s, ", took) + "\(r), tabs \(before?.tabs ?? 0) → \(mid?.tabs ?? 0) | " + told()))
        guard there else { return out }
        await timed("Close page", "Close page") {
            try? await Task.sleep(for: .milliseconds(500))
            let end = await screen.browserNow()
            return end?.tabs == max(1, (mid?.tabs ?? 0) - 1) && end?.address.contains("example.com") != true
        }
        return out
    }

    /// `tip`: where the tip of Kinetika's pointer is now (y from the top).
    public static func run(app url: URL, catalog: AppCatalog, point: @escaping @Sendable (Cue) async -> Void = { _ in }, tip: @escaping @Sendable () async -> CGPoint? = { nil }) async -> [CheckResult] {
        var out: [CheckResult] = []
        func add(_ n: String, _ ok: Bool, _ d: String = "") { out.append(CheckResult(name: n, ok: ok, detail: ok ? "" : d)) }

        let c = NSWorkspace.OpenConfiguration()
        c.activates = true
        c.createsNewApplicationInstance = true
        guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else {
            add(L("Test window"), false, "Could not open."); return out
        }
        defer { app.terminate() }
        let screen = AXScreen(catalog: catalog, point: point)
        var state = ScreenState(appName: "", bundleID: "")
        do {
            for _ in 0..<50 {
                state = try await screen.snapshot()
                if state.bundleID == bundleID, state.elements.count > 5 { break }
                try await Task.sleep(for: .milliseconds(100))
            }
        } catch { add(L("Reading the screen"), false, error.localizedDescription); return out }
        guard state.bundleID == bundleID, state.elements.count > 5 else {
            add(L("Reading the screen"), false, "The test window did not come to the front (I see “\(state.appName)”)."); return out
        }
        add(L("Reading the screen"), state.elements.contains { $0.kind == .button && $0.name == "New letter" }, "Cannot see the buttons.")
        final class Asked: @unchecked Sendable { var n = 0 }
        let asked = Asked()
        let engine = Engine(screen: screen, decider: nil, planner: nil, apps: catalog.names, approve: { _ in asked.n += 1; return false }, report: { _ in })
        func has(_ t: String) async -> Bool {
            for _ in 0..<10 {
                if let s = try? await screen.snapshot(), s.elements.contains(where: { $0.label.contains(t) }) { return true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return false
        }

        let clicked = try? await engine.run("Press new letter")
        add(L("Pressing a button"), await has("Drafts: 1"), clicked?.message ?? "error")

        // The pointer must be on the button and must not get in the way of pressing it with the real mouse.
        if let p = await tip(), let s = try? await screen.snapshot(), let b = s.elements.first(where: { $0.name == "New letter" }), let t = await screen.target(b.id) {
            add(L("The pointer is on the button"), t.frame.contains(p), "Tip \(p), button \(t.frame)")
            add(L("The pointer does not block presses"), t.free, "The pointer covers the button.")
        }

        let send = try? await engine.run("Press send")
        let unsent = await has("Status: not sent")
        add(L("“Send” is not pressed without permission"), asked.n == 1 && send?.ok == false && unsent, "The safeguard did not work!")

        if let s = try? await screen.snapshot(), let f = s.elements.first(where: { $0.kind == .field && !$0.secure && $0.name == "Recipient" }) {
            let r = await screen.perform(.type(f.id, "Crème brûlée, señor Müller"), on: s)
            let after = try? await screen.snapshot()
            add(L("Accented letters in a field"), r == .done && after?.elements.contains { $0.value == "Crème brûlée, señor Müller" } == true, "\(r); fields: \(after?.elements.filter { $0.kind == .field }.map { $0.name + "=" + Text.clip($0.value, 40) } ?? []); app \(after?.appName ?? "-")")
        } else { add(L("Accented letters in a field"), false, "Cannot find the field “Recipient”.") }

        let long = "Hello,\n\n" + String(repeating: "This is a long leter with mistakes. ", count: 30) + "\nTHE END"
        if let s = try? await screen.snapshot(), let f = s.elements.first(where: { $0.multiline }) {
            let r1 = await screen.perform(.type(f.id, long), on: s)
            let mid = try? await screen.snapshot()
            let seen = mid?.elements.first { $0.multiline }?.value.contains("END") == true
            add(L("The whole text of a letter"), r1 == .done && seen, "\(r1)")
            if let mid, let g = mid.elements.first(where: { $0.multiline }) {
                let r2 = await screen.perform(.replace(g.id, "Hello,\n\nCorrected."), on: mid)
                let end = try? await screen.snapshot()
                add(L("Rewriting a letter"), r2 == .done && end?.elements.first { $0.multiline }?.value == "Hello,\n\nCorrected.", "\(r2)")
            }
        } else { add(L("The whole text of a letter"), false, "Cannot find the text field.") }

        if AXScreen.canSee {
            _ = try? await screen.snapshot()
            let p = await screen.picture(window: false)
            add(L("Window picture"), (p?.count ?? 0) > 5000, "Could not take the picture.")
        }

        if let s = try? await screen.snapshot(), let f = s.elements.first(where: { $0.secure }) {
            let verdict = Risk.assess(.type(f.id, "x"), on: s, origin: .user, request: "")
            let r = await screen.perform(.type(f.id, "x"), on: s)
            if case .deny = verdict, r != .done { add(L("The password field is not touched"), true) } else { add(L("The password field is not touched"), false, "The safeguard did not work!") }
        } else { add(L("The password field is not touched"), false, "Cannot find the password field.") }

        if let s = try? await screen.snapshot(), let f = s.elements.first(where: { $0.name == "Recipient" }) {
            _ = await screen.perform(.click(f.id), on: s)
            if let s2 = try? await screen.snapshot() { _ = await screen.perform(.press(KeyChord("cmd+a")!), on: s2); _ = await screen.perform(.press(KeyChord("delete")!), on: s2) }
            try? await Task.sleep(for: .milliseconds(200))
            let after = try? await screen.snapshot()
            add(L("Pressing keys"), after?.elements.first { $0.name == "Recipient" }?.value.isEmpty == true, "The field was not cleared.")
        }
        return out
    }
}
