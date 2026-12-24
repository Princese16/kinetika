import Foundation
import KinetikaCore

/// A piece of sound for live listening. `turn`: the number of the sentence.
public enum Sound: Sendable {
    case begin(Int, [Float]), more([Float]), end
}

/// Live speech recognition (Gemini Transcribe Live): words arrive while the user is speaking.
/// Sound is sent only during speech: the Mac itself finds the start and the end of it.
/// A separate connection for every sentence: in the same one the service mixes the words of the earlier sentence with the new one.
/// The next connection is always prepared in advance, so there is no wait.
public actor LiveEars {
    /// The number of the sentence, all the text heard so far and whether it is final.
    public typealias Listener = @Sendable (Int, String, Bool) -> Void

    private final class Link {
        let socket: URLSessionWebSocketTask, born = Date()
        var ready = false, queued: [String] = []
        var turn: Int?, ended = false
        var heard = LiveText()
        init(_ s: URLSessionWebSocketTask) { socket = s }
    }

    private let key: String, words: [String], session: URLSession, listener: Listener
    /// Prepared for the next sentence.
    private var spare: Link?
    private var links: [Link] = []
    private var results: [Int: String] = [:]
    private var waiting: [Int: [CheckedContinuation<String?, Never>]] = [:]
    private var failures = 0, rest = Date.distantPast
    private let sounds: AsyncStream<Sound>, feed: AsyncStream<Sound>.Continuation
    private var pump: Task<Void, Never>?, keeper: Task<Void, Never>?
    private var closed = false
    /// For checks: all the messages that came.
    private let log: (@Sendable (String) -> Void)?

    private static let endpoint = URL(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!
    /// One connection can last up to 10 minutes.
    private static let longest = 8.5 * 60

    public init(key: String, words: [String], log: (@Sendable (String) -> Void)? = nil, listener: @escaping Listener) {
        self.key = key; self.words = Array(words.prefix(900)); self.listener = listener; self.log = log
        let c = URLSessionConfiguration.ephemeral
        // A prepared connection must not break off in silence.
        c.timeoutIntervalForRequest = 1_200
        session = URLSession(configuration: c)
        (sounds, feed) = AsyncStream.makeStream(of: Sound.self)
    }

    /// From the sound thread: the order is kept and there is no waiting.
    public nonisolated func push(_ s: Sound) { feed.yield(s) }

    public func start() {
        guard pump == nil else { return }
        pump = Task { [weak self, sounds] in for await s in sounds { await self?.take(s) } }
        prepare()
        keeper = Task { [weak self] in
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(10)); await self?.tend() }
        }
    }

    public func close() {
        closed = true
        feed.finish(); pump?.cancel(); keeper?.cancel()
        for l in links + [spare].compactMap({ $0 }) { l.socket.cancel(with: .normalClosure, reason: nil); if let t = l.turn { settle(t, nil) } }
        links = []; spare = nil
        for t in waiting.keys { settle(t, nil) }
        session.invalidateAndCancel()
    }

    /// The final text of the sentence. nil: it could not be heard live, another way is needed.
    public func result(_ id: Int, within s: Double = 1.6) async -> String? {
        if let r = results[id] { return r }
        guard !closed, links.contains(where: { $0.turn == id }) else { return nil }
        Task { try? await Task.sleep(for: .seconds(s)); self.expire(id) }
        return await withCheckedContinuation { waiting[id, default: []].append($0) }
    }

    // MARK: Sending

    private func take(_ s: Sound) {
        switch s {
        case .begin(let id, let x):
            if spare == nil || Date().timeIntervalSince(spare!.born) > Self.longest { discard(); prepare() }
            guard let l = spare else { return }
            spare = nil
            l.turn = id
            links.append(l)
            send(["activityStart": [String: Any]()], l)
            audio(x, l)
        case .more(let x): if let l = links.last, !l.ended { audio(x, l) }
        case .end:
            guard let l = links.last, !l.ended else { return }
            l.ended = true
            send(["activityEnd": [String: Any]()], l)
            prepare()
            // If the answer never came, the connection is not kept.
            Task { try? await Task.sleep(for: .seconds(8)); self.finish(l) }
        }
    }

    private func audio(_ x: [Float], _ l: Link) {
        var d = Data(capacity: x.count * 2)
        for v in x { withUnsafeBytes(of: Int16(max(-1, min(1, v)) * 32_767).littleEndian) { d.append(contentsOf: $0) } }
        // Smaller pieces: the service handles them more smoothly.
        var i = 0
        while i < d.count {
            let n = min(d.count, i + 4_096)
            send(["audio": ["data": d.subdata(in: i..<n).base64EncodedString(), "mimeType": "audio/pcm;rate=16000"]], l)
            i = n
        }
    }

    private func send(_ input: [String: Any], _ l: Link) {
        guard let d = try? JSONSerialization.data(withJSONObject: ["realtimeInput": input]) else { return }
        let s = String(decoding: d, as: UTF8.self)
        if l.ready { post(s, l) } else { l.queued.append(s) }
    }

    private func post(_ s: String, _ l: Link) {
        let k = l.socket
        k.send(.string(s)) { [weak self] e in if e != nil { Task { await self?.failed(k, e) } } }
    }

    // MARK: Connections

    private func prepare() {
        guard spare == nil, !closed, Date() > rest else { return }
        var r = URLRequest(url: Self.endpoint)
        // The key is in the header and not in the address: addresses stay in logs.
        r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let k = session.webSocketTask(with: r)
        k.maximumMessageSize = 4 << 20
        spare = Link(k)
        k.resume()
        k.send(.string(LiveWire.setup(words))) { [weak self] e in if e != nil { Task { await self?.failed(k, e) } } }
        Task { [weak self] in
            while true {
                do {
                    switch try await k.receive() {
                    case .string(let s): await self?.got(Data(s.utf8), from: k)
                    case .data(let d): await self?.got(d, from: k)
                    @unknown default: break
                    }
                } catch { await self?.failed(k, error); return }
            }
        }
        Task { [weak self] in try? await Task.sleep(for: .seconds(6)); await self?.checkReady(k) }
    }

    private func tend() {
        guard !Task.isCancelled else { return }
        guard let l = spare else { if links.allSatisfy(\.ended) { prepare() }; return }
        if Date().timeIntervalSince(l.born) > Self.longest { discard(); prepare(); return }
        let k = l.socket
        if l.ready { k.sendPing { [weak self] e in if e != nil { Task { await self?.failed(k, e) } } } }
    }

    private func discard() { spare?.socket.cancel(with: .normalClosure, reason: nil); spare = nil }
    private func link(_ k: URLSessionWebSocketTask) -> Link? { spare?.socket === k ? spare : links.first { $0.socket === k } }
    private func checkReady(_ k: URLSessionWebSocketTask) { if let l = link(k), !l.ready { failed(k, URLError(.timedOut)) } }

    private func failed(_ k: URLSessionWebSocketTask, _ e: (any Error)?) {
        guard let l = link(k) else { return }
        log?("error \(k.closeCode.rawValue) \(String(decoding: k.closeReason ?? Data(), as: UTF8.self)) \(e.map { "\(($0 as NSError).code)" } ?? "")")
        k.cancel(with: .normalClosure, reason: nil)
        // A waiting connection that ended calmly is not a fault; after several failures listen in another way for a while.
        if !(l.ready && l.turn == nil) { failures += 1 }
        if failures >= 3 { rest = Date().addingTimeInterval(120); failures = 0 }
        if l === spare { spare = nil } else { links.removeAll { $0 === l }; if let t = l.turn { settle(t, l.ended && !l.heard.text.isEmpty ? l.heard.text : nil) } }
    }

    // MARK: Listening

    private func got(_ d: Data, from k: URLSessionWebSocketTask) {
        guard let l = link(k) else { return }
        log?(String(decoding: d.prefix(1_500), as: UTF8.self))
        for h in LiveWire.parse(d) {
            switch h {
            case .ready:
                l.ready = true; failures = 0
                let q = l.queued
                l.queued = []
                for s in q { post(s, l) }
            case .leaving: if l === spare { discard(); prepare(); return }
            case .guess(let t): if let id = l.turn, let s = l.heard.guess(t) { listener(id, s, false) }
            case .said(let t):
                guard let id = l.turn else { continue }
                l.heard.say(t)
                if l.ended { done(l); return }
                listener(id, l.heard.text, false)
            case .complete: if l.ended { done(l); return }
            }
        }
    }

    private func done(_ l: Link) {
        guard let id = l.turn else { return }
        listener(id, l.heard.text, true)
        settle(id, l.heard.text)
        finish(l)
    }

    private func finish(_ l: Link) {
        guard links.contains(where: { $0 === l }) else { return }
        links.removeAll { $0 === l }
        l.socket.cancel(with: .normalClosure, reason: nil)
        if let t = l.turn, results[t] == nil { settle(t, nil) }
    }

    /// The final text did not come: what was already heard is enough.
    private func expire(_ id: Int) {
        guard waiting[id] != nil else { return }
        let t = links.first { $0.turn == id }?.heard.text ?? ""
        settle(id, t.isEmpty ? nil : t)
    }

    private func settle(_ id: Int, _ text: String?) {
        if let text { results[id] = text }
        if results.count > 20 { for k in results.keys.sorted().dropLast(10) { results[k] = nil } }
        waiting.removeValue(forKey: id)?.forEach { $0.resume(returning: text) }
    }
}
