import AppKit
import KinetikaCore

/// Listens to what the front app itself reports: a window or a menu opened, a choice changed.
/// The content of the reports is not read: only when one came and of what kind.
final class AppNews: @unchecked Sendable {
    /// One for the whole program: a report must never reach a listener that is already gone.
    static let shared = AppNews()
    private init() {}
    private let lock = NSLock()
    private var solid = false, last: Date?, pid: pid_t = 0
    private var observer: AXObserver?

    private static let strong = [kAXWindowCreatedNotification, kAXMainWindowChangedNotification, kAXFocusedWindowChangedNotification, kAXSheetCreatedNotification,
                                 kAXMenuOpenedNotification, kAXMenuClosedNotification, kAXTitleChangedNotification, kAXSelectedChildrenChangedNotification, kAXSelectedRowsChangedNotification,
                                 kAXRowCountChangedNotification, "AXLoadComplete"]
    private static let weak = [kAXFocusedUIElementChangedNotification, kAXValueChangedNotification, kAXLayoutChangedNotification]

    /// Before an action: counting starts here.
    func mark() {
        lock.withLock { solid = false; last = nil }
        let now = Front.working()?.processIdentifier ?? 0
        guard now != 0, now != getpid(), now != lock.withLock({ pid }) else { return }
        rest()
        var o: AXObserver?
        guard AXObserverCreate(now, { _, _, name, me in
            guard let me else { return }
            Unmanaged<AppNews>.fromOpaque(me).takeUnretainedValue().came(name as String)
        }, &o) == .success, let o else { return }
        let app = AXUIElementCreateApplication(now), me = Unmanaged.passUnretained(self).toOpaque()
        // An app that hangs does not stop us.
        AXUIElementSetMessagingTimeout(app, 0.15)
        for n in Self.strong + Self.weak where AXObserverAddNotification(o, app, n as CFString, me) == .cannotComplete { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
        lock.withLock { observer = o; pid = now }
    }

    private func came(_ n: String) { lock.withLock { last = Date(); if Self.strong.contains(n) { solid = true } } }

    var news: Calm.News { lock.withLock { Calm.News(solid: solid, ago: last.map { Date().timeIntervalSince($0) } ?? .infinity) } }

    func rest() {
        let o = lock.withLock { defer { observer = nil; pid = 0 }; return observer }
        if let o { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes) }
    }
}
