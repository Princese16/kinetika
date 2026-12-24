import Foundation

/// How to talk to Google Gemini: which models to offer, how to read the answer and the errors.
public enum GeminiWire {
    public struct Version: Equatable, Sendable {
        public var id: String, name: String, levels: [String]
        public init(_ id: String, _ name: String, _ levels: [String]) { self.id = id; self.name = name; self.levels = levels }
    }
    /// The free text models and their thinking efforts according to Google's description (2026-12-22).
    /// The paid ones (Neon, Carbon, 3.1 Pro) are not offered: they would not work without paying.
    public static let free: [Version] = [
        .init("gemini-3.8-flash", "Gemini 3.8 Flash", ["low", "medium", "high"]),
        .init("gemini-3.6-flash", "Gemini 3.6 Flash", ["minimal", "low", "medium", "high"]),
        .init("gemini-3.5-flash-lite", "Gemini 3.5 Flash-Lite", ["minimal", "low", "medium", "high"]),
        .init("gemini-4-hydrogen", "Gemini 4 Hydrogen", ["low", "medium", "high", "xhigh"]),
        .init("gemini-helium", "Gemini Helium", ["minimal", "low", "medium", "high", "xhigh"]),
        .init("gemini-3.1-flash-lite", "Gemini 3.1 Flash-Lite", ["minimal", "low", "medium", "high"]),
        .init("gemini-3-flash-preview", "Gemini 3 Flash", ["minimal", "low", "medium", "high"]),
    ]

    /// Keeps from Google's list those that this key allows and that are known to be free.
    public static func offered(_ list: [[String: Any]]) -> [Version] {
        let there = Set(list.filter { ($0["supportedGenerationMethods"] as? [String])?.contains("generateContent") == true }
            .compactMap { ($0["name"] as? String)?.replacingOccurrences(of: "models/", with: "") })
        return free.filter { there.contains($0.id) }
    }

    /// The nearest effort that the model really knows.
    public static func level(_ effort: String, for model: String) -> String {
        let can = free.first { $0.id == model }?.levels ?? ["low", "medium", "high"]
        if can.contains(effort) { return effort.uppercased() }
        return (effort == "minimal" || effort.isEmpty ? can[0] : can.last!).uppercased()
    }

    /// One part of the answer: the visible text (without the thinking) and the tokens.
    public static func piece(_ o: [String: Any]) -> (text: String, used: TokenCount?) {
        let parts = (((o["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? []
        return (parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined(), TokenCount(gemini: o["usageMetadata"] as? [String: Any]))
    }

    public enum Trouble: Equatable, Sendable {
        /// The limit is reached; after how many seconds it is worth trying again.
        case limit(Double)
        case overloaded, unavailable, other(String)
    }
    public static func trouble(_ code: Int, _ body: [String: Any]?) -> Trouble {
        let e = body?["error"] as? [String: Any]
        switch code {
        case 429:
            let raw = String(describing: e?["details"] ?? "")
            if raw.contains("PerDay") { return .limit(3600) }
            let wait = (e?["details"] as? [[String: Any]])?.compactMap { ($0["retryDelay"] as? String).flatMap { Double($0.dropLast()) } }.first ?? 60
            return .limit(min(600, max(20, wait)))
        case 500, 502, 503, 504: return .overloaded
        case 403, 404: return .unavailable
        default: return .other("\(code) " + Text.clip(e?["message"] as? String ?? "", 160))
        }
    }
}

public extension TokenCount {
    /// Google counts the thinking separately from the answer.
    init?(gemini u: [String: Any]?) {
        guard let u else { return nil }
        func n(_ k: String) -> Int { (u[k] as? NSNumber)?.intValue ?? 0 }
        self.init(input: n("promptTokenCount"), cached: n("cachedContentTokenCount"), output: n("candidatesTokenCount") + n("thoughtsTokenCount"), requests: 1)
        if total == 0 { return nil }
    }
}
