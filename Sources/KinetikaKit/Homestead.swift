import AppKit
import ApplicationServices
import KinetikaCore

/// The window a text was written for. It only reads, presses nothing and sends nothing anywhere.
public struct Home: @unchecked Sendable {
    let window: AXUIElement?
    public let at: Spotted

    /// What is in front now. nil: Kinetika itself or a system window, so the user has not gone anywhere.
    public static func now() async -> Home? {
        guard let a = NSWorkspace.shared.frontmostApplication, a.processIdentifier != getpid(), a.activationPolicy == .regular else { return nil }
        let pid = a.processIdentifier, id = a.bundleIdentifier ?? ""
        return await Task.detached(priority: .utility) {
            // A dialog or a small window that has come up is not another window yet.
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, 0.5)
            var w = AX.element(root, kAXFocusedWindowAttribute)
            if let f = w, AX.string(f, kAXSubroleAttribute) != kAXStandardWindowSubrole { w = AX.element(root, kAXMainWindowAttribute) ?? w }
            guard let w else { return Home(window: nil, at: Spotted(app: pid, title: "")) }
            if AX.string(w, kAXSubroleAttribute) != kAXStandardWindowSubrole, AX.string(w, kAXRoleAttribute) == kAXWindowRole, id != "com.apple.finder" { return nil }
            // The test window has a page of its own.
            let browser = AXScreen.isWebApp(id) || id == SelfTest.bundleID
            return Home(window: w, at: Spotted(app: pid, title: AX.string(w, kAXTitleAttribute) ?? "", url: browser ? AXScreen.address(of: w) : "", pages: browser || id == "com.apple.finder"))
        }.value
    }

    public func left(for n: Home) -> Bool {
        let same = switch (window, n.window) { case (nil, nil): true; case (let a?, let b?): CFEqual(a, b); default: false }
        return at.left(for: n.at, sameWindow: same)
    }
}
