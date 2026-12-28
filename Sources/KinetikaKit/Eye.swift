@preconcurrency import AVFoundation
import AppKit
import CoreImage
import KinetikaCore

/// The camera: turned on only to show something and turned off right after it, or when nothing new is shown for a while. The pictures are kept only in memory.
@MainActor public final class Eye {
    public let session = AVCaptureSession()
    /// How much longer to hold still: 0…1.
    public var progress: (Double) -> Void = { _ in }
    private var sink: Sink?
    private var done: CheckedContinuation<CGImage?, Never>?
    private var limit: Task<Void, Never>?
    public private(set) var isOpen = false
    public init() {}

    /// nil: possible; otherwise why not.
    public static func denied() async -> String? {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return nil
        case .notDetermined: if await AVCaptureDevice.requestAccess(for: .video) { return nil }
        default: break
        }
        return "The Mac does not let Kinetika use the camera. Tell the user to allow it in System Settings → Privacy & Security → Camera → Kinetika, and then to ask again."
    }

    /// The camera of the Mac itself; the phone is not connected for nothing.
    private static var device: AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices.first
            ?? AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified).devices.first ?? AVCaptureDevice.default(for: .video)
    }

    /// For checks without a real camera: the frames are given by hand.
    public func pretend() { let s = Sink { [weak self] p, ready in Task { @MainActor in self?.saw(p, ready) } }; sink = s; isOpen = true }
    public func feed(_ p: CVPixelBuffer) { sink?.take(p) }

    /// nil: the camera works.
    public func open() -> String? {
        guard !isOpen else { return "The camera is already open." }
        guard let d = Self.device, let i = try? AVCaptureDeviceInput(device: d) else { return "This Mac has no camera that can be used now." }
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput); session.outputs.forEach(session.removeOutput)
        session.sessionPreset = session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high
        let o = AVCaptureVideoDataOutput(), s = Sink { [weak self] p, ready in Task { @MainActor in self?.saw(p, ready) } }
        o.alwaysDiscardsLateVideoFrames = true
        o.setSampleBufferDelegate(s, queue: s.queue)
        guard session.canAddInput(i), session.canAddOutput(o) else { session.commitConfiguration(); return "The camera could not be started." }
        session.addInput(i); session.addOutput(o)
        session.commitConfiguration()
        sink = s
        isOpen = true
        let x = session
        s.queue.async { x.startRunning() }
        return nil
    }

    /// The camera stayed on and waits for the next thing.
    public private(set) var stays = false
    public var isWaiting: Bool { done != nil }
    /// A new thing was shown while it was waiting.
    public var next: (CGImage) -> Void = { _ in }

    /// Waits until the object is shown and does not move. nil: cancelled or timed out. `stay`: it does not turn off after the photo.
    public func wait(_ seconds: Double = 40, stay: Bool = false) async -> CGImage? {
        if stays { sink?.loosen() }
        stays = stay
        return await withCheckedContinuation { k in
            done = k
            limit = Task { try? await Task.sleep(for: .seconds(seconds)); if !Task.isCancelled { finish(nil) } }
        }
    }
    public func shoot() {
        guard isOpen, let i = sink?.image() else { return }
        if done == nil, stays { sink?.rearm(); next(i) } else { finish(i) }
    }
    public func cancel() { finish(nil) }

    private func saw(_ p: Double, _ ready: Bool) {
        guard isOpen, done != nil || stays else { return }
        progress(p)
        guard ready else { return }
        if done != nil { shoot() } else if let i = sink?.image() { sink?.rearm(); next(i) }
    }
    private func finish(_ i: CGImage?) {
        limit?.cancel()
        let k = done
        done = nil
        if stays, i != nil { sink?.rearm() } else { close() }
        k?.resume(returning: i)
    }
    public func close() {
        guard isOpen else { return }
        isOpen = false; stays = false
        let x = session
        sink?.queue.async { x.stopRunning() }
        sink = nil
    }

    /// A picture for the model: the longer side up to 1568 points.
    public static func jpeg(_ i: CGImage, longest: Int = 1568) -> Data? {
        let k = min(1, Double(longest) / Double(max(i.width, i.height))), w = Int(Double(i.width) * k), h = Int(Double(i.height) * k)
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.82]) }
    }

    /// Several photos in one picture, numbered in the order they were shown.
    public static func sheet(_ all: [Data]) -> Data? {
        let got = all.compactMap { NSBitmapImageRep(data: $0)?.cgImage }
        guard let f = got.first else { return nil }
        let cols = got.count < 2 ? 1 : got.count > 4 ? 3 : 2, rows = (got.count + cols - 1) / cols, w = 1568 / cols, h = w * f.height / max(1, f.width)
        guard let c = CGContext(data: nil, width: w * cols, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }
        for (k, i) in got.enumerated() {
            let r = CGRect(x: k % cols * w, y: (rows - 1 - k / cols) * h, width: w, height: h), z = min(r.width / Double(i.width), r.height / Double(i.height))
            c.draw(i, in: CGRect(x: r.midX - Double(i.width) * z / 2, y: r.midY - Double(i.height) * z / 2, width: Double(i.width) * z, height: Double(i.height) * z))
            NSAttributedString(string: " \(k + 1) ", attributes: [.font: NSFont.boldSystemFont(ofSize: 34), .foregroundColor: NSColor.white, .backgroundColor: NSColor.black]).draw(at: CGPoint(x: r.minX + 10, y: r.maxY - 52))
        }
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.82]) }
    }

    /// To the desktop, if asked.
    public static func save(_ i: CGImage, to folder: URL? = nil) -> URL? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        guard let d = NSBitmapImageRep(cgImage: i).representation(using: .jpeg, properties: [.compressionFactor: 0.92]), let desk = folder ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { return nil }
        let u = desk.appendingPathComponent(L("Camera photo ") + f.string(from: Date()) + ".jpg")
        return (try? d.write(to: u, options: .withoutOverwriting)) == nil ? nil : u
    }

    /// Frames are processed in a separate queue so that the window does not stutter.
    private final class Sink: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
        let queue = DispatchQueue(label: "io.github.kinetika-mac.camera")
        private let told: @Sendable (Double, Bool) -> Void
        private let lock = NSLock()
        private var steady = Camera.Steady(), last = 0.0, buffer: CVPixelBuffer?
        private let context = CIContext()
        init(_ t: @escaping @Sendable (Double, Bool) -> Void) { told = t }

        func captureOutput(_ o: AVCaptureOutput, didOutput b: CMSampleBuffer, from c: AVCaptureConnection) {
            if let p = CMSampleBufferGetImageBuffer(b) { take(p) }
        }
        func take(_ p: CVPixelBuffer) {
            lock.withLock { buffer = p }
            let t = CACurrentMediaTime()
            guard t - last > 0.1 else { return }
            last = t
            let x = small(p)
            let (ready, done) = lock.withLock { (steady.step(x, at: t), steady.progress) }
            told(done, ready)
        }
        func rearm() { lock.withLock { steady.rearm() } }
        func loosen() { lock.withLock { steady.loosen() } }
        /// 32 × 18 grey points: that is enough to notice movement.
        private func small(_ p: CVPixelBuffer) -> [UInt8] {
            let i = CIImage(cvPixelBuffer: p), w = 32, h = 18
            let s = i.transformed(by: CGAffineTransform(scaleX: Double(w) / i.extent.width, y: Double(h) / i.extent.height))
            var px = [UInt8](repeating: 0, count: w * h * 4)
            context.render(s, toBitmap: &px, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            var out = [UInt8](repeating: 0, count: w * h)
            for n in 0..<(w * h) { let r = Int(px[n * 4]) * 3, g = Int(px[n * 4 + 1]) * 6, b = Int(px[n * 4 + 2]); out[n] = UInt8((r + g + b) / 10) }
            return out
        }
        func image() -> CGImage? { lock.withLock { buffer }.flatMap { let i = CIImage(cvPixelBuffer: $0); return context.createCGImage(i, from: i.extent) } }
    }
}
