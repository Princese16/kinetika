import AppKit
import ApplicationServices
import KinetikaCore
import ScreenCaptureKit
import Vision

/// One drawing over the screen. Places are counted from the top of the main screen.
public struct Drawing: Identifiable, Sendable {
    public let id = UUID()
    public var shape: Mark.Shape
    public var rects: [CGRect]
    public var anchor: Anchor
    public var tint: Tint? = nil
    public var note: String? = nil
    /// A sketch or a drawing. `rects` empty: it needs a separate card.
    public var sketch: Sketch? = nil
    /// The edges of the window next to which it is drawn.
    public var window: CGRect { anchor.frame }

    static func paper(_ s: Sketch) -> Drawing { Drawing(shape: .highlight, rects: [], anchor: Anchor(pid: getpid(), window: AXUIElementCreateApplication(getpid())), sketch: s) }
}

/// What the drawing is attached to: so that it moves with the text and disappears when the text is gone.
public final class Anchor: @unchecked Sendable {
    public enum Status: Equatable, Sendable { case at([CGRect]), hidden, gone }
    struct Piece { var element: AXUIElement; var range: NSRange; var text: String; var clip: AXUIElement? }

    let pid: pid_t
    let window: AXUIElement
    let title: String
    let frame: CGRect
    /// Words, a whole element or only a place on the screen.
    let pieces: [Piece]
    let element: AXUIElement?
    let clip: AXUIElement?
    let fixed: [CGRect]

    init(pid: pid_t, window: AXUIElement, pieces: [Piece] = [], element: AXUIElement? = nil, fixed: [CGRect] = []) {
        self.pid = pid; self.window = window; self.pieces = pieces; self.element = element; self.fixed = fixed
        title = Self.name(window); frame = AX.frame(window) ?? .zero
        clip = element.flatMap(Self.scroller)
    }

    /// The place is known only from the picture: after scrolling or changing the page the drawing is no longer right.
    public var isLoose: Bool { pieces.isEmpty && element == nil }

    /// Numbers in the window (unread letters) change by themselves, so they are not compared.
    static func name(_ w: AXUIElement) -> String { (AX.string(w, kAXTitleAttribute) ?? "").filter { !$0.isNumber && $0 != "(" && $0 != ")" } }

    static func scroller(_ e: AXUIElement) -> AXUIElement? {
        var at = e
        for _ in 0..<40 {
            guard let up = AX.element(at, kAXParentAttribute) else { return nil }
            if AX.string(up, kAXRoleAttribute) == kAXScrollAreaRole { return up }
            at = up
        }
        return nil
    }

    public func check() -> Status {
        #if DEBUG
        if pid == getpid() { return .at(fixed) }
        #endif
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated, let f = AX.frame(window) else { return .gone }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, let w = AXScreen.window(pid), CFEqual(w, window), Self.name(window) == title else { return .hidden }
        if isLoose { return f == frame ? .at(fixed) : .gone }
        var rects: [CGRect] = []
        if let element {
            guard let r = AX.frame(element) else { return .gone }
            rects = [r]
            if let clip, let c = AX.frame(clip) { rects = rects.filter { c.intersects($0) } }
        } else {
            for p in pieces {
                guard let v = AX.string(p.element, kAXValueAttribute) ?? AX.string(p.element, kAXTitleAttribute) else { return .gone }
                var range = p.range
                if range.location + range.length > (v as NSString).length || (v as NSString).substring(with: range) != p.text {
                    // The text before the word changed: it only moved. If the word itself is gone, the drawing is not needed.
                    range = (v as NSString).range(of: p.text)
                    if range.location == NSNotFound { return .gone }
                }
                guard let r = AX.bounds(p.element, range), r.width > 0 else { return .gone }
                if let c = p.clip.flatMap(AX.frame), !c.insetBy(dx: -1, dy: -1).contains(CGPoint(x: r.midX, y: r.midY)) { continue }
                rects.append(r)
            }
            rects = Lines.join(rects)
        }
        rects = rects.filter { f.intersects($0) }
        return rects.isEmpty ? .hidden : .at(rects)
    }
}

extension AXScreen {
    /// Finds where to draw: text in the app, then an element, then text in the picture, then a place in the picture.
    func locate(_ m: Mark) async -> Drawing? {
        var d = await found(m)
        d?.tint = m.tint; d?.note = m.note
        return d
    }

