import AppKit
import Carbon.HIToolbox
import KinetikaCore

/// Types into the selected field during dictation. Words heard more accurately later are corrected, but only its own.
public actor LiveWriter {
    private nonisolated(unsafe) let focus: AXUIElement
    private let pid: pid_t
    private var typed = "", want = "", last = 0, final = false
    private var working: Task<Void, Never>?
    private var broken = false
    public nonisolated let place: CGPoint?

    /// nil: it may not type here or no field is selected.
    public init?() {
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier, !Risk.isForbidden(bundleID: id), !Risk.isCareful(bundleID: id), !IsSecureEventInputEnabled() else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let f = AX.element(root, kAXFocusedUIElementAttribute), let n = Node(f), !n.secure, !Risk.looksSecret([n.title, n.desc, n.placeholder].joined(separator: " ")),
              n.kind == .field || ["AXTextArea", "AXTextField"].contains(n.role) else { return nil }
        // In a table the letters would overwrite a cell: the main part writes there.
        if ["excel", "numbers", "libreoffice"].contains(where: id.lowercased().contains) { return nil }
        if let w = AX.element(root, kAXFocusedWindowAttribute), let t = AX.string(w, kAXTitleAttribute), Text.fold(t).contains("xlsx") || Text.fold(t).contains("excel") { return nil }
        focus = f; pid = app.processIdentifier
        place = AX.frame(f).map { CGPoint(x: $0.minX + min(40, $0.width / 2), y: $0.minY + min(18, $0.height / 2)) }
    }

    public var text: String { typed }
    public var alive: Bool { !broken }

    /// What the field should have now. Returns at once, the typing goes on in parallel.
    /// `n`: a sequence number; an older text that is late does not replace a newer one.
    public func update(_ s: String, _ n: Int, final f: Bool = false) {
        guard n >= last else { return }
        last = n; want = s; final = f
        guard working == nil, !broken else { return }
        working = Task { await self.work() }
    }

    /// Types the final text and checks it.
    public func finish(_ s: String, _ n: Int) async -> Bool {
        update(s, n, final: true)
        while let w = working { await w.value }
        return !broken && typed == s
    }

    public func cancel() { broken = true; working?.cancel() }

    private nonisolated func here() -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, !IsSecureEventInputEnabled() else { return false }
        guard let now = AX.element(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute) else { return false }
        return CFEqual(now, focus)
    }

    private func work() async {
        defer { working = nil }
        while !broken, !Task.isCancelled {
            let goal = final ? want : Dictation.calm(typed, want)
            guard goal != typed else { return }
            guard here() else { broken = true; return }
            var e = Dictation.edit(typed, goal)
            if e.erase > 0 {
                // The app may have corrected the text in its own way: then it is not erased, so as not to spoil what is not ours.
                if let v = AX.string(focus, kAXValueAttribute), !Self.plain(v).contains(Self.plain(String(typed.suffix(e.erase + 6)))) {
                    try? await Task.sleep(for: .milliseconds(120))
                    if let v = AX.string(focus, kAXValueAttribute), !Self.plain(v).contains(Self.plain(String(typed.suffix(e.erase + 6)))) {
                        let more = goal.count > typed.count ? String(Array(goal)[typed.count...]) : ""
                        e = (0, more)
                    }
                }
                if e.erase > 0 { guard await Keyboard.erase(e.erase, ok: here) else { broken = true; return } }
            }
            if !e.add.isEmpty { guard await Keyboard.flow(e.add, line: .space, ok: { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && !IsSecureEventInputEnabled() }) else { broken = true; return } }
            typed = goal
        }
    }

    private static func plain(_ s: String) -> String { String(s.filter { !$0.isWhitespace && $0 != "\u{200B}" && $0 != "\u{FEFF}" }) }
}
