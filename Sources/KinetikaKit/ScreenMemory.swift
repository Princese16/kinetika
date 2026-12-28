import AppKit
import Carbon.HIToolbox
import KinetikaCore

/// If the user has allowed it: while Kinetika is on, quietly reads the text of the front window and keeps it for 10 minutes. Only in memory.
public actor ScreenMemory {
    public static let shared = ScreenMemory()
    private var past = ScreenPast(), loop: Task<Void, Never>?
    /// Until when nothing is read: during that time the job itself reads the screen.
    private var quiet = Date.distantPast
    private var mark = "", last = Date.distantPast, took = 0.0, settled = false
    public init() {}

    public var isOn: Bool { loop != nil }
    public func start(_ catalog: AppCatalog) {
        guard loop == nil else { return }
        let screen = AXScreen(catalog: catalog)
        loop = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let rest = await self.step(screen)
                try? await Task.sleep(for: .seconds(rest))
            }
        }
    }
    public func stop() { loop?.cancel(); loop = nil; forget() }
    public func forget() { past = ScreenPast(); mark = ""; settled = false }

    /// What the job itself has read: the same need not be read twice.
    public func see(_ s: ScreenState) {
        guard loop != nil, !s.elements.isEmpty else { return }
        past.see(s, at: Date().timeIntervalSince1970)
        quiet = Date().addingTimeInterval(3)
    }
    public func find(_ q: String) -> String? { loop == nil ? nil : past.find(q, now: Date().timeIntervalSince1970) }

    /// How many seconds ago something was last pressed, scrolled or typed.
    private static func idle() -> Double {
        [CGEventType.leftMouseDown, .leftMouseUp, .scrollWheel, .keyDown].map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    /// One look; returns after how many seconds to look again.
    private func step(_ screen: AXScreen) async -> Double {
        // What is older than 10 minutes goes, also when nothing new is being read.
        past.prune(Date().timeIntervalSince1970)
        guard Date() > quiet, !IsSecureEventInputEnabled(), let app = NSWorkspace.shared.frontmostApplication, !Risk.isForbidden(bundleID: app.bundleIdentifier ?? "") else { return 0.7 }
        let since = Date().timeIntervalSince(last), idle = Self.idle(), pid = app.processIdentifier
        let now = "\(pid) " + (AXScreen.window(pid).flatMap { AX.string($0, kAXTitleAttribute) } ?? "")
        // Nothing was touched and the window is the same: read rarely. A long page is always read less often.
        let calm = now == mark && settled && idle > since
        guard since >= (calm ? max(idle > 60 ? 10 : 3, took * 40) : now == mark ? took * 12 : 0) else { return 0.7 }
        let began = Date()
        last = began
        guard let s = await screen.peek() else { mark = now; settled = true; return 0.7 }
        took = Date().timeIntervalSince(began)
        // While it was reading, the memory may have been switched off.
        guard loop != nil, !Task.isCancelled else { return 1 }
        settled = past.see(s, at: began.timeIntervalSince1970) == 0
        mark = now
        return max(0.7, took * 12)
    }
}
