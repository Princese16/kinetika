import Foundation

/// The Agent Client Protocol (agentclientprotocol.com): the common language of Grok Build, Copilot CLI and Antigravity CLI.
public enum AgentWire {
    public struct Choice: Equatable, Sendable { public var value: String, name: String; public init(value: String, name: String) { self.value = value; self.name = name } }
    /// Something that can be chosen: a model or the thinking effort. `id` nil: the older way (`session/set_model`).
    public struct Dial: Equatable, Sendable {
        public var id: String?
        public var now: String
        public var choices: [Choice]
        public init(id: String?, now: String, choices: [Choice]) { self.id = id; self.now = now; self.choices = choices }
    }

    /// What can be chosen in this conversation.
    public static func dial(_ kind: String, in r: [String: Any]) -> Dial? {
        for o in r["configOptions"] as? [[String: Any]] ?? [] where o["category"] as? String == kind || o["category"] == nil && o["id"] as? String == kind {
            guard let id = o["id"] as? String, let all = o["options"] as? [[String: Any]] else { continue }
            // The list may be divided into groups.
            let flat = all.flatMap { $0["options"] as? [[String: Any]] ?? [$0] }
            let c = flat.compactMap { d in (d["value"] as? String).map { Choice(value: $0, name: d["name"] as? String ?? $0) } }
            if !c.isEmpty { return Dial(id: id, now: o["currentValue"] as? String ?? "", choices: c) }
        }
        guard kind == "model", let m = r["models"] as? [String: Any], let l = m["availableModels"] as? [[String: Any]] else { return nil }
        let c = l.compactMap { d in (d["modelId"] as? String).map { Choice(value: $0, name: d["name"] as? String ?? $0) } }
        return c.isEmpty ? nil : Dial(id: nil, now: m["currentModelId"] as? String ?? "", choices: c)
    }

    /// The efforts under our own names ("low" … "max"), starting from the lowest.
    public static func efforts(_ d: Dial?, known: [String]) -> [String] { known.filter { k in d?.choices.contains { matches($0, k) } == true } }
    public static func value(_ effort: String, in d: Dial?) -> String? { d?.choices.first { matches($0, effort) }?.value }
    private static func matches(_ c: Choice, _ effort: String) -> Bool { c.value.lowercased() == effort || c.name.lowercased() == effort }

    public enum News: Equatable, Sendable {
        /// `id`: which message the part belongs to. A new message replaces the earlier one.
        case text(String, id: String?)
        /// The model tries to do something by itself.
        case tool(String)
        case other
    }
    public static func news(_ params: [String: Any]?) -> News {
        guard let u = params?["update"] as? [String: Any] else { return .other }
        switch u["sessionUpdate"] as? String {
        case "agent_message_chunk":
            guard let c = u["content"] as? [String: Any], let t = c["text"] as? String, !t.isEmpty else { return .other }
            return .text(t, id: u["messageId"] as? String)
        case "tool_call", "tool_call_update": return .tool(u["title"] as? String ?? u["kind"] as? String ?? "?")
        default: return .other
        }
    }

    public enum Trouble: Equatable, Sendable { case login, limit, other(String) }
    public static func trouble(_ e: [String: Any]) -> Trouble {
        let code = (e["code"] as? NSNumber)?.intValue ?? 0
        var m = e["message"] as? String ?? ""
        if let d = e["data"] as? String { m += " " + d } else if let d = e["data"] as? [String: Any], let t = (d["message"] ?? d["details"] ?? d["error"]) as? String { m += " " + t }
        let s = m.lowercased()
        if code == -32000 || ["authentication required", "auth_required", "not logged in", "not authenticated", "unauthorized", "please log in", "please sign in"].contains(where: s.contains) { return .login }
        if ["rate limit", "usage limit", "quota", "too many requests", "429", "limit reached"].contains(where: s.contains) { return .limit }
        return .other(m.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// How many tokens were used. Not every app says it; then it is guessed from the length of the text so that the daily limit works.
    public static func used(_ r: [String: Any], sent: Int, got: Int) -> TokenCount {
        let meta = r["_meta"] as? [String: Any]
        for u in [r["usage"], meta?["usage"], meta] {
            guard let u = u as? [String: Any] else { continue }
            func n(_ keys: String...) -> Int { keys.lazy.compactMap { (u[$0] as? NSNumber)?.intValue }.first ?? 0 }
            let c = TokenCount(input: n("inputTokens", "input_tokens"), cached: n("cachedReadTokens", "cacheReadTokens", "cachedInputTokens"), output: n("outputTokens", "output_tokens"), requests: 1)
            if c.total > 0 { return c }
        }
        return TokenCount(input: sent / 4 + 1, output: got / 4 + 1, requests: 1)
    }

    /// These apps are made for programming, and here only one answer is needed.
    public static let frame = "You are not working as a coding agent now. Do not use any tools, commands, files or web access: they are switched off, and trying to use one ends the conversation. Everything you need is in this message. Reply only with what the instructions below ask for, with nothing before or after it.\n\n"
    static let blind = OpenWire.blind

    /// `system` has already been given separately or is put into the first message.
    public static func prompt(system: String?, _ text: String, image: Data?, sees: Bool) -> [[String: Any]] {
        var out: [[String: Any]] = [["type": "text", "text": (system.map { frame + "<instructions>\n" + $0 + "\n</instructions>\n\n" } ?? "") + text + (image != nil && !sees ? blind : "")]]
        if let image, sees { out.append(["type": "image", "mimeType": "image/jpeg", "data": image.base64EncodedString()]) }
        return out
    }
}
