import Foundation
import KinetikaCore

/// Speech recognition through Google Gemini Transcribe. Only the sentence that was said is sent, with a request not to store it.
public struct GeminiEars: Sendable {
    let key: String
    let session: URLSession
    static let endpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!

    /// Live listening with the same key.
    public nonisolated func live(words: [String], log: (@Sendable (String) -> Void)? = nil, listener: @escaping LiveEars.Listener) -> LiveEars { LiveEars(key: key, words: words, log: log, listener: listener) }

    public init(key: String, session: URLSession? = nil) {
        self.key = key
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 4
        self.session = session ?? URLSession(configuration: c)
    }

    /// `words`: names the user may say (apps, sites).
    public func transcribe(_ samples: [Float], words: [String] = []) async throws -> String {
        var r = URLRequest(url: Self.endpoint)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        r.httpBody = try Self.body(samples, words: words)
        let (data, response) = try await session.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0, text = String(decoding: data, as: UTF8.self)
        switch code {
        case 200: return try Self.parse(data)
        case 401, 403: throw DecisionError.badKey
        case 400 where text.contains("API_KEY_INVALID") || text.contains("API key not valid"): throw DecisionError.badKey
        case 429: throw DecisionError.limit
        default: throw DecisionError.http(code)
        }
    }

    /// Connects in advance so that the first sentence does not have to wait. It sends nothing about the user.
    public func warm() async {
        var r = URLRequest(url: Self.endpoint.deletingLastPathComponent())
        r.httpMethod = "HEAD"
        _ = try? await session.data(for: r)
    }

    /// Whether the key works: half a second of silence.
    public func check() async throws {
        // In silence there may be no text: the key is still good.
        do { _ = try await transcribe([Float](repeating: 0, count: 8_000)) } catch DecisionError.malformed {}
    }

    static func body(_ samples: [Float], words: [String]) throws -> Data {
        var config: [String: Any] = ["language_codes": [Lang.now.code]]
        if !words.isEmpty { config["custom_vocabulary"] = Array(words.prefix(400)) }
        return try JSONSerialization.data(withJSONObject: [
            "model": "gemini-transcribe-1", "store": false,
            "input": [["type": "audio", "data": wav(samples).base64EncodedString(), "mime_type": "audio/wav"]],
            "generation_config": ["transcription_config": config],
        ] as [String: Any])
    }

    static func parse(_ d: Data) throws -> String {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let steps = o["steps"] as? [[String: Any]] else { throw DecisionError.malformed }
        let parts = steps.filter { $0["type"] as? String ?? "model_output" == "model_output" }.flatMap { $0["content"] as? [[String: Any]] ?? [] }.compactMap { $0["text"] as? String }
        return Text.collapse(parts.joined(separator: " "))
    }

    /// 16 kHz, 16 bit, one channel.
    static func wav(_ x: [Float]) -> Data {
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let n = UInt32(x.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); put(36 + n); d.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(16_000)); put(UInt32(32_000)); put(UInt16(2)); put(UInt16(16)); d.append(contentsOf: Array("data".utf8)); put(n)
        for s in x { put(Int16(max(-1, min(1, s)) * 32_767)) }
        return d
    }
}
