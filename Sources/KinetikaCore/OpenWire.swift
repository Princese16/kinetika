import Foundation

/// The common Chat Completions language understood by OpenAI, OpenRouter, DeepSeek, Ollama, LM Studio and many others.
public enum OpenWire {
    /// What some model may not know. Learned from its own answer and then no longer sent.
    public enum Extra: String, CaseIterable, Sendable { case effort, json, usage, image }

    public static func body(model: String, system: String, prompt: String, image: Data?, effort: String, without: Set<Extra> = []) throws -> Data {
        var said: Any = prompt
        if let image {
            said = without.contains(.image) ? prompt + blind
                : [["type": "text", "text": prompt], ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + image.base64EncodedString()]]] as [[String: Any]]
        }
        var o: [String: Any] = ["model": model, "stream": true, "messages": [["role": "system", "content": system], ["role": "user", "content": said]] as [[String: Any]]]
        if !effort.isEmpty, !without.contains(.effort) { o["reasoning_effort"] = effort }
        // This mode is allowed only when the instructions also mention JSON. What the user said or a file name does not count.
        if !without.contains(.json), system.lowercased().contains("json") { o["response_format"] = ["type": "json_object"] }
        if !without.contains(.usage) { o["stream_options"] = ["include_usage": true] }
        return try JSONSerialization.data(withJSONObject: o, options: .sortedKeys)
    }
    static let blind = "\n\n(There should be a picture here, but this model cannot see pictures. Work from the text and do not ask to look.)"

    // MARK: The answer

    public struct Piece: Equatable, Sendable { public var text = "", used: TokenCount?, stop = "" }
    public static func piece(_ o: [String: Any]) -> Piece {
        var p = Piece()
        if let c = (o["choices"] as? [[String: Any]])?.first {
            let d = c["delta"] as? [String: Any] ?? c["message"] as? [String: Any]
            p.text = d?["content"] as? String ?? (d?["content"] as? [[String: Any]])?.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined() ?? ""
            p.stop = c["finish_reason"] as? String ?? ""
        }
        if let u = o["usage"] as? [String: Any] {
            func n(_ d: [String: Any]?, _ k: String) -> Int { (d?[k] as? NSNumber)?.intValue ?? 0 }
            let t = TokenCount(input: n(u, "prompt_tokens"), cached: n(u["prompt_tokens_details"] as? [String: Any], "cached_tokens"), output: n(u, "completion_tokens"), requests: 1)
            if t.total > 0 { p.used = t }
        }
        return p
    }
    /// Local models sometimes write their thinking into the answer itself.
    public static func answer(_ s: String) -> String {
        guard let a = s.range(of: "<think>"), s[..<a.lowerBound].allSatisfy(\.isWhitespace) else { return s }
        guard let b = s.range(of: "</think>") else { return "" }
        return String(s[b.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Errors

    public enum Trouble: Equatable, Sendable { case key, limit(Double), money, overloaded, unavailable, extra(Extra), other(String) }
    public static func trouble(_ code: Int, _ body: [String: Any]?, wait: Double? = nil, key: String = "") -> Trouble {
        let e = body?["error"] as? [String: Any]
        let m = e?["message"] as? String ?? body?["error"] as? String ?? body?["message"] as? String ?? "", low = m.lowercased()
        let kind = [e?["type"], e?["code"], e?["param"]].compactMap { $0 as? String }.joined(separator: " ").lowercased()
        let code = code > 0 ? code : (e?["code"] as? NSNumber)?.intValue ?? 0
        if code == 402 || ["insufficient_quota", "credit_balance", "spend_limit", "billing"].contains(where: kind.contains) || low.contains("insufficient balance") || low.contains("insufficient credits") { return .money }
        if code == 401 || kind.contains("invalid_api_key") { return .key }
        if code == 429 { return .limit(min(600, max(5, wait ?? 60))) }
        if code >= 500 { return .overloaded }
        if [400, 404, 415, 422].contains(code) {
            // The service says what it does not understand: leave that part out and ask again.
            let t = kind + " " + low
            if ["reasoning_effort", "reasoning effort", "reasoning.effort", "does not support thinking", "thinking"].contains(where: t.contains) { return .extra(.effort) }
            if ["response_format", "json_object", "json mode"].contains(where: t.contains) { return .extra(.json) }
            if ["stream_options", "include_usage"].contains(where: t.contains) { return .extra(.usage) }
            if ["image", "vision", "multimodal"].contains(where: t.contains) { return .extra(.image) }
        }
        if code == 404 || kind.contains("model_not_found") { return .unavailable }
        return .other((code > 0 ? "\(code) " : "") + Text.clip(hidden(m, key), 200))
    }
    /// Whatever the answer has, the key is never shown.
    static func hidden(_ s: String, _ key: String) -> String {
        (key.count > 5 ? s.replacingOccurrences(of: key, with: "…") : s).replacingOccurrences(of: #"\b(sk|gsk|xai)-[A-Za-z0-9_*-]{4,}"#, with: "$1-…", options: .regularExpression)
    }

    // MARK: Models

    public struct Version: Equatable, Sendable { public var id: String, name: String, efforts: [String], blind: Bool }
    static let levels = ["minimal", "low", "medium", "high", "xhigh", "max"]
    private static func strings(_ v: Any?) -> [String] { v as? [String] ?? [] }
    private static func born(_ m: [String: Any]) -> Double { (m["created"] as? NSNumber)?.doubleValue ?? 0 }

    /// OpenAI's list also has voice, drawing and old models: keep only those that can hold a conversation.
    public static func openai(_ l: [[String: Any]]) -> [Version] {
        let not = ["audio", "realtime", "image", "transcribe", "tts", "search", "embedding", "codex", "cyber", "-pro", "instruct", "chat"]
        return l.sorted { born($0) > born($1) }.compactMap { m -> Version? in
            guard let id = m["id"] as? String, id.hasPrefix("gpt-"), let n = id.dropFirst(4).first?.wholeNumberValue, n >= 5, !not.contains(where: id.contains),
                  id.range(of: #"-\d{4}(-\d{2}-\d{2})?$"#, options: .regularExpression) == nil else { return nil }
            return Version(id: id, name: "GPT-" + id.dropFirst(4).split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " "), efforts: ["low", "medium", "high", "xhigh"], blind: false)
        }.prefix(12).map { $0 }
    }

    /// OpenRouter has hundreds of models: for each maker keep a few of the newest that suit this work.
    public static func openrouter(_ l: [[String: Any]], each: Int = 6) -> [Version] {
        var count: [String: Int] = [:]
        return l.sorted { born($0) > born($1) }.compactMap { m -> (String, Version)? in
            guard let id = m["id"] as? String, let maker = id.split(separator: "/").first.map(String.init), id.contains("/"), !id.hasPrefix("~"), !id.contains(":") || id.hasSuffix(":free"),
                  id.range(of: #"-\d{4,8}$"#, options: .regularExpression) == nil else { return nil }
            let a = m["architecture"] as? [String: Any], can = strings(m["supported_parameters"]), into = strings(a?["input_modalities"])
            guard strings(a?["output_modalities"]) == ["text"], into.contains("text"), can.contains("response_format"), (m["context_length"] as? NSNumber)?.intValue ?? 0 >= 60_000 else { return nil }
            count[maker, default: 0] += 1
            guard count[maker]! <= each else { return nil }
            return (maker, Version(id: id, name: m["name"] as? String ?? id, efforts: can.contains("reasoning_effort") ? ["low", "medium", "high"] : [], blind: !into.contains("image")))
        }.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// Others: show what they say about themselves.
    public static func plain(_ l: [[String: Any]]) -> [Version] {
        l.compactMap { m -> Version? in
            guard let id = m["id"] as? String, !id.isEmpty, !id.contains("|"), !["embed", "whisper", "rerank", "tts", "transcribe"].contains(where: id.lowercased().contains) else { return nil }
            let into = strings(m["input_modalities"]), e = strings((m["effort"] as? [String: Any])?["supported_levels"])
            return Version(id: id, name: id, efforts: levels.filter(e.contains), blind: !into.isEmpty && !into.contains("image"))
        }.prefix(60).map { $0 }
    }

    // MARK: An own address

    /// "localhost:8000" → "http://localhost:8000/v1". nil: the address does not work. Without encryption only this Mac and the home network are allowed, so that the key does not travel in the open.
    public static func address(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count < 300, !s.contains(where: \.isWhitespace) else { return nil }
        if !s.contains("://") {
            let host = URLComponents(string: "http://" + s)?.host ?? ""
            s = (near(host) ? "http://" : "https://") + s
        }
        guard var c = URLComponents(string: s), let scheme = c.scheme?.lowercased(), let host = c.host, !host.isEmpty, c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              scheme == "https" || scheme == "http" && near(host) else { return nil }
        c.scheme = scheme
        var p = c.path
        while p.hasSuffix("/") { p.removeLast() }
        for end in ["/chat/completions", "/models", "/responses"] where p.hasSuffix(end) { p.removeLast(end.count) }
        c.path = p.isEmpty ? "/v1" : p
        return c.url
    }
    public static func near(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h.hasSuffix(".localhost") || h.hasSuffix(".local") || h == "::1" { return true }
        let p = h.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard p.count == 4, !p.contains(nil) else { return false }
        return p[0] == 127 || p[0] == 10 || p[0] == 192 && p[1] == 168 || p[0] == 172 && (16...31).contains(p[1]!)
    }
}
