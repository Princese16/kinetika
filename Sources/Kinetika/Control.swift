import AppKit
import KinetikaCore
import KinetikaKit

/// "Wait / continue", pointing with the mouse, teaching step by step, the daily token limit and the camera.
extension AppModel {
    // MARK: Pausing

    static var pausedWords: String { L("Paused · say “continue”") }

    func pause() {
        guard busy, !paused, pending == nil, question == nil, !eye.isOpen else { return }
        paused = true
        pausedAt = Date()
        brake.pull()
        quietDown()
    }

    func goOnWorking() {
        guard paused else { return }
        heldTotal += Date().timeIntervalSince(pausedAt)
        paused = false
        userBusy = .distantPast
        brake.release()
        releaseKeyboard()
    }

    /// The engine waits here until the user says "continue".
    func waitIfPaused(_ id: UUID) async -> Bool {
        guard runID == id, paused else { return false }
        while runID == id, paused, !Task.isCancelled {
            // A forgotten job does not go on by itself: after an hour it is set aside, and "continue" still brings it back.
            if Date().timeIntervalSince(pausedAt) > 3600 { shelve(); break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return true
    }

    /// A paused job is set aside because something else is asked for.
    func shelve() {
        guard busy else { return }
        shelf = Shelf(request: ([running] + extras).joined(separator: " / "), steps: steps)
        stop(nil, shelving: true)
    }

    func takeFromShelf(adding more: String = "") -> Bool {
        guard var s = shelf, s.isFresh() else { shelf = nil; return false }
        shelf = nil
        if !more.isEmpty { s.request += " / " + more }
        submit(s.request, resumed: s)
        return true
    }

    // MARK: Pointing with the mouse

    /// While the user speaks, the place of the mouse is noted a few times a second. It is not stored anywhere.
    func watchMouse() {
        let now = ProcessInfo.processInfo.systemUptime
        if let l = trail.last, now - l.at > 2.5 { trail = [] }
        if trail.isEmpty { trail = [(now - 0.3, mouse)] }
        guard trailTask == nil else { return }
        trailTask = Task {
            while speaking, !Task.isCancelled {
                trail.append((ProcessInfo.processInfo.systemUptime, mouse))
                if trail.count > 900 { trail.removeFirst(300) }
                try? await Task.sleep(for: .milliseconds(100))
            }
            trailTask = nil
        }
    }
    private var mouse: CGPoint { Pointer.flip(NSEvent.mouseLocation) }

    /// The mouse was moved while speaking: several places are probably being pointed at.
    var mouseMoved: Bool { trail.first.map { a in trail.contains { hypot($0.p.x - a.p.x, $0.p.y - a.p.y) > 40 } } ?? false }

    /// Where the mouse is now. If it is over Kinetika itself, that is said too, so that the model does not guess.
    func mouseNow() async -> Spot? {
        let p = mouse, top = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        // A transparent part of the window does not count: there the mouse is over what is behind it.
        let own = NSApp.windows.first { $0.windowNumber == top }
        guard var s = await Task.detached(priority: .userInitiated, operation: { await Under.now(p) }).value else { return nil }
        if let own { s.app = "Kinetika"; s.bundleID = Bundle.main.bundleIdentifier ?? ""; s.what = own.styleMask.contains(.titled) ? "your own settings window" : "your own bubble (Kinetika)" }
        return s
    }

    func spots() async -> [Spot] {
        let fresh = trail.last.map { ProcessInfo.processInfo.systemUptime - $0.at < 4 } ?? false
        let own = NSApp.windows.filter { $0.isVisible && !$0.ignoresMouseEvents }.map { Pointer.flip(CGPoint(x: $0.frame.minX, y: $0.frame.maxY)) }.enumerated().map { i, o in
            CGRect(origin: o, size: NSApp.windows.filter { $0.isVisible && !$0.ignoresMouseEvents }[i].frame.size) }
        // The mouse is on Kinetika itself only when the user types to it.
        let points = Pointing.rests((fresh ? trail : []) + [(ProcessInfo.processInfo.systemUptime, mouse)]).filter { p in !own.contains { $0.contains(p) } }
        if points == lastSpots?.points, let l = lastSpots?.spots { return l }
        let s = await Under.look(points)
        lastSpots = (points, s)
        return s
    }

    // MARK: Teaching

    func followed(_ id: UUID) async -> Followed {
        touched = nil
        yourTurn = true
        quietDown()
        defer { yourTurn = false }
        let begun = Date()
        while runID == id, !Task.isCancelled {
            if !waiting.isEmpty { return .said }
            // While the user types, wait longer so that a word is not cut in the middle.
            if let t = touched, Date().timeIntervalSince(t.at) > (t.typed ? 2.2 : 0.9) { return .acted }
            if Date().timeIntervalSince(begun) > 300 { toast(L("I ended the lesson after waiting a while"), for: 4); return .gone }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return .gone
    }

    // MARK: The daily limit

    func maySpend(_ id: UUID) async -> Bool {
        let used = UsageStore.shared.read().todayTotal, today = UsageBook.dayKey(Date())
        guard DayLimit.asks(used, limit: dayLimit, allowed: overDay, today: today) else { return true }
        guard runID == id, let q = Question(DayLimit.question(used, limit: dayLimit)), let a = await put(q), DayLimit.agrees(a) else { return false }
        overDay = today
        return true
    }

    // MARK: The camera

    func photograph(_ id: UUID, save: Bool) async -> Photo {
        if let no = await Eye.denied() { return .none(no) }
        guard runID == id, !Task.isCancelled else { return .none("Stopped.") }
        if let no = eye.open() { return .none(no) }
        quietDown()
        cameraPanel.show(eye, at: blobCenter())
        let i = await eye.wait()
        cameraPanel.close(taken: i != nil)
        guard let i, let d = Eye.jpeg(i) else { return .none("The user closed the camera or showed nothing for a while. Do not open it again by yourself.") }
        if save, Eye.save(i) != nil { toast(L("The photo is on the Desktop"), icon: "checkmark", for: 3) }
        return .taken(d)
    }
}
