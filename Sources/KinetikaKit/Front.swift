import AppKit
import KinetikaCore

/// Kinetika's own window (the settings) in front must not disturb the work: it makes room for the window below it.
@MainActor public enum Front {
    public static var isOwn: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() }

    /// An ordinary window of Kinetika, not the bubble or the drawings.
    static var window: NSWindow? { NSApp?.windows.first { $0.isVisible && $0.styleMask.contains(.titled) && $0.canBecomeMain } }

    /// The app whose window is now the highest below Kinetika's window. If there is none, Finder.
    static func beneath() -> NSRunningApplication? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list {
            guard w[kCGWindowLayer as String] as? Int == 0, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let b = (w[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }), b.width > 60, b.height > 60,
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular, !app.isTerminated else { continue }
            return app
        }
        return NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
    }

    /// Whether the user has just changed something in Kinetika's window: then the keyboard is not taken from it.
    private static var inUse: Bool {
        guard NSApp?.keyWindow?.styleMask.contains(.titled) == true else { return false }
        return [CGEventType.keyDown, .leftMouseDown].contains { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < 1.5 }
    }

    /// Brings the app the user worked with back to the front. false: it failed, or the user is still typing in Kinetika's window.
    @discardableResult public static func giveBack(patient: Bool = true) async -> Bool {
        guard isOwn else { return true }
        if patient {
            let t = Date()
            while inUse, isOwn { if Task.isCancelled || Date().timeIntervalSince(t) > 30 { return false }; try? await Task.sleep(for: .milliseconds(150)) }
        }
        guard isOwn, !Task.isCancelled, let app = beneath() else { return !isOwn }
        NSApp?.yieldActivation(to: app)
        app.activate()
        for _ in 0..<12 { if !isOwn { return true }; try? await Task.sleep(for: .milliseconds(50)) }
        // The system sometimes ignores such a request: then ask as if opening the app.
        if let url = app.bundleURL {
            let c = NSWorkspace.OpenConfiguration()
            c.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: c)
            for _ in 0..<20 { if !isOwn { return true }; try? await Task.sleep(for: .milliseconds(50)) }
        }
        return !isOwn
    }

    /// "Close the window" when Kinetika's own window is in front.
    static func close() -> Bool {
        guard isOwn, let w = window else { return false }
        w.performClose(nil)
        return true
    }
}
