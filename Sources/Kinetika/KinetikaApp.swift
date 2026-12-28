import KinetikaCore
import AppKit
import Combine
import KinetikaKit
import SwiftUI

@main enum Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--pictures") { if CommandLine.arguments.contains("--outlines") { Shots.edges(CommandLine.arguments[i + 1]) } else if CommandLine.arguments.contains("--page") { PageShots.run(CommandLine.arguments[i + 1]) } else if CommandLine.arguments.contains("--language") { Shots.language(CommandLine.arguments[i + 1]) } else if CommandLine.arguments.contains("--chat") { Shots.chat(CommandLine.arguments[i + 1]) } else if CommandLine.arguments.contains("--glow") { Shots.glow(CommandLine.arguments[i + 1]) } else if CommandLine.arguments.contains("--modes") { Shots.modes(CommandLine.arguments[i + 1]) } else if CommandLine.arguments.contains("--rules") { Shots.duty(CommandLine.arguments[i + 1]) } else if CommandLine.arguments.contains("--drawings") { Shots.art(CommandLine.arguments[i + 1]) } else if CommandLine.arguments.contains("--writing") { Shots.writing(CommandLine.arguments[i + 1]) } else if CommandLine.arguments.contains("--marks") { Shots.marks(CommandLine.arguments[i + 1]) } else { Shots.quiet(CommandLine.arguments[i + 1]) }; return }
        if let i = CommandLine.arguments.firstIndex(of: "--shots") { Shots.run(CommandLine.arguments[i + 1]); return }
        #endif
        // `--check-video FOLDER [--early]`: only the video check on the real page, in its own test window, without keys, settings or a model.
        // `--check-recording FOLDER FILE "what to look for" "words, words" [--show]`: the same for the user's own file, without any window; `--show` also opens it for two seconds at the first line with one of the words.
        if let i = CommandLine.arguments.firstIndex(where: { ["--check-video", "--check-recording"].contains($0) }), CommandLine.arguments.count > i + 1, let u = Bundle.main.url(forResource: "TestWindow", withExtension: "app") {
            let a = Array(CommandLine.arguments[i...])
            app.setActivationPolicy(.accessory)
            Task { if a[0] == "--check-video" { await VideoCheck.run(u, a[1], early: a.contains("--early")) } else if a.count > 4 { await VideoCheck.recording(a[1], a[2], a[3], a[4], show: a.contains("--show")) }; exit(0) }
            app.run(); return
        }
        // `--check-text FILE`: only whether the answer stays and leaves when it should, in its own test window.
        if let i = CommandLine.arguments.firstIndex(of: "--check-text"), CommandLine.arguments.count > i + 1, let u = Bundle.main.url(forResource: "TestWindow", withExtension: "app") {
            let o = CommandLine.arguments[i + 1]
            app.setActivationPolicy(.accessory)
            Task { @MainActor in
                let r = await AppModel().textCheck(u)
                try? "\(r.ok ? "OK" : "ERROR") \(r.name): \(r.detail)\ndone".write(toFile: o, atomically: true, encoding: .utf8)
                exit(0)
            }
            app.run(); return
        }
        // `--check-recall FILE`: only what is remembered from the screen, in its own test windows.
        if let i = CommandLine.arguments.firstIndex(of: "--check-recall"), CommandLine.arguments.count > i + 1, let u = Bundle.main.url(forResource: "TestWindow", withExtension: "app") {
            let o = CommandLine.arguments[i + 1]
            app.setActivationPolicy(.accessory)
            Task { @MainActor in
                let r = await SelfTest.recall(app: u, catalog: AppCatalog())
                try? "\(r.ok ? "OK" : "ERROR") \(r.name): \(r.detail)\ndone".write(toFile: o, atomically: true, encoding: .utf8)
                exit(0)
            }
            app.run(); return
        }
        // `--check-pace FILE`: only how long it waits after a click, in its own test window.
        if let i = CommandLine.arguments.firstIndex(of: "--check-pace"), CommandLine.arguments.count > i + 1, let u = Bundle.main.url(forResource: "TestWindow", withExtension: "app") {
            let o = CommandLine.arguments[i + 1]
            app.setActivationPolicy(.accessory)
            Task { @MainActor in
                let r = await SelfTest.pace(app: u, catalog: AppCatalog())
                try? (r.map { "\($0.ok ? "OK" : "ERROR") \($0.name): \($0.detail)" } + ["done"]).joined(separator: "\n").write(toFile: o, atomically: true, encoding: .utf8)
                exit(0)
            }
            app.run(); return
        }
        // `--check-contour FOLDER [PHOTO]`: only the contour check, without keys, settings or a model.
        if let i = CommandLine.arguments.firstIndex(of: "--check-contour"), CommandLine.arguments.count > i + 1, let u = Bundle.main.url(forResource: "TestWindow", withExtension: "app") {
            let o = CommandLine.arguments[i + 1], p = CommandLine.arguments.count > i + 2 ? CommandLine.arguments[i + 2] : SelfTest.photoPath
            app.setActivationPolicy(.accessory)
            Task { @MainActor in
                let ink = Ink()
                try? FileManager.default.createDirectory(atPath: o, withIntermediateDirectories: true)
                let r = await SelfTest.contour(app: u, catalog: AppCatalog(), photo: p, draw: { @MainActor d in ink.add(d) }, out: o)
                try? (r.map { "\($0.ok ? "OK" : "ERROR") \($0.name) \($0.detail)" } + ["done"]).joined(separator: "\n").write(toFile: o + "/report.txt", atomically: true, encoding: .utf8)
                exit(0)
            }
            app.run(); return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

enum VideoCheck {
    static func run(_ u: URL, _ o: String, early: Bool) async {
        final class Log: @unchecked Sendable { var all: [String] = []; let lock = NSLock(); func add(_ s: String) { lock.withLock { all.append(s) } } }
        let log = Log()
        try? FileManager.default.createDirectory(atPath: o, withIntermediateDirectories: true)
        AXScreen.trace = { log.add($0) }
        AXScreen.raw = { t, i in try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: o + String(format: "/%07.1f.png", t))) }
        let r = await SelfTest.video(app: u, catalog: AppCatalog(), early: early)
        try? (["screen \(AXScreen.canSee)"] + log.all + r.checks.map { "\($0.ok ? "OK" : "ERROR") \($0.name) \($0.detail)" } + [r.times, "done"]).joined(separator: "\n").write(toFile: o + "/report.txt", atomically: true, encoding: .utf8)
    }
    static func recording(_ o: String, _ file: String, _ what: String, _ words: String, show: Bool) async {
        try? FileManager.default.createDirectory(atPath: o, withIntermediateDirectories: true)
        var out: [String] = []
        let ears = SpeechEngine(), desk = MomentDesk(folder: URL(fileURLWithPath: o + "/texts")), u = URL(fileURLWithPath: file)
        for k in 1...2 {
            let t0 = Date()
            do {
                let t = try await desk.hear(u, { guard SpeechEngine.hearsFiles else { throw MomentDesk.NoEars() }; try await ears.loadForFiles(); return ears }, { _ in })
                out.append(String(format: "%d: %d lines, %@ long, %.1f s", k, t.lines.count, Clock.text(t.length), Date().timeIntervalSince(t0)))
                if k == 2 { let r = MomentDesk.answer(t, what, words.split(separator: ",").map(String.init), 9_000, "in=x"); out += [r.note, r.text ?? ""]
                    if show, let l = t.lines.first(where: { l in words.split(separator: ",").contains { Text.fold(l.text).contains(Text.fold(String($0))) } }) {
                        let ok = await MomentPlayer.show(u, l.at); try? await Task.sleep(for: .seconds(2))
                        let s = await MomentPlayer.stands
                        out.append("\(ok && s?.still == true && s?.visible == true && abs((s?.at ?? -9) - l.at) < 0.1 ? "OK" : "ERROR") window at \(Clock.text(s?.at ?? 0)), asked for \(Clock.text(l.at))")
                    } }
            } catch { out.append("ERROR \((error as? LocalizedError)?.errorDescription ?? "\(error)")") }
        }
        let t1 = Date(), s = await MomentDesk.sheet(u, [])
        out.append(String(format: "frames %@ %@ %.1f s", "\(s.ok)", s.note, Date().timeIntervalSince(t1)))
        try? s.picture?.write(to: URL(fileURLWithPath: o + "/frames.jpg"))
        try? (out + ["done"]).joined(separator: "\n").write(toFile: o + "/report.txt", atomically: true, encoding: .utf8)
    }
}

