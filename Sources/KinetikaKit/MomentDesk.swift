@preconcurrency import AVFoundation
import AVKit
import AppKit
import KinetikaCore

/// Finds a place in a recording: on YouTube from the transcript on the page, in the user's own file by turning its sound into text on this Mac.
public actor MomentDesk {
    public static let shared = MomentDesk()
    private var pages: [String: Transcript] = [:], order: [String] = []
    private var last: (what: String, source: String, at: Date)?
    private let folder: URL
    public init(folder: URL? = nil) {
        self.folder = folder ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Kinetika/recordings", isDirectory: true)
    }
    /// For so many days the text of a recording is kept.
    static let days = 30.0

    /// Videos without a transcript: it is not looked for a second time.
    private var silent: Set<String> = []
    public static let mute = "This video has no transcript. If the place can be recognised by what is seen, use frames; read gives the title and the description, also in the background; never scroll the page for them. If it is about words that are said, look for another upload of the same video."

    /// What was just looked for, so that "not this one, the other" is clear without repeating it.
    public func note() -> String {
        guard let l = last, Date().timeIntervalSince(l.at) < 3600 else { return "" }
        return "Last looked for in a video: \(PlannerWire.quote(l.what)), in=\(l.source). Its text is still here, so moment works on it at once."
    }

    public func run(_ j: MomentJob, screen: AXScreen, ears: @escaping @Sendable () async throws -> SpeechEngine, progress: @escaping @Sendable (String) async -> Void) async -> MomentResult {
        switch j {
        case .find(let q, let words, let s):
            let (t, key, why) = await transcript(s, screen, ears, progress, leave: true)
            guard let t else { return MomentResult(ok: false, why) }
            last = (q, key, Date())
            return Self.answer(t, q, words, 9_000, "in=\(key)")
        case .among(let q, let words, let urls):
            var parts: [String] = [], bad = 0
            for (n, u) in urls.enumerated() {
                if Task.isCancelled { return MomentResult(ok: false, "Stopped.") }
                await progress(L("Checking video \(n + 1) of \(urls.count)"))
                let (t, _, _) = await transcript(.page(u), screen, ears, progress)
                guard let t else { bad += 1; parts.append("in=\(u): no transcript"); continue }
                let p = t.pick(q, words, budget: 11_000 / urls.count)
                parts.append("in=\(u) \(PlannerWire.quote(t.title)), \(Clock.text(t.length)) long\(p.whole ? "" : ", chosen parts")\n" + p.text)
            }
            guard !parts.isEmpty else { return MomentResult(ok: false, "None of these videos could be opened.") }
            last = (q, "one of " + urls.joined(separator: ", "), Date())
            return MomentResult(ok: true, "Checked \(urls.count - bad) of \(urls.count) videos. Choose the video and the time by the meaning; if none fits, try other videos.", text: parts.joined(separator: "\n\n"))
        case .read(let s):
            let (t, key, why) = await transcript(s, screen, ears, progress, whole: true)
            guard let t else { return MomentResult(ok: false, why) }
            let x = t.whole(), head = "in=\(key) \(PlannerWire.quote(t.title)), \(Clock.text(t.length)) long. "
            // There is no transcript, but there is a description: often that is enough.
            if x.text.isEmpty { return t.about == nil ? MomentResult(ok: true, "Nothing is said in this recording.") : MomentResult(ok: true, head + "There is no transcript, only the description. " + Self.mute, text: t.described("")) }
            return MomentResult(ok: true, head + (x.all ? "This is all that is said." : "It is too long to give whole: this is a line now and then from start to end; part gives any stretch in full."), text: t.described(x.text))
        case .part(let a, let b, let s):
            let (t, key, why) = await transcript(s, screen, ears, progress)
            guard let t else { return MomentResult(ok: false, why) }
            let x = t.text(a, b)
            return x.isEmpty ? MomentResult(ok: true, "Nothing is said there. The recording is \(Clock.text(t.length)) long.") : MomentResult(ok: true, "in=\(key), \(Clock.text(a))-\(Clock.text(b)):", text: x)
        case .frames(let spans, let s):
            switch s {
            case .file, .named:
                switch await file(s) {
                case .success(let u): return await Self.sheet(u, spans)
                case .failure(let e): return MomentResult(ok: false, e.why, text: e.list)
                }
            case .front, .page:
                if case .page(let p) = s { guard let u = MomentJob.video(p), await screen.openVideo(u) else { return MomentResult(ok: false, "The video did not open.") } }
                await progress(L("Looking at the frames"))
                let r = await screen.strip(spans)
                guard !r.frames.isEmpty else { return MomentResult(ok: false, r.why) }
                return Self.glue(r.frames, Self.named(spans, r.length))
            }
        case .go(let t, let s):
            switch s {
            case .front, .page:
                var u: String?
                if case .page(let p) = s { guard let v = MomentJob.video(p) else { return MomentResult(ok: false, "This is not an address of a YouTube video.") }; u = v }
                if let why = await screen.turn(to: t, page: u) { return MomentResult(ok: false, why) }
                // Where the page gives times only roughly, the player itself says where it stands.
                let now = await screen.position().flatMap { abs($0 - t) > 12 && abs($0 - t) < 60 ? $0 : nil } ?? t
                return MomentResult(ok: true, "The video stands at \(Clock.text(now)), stopped.")
            case .file, .named:
                switch await file(s) {
                case .success(let u): return await MomentPlayer.show(u, t) ? MomentResult(ok: true, "The recording is open at \(Clock.text(t)), stopped.") : MomentResult(ok: false, "This file cannot be shown.")
                case .failure(let e): return MomentResult(ok: false, e.why, text: e.list)
                }
            }
        }
    }

    public static func answer(_ t: Transcript, _ q: String, _ words: [String], _ budget: Int, _ key: String) -> MomentResult {
        guard !t.lines.isEmpty else { return MomentResult(ok: true, "Nothing is said in this recording.") }
        let p = t.pick(q, words, budget: budget)
        return MomentResult(ok: true, "\(key), \(Clock.text(t.length)) long. " + (p.whole ? "This is all that is said." : "Chosen parts around the likely words, and one line now and then from the rest; … is a gap. If the place seems to lie in a gap, read it with part.") + (p.hits == 0 ? " None of the words was said: try other words or read parts." : ""), text: PlannerWire.quote(t.title) + "\n" + p.text)
    }

    struct Missing: Error { var why: String, list: String? = nil }
    private func file(_ s: MomentJob.Source) async -> Result<URL, Missing> {
        switch s {
        case .file(let p):
            if let x = FilePlace.resolve(p, home: NSHomeDirectory()), FileManager.default.fileExists(atPath: x) { return .success(URL(fileURLWithPath: x)) }
            // The folder may have been guessed: the name decides.
            return await named((p as NSString).lastPathComponent)
        case .named(let n): return await named(n)
        default: return .failure(Missing(why: "There is no such file."))
        }
    }
    private func named(_ n: String) async -> Result<URL, Missing> {
        let all = await Recordings.find(n)
        if all.count == 1 { return .success(all[0]) }
        // Exactly this name in one place only.
        let same = all.filter { Text.fold($0.lastPathComponent) == Text.fold(n) }
        if same.count == 1 { return .success(same[0]) }
        let home = NSHomeDirectory(), list = all.prefix(8).map { u in u.path.hasPrefix(home) ? "~" + u.path.dropFirst(home.count) : u.path }.joined(separator: "\n")
        return all.isEmpty ? .failure(Missing(why: "No recording called \(PlannerWire.quote(n)) was found in the user's folders. Ask the user where it is, or try another part of its name.")) : .failure(Missing(why: "Several recordings fit that name, the newest first. Choose one by its path, or ask the user which one.", list: list))
    }

    private func keep(_ t: Transcript, _ u: String) {
        if pages.updateValue(t, forKey: u) == nil { order.append(u) }
        if order.count > 30 { pages[order.removeFirst()] = nil }
    }
    private func transcript(_ s: MomentJob.Source, _ screen: AXScreen, _ ears: @Sendable () async throws -> SpeechEngine, _ progress: @escaping @Sendable (String) async -> Void, leave: Bool = false, whole: Bool = false) async -> (Transcript?, String, String) {
        switch s {
        case .front, .page:
            var u: String?
            if case .page(let p) = s { u = MomentJob.video(p); if u == nil { return (nil, "", "This is not an address of a YouTube video.") } } else { u = await screen.here() }
            if let u {
                if let t = pages[u], !t.lines.isEmpty || whole { return (t, u, "") }
                if silent.contains(u) { return (nil, "", Self.mute) }
                // First in the background: the browser is not touched and the video stays in its place.
                let q = await QuietPage.transcript(u)
                if Task.isCancelled { return (nil, "", "Stopped.") }
                if let t = q.transcript { keep(t, u); if q.none { silent.insert(u) }; if !q.none || whole { return (t, u, "") } }
                if q.none { silent.insert(u); return (nil, "", Self.mute) }
            }
            // It did not work in the background (for example, the video is shown only to people who are signed in): read the page on the screen.
            if case .page = s, let u { guard await screen.openVideo(u) else { return (nil, "", "The video did not open.") } }
            let (w, why) = await screen.watch(leave: leave)
            guard let w else {
                if why == AXScreen.noTranscript, let u = await screen.here() { silent.insert(u); return (nil, "", Self.mute) }
                return (nil, "", why)
            }
            keep(w.transcript, w.url)
            return (w.transcript, w.url, "")
        case .file, .named:
            let u: URL
            switch await file(s) {
            case .success(let x): u = x
            // Names of files are data too, so they go into a block of their own only through the result.
            case .failure(let e): return (nil, "", e.why + (e.list.map { " " + $0.split(separator: "\n").map { PlannerWire.quote(String($0)) }.joined(separator: ", ") } ?? ""))
            }
            do {
                let t = try await hear(u, ears, progress), home = NSHomeDirectory()
                return (t, u.path.hasPrefix(home) ? "~" + u.path.dropFirst(home.count) : u.path, "")
            } catch is CancellationError { return (nil, "", "Stopped.") } catch { return (nil, "", "The sound of this file cannot be read: " + ((error as? Deaf)?.why ?? error.localizedDescription)) }
        }
    }

    // MARK: The user's own recordings

    struct Deaf: Error { var why: String }
    public struct NoEars: LocalizedError {
        public init() {}
        public var errorDescription: String? { Lang.now.onMac ? "the speech model of this Mac is not downloaded yet; the user can do it in the settings of Kinetika" : "on this Mac recordings cannot be turned into text while Kinetika speaks this language. Look for the place by what is seen, with frames" }
    }
    private func place(_ u: URL) -> URL? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: u.path) else { return nil }
        // When the file is changed, the old text is no longer right.
        let k = u.path + "|\(a[.size] ?? 0)|\((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        return folder.appendingPathComponent(String(k.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 36) + ".json")
    }
    /// The texts of recordings that are older than a month are deleted.
    public func tidy() {
        for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where f.pathExtension == "json" {
            if let d = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, Date().timeIntervalSince(d) > Self.days * 86_400 { try? FileManager.default.removeItem(at: f) }
        }
    }
    public func hear(_ u: URL, _ ears: @Sendable () async throws -> SpeechEngine, _ progress: @escaping @Sendable (String) async -> Void) async throws -> Transcript {
        tidy()
        let kept = place(u)
        if let k = kept, let d = try? Data(contentsOf: k), let t = try? JSONDecoder().decode(Transcript.self, from: d) { return t }
        let asset = AVURLAsset(url: u)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Deaf(why: "it has no sound that this Mac can read") }
        let long = try await asset.load(.duration).seconds, engine = try await ears()
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        out.alwaysCopiesSampleData = false
        reader.add(out)
        guard reader.startReading() else { throw Deaf(why: reader.error?.localizedDescription ?? "unknown format") }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var hold: [Float] = [], done = 0, words: [Transcript.Line] = [], told = 0, more = true
        let most = 16_000 * 14
        while more || !hold.isEmpty {
            try Task.checkCancellation()
            while more, hold.count < most {
                guard let b = out.copyNextSampleBuffer() else { more = false; break }
                guard let d = CMSampleBufferGetDataBuffer(b) else { continue }
                let n = CMBlockBufferGetDataLength(d) / 4
                var x = [Float](repeating: 0, count: n)
                x.withUnsafeMutableBytes { p in _ = CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: n * 4, destination: p.baseAddress!) }
                hold += x
            }
            guard !hold.isEmpty else { break }
            let n = hold.count <= most && !more ? hold.count : Self.gap(hold, most)
            let piece = Array(hold[..<n]), start = Double(done) / 16_000
            hold.removeFirst(n); done += n
            // In silence the model sometimes makes up words.
            if piece.contains(where: { abs($0) > 0.004 }) { words += try await engine.timed(piece).map { Transcript.Line($0.0 + start, $0.1) } }
            let p = long > 0 ? Int(start / long * 100) : 0
            if long > 600, p >= told + 5 { told = p; await progress(L("Listening to the recording: \(p)%")) }
        }
        if reader.status == .failed { throw Deaf(why: reader.error?.localizedDescription ?? "the file is damaged") }
        let t = Transcript(title: u.lastPathComponent, lines: Transcript.join(words), length: long)
        if let k = kept, let d = try? JSONEncoder().encode(t) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? d.write(to: k, options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: k.path)
        }
        return t
    }
    /// A piece ends where it is quietest, so that no word is cut in two.
    static func gap(_ x: [Float], _ most: Int) -> Int {
        let step = 1_600, from = most - 16_000 * 4
        var best = most, low = Float.infinity
        for i in stride(from: from, to: min(most, x.count) - step, by: step / 2) { let e = x[i..<i + step].reduce(0) { $0 + abs($1) }; if e < low { low = e; best = i + step / 2 } }
        return min(best, x.count)
    }

    // MARK: Frames

    /// Frames with their times in one picture.
    public static func sheet(_ u: URL, _ spans: [ClosedRange<Double>]) async -> MomentResult {
        let asset = AVURLAsset(url: u)
        guard let long = try? await asset.load(.duration).seconds, long > 0, let v = try? await asset.loadTracks(withMediaType: .video), !v.isEmpty else { return MomentResult(ok: false, "This file has no picture that this Mac can read.") }
        let times = Self.times(spans, long), g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 400, height: 400)
        let slack = CMTime(seconds: min(2, long / 200), preferredTimescale: 600)
        g.requestedTimeToleranceBefore = slack; g.requestedTimeToleranceAfter = slack
        var got: [(Double, CGImage)] = []
        for await r in g.images(for: times.map { CMTime(seconds: $0, preferredTimescale: 600) }) { if case .success(let q, let i, _) = r { got.append((q.seconds, i)) } }
        return glue(got, named(spans, long))
    }
    /// 48 frames for the whole recording, 24 bigger ones for spans.
    public static func times(_ spans: [ClosedRange<Double>], _ long: Double) -> [Double] {
        let r = spans.compactMap { s -> (Double, Double)? in let a = min(max(0, s.lowerBound), long), b = min(s.upperBound, long); return b - a >= 1 ? (a, b) : nil }
        let all = r.isEmpty ? [(0, long)] : r, n = max(1, min((r.isEmpty ? 48 : 24) / all.count, Int(long)))
        return all.flatMap { s in (0..<n).map { s.0 + (s.1 - s.0) * (Double($0) + 0.5) / Double(n) } }.sorted()
    }
    public static func named(_ spans: [ClosedRange<Double>], _ long: Double) -> String {
        (spans.isEmpty ? "the whole video" : spans.map { "\(Clock.text($0.lowerBound))-\(Clock.text(min($0.upperBound, long)))" }.joined(separator: " and ")) + ", which is \(Clock.text(long)) long in all"
    }
    /// Frames are put together into one picture with their times.
    public static func glue(_ got: [(Double, CGImage)], _ span: String) -> MomentResult {
        guard let f = got.first?.1 else { return MomentResult(ok: false, "No frames could be read.") }
        let many = got.count > 24, w = many ? 233 : 350, h = w * f.height / max(1, f.width), cols = (h > w ? 8 : 4) * (many ? 3 : 2) / 2, W = h > w ? w / 2 : w, H = W * f.height / max(1, f.width), rows = (got.count + cols - 1) / cols
        guard let c = CGContext(data: nil, width: W * cols, height: H * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return MomentResult(ok: false, "No frames could be read.") }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        for (k, x) in got.sorted(by: { $0.0 < $1.0 }).enumerated() {
            let r = CGRect(x: k % cols * W, y: (rows - 1 - k / cols) * H, width: W, height: H)
            c.draw(x.1, in: r)
            NSAttributedString(string: " \(Clock.text(x.0)) ", attributes: [.font: NSFont.boldSystemFont(ofSize: many ? 14 : 17), .foregroundColor: NSColor.white, .backgroundColor: NSColor.black]).draw(at: CGPoint(x: r.minX + 4, y: r.maxY - (many ? 21 : 25)))
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let i = c.makeImage(), let d = NSBitmapImageRep(cgImage: i).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { return MomentResult(ok: false, "No frames could be read.") }
        return MomentResult(ok: true, "The picture shows \(got.count) frames of \(span), each with its time.", picture: d)
    }
}

