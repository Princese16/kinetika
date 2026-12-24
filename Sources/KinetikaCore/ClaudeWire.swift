import Foundation

/// One line of a conversation with the Claude API. `raw`: the unchanged answer (a JSON list) when it has to be sent back exactly as it came.
public struct ClaudeTurn: Equatable, Sendable {
    public var user: Bool, text: String, image: Data?, raw: Data?
    public init(user: Bool, text: String, image: Data? = nil, raw: Data? = nil) { self.user = user; self.text = text; self.image = image; self.raw = raw }
    var json: [String: Any] {
        if let raw, let c = try? JSONSerialization.jsonObject(with: raw) as? [[String: Any]] { return ["role": user ? "user" : "assistant", "content": c] }
        var c: [[String: Any]] = [["type": "text", "text": text]]
        if let image { c.insert(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": image.base64EncodedString()]], at: 0) }
        return ["role": user ? "user" : "assistant", "content": c]
    }
}

/// How to talk to the Claude API: requests, the stream of the answer, the list of models and errors. There is neither a key nor the internet here.
public enum ClaudeWire {
    public static let version = "2026-10-21"
    /// The short names that Claude Code uses too: the choice stays the same whichever way it is connected.
    static let short = [("opus", "claude-opus-5-6"), ("sonnet", "claude-sonnet-5-6"), ("haiku", "claude-haiku-5-5"), ("fable", "claude-fable-5-2")]

    public static func model(_ name: String) -> String {
        let n = name.replacingOccurrences(of: #"\[[^\]]*\]$"#, with: "", options: .regularExpression)
        return short.first { $0.0 == n }?.1 ?? n
    }
    /// The 4.5 models do not know the thinking effort.
    static func old(_ id: String) -> Bool { id.contains("-4-5") }
    /// These do not think by themselves until asked; newer ones think on their own, and older ones cannot do it another way.
    static func asksToThink(_ id: String) -> Bool { ["opus-4-6", "opus-4-7", "opus-4-8", "sonnet-4-6"].contains { id.contains($0) } }

    /// `web`: allow searching the internet and reading pages. The service does that itself and does not touch this Mac.
    public static func body(model name: String, effort: String, system: String, turns: [ClaudeTurn], web: Bool = false, container: String? = nil) throws -> Data {
        let id = model(name)
        var o: [String: Any] = [
            "model": id, "max_tokens": 64_000, "stream": true,
            "system": [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]] as [String: Any]],
            "messages": turns.map(\.json),
            "cache_control": ["type": "ephemeral"],
        ]
        if !effort.isEmpty, !old(id) { o["output_config"] = ["effort": effort] }
        if asksToThink(id) { o["thinking"] = ["type": "adaptive"] }
        if web {
            let basic = old(id)
            o["tools"] = [["type": basic ? "web_search_20250305" : "web_search_20260318", "name": "web_search", "max_uses": 25] as [String: Any],
                          ["type": basic ? "web_fetch_20250910" : "web_fetch_20260318", "name": "web_fetch", "max_uses": 40, "max_content_tokens": 20_000] as [String: Any]]
        }
        if let container { o["container"] = container }
        return try JSONSerialization.data(withJSONObject: o)
    }

    /// A model that the key allows.
    public struct Version: Equatable, Sendable {
        public var id: String, name: String, efforts: [String]
    }
    static let levels = ["low", "medium", "high", "xhigh", "max"]
    public static func offered(_ list: [[String: Any]]) -> [Version] {
        let all: [Version] = list.compactMap { d in
            guard let id = d["id"] as? String, id.hasPrefix("claude-") else { return nil }
            let e = (d["capabilities"] as? [String: Any])?["effort"] as? [String: Any]
            let can = old(id) ? [] : levels.filter { (e?[$0] as? [String: Any])?["supported"] as? Bool ?? false }
            let name = (d["display_name"] as? String ?? id).replacingOccurrences(of: "Claude ", with: "")
            return Version(id: short.first { $0.1 == id }?.0 ?? id, name: name, efforts: can)
        }
        let first = short.compactMap { s in all.first { $0.id == s.0 } }
        return first + all.filter { v in !first.contains { $0.id == v.id } }
    }

    public enum Trouble: Equatable, Sendable {
        /// The key does not work or was deleted.
        case key
        /// The limit is reached; after how many seconds it is worth trying again.
        case limit(Double)
        /// There is no money left in the account.
        case money
        case overloaded, unavailable, other(String)
    }
    public static func trouble(_ code: Int, _ body: [String: Any]?, wait: Double? = nil) -> Trouble {
        let e = body?["error"] as? [String: Any], kind = e?["type"] as? String ?? "", m = e?["message"] as? String ?? ""
        if kind == "billing_error" || code == 402 || m.lowercased().contains("credit balance") { return .money }
        if kind == "authentication_error" || code == 401 { return .key }
        if kind == "rate_limit_error" || code == 429 { return .limit(min(600, max(5, wait ?? 60))) }
        if ["overloaded_error", "api_error", "timeout_error"].contains(kind) || code >= 500 { return .overloaded }
        if kind == "not_found_error" || code == 404 { return .unavailable }
        return .other((code > 0 ? "\(code) " : "") + Text.clip(hidden(m), 200))
    }
    /// Whatever the answer has, the key is never shown.
    public static func hidden(_ s: String) -> String { s.replacingOccurrences(of: #"sk-ant-[A-Za-z0-9_-]+"#, with: "sk-ant-…", options: .regularExpression) }

    public enum KeyKind: Equatable, Sendable { case good, plan, admin, odd }
    /// Subscription and administrator keys do not work here: Anthropic allows the first only in its own apps, and the second are far too powerful.
    public static func kind(_ key: String) -> KeyKind {
        if key.hasPrefix("sk-ant-oat") || key.hasPrefix("sk-ant-ort") { return .plan }
        if key.hasPrefix("sk-ant-admin") { return .admin }
        return key.hasPrefix("sk-ant-") && key.count > 20 && key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } ? .good : .odd
    }
}

/// Collects the answer from the events of the stream.
public struct ClaudeStream {
    public private(set) var stop = "", ended = false, container: String?
    /// How many times the internet was searched or read.
    public private(set) var lookups = 0
    public private(set) var fault: [String: Any]?
    private var usage: [String: Any] = [:]
    private var blocks: [Int: [String: Any]] = [:], partial: [Int: String] = [:]
    public init() {}

    public var used: TokenCount? { TokenCount(claude: usage) }
    public var begun: Bool { !text.isEmpty }
    private var ordered: [[String: Any]] { blocks.keys.sorted().compactMap { blocks[$0] } }
    /// The whole text of the answer without the thinking.
    public var text: String { ordered.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined() }
    /// The text after the last search: the final answer and not the notes on the way.
    public var lastText: String { ordered.reversed().prefix { ["text", "thinking"].contains($0["type"] as? String ?? "") }.reversed().compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined() }
    /// The unchanged answer: it has to be sent back so that the service continues a long search.
    public var raw: Data? { try? JSONSerialization.data(withJSONObject: ordered) }

    /// `true`: some text was added. Unknown events are skipped: new ones may appear.
    public mutating func take(_ e: [String: Any]) -> Bool {
        let i = (e["index"] as? NSNumber)?.intValue ?? 0
        switch e["type"] as? String {
        case "message_start":
            let m = e["message"] as? [String: Any]
            merge(m?["usage"] as? [String: Any])
            container = (m?["container"] as? [String: Any])?["id"] as? String ?? container
        case "content_block_start":
            guard let b = e["content_block"] as? [String: Any] else { return false }
            blocks[i] = b
            if b["type"] as? String == "server_tool_use", ["web_search", "web_fetch"].contains(b["name"] as? String ?? "") { lookups += 1 }
        case "content_block_delta":
            guard let d = e["delta"] as? [String: Any], blocks[i] != nil else { return false }
            func grow(_ k: String) { let old = blocks[i]?[k] as? String ?? ""; blocks[i]?[k] = old + (d[k] as? String ?? "") }
            switch d["type"] as? String {
            case "text_delta": grow("text"); return true
            case "thinking_delta": grow("thinking")
            case "signature_delta": blocks[i]?["signature"] = d["signature"]
            case "input_json_delta": partial[i, default: ""] += d["partial_json"] as? String ?? ""
            case "citations_delta": if let c = d["citation"] { let old = blocks[i]?["citations"] as? [Any] ?? []; blocks[i]?["citations"] = old + [c] }
            default: break
            }
        case "content_block_stop":
            if let p = partial.removeValue(forKey: i), let o = try? JSONSerialization.jsonObject(with: Data(p.utf8)) { blocks[i]?["input"] = o }
        case "message_delta":
            let d = e["delta"] as? [String: Any]
            stop = d?["stop_reason"] as? String ?? stop
            container = (d?["container"] as? [String: Any])?["id"] as? String ?? container
            merge(e["usage"] as? [String: Any])
        case "message_stop": ended = true
        case "error": fault = e
        default: break
        }
        return false
    }
    /// The later number is the total, so it replaces the earlier one and is not added.
    private mutating func merge(_ u: [String: Any]?) { for (k, v) in u ?? [:] where v is NSNumber { usage[k] = v } }
}
