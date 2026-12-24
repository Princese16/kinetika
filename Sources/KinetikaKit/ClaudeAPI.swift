import Foundation
import KinetikaCore

/// Claude through the user's API key. The key travels only in the header of the request to api.anthropic.com and is written nowhere else.
public final class ClaudeAPI: Sendable {
    static let home = URL(string: "https://api.anthropic.com/v1/")!
    private let key: String, session: URLSession

    public convenience init(key: String) {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 90
        c.httpCookieStorage = nil
        c.urlCache = nil
        self.init(key: key, session: c)
    }
    init(key: String, session c: URLSessionConfiguration) { self.key = key; session = URLSession(configuration: c, delegate: Straight(), delegateQueue: nil) }
    deinit { session.finishTasksAndInvalidate() }

    /// Redirects are not followed: the key must not end up on another site.
    private final class Straight: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { nil }
    }

    private func request(_ path: String) -> URLRequest {
        var r = URLRequest(url: URL(string: path, relativeTo: Self.home)!)
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue(ClaudeWire.version, forHTTPHeaderField: "anthropic-version")
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        return r
    }

    /// Which models this key allows. Uses no tokens, so it is also good for checking the key.
    public func models() async throws -> [ModelInfo] {
        var r = request("models?limit=1000")
        r.timeoutInterval = 20
        do {
            let (d, a) = try await session.data(for: r)
            let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], h = a as? HTTPURLResponse
            guard h?.statusCode == 200, let l = o?["data"] as? [[String: Any]] else { throw Self.error(h?.statusCode ?? 0, o, h) }
            return ClaudeWire.offered(l).map { ModelInfo(from: .claude, model: $0.id, name: $0.name, efforts: $0.efforts) }
        } catch let e as URLError where e.code != .cancelled { throw Self.offline(e) }
    }

    struct Answer: Sendable { var text: String, last: String, used: TokenCount?, stop: String, raw: Data?, container: String?, lookups: Int }

    /// One question as a stream. If the service stumbles before answering anything, try once more.
    func send(model: String, effort: String, system: String, turns: [ClaudeTurn], web: Bool = false, container: String? = nil, again: Bool = false,
              step: @escaping @Sendable (Int) -> Void = { _ in }, partial: @escaping @Sendable (String) -> Void = { _ in }) async throws -> Answer {
        let body = try ClaudeWire.body(model: model, effort: effort, system: system, turns: turns, web: web, container: container)
        let heard = Flagged()
        do { return try await once(body, model, again, step, { heard.raise(); partial($0) }) } catch let e as ModelError where e.passing && !heard.on {
            try await Task.sleep(for: .seconds(1))
            return try await once(body, model, again, step, partial)
        }
    }

    private func once(_ body: Data, _ model: String, _ again: Bool, _ step: @Sendable (Int) -> Void, _ partial: @Sendable (String) -> Void) async throws -> Answer {
        var r = request("messages")
        r.httpMethod = "POST"
        r.httpBody = body
        var s = ClaudeStream()
        // What has already been counted costs even after an interruption.
        defer { UsageStore.shared.add(s.used, to: .claude, model: model, again: again) }
        do {
            let (bytes, a) = try await session.bytes(for: r)
            let h = a as? HTTPURLResponse
            guard h?.statusCode == 200 else {
                var d = Data()
                for try await b in bytes { d.append(b); if d.count > 60_000 { break } }
                throw Self.error(h?.statusCode ?? 0, try? JSONSerialization.jsonObject(with: d) as? [String: Any], h)
            }
            var seen = 0
            for try await line in bytes.lines where line.hasPrefix("data:") {
                guard let e = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else { continue }
                if s.take(e) { partial(s.text) }
                if let f = s.fault { throw Self.error(0, f, nil) }
                if s.lookups > seen { seen = s.lookups; step(seen) }
                if s.ended { break }
            }
            try Task.checkCancellation()
            guard s.ended else { throw ModelError.ended("Claude") }
            if s.stop == "refusal" { throw ModelError.server(L("Claude declined to answer this request.")) }
            return Answer(text: s.text, last: s.lastText, used: s.used, stop: s.stop, raw: s.raw, container: s.container, lookups: s.lookups)
        } catch let e as URLError where e.code != .cancelled { throw Self.offline(e) }
    }

    private static func offline(_ e: URLError) -> ModelError { e.code == .timedOut ? .timeout : .ended("Claude") }

    static func error(_ code: Int, _ body: [String: Any]?, _ h: HTTPURLResponse?) -> ModelError {
        switch ClaudeWire.trouble(code, body, wait: h?.value(forHTTPHeaderField: "retry-after").flatMap(Double.init)) {
        case .key: .badKey("Claude")
        case .limit(let s): .resting(L("Your Claude key has reached its rate limit"), s)
        case .money: .resting(L("Your Claude API account is out of credit"), 600)
        case .overloaded: .resting(L("Claude is overloaded right now"), ModelError.brief)
        case .unavailable: .server(L("Claude: this model is not available for your key"))
        case .other(let m): .server("Claude: " + m)
        }
    }
}

private extension ModelError {
    static let brief = 30.5
    /// A short disturbance and not a limit or a bad key.
    var passing: Bool {
        switch self {
        case .ended: true
        case .resting(_, let s): s == Self.brief
        default: false
        }
    }
}