    private func found(_ m: Mark) async -> Drawing? {
        guard let r = current, let w = Self.window(r.pid) else { return nil }
        if let text = m.text {
            let key = "\(m.id ?? 0)|" + Text.fold(text)
            let skip = marked[key, default: 0]
            marked[key] = skip + 1
            if let a = words(text, id: m.id, r, w, skip: skip) ?? (m.id == nil ? nil : words(text, id: nil, r, w, skip: skip)), let d = await settled(m.shape, a) { return d }
        }
        if let id = m.id, let ref = r.refs[id], m.text == nil || Text.words(m.text!) == Text.words(ref.name) {
            if let d = await settled(m.shape, Anchor(pid: r.pid, window: w, element: ref.element)) { return d }
        }
        // A button or a link with the same name.
        if let text = m.text {
            let same = r.refs.values.filter { $0.kind.clickable && Text.words($0.name) == Text.words(text) }
            if same.count == 1, let d = await settled(m.shape, Anchor(pid: r.pid, window: w, element: same[0].element)) { return d }
        }
        if let text = m.text, let rects = await read(text, r) { return Drawing(shape: m.shape, rects: rects, anchor: Anchor(pid: r.pid, window: w, fixed: rects)) }
        if let q = m.box.flatMap(place) {
            return Drawing(shape: m.shape, rects: [q], anchor: Anchor(pid: r.pid, window: w, fixed: [q]))
        }
        return nil
    }

    /// A sketch right on the screen if the place is known; otherwise on a card.
    func sketch(_ s: Sketch, at: [Int]?) -> Drawing {
        guard let r = current, let w = Self.window(r.pid), let q = at.flatMap(place), q.width > 40, q.height > 40 else { return .paper(s) }
        return Drawing(shape: .highlight, rects: [q], anchor: Anchor(pid: r.pid, window: w, fixed: [q]), sketch: s)
    }

    /// If the place is beyond the edge of the window, scroll to it first.
    private func settled(_ shape: Mark.Shape, _ a: Anchor) async -> Drawing? {
        if case .at(let rects) = a.check() { return Drawing(shape: shape, rects: rects, anchor: a) }
        guard let e = a.pieces.first?.element ?? a.element, AXUIElementPerformAction(e, "AXScrollToVisible" as CFString) == .success else { return nil }
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(80))
            if case .at(let rects) = a.check() { return Drawing(shape: shape, rects: rects, anchor: a) }
        }
        return nil
    }

    func words(_ text: String, id: Int?, _ r: Reading, _ w: AXUIElement, skip: Int) -> Anchor? {
        let refs = (id.map { [$0] } ?? r.refs.keys.sorted()).compactMap { r.refs[$0] }.filter { $0.kind == .text || $0.kind == .field }
        // The value is read again and uncensored: spaces and lines must match the real places.
        let live = refs.compactMap { ref -> (AXUIElement, String)? in
            guard AX.string(ref.element, kAXSubroleAttribute) != kAXSecureTextFieldSubrole else { return nil }
            return (AX.string(ref.element, kAXValueAttribute) ?? AX.string(ref.element, kAXTitleAttribute)).map { (ref.element, $0) }
        }
        let hits = WordFinder.find(text, in: live.map(\.1), skip: skip)
        guard !hits.isEmpty else { return nil }
        var clips: [Int: AXUIElement?] = [:]
        let pieces = hits.map { h -> Anchor.Piece in
            if clips[h.piece] == nil { clips[h.piece] = .some(Anchor.scroller(live[h.piece].0)) }
            return Anchor.Piece(element: live[h.piece].0, range: h.range, text: (live[h.piece].1 as NSString).substring(with: h.range), clip: clips[h.piece] ?? nil)
        }
        guard AX.bounds(pieces[0].element, pieces[0].range).map({ $0.width > 0 }) == true else { return nil }
        return Anchor(pid: r.pid, window: w, pieces: pieces)
    }

    /// The place of the text in the picture of the active window. Read on this Mac.
    func read(_ text: String, _ r: Reading) async -> [CGRect]? {
        guard let (image, frame) = await windowImage(r) else { return nil }
        let q = VNRecognizeTextRequest()
        q.recognitionLevel = .accurate
        q.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([q])
        let lines = (q.results ?? []).compactMap { $0.topCandidates(1).first }
        let hits = WordFinder.find(text, in: lines.map(\.string), loose: true)
        let rects = hits.compactMap { h -> CGRect? in
            let t = lines[h.piece]
            guard let range = Range(h.range, in: t.string), let b = try? t.boundingBox(for: range)?.boundingBox else { return nil }
            return CGRect(x: frame.minX + b.minX * frame.width, y: frame.minY + (1 - b.maxY) * frame.height, width: b.width * frame.width, height: b.height * frame.height)
        }
        return rects.isEmpty ? nil : Lines.join(rects)
    }

    // MARK: Pictures

    func windowImage(_ r: Reading) async -> (CGImage, CGRect)? {
        guard Self.canSee, !Risk.isForbidden(bundleID: r.state.bundleID), r.window.isReal, r.window.width > 40,
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return nil }
        func far(_ w: SCWindow) -> CGFloat { abs(w.frame.minX - r.window.minX) + abs(w.frame.minY - r.window.minY) + abs(w.frame.width - r.window.width) + abs(w.frame.height - r.window.height) }
        guard let w = content.windows.filter({ $0.owningApplication?.processID == r.pid }).min(by: { far($0) < far($1) }), far(w) < 40 else { return nil }
        let c = SCStreamConfiguration()
        c.width = Int(w.frame.width * 2); c.height = Int(w.frame.height * 2); c.showsCursor = false
        return (try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c)).map { ($0, w.frame) }
    }

    /// A picture of the whole screen that has the active window, for the model. It is not saved anywhere.
    public func picture(window: Bool) async -> Data? {
        // The window of an app that does not show its buttons was already photographed while reading.
        if window, let b = blind { shot = b.frame; return NSBitmapImageRep(cgImage: b.image).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) }
        guard Self.canSee, let r = current, !Risk.isForbidden(bundleID: r.state.bundleID), NSWorkspace.shared.frontmostApplication?.processIdentifier == r.pid,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return nil }
        let at = r.window.isReal && r.window.width > 1 ? CGPoint(x: r.window.midX, y: r.window.midY) : .zero
        guard let d = content.displays.first(where: { $0.frame.contains(at) }) ?? content.displays.first else { return nil }
        // Password apps and Kinetika itself are left out of the picture.
        let hide = content.applications.filter { $0.processID == getpid() || Risk.isForbidden(bundleID: $0.bundleIdentifier) }
        let c = SCStreamConfiguration()
        let k = min(2, 1568 / max(d.frame.width, d.frame.height))
        c.width = Int(d.frame.width * k); c.height = Int(d.frame.height * k)
        // The model must see the user's mouse too.
        c.showsCursor = true
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, excludingApplications: hide, exceptingWindows: []), configuration: c) else { return nil }
        shot = d.frame
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }

    /// For the self-check: only the test window and Kinetika's drawings over it, nothing else.
    func proof(_ rect: CGRect, pid: pid_t) async -> CGImage? {
        guard Self.canSee, let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return nil }
        guard let d = content.displays.first(where: { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }) else { return nil }
        let ws = content.windows.filter { ($0.owningApplication?.processID == pid && $0.frame.intersects(rect)) || ($0.owningApplication?.processID == getpid() && $0.title == Self.inkTitle) }
        let c = SCStreamConfiguration()
        c.sourceRect = rect.offsetBy(dx: -d.frame.minX, dy: -d.frame.minY)
        c.width = Int(rect.width * 2); c.height = Int(rect.height * 2); c.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, including: ws), configuration: c)
    }

    public static let inkTitle = "Kinetika drawing"
}

