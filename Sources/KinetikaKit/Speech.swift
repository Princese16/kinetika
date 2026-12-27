@preconcurrency import AVFoundation
import FluidAudio
import Foundation
import KinetikaCore

/// Speech recognition on the Mac itself (Parakeet Ultra through FluidAudio). The sound is not sent anywhere.
public actor SpeechEngine {
    private var asr: AsrManager?
    private var vad: VadManager?
    private var layers = 2
    /// The second hearing model (NVIDIA Canary): it makes mistakes in other places than the first, so together they understand more.
    private var second: CanaryManager?

    public init() {}

    /// For languages these models do not know they do not have to be downloaded: a small model that hears when someone speaks is enough.
    public static var downloaded: Bool { !Lang.now.onMac || AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .ultra), version: .ultra) }
    public static var secondDownloaded: Bool {
        CanaryModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .ultra).deletingLastPathComponent().appendingPathComponent("canary-1b-v2"))
    }
    public var ready: Bool { vad != nil && (asr != nil || !Lang.now.onMac) }

    public func load(_ progress: @escaping @Sendable (Double) -> Void) async throws {
        if ready { return }
        if vad == nil { vad = try await VadManager(config: VadConfig(defaultThreshold: 0.5)) }
        guard Lang.now.onMac else { return }
        let models = try await AsrModels.downloadAndLoad(version: .ultra) { progress($0.fractionCompleted) }
        let m = AsrManager(config: .default)
        try await m.loadModels(models)
        layers = await m.decoderLayerCount
        asr = m
    }

    public func loadSecond(_ progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        if second != nil || !Lang.now.onMac { return }
        let models = try await CanaryModels.downloadAndLoad(precision: .int4) { progress($0.fractionCompleted) }
        let l = Lang.now, m = try CanaryManager(models: models, source: Self.tongue(l), target: Self.tongue(l))
        // The first time is slow, so it is warmed up in advance.
        _ = try? await m.transcribe(audio: [Float](repeating: 0, count: 24_000))
        second = m; secondModels = models; secondLang = l
    }
    private var secondModels: CanaryModels?
    private var secondLang = Lang.en
    private static func tongue(_ l: Lang) -> CanaryLanguage { CanaryLanguage(rawValue: l.rawValue) ?? .english }

    public func secondOpinion(_ samples: [Float]) async -> String {
        // When the language is switched the model is the same, only its instruction changes.
        if let m = secondModels, secondLang != Lang.now, let n = try? CanaryManager(models: m, source: Self.tongue(Lang.now), target: Self.tongue(Lang.now)) { second = n; secondLang = Lang.now }
        guard let second, Lang.now.onMac else { return "" }
        let s = [Float](repeating: 0, count: 4_000) + samples + [Float](repeating: 0, count: max(4_000, 24_000 - samples.count))
        return ((try? await second.transcribe(audio: s)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The chosen language is only a hint: English words ("Safari") are recognised in other languages too.
    public func transcribe(_ samples: [Float]) async throws -> String {
        guard let asr, Lang.now.onMac else { return "" }
        var s = samples
        if s.count < 24_000 { s += [Float](repeating: 0, count: 24_000 - s.count) }
        var state = TdtDecoderState.make(decoderLayers: layers)
        return try await asr.transcribe(s, decoderState: &state, language: Language(rawValue: Lang.now.rawValue)).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether recordings can be turned into text on this Mac.
    public static var hearsFiles: Bool { AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .ultra), version: .ultra) }
    /// Recordings may be in another language than the user speaks, so their model does not depend on the chosen language.
    public func loadForFiles() async throws {
        guard asr == nil, Self.hearsFiles else { return }
        let m = try await AsrModels.downloadAndLoad(version: .ultra), a = AsrManager(config: .default)
        try await a.loadModels(m)
        guard asr == nil else { return }
        asr = a; layers = await a.decoderLayerCount
    }
    /// A piece of a recording: its words with their times from its beginning.
    public func timed(_ samples: [Float]) async throws -> [(Double, String)] {
        guard let asr else { return [] }
        var s = samples
        if s.count < 24_000 { s += [Float](repeating: 0, count: 24_000 - s.count) }
        var state = TdtDecoderState.make(decoderLayers: layers)
        let r = try await asr.transcribe(s, decoderState: &state, language: nil)
        var out: [(Double, String)] = []
        for t in r.tokenTimings ?? [] {
            // A new word begins with a space.
            let w = t.token.replacingOccurrences(of: "▁", with: " ")
            if out.isEmpty || w.hasPrefix(" ") { out.append((t.startTime, w.trimmingCharacters(in: .whitespaces))) } else { out[out.count - 1].1 += w }
        }
        return out.filter { !$0.1.isEmpty }
    }

    /// Sentences are numbered so that the text heard live is not mixed up with the earlier one.
    private var turn = 0

    /// Listens to the stream and returns the recognised sentences.
    /// `sound`: the sound itself for live listening; it never waits until the earlier sentence is understood.
    /// `partly`: what was understood before the end of the speech; the number says for how many pieces it has been quiet.
    /// If `partly` answers true, the sentence is whole already: it is ended at once, without waiting for a longer silence.
    public func listen(_ audio: AsyncStream<[Float]>, speaking: @escaping @Sendable (Bool) -> Void, sound: (@Sendable (Sound) -> Void)? = nil, partly: (@Sendable (Heard, Int) async -> Bool)? = nil,
                       heard: @escaping @Sendable (Heard) async -> Void) async throws {
        guard let vad else { return }
        enum Work: Sendable { case part(Int, [Float], Int, Int), whole([Float], Int, Bool, String?) }
        let (jobs, line) = AsyncStream.makeStream(of: Work.self)
        let newest = Counter()
        enum Event: Sendable { case chunk([Float]), close(Int, String) }
        let (events, feed) = AsyncStream.makeStream(of: Event.self)
        let pour = Task { for await c in audio { feed.yield(.chunk(c)) }; feed.finish() }
        // Understanding runs separately: while the text of the earlier sentence is being worked out, the sound of the microphone goes on without a break.
        let worker = Task {
            for await j in jobs {
                if Task.isCancelled { return }
                switch j {
                case .part(let n, let x, let quiet, let turn):
                    // If there is already a newer piece, the old one is not looked at.
                    guard let partly, n == newest.value else { continue }
                    let text = (try? await self.transcribe(x)) ?? ""
                    if await partly(Heard(text: text, samples: x, clear: true, turn: turn), quiet), quiet > 0 { feed.yield(.close(n, text)) }
                case .whole(let x, let turn, let clear, let known):
                    // The text that ended the sentence is not worked out a second time.
                    var text = known ?? ""
                    if known == nil { text = (try? await self.transcribe(x)) ?? "" }
                    await heard(Heard(text: text, samples: x, clear: clear, turn: turn))
                }
            }
        }
        defer { worker.cancel(); pour.cancel() }
        var state = await vad.makeStreamState()
        var seg = Segmenter()
        for await e in events {
            if Task.isCancelled { return }
            guard case .chunk(let c) = e else {
                // Valid only if nothing more has been heard since.
                if case .close(let n, let text) = e, n == newest.value, let sentence = seg.cut() {
                    sound?(.end); speaking(false)
                    _ = newest.next(); line.yield(.whole(sentence, turn, seg.lastVoiced >= 2, text))
                }
                continue
            }
            let r = try await vad.processStreamingChunk(c, state: state)
            state = r.state
            let was = seg.speaking
            let sentence = seg.feed(c, probability: r.probability)
            if !was, seg.speaking { turn += 1; sound?(.begin(turn, seg.soFar)) } else if was {
                sound?(.more(c))
                if !seg.speaking { sound?(.end) }
            }
            if seg.speaking != was { speaking(seg.speaking) }
            if partly != nil, sentence == nil, seg.length >= 3, seg.quiet == 1 || seg.quiet == 2 || (seg.quiet == 0 && (seg.length <= 24 || seg.length % 2 == 0)) {
                line.yield(.part(newest.next(), seg.soFar, seg.quiet, turn))
            }
            if let sentence { _ = newest.next(); line.yield(.whole(sentence, turn, seg.lastVoiced >= 2, nil)) }
        }
        line.finish()
        await worker.value
    }

    public static func load(file: URL) throws -> [Float] { try AudioConverter().resampleAudioFile(file) }
}

/// One heard sentence.
public struct Heard: Sendable {
    public var text: String
    public var samples: [Float]
    /// There really was speech and not a short noise.
    public var clear: Bool
    /// Which sentence it is.
    public var turn = 0
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.withLock { n } }
    func next() -> Int { lock.withLock { n += 1; return n } }
}

