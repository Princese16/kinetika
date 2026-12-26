import Foundation
import KinetikaCore

/// The free Google Gemini: chosen on its own or in reserve when Claude and ChatGPT cannot work.
public struct GeminiPlanner: Sendable {
    let key: String, session: URLSession
    static let home = "https://generativelanguage.googleapis.com/v1beta/models"
    /// For work in reserve, starting from the most suitable (measured 2026-12-22: 3 Flash is smarter, 20 of 20; 3.1 Flash-Lite 12 of 20 but answers more reliably). Each has its own limit.
    public static let backups = ["gemini-3-flash-preview", "gemini-3.1-flash-lite", "gemini-3.5-flash-lite", "gemini-3.8-flash"]

    public init(key: String) {
        self.key = key
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        session = URLSession(configuration: c)
    }

    /// Which free models this key allows. Uses no tokens. Empty: it could not be found out.
    public func models() async -> [ModelInfo] {
        var r = URLRequest(url: URL(string: Self.home + "?pageSize=1000")!)
        r.timeoutInterval = 15
        r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        guard let (d, _) = try? await session.data(for: r), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let l = o["models"] as? [[String: Any]] else { return [] }
        return GeminiWire.offered(l).map(ModelInfo.init)
    }

    static func body(system: String, prompt: String, image: Data?, level: String) throws -> Data {
        var parts: [[String: Any]] = [["text": prompt]]
        if let image { parts.insert(["inlineData": ["mimeType": "image/jpeg", "data": image.base64EncodedString()]], at: 0) }
        // A one-word answer would come back wrapped in JSON, so that mode is only for actions.
        var how: [String: Any] = ["thinkingConfig": ["thinkingLevel": level]]
        if PlannerWire.plans(system) { how["responseMimeType"] = "application/json" }
        return try JSONSerialization.data(withJSONObject: [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": [["role": "user", "parts": parts] as [String: Any]],
            "generationConfig": how,
        ] as [String: Any])
    }

    /// Asks exactly this version: another one does not silently replace it.
    public func ask(system: String, prompt: String, image: Data?, pick: ModelPick, partial: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        try await withTimeout(pick.patience) { try await send(system: system, prompt: prompt, image: image, pick: pick, partial: partial) }
    }

    private func send(system: String, prompt: String, image: Data?, pick: ModelPick, partial: @escaping @Sendable (String) -> Void) async throws -> String {
        guard pick.model.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") }), let u = URL(string: "\(Self.home)/\(pick.model):streamGenerateContent?alt=sse") else { throw ModelError.server(L("Gemini: there is no such model")) }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        r.httpBody = try Self.body(system: system, prompt: prompt, image: image, level: GeminiWire.level(pick.effort, for: pick.model))
        var used: TokenCount?
        defer { UsageStore.shared.add(used, to: .gemini) }
        do {
            let (bytes, response) = try await session.bytes(for: r)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                var d = Data()
                for try await b in bytes { d.append(b); if d.count > 60_000 { break } }
                let o = try? JSONSerialization.jsonObject(with: d)
                throw Self.error(code, o as? [String: Any] ?? (o as? [[String: Any]])?.first)
            }
            var written = ""
            for try await line in bytes.lines where line.hasPrefix("data:") {
                guard let o = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else { continue }
                if let e = o["error"] as? [String: Any] { throw Self.error((e["code"] as? NSNumber)?.intValue ?? 500, o) }
                let p = GeminiWire.piece(o)
                used = p.used ?? used
                if !p.text.isEmpty { written += p.text; partial(written) }
            }
            guard !written.isEmpty else { throw ModelError.ended("Gemini") }
            return written
        } catch let e as URLError where e.code != .cancelled { throw e.code == .timedOut ? ModelError.timeout : ModelError.ended("Gemini") }
    }

    static func error(_ code: Int, _ body: [String: Any]?) -> ModelError {
        switch GeminiWire.trouble(code, body) {
        case .limit(let s): .resting(L("Gemini has reached its free limit"), s)
        case .overloaded: .resting(L("Gemini is overloaded right now"), 30)
        case .unavailable: .resting(L("This Gemini version is not available"), 3600)
        case .other(let m): .server("Gemini: " + m)
        }
    }
}

public extension ModelInfo {
    init(_ v: GeminiWire.Version) { self.init(from: .gemini, model: v.id, name: v.name, efforts: v.levels) }
    static let gemini = GeminiWire.free.map(ModelInfo.init)
}

/// Which one has just reached its limit or does not answer: it is not asked for a while so that not every step has to wait.
public final class Bench: @unchecked Sendable {
    private let lock = NSLock()
    private var until: [String: (Date, String)] = [:]
    public init() {}
    public func rest(_ who: String, for s: Double, why: String) { lock.withLock { until[who] = (Date().addingTimeInterval(s), why) } }
    /// Why it is resting; nil: it is not.
    public func why(_ who: String) -> String? { lock.withLock { until[who].flatMap { $0.0 < Date() ? nil : $0.1 } } }
    public func free(_ who: String) -> Bool { why(who) == nil }
    /// A new key is a new start.
    public func wake(_ who: ModelChoice) { lock.withLock { until = until.filter { !$0.key.hasPrefix(who.rawValue) } } }
}