/// A small window for the user's own recording: it opens at the right place, paused.
@MainActor public enum MomentPlayer {
    private static var window: NSWindow?, player: AVPlayer?, shown: URL?
    /// For checks: where the recording stands, whether it is stopped, and whether its window is visible.
    public static var stands: (at: Double, still: Bool, visible: Bool)? { player.map { ($0.currentTime().seconds, $0.rate == 0, window?.isVisible == true) } }
    public static func show(_ u: URL, _ t: Double) async -> Bool {
        let asset = AVURLAsset(url: u)
        guard (try? await asset.load(.isPlayable)) == true else { return false }
        if shown != u || window?.isVisible != true {
            let p = AVPlayer(playerItem: AVPlayerItem(asset: asset)), v = AVPlayerView()
            v.player = p; v.controlsStyle = .floating
            let w = window ?? NSWindow(contentRect: CGRect(x: 0, y: 0, width: 860, height: 500), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            if window == nil { w.isReleasedWhenClosed = false; w.center() }
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in MainActor.assumeIsolated { player?.pause(); shown = nil } }
            w.contentView = v; w.title = u.lastPathComponent
            window = w; player = p; shown = u
        }
        player?.pause()
        let ok = await player?.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) ?? false
        window?.orderFrontRegardless()
        return ok
    }
}