extension AX {
    static func bounds(_ e: AXUIElement, _ r: NSRange) -> CGRect? {
        var c = CFRange(location: r.location, length: r.length), out: AnyObject?, rect = CGRect.zero
        guard let p = AXValueCreate(.cfRange, &c), AXUIElementCopyParameterizedAttributeValue(e, kAXBoundsForRangeParameterizedAttribute as CFString, p, &out) == .success,
              let out, CFGetTypeID(out) == AXValueGetTypeID(), AXValueGetValue(out as! AXValue, .cgRect, &rect) else { return nil }
        return rect
    }
}

#if DEBUG
extension Drawing {
    /// Only for checking the look: attached to nothing.
    public static func demo(_ s: Mark.Shape, _ r: CGRect, _ tint: Tint? = nil, _ note: String? = nil, sketch: Sketch? = nil) -> Drawing { Drawing(shape: s, rects: [r], anchor: Anchor(pid: getpid(), window: AXUIElementCreateApplication(getpid()), fixed: [r]), tint: tint, note: note, sketch: sketch) }
    public static func demo(paper s: Sketch) -> Drawing { .paper(s) }
}
#endif

extension AXScreen {
    /// For development: why the text is found or not.
    public func explain(_ text: String) async -> String {
        guard let s = try? await snapshot(), let r = current, let w = Self.window(r.pid) else { return "no window" }
        let live = r.refs.values.filter { $0.kind == .text || $0.kind == .field }.map { (AX.string($0.element, kAXValueAttribute) ?? "nil", $0) }
        let hits = WordFinder.find(text, in: live.map(\.0))
        guard let h = hits.first else { return "\(s.appName): the words are not among \(live.count) texts: \(live.map { String($0.0.prefix(60)) })" }
        let e = live[h.piece].1.element, clip = Anchor.scroller(e)
        let a = words(text, id: nil, r, w, skip: 0)
        return "\(s.appName) range \(h.range) place \(String(describing: AX.bounds(e, h.range))) window \(String(describing: AX.frame(w))) scroll area \(String(describing: clip.flatMap(AX.frame))) → \(a.map { "\($0.check())" } ?? "nil")"
    }
}
