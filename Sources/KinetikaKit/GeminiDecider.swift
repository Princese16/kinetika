import Foundation
import KinetikaCore
import Security

public struct GeminiDecider: Decider {
    let key: String
    let session: URLSession
    static let endpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/decisions")!

    public init(key: String, session: URLSession? = nil) {
        self.key = key
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        self.session = session ?? URLSession(configuration: c)
    }

    public func ask(_ context: String, _ questions: [DecisionQuestion]) async throws -> [String: DecisionAnswer] {
        var r = URLRequest(url: Self.endpoint)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        r.httpBody = try DecisionWire.body(context: context, questions: questions)
        for attempt in 0...1 {
            let (data, response) = try await session.data(for: r)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch code {
            case 200: return try DecisionWire.parse(data, questions: questions)
            case 401, 403: throw DecisionError.badKey
            case 400 where String(decoding: data, as: UTF8.self).contains("API_KEY_INVALID") || String(decoding: data, as: UTF8.self).contains("API key not valid"): throw DecisionError.badKey
            case 429: throw DecisionError.limit
            case 500... where attempt == 0: try await Task.sleep(for: .milliseconds(300))
            default: throw DecisionError.http(code)
            }
        }
        throw DecisionError.malformed
    }

    /// Whether the key works: one small question.
    public func check() async throws {
        _ = try await ask("Labas.", [DecisionQuestion("ok", "Is this text a greeting?")])
    }
}

/// API keys are kept only in the Mac's keychain.
public enum KeyStore {
    public enum Slot: String, Sendable { case gemini, claude, openai, openrouter, deepseek, ollama, lmstudio, custom }
    static func base(_ s: Slot) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "io.github.kinetika-mac.app", kSecAttrAccount as String: s.rawValue] }

    public static func load(_ s: Slot) -> String? {
        var q = base(s)
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    @discardableResult public static func save(_ key: String?, _ s: Slot) -> Bool {
        SecItemDelete(base(s) as CFDictionary)
        guard let key, !key.isEmpty else { return true }
        var q = base(s)
        q[kSecValueData as String] = Data(key.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}
