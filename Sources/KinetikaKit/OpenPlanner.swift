import Foundation
import KinetikaCore

/// Any service that speaks the OpenAI language. The key travels only in the header of the request to that one address.
public final class OpenPlanner: Sendable {
    public let who: ModelChoice, home: URL
    private let key: String, session: URLSession

    public static func home(_ who: ModelChoice) -> URL? {
        switch who {
        case .openai: URL(string: "https://api.openai.com/v1")
        case .openrouter: URL(string: "https://openrouter.ai/api/v1")
        case .deepseek: URL(string: "https://api.deepseek.com")
        case .ollama: URL(string: "http://127.0.0.1:11434/v1")
        case .lmstudio: URL(string: "http://127.0.0.1:1234/v1")
        case .claude, .chatgpt, .grok, .copilot, .google, .gemini, .custom: nil
        }
    }

    public convenience init?(_ who: ModelChoice, home: URL? = nil, key: String?) {
        guard let h = home ?? Self.home(who) else { return nil }
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.urlCache = nil
        self.init(who, home: h, key: key ?? "", session: c)
    }
    init(_ who: ModelChoice, home: URL, key: String, session c: URLSessionConfiguration) {
        self.who = who; self.home = home; self.key = key
        // A local model takes long to load into memory the first time.
        c.timeoutIntervalForRequest = OpenWire.near(home.host() ?? "") ? 300 : 90
        session = URLSession(configuration: c, delegate: Straight(), delegateQueue: nil)
    }
    deinit { session.finishTasksAndInvalidate() }

    /// Redirects are not followed: the key must not end up on another site.
    private final class Straight: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { nil }
    }

    private var local: Bool { OpenWire.near(home.host() ?? "") }

    private func request(_ path: String) -> URLRequest {
        var r = URLRequest(url: home.appending(path: path))
        if !key.isEmpty { r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return r
    }

    /// Checks the key and returns which models can be chosen. Uses no tokens.
    public func models() async throws -> [ModelInfo] {
        // OpenRouter shows its list to everyone, so the key is checked separately.
        if who == .openrouter { _ = try await list("key") }
        var l = try await list("models")["data"] as? [[String: Any]] ?? []
        // Ollama's cloud models do not run on this Mac, and here it is promised that the text does not leave it.
        if who == .ollama { l.removeAll { ($0["id"] as? String ?? "").contains("cloud") } }
        let v = switch who { case .openai: OpenWire.openai(l); case .openrouter: OpenWire.openrouter(l); default: OpenWire.plain(l) }
        return v.map { ModelInfo(from: who, model: $0.id, name: $0.name, efforts: $0.efforts, blind: $0.blind) }
    }

    private func list(_ path: String) async throws -> [String: Any] {
        var r = request(path)
        r.timeoutInterval = local ? 5 : 20
        do {
            let (d, a) = try await session.data(for: r)
            let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], h = a as? HTTPURLResponse
            guard h?.statusCode == 200, let o else { throw error(h?.statusCode ?? 0, o, h) }
            return o
        } catch let e as URLError where e.code != .cancelled { throw offline(e) }
    }

    public func ask(system: String, prompt: String, image: Data?, pick: ModelPick, blind: Bool = false, partial: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        try await withTimeout(local ? max(300, pick.patience) : pick.patience) { try await self.send(system, prompt, image, pick, blind, partial) }
    }

    private func send(_ system: String, _ prompt: String, _ image: Data?, _ pick: ModelPick, _ blind: Bool, _ partial: @Sendable (String) -> Void) async throws -> String {
        let place = home.absoluteString + "|" + pick.model
        while true {
            var skip = Unable.shared.what(place)
            if blind { skip.insert(.image) }
            let body = try OpenWire.body(model: pick.model, system: system, prompt: prompt, image: image, effort: pick.effort, without: skip)
            do { return try await once(body, pick.model, partial) } catch let r as Refused {
                guard !skip.contains(r.extra) else { throw ModelError.server("\(who.title): \(r.extra.rawValue)") }
                Unable.shared.add(r.extra, place)
            }
        }
    }

    private struct Refused: Error { var extra: OpenWire.Extra }

    private func once(_ body: Data, _ model: String, _ partial: @Sendable (String) -> Void) async throws -> String {
        var r = request("chat/completions")
        r.httpMethod = "POST"
        r.httpBody = body
        var used: TokenCount?
        defer { UsageStore.shared.add(used, to: who, model: model) }
        do {
            let (bytes, a) = try await session.bytes(for: r)
            let h = a as? HTTPURLResponse
            guard h?.statusCode == 200 else {
                var d = Data()
                for try await b in bytes { d.append(b); if d.count > 60_000 { break } }
                let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
                if case .extra(let x) = OpenWire.trouble(h?.statusCode ?? 0, o) { throw Refused(extra: x) }
                throw error(h?.statusCode ?? 0, o, h)
            }
            var raw = "", shown = "", stop = "", ended = false
            for try await line in bytes.lines where line.hasPrefix("data:") {
                let t = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if t == "[DONE]" { ended = true; break }
                guard let o = try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? [String: Any] else { continue }
                if o["error"] is [String: Any] || o["error"] is String { throw error(0, o, nil) }
                let p = OpenWire.piece(o)
                used = p.used ?? used
                if !p.stop.isEmpty { stop = p.stop }
                guard !p.text.isEmpty else { continue }
                raw += p.text
                let now = OpenWire.answer(raw)
                if now != shown { shown = now; partial(now) }
            }
            try Task.checkCancellation()
            // An answer that broke off does not count as whole.
            guard ended || !stop.isEmpty, !shown.isEmpty else { throw ModelError.ended(who.title) }
            return shown
        } catch let e as URLError where e.code != .cancelled { throw offline(e) }
    }

    private func offline(_ e: URLError) -> ModelError {
        if e.code == .timedOut { return .timeout }
        return local && [.cannotConnectToHost, .cannotFindHost, .networkConnectionLost].contains(e.code) ? .resting(L("\(who.title) is not running or cannot be reached"), 20) : .ended(who.title)
    }

    private func error(_ code: Int, _ body: [String: Any]?, _ h: HTTPURLResponse?) -> ModelError {
        switch OpenWire.trouble(code, body, wait: h?.value(forHTTPHeaderField: "retry-after").flatMap(Double.init), key: key) {
        case .key: .badKey(who.title)
        case .limit(let s): .resting(L("\(who.title) has reached its limit"), s)
        case .money: .resting(L("\(who.title) is out of credit"), 600)
        case .overloaded: .resting(L("\(who.title) is not answering"), 30)
        case .unavailable: .resting(L("\(who.title): this model is not available"), 600)
        case .extra(let x): .server("\(who.title): \(x.rawValue)")
        case .other(let m): .server("\(who.title): \(m)")
        }
    }
}

/// What each model does not know. Remembered while the app is running.
final class Unable: @unchecked Sendable {
    static let shared = Unable()
    private let lock = NSLock()
    private var all: [String: Set<OpenWire.Extra>] = [:]
    func what(_ place: String) -> Set<OpenWire.Extra> { lock.withLock { all[place] ?? [] } }
    func add(_ x: OpenWire.Extra, _ place: String) { lock.withLock { _ = all[place, default: []].insert(x) } }
}