/// The microphone: 16 kHz mono in pieces of 256 ms.
/// AVCaptureSession is used: it adapts to the rate of any microphone by itself. AVAudioEngine crashed when wireless headphones were connected.
public final class Microphone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "io.github.kinetika-mac.mic")   // the whole state is changed only here
    private var session: AVCaptureSession?
    private var out: AsyncStream<[Float]>.Continuation?
    private var pending: [Float] = []
    private var lastSound = Date()
    private var restarts = 0
    private var watch: DispatchSourceTimer?
    private var device = ""

    public override init() { super.init() }

    public static func allowed() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    public static var name: String? { AVCaptureDevice.default(for: .audio)?.localizedName }

    public func start() throws -> AsyncStream<[Float]> {
        stop()
        guard AVCaptureDevice.default(for: .audio) != nil else { throw ModelError.server(L("No microphone was found.")) }
        return AsyncStream(bufferingPolicy: .bufferingNewest(1200)) { c in
            queue.async {
                self.out = c
                self.restarts = 0
                self.open()
                let t = DispatchSource.makeTimerSource(queue: self.queue)
                t.schedule(deadline: .now() + 1, repeating: 1)
                t.setEventHandler { [weak self] in self?.check() }
                t.resume()
                self.watch = t
            }
        }
    }

    /// Only in the queue `queue`.
    private func open() {
        session?.stopRunning()
        session = nil
        lastSound = Date()
        guard let mic = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: mic) else { return }
        let s = AVCaptureSession(), o = AVCaptureAudioDataOutput()
        o.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        o.setSampleBufferDelegate(self, queue: queue)
        guard s.canAddInput(input), s.canAddOutput(o) else { return }
        s.addInput(input)
        s.addOutput(o)
        device = mic.uniqueID
        session = s
        s.startRunning()
        lastSound = Date()
    }

    /// Every second: does sound really come, and is the microphone still the same?
    private func check() {
        guard out != nil else { return }
        let changed = AVCaptureDevice.default(for: .audio).map { $0.uniqueID != device } ?? false
        let silent = Date().timeIntervalSince(lastSound) > 3
        guard changed || silent || session?.isRunning != true else { return }
        restarts += changed ? 0 : 1
        // Half a minute without sound: say that the microphone does not work instead of pretending to listen.
        if restarts > 10 { close(); return }
        pending = []
        open()
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard output === session?.outputs.first, let block = CMSampleBufferGetDataBuffer(buffer) else { return }
        let bytes = CMBlockBufferGetDataLength(block), n = bytes / MemoryLayout<Float>.size
        guard n > 0 else { return }
        var x = [Float](repeating: 0, count: n)
        guard x.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * MemoryLayout<Float>.size, destination: $0.baseAddress!) }) == kCMBlockBufferNoErr else { return }
        lastSound = Date()
        restarts = 0
        pending += x
        while pending.count >= Segmenter.chunk {
            out?.yield(Array(pending.prefix(Segmenter.chunk)))
            pending.removeFirst(Segmenter.chunk)
        }
    }

    private func close() {
        watch?.cancel()
        watch = nil
        session?.stopRunning()
        session = nil
        pending = []
        out?.finish()
        out = nil
    }

    public func stop() { queue.async { self.close() } }
}
