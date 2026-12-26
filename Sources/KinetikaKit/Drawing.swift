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
    /// The edges of a thing, 0…1 in parts of the first rectangle: they move together with it.
    public var edge: [[CGPoint]] = []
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
    /// The place was found in the picture but belongs to this element: the drawing moves together with it.
    let glue: (element: AXUIElement, frame: CGRect, clip: AXUIElement?)?

    /// The wallpaper: it does not move or change, it can only be covered.
    var desk = false

    init(pid: pid_t, window: AXUIElement, pieces: [Piece] = [], element: AXUIElement? = nil, fixed: [CGRect] = [], glue: AXUIElement? = nil) {
        self.pid = pid; self.window = window; self.pieces = pieces; self.element = element; self.fixed = fixed
        self.glue = glue.flatMap { g in AX.frame(g).map { (g, $0, Self.scroller(g)) } }
        title = Self.name(window); frame = AX.frame(window) ?? .zero
        clip = element.flatMap(Self.scroller)
    }

    /// The place is known only from the picture: after scrolling or changing the page the drawing is no longer right.
    public var isLoose: Bool { !desk && pieces.isEmpty && element == nil && glue == nil }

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

    /// Whether something else is really seen at that place. When in doubt: no.
    static func covered(_ e: AXUIElement, _ r: CGRect, _ pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        func parents(_ e: AXUIElement) -> [AXUIElement] {
            var out = [e]
            while out.count < 60, let up = AX.element(out[out.count - 1], kAXParentAttribute) { out.append(up) }
            return out
        }
        var own: [AXUIElement]?
        func other(_ p: CGPoint) -> Bool {
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &hit) == .success, let h = hit, !CFEqual(h, e), let f = AX.frame(h), f.contains(p) else { return false }
            if own == nil { own = parents(e) }
            guard !own!.contains(where: { CFEqual($0, h) }) else { return false }
            let its = parents(h)
            // A part of the element itself, such as a link in a long paragraph.
            if its.contains(where: { CFEqual($0, e) }) { return false }
            // The same button or the same message: they share a parent right above.
            return !its.contains { x in own!.prefix(3).contains { CFEqual($0, x) } && (AX.frame(x)?.height ?? .infinity) < max(60, r.height * 3) }
        }
        return other(CGPoint(x: r.midX, y: r.midY)) && other(CGPoint(x: r.minX + r.width * 0.2, y: r.midY))
    }

    public func check() -> Status {
        #if DEBUG
        if pid == getpid() { return .at(fixed) }
        #endif
        if desk { return Front.desk(fixed.first ?? .zero) ? .at(fixed) : .hidden }
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated, let f = AX.frame(window) else { return .gone }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, let w = AXScreen.window(pid), CFEqual(w, window), Self.name(window) == title else { return .hidden }
        if isLoose { return f == frame ? .at(fixed) : .gone }
        var rects: [CGRect] = []
        if let glue {
            // Another size means that the text was laid out anew and the old places are no longer right.
            guard let now = AX.frame(glue.element), abs(now.width - glue.frame.width) < 3, abs(now.height - glue.frame.height) < 3 else { return .gone }
            rects = fixed.map { $0.offsetBy(dx: now.minX - glue.frame.minX, dy: now.minY - glue.frame.minY) }
            if let c = glue.clip.flatMap(AX.frame) { rects = rects.filter { c.contains(CGPoint(x: $0.midX, y: $0.midY)) } }
        } else if let element {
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
        // Pages say where the text would be even if it is hidden behind the message field or another part of the window.
        if let e = glue?.element ?? element ?? pieces.first?.element { rects = rects.filter { !Self.covered(e, $0, pid) } }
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
            // The app does not say where its words are (Discord, for example): the message is known, and this Mac reads the words in it.
            if let d = await lined(m, text, id: m.id, r, w, skip: skip) { return d }
            if m.id != nil, let d = await lined(m, text, id: nil, r, w, skip: skip) { return d }
        }
        if let id = m.id, let ref = r.refs[id], m.text == nil || Text.words(m.text!) == Text.words(ref.name) {
            if let d = await settled(m.shape, Anchor(pid: r.pid, window: w, element: ref.element)) { return d }
        }
        // A button or a link with the same name.
        if let text = m.text {
            let same = r.refs.values.filter { $0.kind.clickable && Text.words($0.name) == Text.words(text) }
            if same.count == 1, let d = await settled(m.shape, Anchor(pid: r.pid, window: w, element: same[0].element)) { return d }
        }
        if let text = m.text, let rects = await read(text, r) { return Drawing(shape: m.shape, rects: rects, anchor: Anchor(pid: r.pid, window: w, fixed: rects, glue: owner(rects, r))) }
        if let q = m.box.flatMap(place) {
            // The place of words taken from a picture of the whole screen is too rough, above all in a small window: the model has to give the words themselves.
            if m.shape != .circle, m.shape != .arrow, !r.state.opaque, r.refs.values.filter({ $0.kind == .text }).count > 4, !Self.isPicture(at: CGPoint(x: q.midX, y: q.midY), r.pid) { return nil }
            return Drawing(shape: m.shape, rects: [q], anchor: Anchor(pid: r.pid, window: w, fixed: [q], glue: owner([q], r)))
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
        let live = texts(id, r)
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

    /// The message or paragraph is known from the app, and this Mac reads the exact place of the words in it from a small piece of the picture.
    /// `force`: for the self-check, as if the app gave no word positions.
    func lined(_ m: Mark, _ text: String, id: Int?, _ r: Reading, _ w: AXUIElement, skip: Int, force: Bool = false) async -> Drawing? {
        let live = texts(id, r), hits = WordFinder.find(text, in: live.map(\.1), skip: skip)
        guard let first = hits.first, force || (AX.bounds(live[first.piece].0, first.range)?.width ?? 0) <= 0 else { return nil }
        let e = live[first.piece].0, all = Set(hits.map(\.piece)).sorted().map { live[$0].0 }
        // First scroll to the message itself if it is beyond the edge or covered by something.
        guard await settled(m.shape, Anchor(pid: r.pid, window: w, element: e)) != nil else { return nil }
        let area = all.compactMap(AX.frame).reduce(CGRect.null) { $0.union($1) }
        guard !area.isNull, area.width > 1, area.height > 1 else { return nil }
        // Which of the same words in the same message it is.
        var nth = 0
        while nth < 20, let h = WordFinder.find(text, in: [live[first.piece].1], skip: nth).first, h.range.location < first.range.location { nth += 1 }
        var rects = await read(text, r, in: area, skip: nth) ?? []
        if rects.isEmpty {
            // It could not be read: in a single line the place is calculated, a longer message is marked whole.
            guard let f = AX.frame(e), all.count == 1 else { return nil }
            let s = live[first.piece].1 as NSString, font: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14)]
            let whole = s.size(withAttributes: font).width, last = hits[hits.count - 1].range
            if f.height < 30, whole > 0 {
                let a = s.substring(to: first.range.location).size(withAttributes: font).width, b = s.substring(to: last.location + last.length).size(withAttributes: font).width
                rects = [CGRect(x: f.minX + f.width * a / whole, y: f.minY, width: f.width * (b - a) / whole, height: f.height)]
            } else { rects = [f] }
        }
        let a = Anchor(pid: r.pid, window: w, fixed: rects, glue: e)
        guard case .at(let now) = a.check() else { return nil }
        return Drawing(shape: m.shape, rects: now, anchor: a)
    }

    private func texts(_ id: Int?, _ r: Reading) -> [(AXUIElement, String)] {
        let refs = (id.map { [$0] } ?? r.refs.keys.sorted()).compactMap { r.refs[$0] }.filter { $0.kind == .text || $0.kind == .field }
        // The value is read again and uncensored: spaces and lines must match the real places.
        return refs.compactMap { ref -> (AXUIElement, String)? in
            guard AX.string(ref.element, kAXSubroleAttribute) != kAXSecureTextFieldSubrole else { return nil }
            return (AX.string(ref.element, kAXValueAttribute) ?? AX.string(ref.element, kAXTitleAttribute)).map { (ref.element, $0) }
        }
    }

    /// A small element that holds the place that was found: the drawing moves together with it.
    func owner(_ rects: [CGRect], _ r: Reading) -> AXUIElement? {
        guard let q = rects.first, let e = Self.element(at: CGPoint(x: q.midX, y: q.midY), r.pid), let f = AX.frame(e), f.height < r.window.height * 0.6,
              rects.allSatisfy({ f.insetBy(dx: -6, dy: -6).contains($0) }) else { return nil }
        return e
    }

    static func element(at p: CGPoint, _ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        var hit: AXUIElement?
        return AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &hit) == .success ? hit : nil
    }

    private static func isPicture(at p: CGPoint, _ pid: pid_t) -> Bool {
        guard let e = element(at: p, pid) else { return true }
        return ["AXImage", "AXCanvas"].contains(AX.string(e, kAXRoleAttribute) ?? "")
    }

    /// The place of the text in the picture of the active window, or only in `part` of it. Read on this Mac.
    func read(_ text: String, _ r: Reading, in part: CGRect? = nil, skip: Int = 0) async -> [CGRect]? {
        guard var (image, frame) = await windowImage(r) else { return nil }
        if let part {
            let k = CGFloat(image.width) / frame.width, q = part.insetBy(dx: -6, dy: -4).intersection(frame)
            guard !q.isNull, q.width > 4, q.height > 4, let cut = image.cropping(to: CGRect(x: (q.minX - frame.minX) * k, y: (q.minY - frame.minY) * k, width: q.width * k, height: q.height * k)) else { return nil }
            image = cut; frame = q
        }
        let q = VNRecognizeTextRequest()
        q.recognitionLevel = .accurate
        q.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([q])
        let lines = (q.results ?? []).compactMap { $0.topCandidates(1).first }
        let hits = WordFinder.find(text, in: lines.map(\.string), skip: skip, loose: true)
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
        // Only this window is cut out of the display. A picture of the window itself takes in its invisible extra windows too (Discord has one):
        // the picture shrinks, and every place in it is shifted.
        if let d = content.displays.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(w.frame) }) {
            c.sourceRect = w.frame.offsetBy(dx: -d.frame.minX, dy: -d.frame.minY)
            if let i = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, including: [w]), configuration: c) { return (i, w.frame) }
            c.sourceRect = .zero
        }
        c.ignoreShadowsSingleWindow = true
        c.includeChildWindows = false
        return (try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c)).map { ($0, w.frame) }
    }

    /// A picture of the whole screen that has the active window, for the model. It is not saved anywhere.
    public func picture(window: Bool) async -> Data? {
        // The window of an app that does not show its buttons was already photographed while reading.
        if window, let b = blind { shot = b.frame; return NSBitmapImageRep(cgImage: b.image).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) }
        guard Self.canSee, let r = current, !Risk.isForbidden(bundleID: r.state.bundleID), Front.working()?.processIdentifier == r.pid,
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
    public static func demo(edge: [[CGPoint]], _ r: CGRect, _ tint: Tint? = nil, _ note: String? = nil) -> Drawing { var d = demo(.outline, r, tint, note); d.edge = edge; return d }
    public static func demo(paper s: Sketch) -> Drawing { .paper(s) }
}
#endif

extension AXScreen {
    /// For the self-check: the real place of a word and the one found by reading the picture.
    func lineCheck(_ text: String) async -> (CGRect, CGRect, Double)? {
        guard (try? await snapshot()) != nil, let r = current, let w = Self.window(r.pid), case .at(let real)? = words(text, id: nil, r, w, skip: 0)?.check() else { return nil }
        let t = Date()
        guard let d = await lined(Mark(.underline, text: text), text, id: nil, r, w, skip: 0, force: true), let a = real.first, let b = d.rects.first else { return nil }
        return (a, b, Date().timeIntervalSince(t) * 1000)
    }

    /// For the self-check: whether the text counts as covered at the place of a button and at its own place.
    func coverCheck(_ text: String, over button: String) -> (Bool, Bool)? {
        guard let r = current, let w = Self.window(r.pid), let p = words(text, id: nil, r, w, skip: 0)?.pieces.first, let own = AX.bounds(p.element, p.range),
              let b = r.refs.values.first(where: { $0.kind.clickable && Text.words($0.name) == Text.words(button) }).flatMap({ AX.frame($0.element) }) else { return nil }
        return (Anchor.covered(p.element, b, r.pid), Anchor.covered(p.element, own, r.pid))
    }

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
