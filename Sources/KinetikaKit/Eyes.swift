import AppKit
import ApplicationServices
import KinetikaCore
import ScreenCaptureKit
import Vision

/// A picture that was taken: where it is on the screen, the image and the file.
public struct Snap: @unchecked Sendable {
    public var rect: CGRect
    public var image: CGImage
    public var file: URL
    public init(rect: CGRect, image: CGImage, file: URL) { self.rect = rect; self.image = image; self.file = file }
}

/// When an app does not show its buttons (some VPN apps, for example), its window is looked at as a picture.
extension AXScreen {
    /// Does the app say almost nothing about its content?
    static func isBlind(_ r: Reading) -> Bool {
        guard r.window.isReal, r.state.elements.count < 12, !Risk.isForbidden(bundleID: r.state.bundleID) else { return false }
        let own: Set<String> = [kAXCloseButtonSubrole, kAXMinimizeButtonSubrole, kAXZoomButtonSubrole, "AXFullScreenButton"]
        let useful = r.refs.values.filter { ref in
            guard ref.kind.clickable, !ref.name.isEmpty || ref.kind == .field else { return false }
            return !own.contains(AX.string(ref.element, kAXSubroleAttribute) ?? "")
        }
        return useful.isEmpty && r.state.elements.filter { $0.kind == .text }.count < 6
    }

    /// Adds the text read from the picture of the window to the state. Read on this Mac.
    func look(_ r: Reading) async -> Reading {
        guard let (image, frame) = await windowImage(r) else { return r }
        var r = r
        let lines = await Self.lines(image)
        blind = (image, frame, lines.map { ($0.0, $0.1) })
        seen = [:]
        r.state.opaque = true
        var id = (r.state.elements.map(\.id).max() ?? 0) + 1
        for (text, box) in lines.prefix(80) {
            r.state.elements.append(ScreenElement(id: id, kind: .text, label: text, x: Int(frame.minX + box.minX * frame.width), y: Int(frame.minY + box.minY * frame.height)))
            seen[id] = CGRect(x: frame.minX + box.minX * frame.width, y: frame.minY + box.minY * frame.height, width: box.width * frame.width, height: box.height * frame.height)
            id += 1
        }
        return r
    }

