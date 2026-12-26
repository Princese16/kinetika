import AppKit
import KinetikaCore
import ScreenCaptureKit
import Vision

/// The edges of real things: this Mac itself tells the thing from the background, and the picture is not sent anywhere.
public enum Contour {
    /// The thing that was found: its edges in parts of the picture (0…1) and how well its place fits the given one.
    public struct Found: Sendable { public var lines: [[CGPoint]], box: CGRect, fit: Double }
    public enum Result: Sendable { case found(Found), several(Int), none }

    /// `box`: where the thing is in the picture (0…1); nil: the main one.
    public static func find(_ image: CGImage, box: CGRect?, longest: Int = 1000) -> Result {
        let q = VNGenerateForegroundInstanceMaskRequest(), h = VNImageRequestHandler(cgImage: image)
        guard (try? h.perform([q])) != nil, let o = q.results?.first, let small = labels(o.instanceMask) else { return .none }
        let at = box.map { CGRect(x: $0.minX * CGFloat(small.width), y: $0.minY * CGFloat(small.height), width: $0.width * CGFloat(small.width), height: $0.height * CGFloat(small.height)) }
        switch Outline.pick(small, box: at) {
        case .none: return .none
        case .several(let n): return .several(n)
        case .found(let ids):
            guard let b = try? o.generateScaledMaskForImage(forInstances: IndexSet(ids.map(Int.init)), from: h), let m = sharp(b, longest) else { return .none }
            let W = CGFloat(m.width), H = CGFloat(m.height), all = Outline.lines(m, [1])
            guard !all.isEmpty else { return .none }
            let p = all.flatMap { $0 }, x0 = p.map(\.x).min()!, x1 = p.map(\.x).max()!, y0 = p.map(\.y).min()!, y1 = p.map(\.y).max()!
            let r = CGRect(x: x0 / W, y: y0 / H, width: (x1 - x0) / W, height: (y1 - y0) / H)
            var fit = 1.0
            if let box { let i = r.intersection(box), a = i.isNull ? 0 : i.width * i.height; fit = Double(a / max(1e-9, r.width * r.height + box.width * box.height - a)) }
            return .found(Found(lines: all.map { $0.map { CGPoint(x: $0.x / W, y: $0.y / H) } }, box: r, fit: fit))
        }
    }

    private static func labels(_ b: CVPixelBuffer) -> Outline.Mask? {
        guard CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_OneComponent8 else { return nil }
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(b) else { return nil }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        var at = [UInt8](repeating: 0, count: w * h)
        at.withUnsafeMutableBytes { m in for y in 0..<h { memcpy(m.baseAddress! + y * w, base + y * row, w) } }
        return Outline.Mask(width: w, height: h, at: at)
    }

    /// The exact mask (0…1 at every point), made smaller to the size that is needed.
    private static func sharp(_ b: CVPixelBuffer, _ longest: Int) -> Outline.Mask? {
        guard CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_OneComponent32Float else { return nil }
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(b) else { return nil }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b), k = max(1, Double(max(w, h)) / Double(longest))
        let W = Int(Double(w) / k), H = Int(Double(h) / k)
        guard W > 4, H > 4 else { return nil }
        var at = [UInt8](repeating: 0, count: W * H)
        for y in 0..<H {
            let line = (base + Int((Double(y) + 0.5) * k) * row).assumingMemoryBound(to: Float.self)
            for x in 0..<W where line[Int((Double(x) + 0.5) * k)] > 0.5 { at[y * W + x] = 1 }
        }
        return Outline.Mask(width: W, height: H, at: at)
    }

    /// Where to look: near the thing, then in the whole picture, then right next to it. What fits the given place best is taken.
    public static func search(_ image: CGImage, box: CGRect?) -> Result {
        guard let box else { return find(image, box: nil) }
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        var best: Found?
        for grow in [0.25, 9, 0.06] {
            let part = box.insetBy(dx: -box.width * grow, dy: -box.height * grow).intersection(whole), W = CGFloat(image.width), H = CGFloat(image.height)
            guard !part.isNull, let cut = image.cropping(to: CGRect(x: part.minX * W, y: part.minY * H, width: part.width * W, height: part.height * H).integral) else { continue }
            let inner = CGRect(x: (box.minX - part.minX) / part.width, y: (box.minY - part.minY) / part.height, width: box.width / part.width, height: box.height / part.height)
            guard case .found(var f) = find(cut, box: inner) else { continue }
            func back(_ p: CGPoint) -> CGPoint { CGPoint(x: part.minX + p.x * part.width, y: part.minY + p.y * part.height) }
            f.lines = f.lines.map { $0.map(back) }
            f.box = CGRect(origin: back(f.box.origin), size: CGSize(width: f.box.width * part.width, height: f.box.height * part.height))
            if f.fit > (best?.fit ?? 0) { best = f }
            if f.fit > 0.72 { break }
        }
        return best.flatMap { $0.fit >= 0.5 ? .found($0) : nil } ?? .none
    }
}