/// Finds the user's video and sound files by name, with the index that macOS already has. The files themselves are not opened.
enum Recordings {
    static func find(_ name: String) async -> [URL] {
        // Only letters, numbers and simple signs go into the question, so a name cannot change it.
        let parts = name.split { !($0.isLetter || $0.isNumber) }.map(String.init).filter { !$0.isEmpty }
        guard !parts.isEmpty, name.count < 200 else { return [] }
        let ask = "(kMDItemContentTypeTree == 'public.audiovisual-content')" + parts.prefix(8).map { " && (kMDItemFSName == '*\($0)*'cd)" }.joined()
        return await Task.detached { () -> [URL] in
            guard let q = MDQueryCreate(nil, ask as CFString, nil, nil) else { return [] }
            MDQuerySetSearchScope(q, [NSHomeDirectory()] as CFArray, 0)
            MDQuerySetMaxCount(q, 60)
            guard MDQueryExecute(q, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
            var out: [(URL, Date)] = []
            for i in 0..<MDQueryGetResultCount(q) {
                guard let p = MDQueryGetResultAtIndex(q, i) else { continue }
                let item = Unmanaged<MDItem>.fromOpaque(p).takeUnretainedValue()
                guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String, let x = FilePlace.resolve(path, home: NSHomeDirectory()) else { continue }
                out.append((URL(fileURLWithPath: x), MDItemCopyAttribute(item, kMDItemFSContentChangeDate) as? Date ?? .distantPast))
            }
            return out.sorted { $0.1 > $1.1 }.map(\.0)
        }.value
    }
}