    /// The lines of text and their place in the picture (0…1, from the top).
    static func lines(_ image: CGImage) async -> [(String, CGRect)] {
        await Task.detached(priority: .userInitiated) {
            let q = VNRecognizeTextRequest()
            q.recognitionLevel = .accurate
            q.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: image).perform([q])
            return (q.results ?? []).compactMap { o in o.topCandidates(1).first.map { ($0.string, CGRect(x: o.boundingBox.minX, y: 1 - o.boundingBox.maxY, width: o.boundingBox.width, height: o.boundingBox.height)) } }
        }.value
    }

    /// The place on the screen according to the last picture shown to the model.
    func place(_ box: [Int]) -> CGRect? {
        guard box.count == 4, let s = shot else { return nil }
        return CGRect(x: s.minX + s.width * Double(box[0]) / 1000, y: s.minY + s.height * Double(box[1]) / 1000, width: s.width * Double(box[2] - box[0]) / 1000, height: s.height * Double(box[3] - box[1]) / 1000)
    }

    public func words(in box: [Int]) async -> String {
        guard let r = current, let p = place(box) else { return "" }
        let q = p.insetBy(dx: -4, dy: -4)
        if let b = blind, b.frame == shot {
            return b.lines.filter { l in q.intersects(CGRect(x: b.frame.minX + l.1.minX * b.frame.width, y: b.frame.minY + l.1.minY * b.frame.height, width: l.1.width * b.frame.width, height: l.1.height * b.frame.height)) }.map(\.0).joined(separator: " ")
        }
        guard let (image, frame) = await windowImage(r) else { return "" }
        let k = CGFloat(image.width) / frame.width
        guard let part = image.cropping(to: CGRect(x: (q.minX - frame.minX) * k, y: (q.minY - frame.minY) * k, width: q.width * k, height: q.height * k)) else { return "" }
        return await Self.lines(part).map(\.0).joined(separator: " ")
    }

    func tap(_ box: [Int], _ r: Reading) async -> ActionResult {
        guard let f = place(box) else { return .failed("There is no picture to click in. Send look=true first.") }
        return await tap(f, r)
    }

    func tap(_ f: CGRect, _ r: Reading) async -> ActionResult {
        if let i = Bar.at(CGPoint(x: f.midX, y: f.midY)) { return press(i) }
        guard let w = Self.window(r.pid), let now = AX.frame(w), now == r.window || !r.window.isReal else { return .stale(L("The window has moved.")) }
        return await mouse(CGPoint(x: f.midX, y: f.midY), pid: r.pid)
    }

    // MARK: Pictures for the user

    /// Which place of the screen is photographed.
    private func frame(_ s: Shot, _ d: SCDisplay) async -> CGRect? {
        guard s != .screen else { return d.frame }
        guard let r = current ?? (try? read()) else { return nil }
        if s == .window { return r.window.isReal ? r.window : nil }
        guard case .part(let id, let text, let box) = s else { return nil }
        if let box, let p = place(box) { return snug(p, r) }
        if let id, let ref = r.refs[id], let f = AX.frame(ref.element) { return f.insetBy(dx: -8, dy: -8) }
        if let text, let m = await locate(Mark(.circle, text: text)), let a = m.rects.first { return m.rects.reduce(a) { $0.union($1) }.insetBy(dx: -14, dy: -12) }
        return nil
    }

    /// The model gives the place roughly: if an element of almost the same size is there, take its exact edges.
    private func snug(_ p: CGRect, _ r: Reading) -> CGRect {
        guard let w = Self.window(r.pid) else { return p }
        var best = p.insetBy(dx: -6, dy: -6), most = 0.74, queue = [w], seen = 0
        let begun = Date()
        while !queue.isEmpty, seen < 4000, Date().timeIntervalSince(begun) < 0.5 {
            let e = queue.removeFirst()
            seen += 1
            guard let f = AX.frame(e) else { queue += AX.elements(e, kAXChildrenAttribute); continue }
            let both = f.intersection(p)
            guard !both.isNull, f.width > 0 else { continue }
            let same = both.width * both.height / (f.width * f.height + p.width * p.height - both.width * both.height)
            if same > most { most = same; best = f.insetBy(dx: -4, dy: -4) }
            if f.width * f.height > p.width * p.height * 0.7 { queue += AX.elements(e, kAXChildrenAttribute) }
        }
        return best
    }

    /// A picture of full quality for the user. Kinetika's drawings stay, the bubble and the pointer do not.
    func saveScreenshot(_ s: Shot = .screen, to folder: URL? = nil) async -> ActionResult {
        guard Self.canSee else { return .failed(L("I need permission to see the screen: allow it in Kinetika's settings.")) }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return .failed(L("Taking the picture failed.")) }
        let front = NSWorkspace.shared.frontmostApplication.flatMap { Self.window($0.processIdentifier) }.flatMap(AX.frame)
        guard let d = content.displays.first(where: { d in front.map { d.frame.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? false }) ?? content.displays.first else { return .failed(L("I can't find the screen.")) }
        guard let want = await frame(s, d)?.intersection(d.frame).integral, !want.isNull, want.width > 8, want.height > 8 else { return .failed("That part was not found. Send look=true and give its place with at.") }
        let me = content.applications.filter { $0.processID == getpid() }
        let ink = content.windows.filter { $0.owningApplication?.processID == getpid() && $0.title == Self.inkTitle }
        let f = SCContentFilter(display: d, excludingApplications: me, exceptingWindows: ink)
        let c = SCStreamConfiguration()
        c.sourceRect = want.offsetBy(dx: -d.frame.minX, dy: -d.frame.minY)
        c.width = Int(want.width * CGFloat(f.pointPixelScale)); c.height = Int(want.height * CGFloat(f.pointPixelScale)); c.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: f, configuration: c),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return .failed(L("Taking the picture failed.")) }
        guard let desk = folder ?? self.folder ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { return .failed(L("I can't find the Desktop.")) }
        let t = DateFormatter()
        t.locale = Locale(identifier: "en_US_POSIX")
        t.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = s == .screen ? L("Screenshot") : s == .window ? L("Window screenshot") : L("Part of the screen"), stamp = t.string(from: Date())
        for n in 0..<20 {
            let file = desk.appendingPathComponent("\(name) \(stamp)\(n == 0 ? "" : " (\(n + 1))").png")
            do { try png.write(to: file, options: .withoutOverwriting) } catch CocoaError.fileWriteFileExists { continue } catch {
                return .failed(L("Saving to the Desktop failed. If the Mac asked for permission, allow it and try again."))
            }
            photo = (png, Date())
            await snap(Snap(rect: want, image: image, file: file))
            return .done
        }
        return .failed(L("Saving the picture failed."))
    }
}