extension Contour {
    /// What the model is told when nothing was drawn.
    public static func trouble(_ r: Result, boxed: Bool) -> String {
        if case .several(let n) = r { return "Nothing was drawn: there are \(n) separate things. Take a picture (look=true) and give at for the one that is meant." }
        return !boxed ? "Nothing was drawn: no single thing stands out here. Take a picture (look=true) and give at, tight around it."
            : "Nothing was drawn: the app cannot tell the exact edge of this thing or part from what is around it. Check that at is right and tight around the whole thing. If it is only a part of something bigger, draw its contour yourself: sketch with this same at, one closed path of many short curves that follows the edge you see in the picture, 0 to 1000 being the corners of at. Tell the user it is approximate."
    }
}

extension AXScreen {
    /// Draws around a thing seen on the screen, exactly along its edge.
    func outline(_ m: Mark) async -> (Drawing?, String) {
        guard Self.canSee else { return (nil, "The screen may not be recorded, so the edge cannot be found. Tell the user to allow Screen Recording for Kinetika.") }
        guard let r = current else { return (nil, "The screen has changed.") }
        let w = Self.window(r.pid), front = w.flatMap(AX.frame), target = m.id.flatMap { r.refs[$0] }.flatMap { AX.frame($0.element) } ?? m.box.flatMap(place)
        if m.id != nil || m.box != nil, target == nil { return (nil, "That place was not found. Take a picture (look=true) and give at.") }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return (nil, "The screen could not be read.") }
        let mid = (target ?? front).map { CGPoint(x: $0.midX, y: $0.midY) } ?? .zero
        guard let d = content.displays.first(where: { $0.frame.contains(mid) }) ?? content.displays.first else { return (nil, "The screen could not be read.") }
        // Without a place: the window in front, or the whole desktop if there is none.
        let area = (target.map { $0.insetBy(dx: -max(120, $0.width * 0.6), dy: -max(120, $0.height * 0.6)) } ?? front ?? d.frame).intersection(d.frame)
        guard !area.isNull, area.width > 20, area.height > 20 else { return (nil, "That place is not on the screen.") }
        let hide = content.applications.filter { $0.processID == getpid() || Risk.isForbidden(bundleID: $0.bundleIdentifier) }
        let c = SCStreamConfiguration(), k = min(2, 2400 / max(area.width, area.height))
        c.sourceRect = area.offsetBy(dx: -d.frame.minX, dy: -d.frame.minY)
        c.width = Int(area.width * k); c.height = Int(area.height * k); c.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, excludingApplications: hide, exceptingWindows: []), configuration: c) else { return (nil, "The screen could not be read.") }
        let box = target.map { $0.intersection(area) }.map { CGRect(x: ($0.minX - area.minX) / area.width, y: ($0.minY - area.minY) / area.height, width: $0.width / area.width, height: $0.height / area.height) }
        let got = await Task.detached(priority: .userInitiated) { Contour.search(image, box: box) }.value
        switch got {
        case .several, .none: return (nil, Contour.trouble(got, boxed: box != nil))
        case .found(let f):
            let rect = CGRect(x: area.minX + f.box.minX * area.width, y: area.minY + f.box.minY * area.height, width: f.box.width * area.width, height: f.box.height * area.height)
            let edge = f.lines.map { $0.map { CGPoint(x: ($0.x - f.box.minX) / f.box.width, y: ($0.y - f.box.minY) / f.box.height) } }
            var a = Anchor(pid: r.pid, window: w ?? AXUIElementCreateApplication(r.pid), fixed: [rect], glue: nil)
            if Front.desk(rect) { a.desk = true } else if w != nil { a = Anchor(pid: r.pid, window: w!, fixed: [rect], glue: owner([rect], r)) }
            var out = Drawing(shape: .outline, rects: [rect], anchor: a)
            out.edge = edge; out.tint = m.tint; out.note = m.note
            return (out, "")
        }
    }
}
