import AppKit
import ApplicationServices
import KinetikaCore

/// Clicks and scrolling sent straight to the window of the app: the user's mouse pointer stays where it was left.
/// The real mouse is borrowed only when the app did not react to a direct click, and it is always returned.
public final class Hand: @unchecked Sendable {
    public static let shared = Hand()
    public static let used = Notification.Name("io.github.kinetika-mac.hand")

    private struct Last { var pid: pid_t, at: CGPoint, signature: String, when: Date }
    private let lock = NSLock()
    private var press: Last?
    private var roll: Last?

    private typealias SetPlace = @convention(c) (CGEvent, CGPoint) -> Void
    /// Gives the place in the window itself. If the system no longer has this function, the real mouse is used.
    private static let setPlace: SetPlace? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation").map { unsafeBitCast($0, to: SetPlace.self) }

    public static var mouse: CGPoint? { CGEvent(source: nil)?.location }

    /// The front window of the app at that place.
    private static func window(at p: CGPoint, pid: pid_t) -> (id: Int64, frame: CGRect)? {
        for b in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard b[kCGWindowOwnerPID as String] as? pid_t == pid, b[kCGWindowAlpha as String] as? Double ?? 1 > 0, let n = b[kCGWindowNumber as String] as? Int64,
                  let d = b[kCGWindowBounds as String] as? NSDictionary, let f = CGRect(dictionaryRepresentation: d), f.contains(p) else { continue }
            return (n, f)
        }
        return nil
    }

    private static func aim(_ e: CGEvent, at p: CGPoint, _ w: (id: Int64, frame: CGRect), _ set: SetPlace) {
        e.location = p
        e.setIntegerValueField(.eventSourceUserData, value: AXScreen.eventMark)
        // The number of the window: the ordinary field and the window under the pointer.
        for f in [UInt32(51), 91, 92] { if let k = CGEventField(rawValue: f) { e.setIntegerValueField(k, value: w.id) } }
        set(e, CGPoint(x: p.x - w.frame.minX, y: p.y - w.frame.minY))
    }

    /// Whether the same place was just pressed directly and nothing changed on the screen.
    private func failed(_ l: Last?, _ pid: pid_t, _ p: CGPoint?, _ signature: String) -> Bool {
        guard let l, l.pid == pid, l.signature == signature, !signature.isEmpty, Date().timeIntervalSince(l.when) < 30 else { return false }
        return p.map { hypot($0.x - l.at.x, $0.y - l.at.y) < 8 } ?? true
    }

    /// `count`: how many times in a row, `right`: with the right button.
    public func click(_ p: CGPoint, pid: pid_t, signature: String, count: Int = 1, right: Bool = false) -> Bool {
        let button: CGMouseButton = right ? .right : .left
        let downs: [(CGEventType, Int64)] = (1...max(1, count)).flatMap { n in [(right ? .rightMouseDown : .leftMouseDown, Int64(n)), (right ? .rightMouseUp : .leftMouseUp, Int64(n))] }
        defer { NotificationCenter.default.post(name: Self.used, object: "click") }
        let src = Keyboard.source()
        let again = lock.withLock { let f = failed(press, pid, p, signature); press = f ? nil : Last(pid: pid, at: p, signature: signature, when: Date()); return f }
        if !again, let set = Self.setPlace, let w = Self.window(at: p, pid: pid) {
            for (t, n) in [(CGEventType.mouseMoved, Int64(0))] + downs {
                guard let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: button) else { return false }
                e.setIntegerValueField(.mouseEventClickState, value: n)
                Self.aim(e, at: p, w, set)
                e.postToPid(pid)
                usleep(20_000)
            }
            return true
        }
        return borrow(p) {
            for (t, n) in [(CGEventType.mouseMoved, Int64(0))] + downs {
                guard let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: button) else { return false }
                e.setIntegerValueField(.mouseEventClickState, value: n)
                e.setIntegerValueField(.eventSourceUserData, value: AXScreen.eventMark)
                e.post(tap: .cghidEventTap)
                usleep(20_000)
            }
            return true
        }
    }

    /// Draws a line in the window of the app: the user's mouse pointer does not move. `points`: place after place; `follow`: lets the green pointer go along.
    /// false: it cannot be sent directly.
    public func pull(_ points: [CGPoint], pid: pid_t, step ms: Int = 11, ok: () -> Bool, follow: (CGPoint) async -> Void) async -> Bool {
        guard points.count > 1, let set = Self.setPlace, let w = Self.window(at: points[0], pid: pid) else { return false }
        defer { NotificationCenter.default.post(name: Self.used, object: "click") }
        let src = Keyboard.source()
        func send(_ t: CGEventType, _ p: CGPoint) {
            guard let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left) else { return }
            e.setIntegerValueField(.mouseEventClickState, value: t == .mouseMoved ? 0 : 1)
            Self.aim(e, at: p, w, set)
            e.postToPid(pid)
        }
        send(.mouseMoved, points[0]); usleep(8_000)
        send(.leftMouseDown, points[0]); usleep(8_000)
        var last = points[0], whole = true
        for p in points.dropFirst() {
            guard !Task.isCancelled, ok() else { whole = false; break }
            send(.leftMouseDragged, p); last = p
            await follow(p)
            usleep(UInt32(ms * 1000))
        }
        // The button never stays pressed.
        send(.leftMouseUp, last); usleep(8_000)
        return whole
    }
    /// Only shows the app where the pointer is now: the real mouse does not move.
    /// `far`: the real mouse is not over this window. A browser passes an ordinary move on to the page only when the system itself sees the mouse there,
    /// so then the middle button is "held", after one `touch`.
    func hover(_ p: CGPoint, pid: pid_t, far: Bool = false) -> Bool {
        guard let set = Self.setPlace, let w = Self.window(at: p, pid: pid), let e = CGEvent(mouseEventSource: Keyboard.source(), mouseType: far ? .otherMouseDragged : .mouseMoved, mouseCursorPosition: p, mouseButton: far ? .center : .left) else { return false }
        Self.aim(e, at: p, w, set)
        e.postToPid(pid)
        return true
    }
    /// The middle button goes down in the page and up in another place (`away`), so nothing is pressed and no link opens.
    /// After it the window passes moves on to the page also while the real mouse is somewhere else.
    func touch(_ p: CGPoint, away: CGPoint, pid: pid_t) -> Bool {
        guard let set = Self.setPlace, let w = Self.window(at: p, pid: pid), w.frame.contains(away) else { return false }
        for (t, at) in [(CGEventType.otherMouseDown, p), (.otherMouseUp, away)] {
            guard let e = CGEvent(mouseEventSource: Keyboard.source(), mouseType: t, mouseCursorPosition: at, mouseButton: .center) else { return false }
            e.setIntegerValueField(.mouseEventClickState, value: 1)
            Self.aim(e, at: at, w, set)
            e.postToPid(pid); usleep(20_000)
        }
        return true
    }
    /// Moves the board in any direction.
    func pan(_ p: CGPoint, dx: Double, dy: Double, pid: pid_t) -> Bool {
        guard let set = Self.setPlace, let w = Self.window(at: p, pid: pid) else { return false }
        let n = max(1, min(12, Int(max(abs(dx), abs(dy)) / 60))); var sx = 0.0, sy = 0.0
        for k in 1...n {
            let x = (dx * Double(k) / Double(n)).rounded() - sx, y = (dy * Double(k) / Double(n)).rounded() - sy
            sx += x; sy += y
            guard let e = CGEvent(scrollWheelEvent2Source: Keyboard.source(), units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x), wheel3: 0) else { return false }
            Self.aim(e, at: p, w, set)
            e.postToPid(pid); usleep(9_000)
        }
        return true
    }

    public enum Dragged: Equatable, Sendable { case done, stopped, busy, failed }

    /// Drags from one place to another. The system moves the dragged thing after the real pointer, so here the mouse is always borrowed
    /// (for about a second) and returned. While the user moves the mouse, wait.
    /// `ok`: whether it may still go on; if not, the thing is taken back and dropped where it was.
    public func drag(from a: CGPoint, to b: CGPoint, ok: () -> Bool) async -> Dragged {
        guard let old = await Self.still() else { return Task.isCancelled ? .stopped : .busy }
        defer { NotificationCenter.default.post(name: Self.used, object: "click") }
        let src = Keyboard.source()
        func send(_ t: CGEventType, _ p: CGPoint) -> Bool {
            guard let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left) else { return false }
            e.setIntegerValueField(.eventSourceUserData, value: AXScreen.eventMark)
            e.setIntegerValueField(.mouseEventClickState, value: t == .mouseMoved ? 0 : 1)
            e.post(tap: .cghidEventTap)
            return true
        }
        // A cancelled task does not wait when sleeping, so the waiting here is plain: the button never stays pressed.
        func pause(_ ms: UInt32) { usleep(ms * 1000) }
        guard send(.mouseMoved, a) else { return .failed }
        pause(60)
        guard send(.leftMouseDown, a) else { return .failed }
        pause(140)
        let n = max(14, min(45, Int(hypot(b.x - a.x, b.y - a.y) / 14)))
        var at = a, whole = true
        for i in 1...n {
            guard !Task.isCancelled, ok() else { whole = false; break }
            let t = Double(i) / Double(n), k = t * t * (3 - 2 * t)
            at = CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
            _ = send(.leftMouseDragged, at)
            pause(13)
        }
        if whole {
            // The place where it is dropped needs time to notice that something is over it.
            for d in [1.0, 0] { _ = send(.leftMouseDragged, CGPoint(x: b.x + d, y: b.y)); pause(70) }
            whole = !Task.isCancelled && ok()
        }
        if !whole {
            _ = Keyboard.press(KeyChord("escape")!)
            for i in 1...6 { let t = Double(i) / 6; _ = send(.leftMouseDragged, CGPoint(x: at.x + (a.x - at.x) * t, y: at.y + (a.y - at.y) * t)); pause(10) }
        }
        let end = whole ? b : a
        _ = send(.leftMouseUp, end)
        pause(60)
        var home = 0
        for i in 0..<28 where home < 12 {
            guard let now = Self.mouse else { break }
            if hypot(now.x - old.x, now.y - old.y) < 2 { home += 1 } else if hypot(now.x - end.x, now.y - end.y) < 3 {
                CGWarpMouseCursorPosition(old)
                CGAssociateMouseAndMouseCursorPosition(1)
                home = 0
            // After dragging the system still moves the pointer for a moment. If it is somewhere else even later, the user is moving it.
            } else if i > 4 { break }
            pause(25)
        }
        return whole ? .done : .stopped
    }

    /// Waits until the mouse stands still and no button is pressed. nil: it has been in use for 4 s.
    private static func still() async -> CGPoint? {
        var last = mouse, calm = 0
        for _ in 0..<80 {
            if Task.isCancelled { return nil }
            try? await Task.sleep(for: .milliseconds(50))
            let now = mouse, down = CGEventSource.buttonState(.combinedSessionState, button: .left) || CGEventSource.buttonState(.combinedSessionState, button: .right)
            calm = now == last && !down ? calm + 1 : 0
            last = now
            if calm >= 5 { return now }
        }
        return nil
    }

    public func scroll(_ p: CGPoint, by total: Double, steps: Int, pid: pid_t, signature: String) -> Bool {
        defer { NotificationCenter.default.post(name: Self.used, object: "scroll") }
        let src = Keyboard.source()
        let again = lock.withLock { let f = failed(roll, pid, nil, signature); roll = f ? nil : Last(pid: pid, at: p, signature: signature, when: Date()); return f }
        let w = again ? nil : Self.window(at: p, pid: pid), set = Self.setPlace
        func go() -> Bool {
            // A short distance is divided into fewer parts and rounded so that the sum stays exact.
            let steps = max(1, min(steps, Int(abs(total) / 4))); var sent = 0.0
            for k in 1...steps {
                let part = (total * Double(k) / Double(steps)).rounded() - sent
                sent += part
                guard let e = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 1, wheel1: Int32(part), wheel2: 0, wheel3: 0) else { return false }
                if let w, let set { Self.aim(e, at: p, w, set); e.postToPid(pid) } else {
                    e.location = p
                    e.setIntegerValueField(.eventSourceUserData, value: AXScreen.eventMark)
                    e.post(tap: .cghidEventTap)
                }
                usleep(12_000)
            }
            return true
        }
        return w != nil && set != nil ? go() : borrow(p, go)
    }

    /// The real mouse goes there for a moment and comes back. It is returned only when the system has carried out the click: otherwise it would stay there.
    private func borrow(_ p: CGPoint, _ act: () -> Bool) -> Bool {
        let old = Self.mouse
        let ok = act()
        guard let old, hypot(old.x - p.x, old.y - p.y) > 2 else { return ok }
        for _ in 0..<8 {
            usleep(25_000)
            // If the user moved the mouse in the meantime, it is left alone.
            guard let now = Self.mouse, hypot(now.x - p.x, now.y - p.y) < 3 else { break }
            CGWarpMouseCursorPosition(old)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        return ok
    }
}