/// A panel above other apps. It does not take over the active app, so the one the user sees stays under control.
final class FloatingPanel: NSPanel {
    var acceptsTyping = false
    override var canBecomeKey: Bool { acceptsTyping }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
}

/// The buttons work with the first click although the window is not active.
private final class PanelHost: NSHostingView<PanelView> {
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = AppModel()
    private var panel: FloatingPanel!
    private var words: ReplyPanel!
    /// The texts the user asked to keep, each in its own window.
    private var pins: [UUID: ReplyPanel] = [:]
    private var settings: NSWindow?
    private var item: NSStatusItem!
    private var monitors: [Any] = []
    private var bag: Set<AnyCancellable> = []
    private var lastEscape = Date.distantPast

    func applicationDidFinishLaunching(_ n: Notification) {
        model.moveText = { [weak self] to in guard let self else { return }; if self.words.shown != nil { self.words.move(to) } else { self.pins.values.forEach { $0.move(to) } } }
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--demo") {
            makePanel()
            if CommandLine.arguments.contains("--start") { makeMenu() }
            model.blobCenter = { [weak self] in self.flatMap { $0.panel.isVisible ? $0.anchor : nil } }
            model.showPanel = { [weak self] in self?.show($0) }
            model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.fit() }.store(in: &bag)
            Task { await Demo.run(model, panel, words, CommandLine.arguments[i + 1]) }
            return
        }
        #endif
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").count > 1 { NSApp.terminate(nil); return }
        KeyPlaces.start()
        makePanel()
        makeMenu()
        NSApp.mainMenu = Self.editMenu()
        model.languageChanged = { NSApp.mainMenu = Self.editMenu() }
        model.showPanel = { [weak self] in self?.show($0) }
        model.openSettings = { [weak self] in self?.openSettings() }
        model.iconPlace = { [weak self] in
            // On a full screen or behind the camera there is no icon to point at.
            guard let i = self?.item?.button?.window?.frame, i.width > 0, NSScreen.screens.contains(where: { $0.frame.contains(CGPoint(x: i.midX, y: i.midY)) }) else { return nil }
            return CGPoint(x: i.midX, y: i.minY + i.height * 0.3)
        }
        model.releaseKeyboard = { [weak self] in self?.releaseKeyboard() }
        model.takeKeyboard = { [weak self] in self?.takeKeyboard() }
        model.blobMoved = { [weak self] in self?.dropped() }
        model.blobCenter = { [weak self] in self.flatMap { $0.panel.isVisible ? $0.anchor : nil } }
        model.stepAside = { [weak self] p in await self?.stepAside(p) }
        HotkeyCenter.shared.action = { [weak self] in self?.model.toggle() }
        model.hotkeyFailed = !HotkeyCenter.shared.register(model.hotkey)
        var current = model.hotkey
        model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in
            guard let self else { return }
            if self.model.hotkey != current { current = self.model.hotkey; self.model.hotkeyFailed = !HotkeyCenter.shared.register(current) }
            self.fit()
            self.item.button?.image = self.model.on ? BarIcon.on : BarIcon.off
        }.store(in: &bag)
        watchInput()
        if !model.axTrusted || model.voice == .missing { openSettings() }
        // The same self-check as the button in the settings; the result is written to `lastSelfTest`.
        if CommandLine.arguments.contains("--check") { model.runChecks() }
        if let i = CommandLine.arguments.firstIndex(of: "--check-visible"), CommandLine.arguments.count > i + 1 {
            Task { await model.runVisibleCheck(app: CommandLine.arguments[i + 1], Showing(typeAddress: true, searchApps: true)) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--check-voice"), CommandLine.arguments.count > i + 1 { let f = CommandLine.arguments[i + 1]; Task { await model.runVoiceCheck(f, short: CommandLine.arguments.contains("--short")) } }
        if let i = CommandLine.arguments.firstIndex(of: "--check-queue"), CommandLine.arguments.count > i + 1 { let f = CommandLine.arguments[i + 1]; Task { await model.runFlowCheck(f) } }
        if let i = CommandLine.arguments.firstIndex(of: "--check-models"), CommandLine.arguments.count > i + 1 { let f = CommandLine.arguments[i + 1]; Task { await model.runModelCheck(f) } }
        if CommandLine.arguments.contains("--check-gemini") { Task { await model.runGeminiCheck() } }
        if CommandLine.arguments.contains("--check-pointer") { Task { await model.runPointerCheck() } }
        if CommandLine.arguments.contains("--check-mouse") { Task { await model.runMouseCheck() } }
        if let i = CommandLine.arguments.firstIndex(of: "--check-board"), CommandLine.arguments.count > i + 2 { let a = CommandLine.arguments; Task { await model.runBoardCheck(a[i + 1], folder: a[i + 2]) } }
        if CommandLine.arguments.contains("--check-window") { Task { await model.runWindowCheck() } }
        if CommandLine.arguments.contains("--check-picture") { Task { await model.runBlindCheck() } }
        if CommandLine.arguments.contains("--check-browser") { Task { await model.runBrowserCheck() } }
    }

    /// A video recording is finished first so that the file is not damaged.
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        guard model.recorder.active else { return .terminateNow }
        Task { await model.recorder.stop(); a.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func applicationWillTerminate(_ n: Notification) { model.turnOff() }

    // MARK: Keyboard and mouse

    private func watchInput() {
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown]
        // In other apps
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            if e.type == .leftMouseDown { self?.model.ink.clicked(); self?.words.disturbed(); self?.pins.values.forEach { $0.disturbed() } }
            guard let self, e.cgEvent?.getIntegerValueField(.eventSourceUserData) != AXScreen.eventMark else { return }
            if e.type == .keyDown, e.keyCode == 53 { self.escape() } else { self.model.userTookOver(typed: e.type == .keyDown) }
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] _ in self?.model.ink.scrolled(); self?.words.disturbed(); self?.pins.values.forEach { $0.disturbed() } }) { monitors.append(m) }
        // In the panel itself
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.keyCode == 53, e.window === self?.panel { self?.escape(); return nil }
            return e
        }) { monitors.append(m) }
    }

    private func escape() {
        let double = Date().timeIntervalSince(lastEscape) < 0.7
        lastEscape = double ? .distantPast : Date()
        if model.pending != nil { model.decide(false); return }
        if model.question != nil { model.answer(nil); return }
        if double { if model.busy { model.stop(L("Stopped")) } else { model.tidy() } } else if model.typing, panel.isKeyWindow { model.toggleTyping() }
    }

    // MARK: The panel

    private func makePanel() {
        panel = FloatingPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.title = "Kinetika"
        let host = PanelHost(rootView: PanelView(model: model, blobMenu: { [weak self] in self?.blobMenu() }))
        host.sizingOptions = []
        panel.contentView = host
        words = ReplyPanel(model)
        words.blob = { [weak self] in self.flatMap { $0.panel.isVisible ? $0.anchor : nil } }
        words.others = { [weak self] in self?.pins.values.compactMap(\.shown) ?? [] }
        model.ink.room = words.room
        model.ink.taken = { [weak self] in
            guard let self, self.panel.isVisible, let c = self.anchor.map(Pointer.flip) else { return [] }
            return [CGRect(x: c.x - 42, y: c.y - 42, width: 84, height: 84)] + [self.words.shown].compactMap { $0 } + self.pins.values.compactMap(\.shown)
        }
        NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification, object: panel).receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self, self.model.typing, self.model.input.isEmpty, !self.panel.isKeyWindow else { return }
            self.model.typing = false
            self.panel.acceptsTyping = false
        }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self, self.panel.isVisible else { return }
            self.home()
        }.store(in: &bag)
    }

    /// The centre of the bubble.
    private var anchor: CGPoint?
    private var shrink: DispatchWorkItem?

    private func show(_ yes: Bool) {
        shrink?.cancel()
        guard yes else {
            // First the bubble shrinks, then the window disappears.
            let w = DispatchWorkItem { [weak self] in if let self, !self.model.on, !self.model.resting { self.panel.orderOut(nil) } }
            shrink = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
            return
        }
        home()
        panel.acceptsTyping = false
        flyIn()
        panel.orderFrontRegardless()
    }

    /// How far the window still is from its place while the bubble flies in from the menu bar.
    private var drift = CGVector.zero
    private var flight: Task<Void, Never>?

    /// A grey bubble flies out of Kinetika's icon at the top, and turns green when it arrives.
    private func flyIn() {
        flight?.cancel()
        drift = .zero
        model.waking = false
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let a = anchor, let icon = item?.button?.window?.frame, icon.width > 0,
              NSScreen.screens.contains(where: { $0.frame.contains(CGPoint(x: icon.midX, y: icon.midY)) }) else { return }
        let from = CGVector(dx: icon.midX - a.x, dy: icon.midY - a.y), far = hypot(from.dx, from.dy), time = min(0.5, 0.26 + far / 5000), t0 = CACurrentMediaTime()
        model.waking = true
        move(from)
        flight = Task { @MainActor in
            defer { if !Task.isCancelled { move(.zero); model.waking = false } }
            while !Task.isCancelled {
                let t = min(1, (CACurrentMediaTime() - t0) / time), left = pow(1 - t, 3)
                // In a slight curve: first to the side, then to the place.
                move(CGVector(dx: from.dx * left, dy: from.dy * left - sin(.pi * t) * min(34, far * 0.06)))
                if t >= 1 || BlobLayerView.dragging { return }
                try? await Task.sleep(for: .milliseconds(8), tolerance: .zero)
            }
        }
    }

    private func move(_ d: CGVector) {
        // Counted from the final place: the window rounds its position, so adding little by little would drift.
        drift = d
        if let a = anchor { panel.setFrameOrigin(spot(panel.frame.size, a).origin) }
    }

    /// The place of the window by the centre of the bubble, including the flight.
    private func spot(_ size: CGSize, _ a: CGPoint) -> CGRect { model.place.frame(size, blob: a).offsetBy(dx: drift.dx, dy: drift.dy) }

    /// The place is remembered as a share of the screen, so it also fits another display.
    private func home() {
        guard let f = (NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main)?.visibleFrame else { return }
        let d = UserDefaults.standard
        if let x = d.object(forKey: "blobX") as? Double, let y = d.object(forKey: "blobY") as? Double { settle(CGPoint(x: f.minX + f.width * x, y: f.minY + f.height * y), f) } else { settle(CGPoint(x: f.midX, y: f.maxY - 40), f) }
    }

    private func settle(_ p: CGPoint, _ f: CGRect) {
        let c = CGPoint(x: min(max(p.x, f.minX + 40), f.maxX - 40).rounded(), y: min(max(p.y, f.minY + 40), f.maxY - 38).rounded())
        anchor = c
        let want = PanelPlace(side: c.x - 200 < f.minX ? .leading : c.x + 200 > f.maxX ? .trailing : .center, up: c.y < f.midY)
        if model.place != want { model.place = want }
        shrink?.cancel()
        panel.setFrame(want.frame(need(), blob: c), display: true)
    }

    /// How much room the current content needs.
    private func need() -> CGSize {
        // A new measuring view every time: the old one notices a change of content too late.
        let s = NSHostingController(rootView: PanelContent(model: model, measuring: true)).sizeThatFits(in: CGSize(width: 800, height: 900))
        // The width changes only between "just the bubble" and "something is shown", so that nothing slides sideways.
        return CGSize(width: s.width > 120 ? max(400, s.width) : s.width, height: s.height)
    }

    /// The user dragged the bubble.
    private func dropped() {
        let half = BlobLayerView.side / 2, w = panel.frame, p = model.place
        let c = CGPoint(x: p.side == .leading ? w.minX + PanelPlace.margin + half : p.side == .trailing ? w.maxX - PanelPlace.margin - half : w.midX, y: p.up ? w.minY + half + PanelPlace.cap : w.maxY - half - PanelPlace.cap)
        guard let f = (NSScreen.screens.first { NSMouseInRect(c, $0.frame, false) } ?? panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        settle(c, f)
        guard let a = anchor else { return }
        UserDefaults.standard.set((a.x - f.minX) / f.width, forKey: "blobX")
        UserDefaults.standard.set((a.y - f.minY) / f.height, forKey: "blobY")
    }

    /// Opens a window for every kept text, where the text already was, and closes the ones that are not needed.
    private func keepPins() {
        for r in model.pinned where pins[r.id] == nil {
            let p = ReplyPanel(model, pin: r, at: words.spot(of: r.id))
            p.blob = words.blob; p.area = words.area; p.room = words.room
            p.others = { [weak self] in guard let self else { return [] }; return [self.words.shown].compactMap { $0 } + self.pins.filter { $0.key != r.id }.values.compactMap(\.shown) }
            pins[r.id] = p
        }
        pins.values.forEach { $0.update() }
        for id in pins.keys where !model.pinned.contains(where: { $0.id == id }) { pins[id] = nil }
    }

    /// The window grows at once, but shrinks only after the animation ends: so nothing jumps.
    private func fit() {
        keepPins()
        words.update()
        guard model.on || model.resting, let a = anchor, !BlobLayerView.dragging else { return }
        shrink?.cancel()
        let want = need(), now = panel.frame.size
        let big = CGSize(width: max(want.width, now.width), height: max(want.height, now.height))
        if big != now { panel.setFrame(spot(big, a), display: true) }
        guard big != want || want != now else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.model.on || self.model.resting, let a = self.anchor, !BlobLayerView.dragging else { return }
            self.panel.setFrame(self.spot(self.need(), a), display: true)
        }
        shrink = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    /// If Kinetika covers a place it has to press itself, it steps aside for a moment.
    private func stepAside(_ p: CGPoint) async {
        let texts = [words!] + pins.values
        let over = ([panel!] + texts.map { $0.panel! }).filter { $0.isVisible && $0.frame.contains(Pointer.flip(p)) }
        guard !over.isEmpty else { return }
        over.forEach { $0.orderOut(nil) }
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            if model.on { over.forEach { w in if w === panel || texts.contains(where: { $0.panel === w && $0.state.shown }) { w.orderFrontRegardless() } } }
        }
        try? await Task.sleep(for: .milliseconds(60))
    }

    /// The field does not appear at once, so the cursor is put into it when it is already in the window.
    private func takeKeyboard() {
        panel.acceptsTyping = true
        panel.makeKeyAndOrderFront(nil)
        Task {
            for _ in 0..<20 {
                guard model.typing, panel.isKeyWindow else { return }
                if let f = Self.field(in: panel.contentView) {
                    if f.currentEditor() == nil { panel.makeFirstResponder(f) }
                    if f.currentEditor() != nil { return }
                }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    private static func field(in v: NSView?) -> NSTextField? {
        guard let v else { return nil }
        if let f = v as? NSTextField, f.isEditable { return f }
        for s in v.subviews { if let f = field(in: s) { return f } }
        return nil
    }

    private func releaseKeyboard() {
        panel.acceptsTyping = false
        guard panel.isVisible, panel.isKeyWindow else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    private func blobMenu() -> NSMenu {
        let m = NSMenu()
        func add(_ t: String, _ a: Selector, on: Bool = false) { let i = m.addItem(withTitle: t, action: a, keyEquivalent: ""); i.target = self; i.state = on ? .on : .off }
        add(L("Type…"), #selector(typeClicked))
        add(L("Listen to my voice"), #selector(micClicked), on: model.useVoice)
        if model.reply != nil || !model.ink.isEmpty { add(L("Clear the screen"), #selector(tidyClicked)) }
        if model.recorder.active { add(L("Stop recording"), #selector(recordClicked)) }
        if !model.following.isEmpty { add(L("Stop reading: ") + model.following.map(\.name).joined(separator: ", "), #selector(unfollowClicked)) }
        if !model.rules.all.isEmpty { add(L("Rules: \(model.rules.live.count)…"), #selector(settingsClicked)) }
        m.addItem(.separator())
        add(L("Bigger text"), #selector(biggerClicked))
        add(L("Smaller text"), #selector(smallerClicked))
        if model.textScale != 1 { add(L("Normal text"), #selector(normalClicked)) }
        m.addItem(.separator())
        add(L("Settings…"), #selector(settingsClicked))
        add(L("Turn off"), #selector(toggle))
        return m
    }

    @objc private func unfollowClicked() { model.stopFollowing(model.following) }
    @objc private func recordClicked() { model.stopRecording() }
    @objc private func biggerClicked() { model.resize(.bigger) }
    @objc private func smallerClicked() { model.resize(.smaller) }
    @objc private func normalClicked() { model.resize(.normal) }
    @objc private func typeClicked() { model.startTyping() }
    @objc private func micClicked() { model.toggleMic() }
    @objc private func tidyClicked() { model.tidy() }

    // MARK: Menu and settings

    private func makeMenu() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = BarIcon.off
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: (model.on ? L("Turn off") : L("Turn on")) + "  \(model.hotkey.label)", action: #selector(toggle), keyEquivalent: "").target = self
        model.refreshUsage()
        let used = NSMenuItem(title: L("Today: \(grouped(model.usage.todayTotal)) tokens"), action: nil, keyEquivalent: "")
        used.isEnabled = false
        menu.addItem(used)
        menu.addItem(withTitle: L("Settings…"), action: #selector(settingsClicked), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Quit Kinetika"), action: #selector(quit), keyEquivalent: "").target = self
    }

    /// Without an Edit menu ⌘V, ⌘C, ⌘A and ⌘Z do not work in text fields.
    private static func editMenu() -> NSMenu {
        let bar = NSMenu(), first = NSMenuItem(), second = NSMenuItem(), app = NSMenu(), edit = NSMenu(title: L("Edit"))
        app.addItem(withTitle: L("Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        edit.addItem(withTitle: L("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        first.submenu = app; second.submenu = edit
        bar.addItem(first); bar.addItem(second)
        return bar
    }

    @objc private func toggle() { model.toggle() }
    @objc private func settingsClicked() { openSettings() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func openSettings() {
        if settings == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            w.title = "Kinetika"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            settings = w
            // After closing the settings, the app the user worked with must be in front again.
            for n in [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification] {
                NotificationCenter.default.publisher(for: n, object: w).receive(on: RunLoop.main).sink { _ in Task { await Front.giveBack(patient: false) } }.store(in: &bag)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }
}
