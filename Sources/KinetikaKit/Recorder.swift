import AppKit
import AVFoundation
import KinetikaCore
import ScreenCaptureKit

/// A video recording straight into a file on the desktop. Kinetika's bubble and password apps are not in it.
@MainActor public final class Recorder: NSObject {
    public struct Clip: Sendable { public var file: URL, rect: CGRect, seconds: Double }
    public private(set) var since: Date?
    public private(set) var what: Recording?
    /// It ended: when asked, when the window was closed or when recording was turned off in the Mac's menu bar.
    public var ended: (Clip?) -> Void = { _ in }
    /// For the self-check: another folder.
    public var folder: URL?

    private var stream: SCStream?, output: SCRecordingOutput?, file: URL?, rect = CGRect.zero, starting = false
    private var began: CheckedContinuation<String?, Never>?, closing: [CheckedContinuation<Void, Never>] = []
    private var timer: Task<Void, Never>?

    public var active: Bool { since != nil || starting }

    /// nil: it started, otherwise why not.
    public func start(_ r: Recording) async -> String? {
        guard !active else { return L("I'm already recording.") }
        guard AXScreen.canSee else { return L("I need permission to see the screen: allow it in Kinetika's settings.") }
        starting = true
        defer { starting = false }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return L("Recording failed.") }
        let front = NSWorkspace.shared.frontmostApplication, f = front.flatMap { AXScreen.window($0.processIdentifier) }.flatMap(AX.frame)
        let filter: SCContentFilter
        if r.window {
            guard let front, let f, !Risk.isForbidden(bundleID: front.bundleIdentifier ?? "") else { return L("I found no window to record.") }
            func far(_ w: SCWindow) -> CGFloat { abs(w.frame.minX - f.minX) + abs(w.frame.minY - f.minY) + abs(w.frame.width - f.width) + abs(w.frame.height - f.height) }
            guard let w = content.windows.filter({ $0.owningApplication?.processID == front.processIdentifier }).min(by: { far($0) < far($1) }), far(w) < 40 else { return L("I found no window to record.") }
            filter = SCContentFilter(desktopIndependentWindow: w)
            rect = w.frame
        } else {
            guard let d = content.displays.first(where: { d in f.map { d.frame.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? false }) ?? content.displays.first else { return L("I can't find the screen.") }
            let hide = content.applications.filter { $0.processID == getpid() || Risk.isForbidden(bundleID: $0.bundleIdentifier) }
            filter = SCContentFilter(display: d, excludingApplications: hide, exceptingWindows: content.windows.filter { $0.owningApplication?.processID == getpid() && $0.title == AXScreen.inkTitle })
            rect = d.frame
        }
        let c = SCStreamConfiguration(), k = min(CGFloat(filter.pointPixelScale), 3_840 / max(rect.width, rect.height, 1))
        // Video encoding needs even dimensions.
        c.width = Int(rect.width * k) / 2 * 2; c.height = Int(rect.height * k) / 2 * 2
        c.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        c.showsCursor = true
        c.capturesAudio = r.sound
        c.excludesCurrentProcessAudio = true
        if r.voice {
            guard await AVCaptureDevice.requestAccess(for: .audio) else { return L("I need permission to use the microphone.") }
            c.captureMicrophone = true
        }
        guard let desk = folder ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { return L("I can't find the Desktop.") }
        let t = DateFormatter()
        t.locale = Locale(identifier: "en_US_POSIX")
        t.dateFormat = "yyyy-MM-dd HH.mm.ss"
        var u = desk.appendingPathComponent("\(r.window ? L("Window recording") : L("Screen recording")) \(t.string(from: Date())).mp4")
        for n in 2..<20 where FileManager.default.fileExists(atPath: u.path) { u = u.deletingPathExtension().deletingLastPathComponent().appendingPathComponent("\(u.deletingPathExtension().lastPathComponent) (\(n)).mp4") }
        let o = SCRecordingOutputConfiguration()
        o.outputURL = u
        o.outputFileType = .mp4
        o.videoCodecType = .h264
        let out = SCRecordingOutput(configuration: o, delegate: self), s = SCStream(filter: filter, configuration: c, delegate: self)
        do { try s.addRecordingOutput(out) } catch { return L("Recording failed: ") + error.localizedDescription }
        stream = s; output = out; file = u; what = r
        let failure: String? = await withCheckedContinuation { k in
            began = k
            s.startCapture { [weak self] e in if let e { let m = e.localizedDescription; Task { @MainActor in self?.answer(m) } } }
            Task { try? await Task.sleep(for: .seconds(6)); if self.stream === s { self.answer(L("The Mac did not start recording.")) } }
        }
        if let failure { reset(); return failure }
        since = Date()
        if let n = r.seconds { timer = Task { try? await Task.sleep(for: .seconds(n)); if !Task.isCancelled { await self.stop() } } }
        return nil
    }

    /// Ends it and waits until the file is written.
    public func stop() async {
        guard let s = stream, since != nil else { return }
        timer?.cancel()
        await withCheckedContinuation { k in
            closing.append(k)
            if closing.count == 1 {
                s.stopCapture { e in if e != nil { Task { @MainActor in self.finish() } } }
                Task { try? await Task.sleep(for: .seconds(8)); if self.stream === s { self.finish() } }
            }
        }
    }

    private func answer(_ m: String?) { began?.resume(returning: m); began = nil }

    private func finish() {
        guard since != nil || !closing.isEmpty else { return }
        let u = file, r = rect, n = since.map { Date().timeIntervalSince($0) } ?? 0, size = u.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0
        reset()
        closing.forEach { $0.resume() }
        closing = []
        ended(size > 0 ? u.map { Clip(file: $0, rect: r, seconds: n) } : nil)
    }

    private func reset() { timer?.cancel(); timer = nil; stream = nil; output = nil; file = nil; since = nil; what = nil }

    /// The first frame of the recording, for the thumbnail.
    public static func still(_ u: URL) async -> CGImage? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: u))
        g.maximumSize = CGSize(width: 800, height: 800)
        g.appliesPreferredTrackTransform = true
        return try? await g.image(at: CMTime(seconds: 0.2, preferredTimescale: 600)).image
    }
}

extension Recorder: SCRecordingOutputDelegate, SCStreamDelegate {
    public nonisolated func recordingOutputDidStartRecording(_ o: SCRecordingOutput) { Task { @MainActor in self.answer(nil) } }
    public nonisolated func recordingOutput(_ o: SCRecordingOutput, didFailWithError e: any Error) { let m = e.localizedDescription; Task { @MainActor in self.answer(m); self.finish() } }
    public nonisolated func recordingOutputDidFinishRecording(_ o: SCRecordingOutput) { Task { @MainActor in self.finish() } }
    /// The window was closed or the recording was stopped from outside.
    public nonisolated func stream(_ s: SCStream, didStopWithError e: any Error) { Task { @MainActor in try? await Task.sleep(for: .milliseconds(400)); self.finish() } }
}
