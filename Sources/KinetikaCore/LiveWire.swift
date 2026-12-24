import Foundation

/// The messages used to talk to Google's live speech recognition.
public enum LiveWire {
    static let model = "models/gemini-transcribe-live-1"

    public static func setup(_ words: [String]) -> String {
        var heard: [String: Any] = ["languageCodes": [Lang.now.code]]
        if !words.isEmpty { heard["customVocabulary"] = words }
        let o: [String: Any] = ["setup": [
            "model": model, "generationConfig": ["responseModalities": ["TEXT"]], "inputAudioTranscription": heard,
            "realtimeInputConfig": ["automaticActivityDetection": ["disabled": true]],
        ] as [String: Any]]
        return String(decoding: (try? JSONSerialization.data(withJSONObject: o)) ?? Data(), as: UTF8.self)
    }

    public enum Heard: Equatable, Sendable { case ready, guess(String), said(String), complete, leaving }

    public static func parse(_ d: Data) -> [Heard] {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
        func at(_ o: [String: Any], _ a: String, _ b: String) -> Any? { o[a] ?? o[b] }
        var out: [Heard] = []
        if at(o, "setupComplete", "setup_complete") != nil { out.append(.ready) }
        if at(o, "goAway", "go_away") != nil { out.append(.leaving) }
        if let c = at(o, "serverContent", "server_content") as? [String: Any] {
            if let t = at(c, "interimInputTranscription", "interim_input_transcription") as? [String: Any] { out.append(.guess(t["text"] as? String ?? "")) }
            if let t = at(c, "inputTranscription", "input_transcription") as? [String: Any] { out.append(.said(t["text"] as? String ?? "")) }
            if at(c, "turnComplete", "turn_complete") as? Bool == true || at(c, "generationComplete", "generation_complete") as? Bool == true { out.append(.complete) }
        }
        return out
    }
}

/// The text of one sentence: the final parts and a guess that still changes.
public struct LiveText: Sendable {
    private var said = "", hunch = "", first = ""
    public init() {}
    public var text: String { Text.collapse(said + " " + hunch) }

    /// A new guess. nil: not reliable yet. In silence the service sometimes makes things up, so the beginning has to repeat twice.
    public mutating func guess(_ t: String) -> String? {
        guard !t.contains("**"), !t.contains("    *") else { return nil }
        let f = Text.words(said + " " + t).first ?? "", sure = !f.isEmpty && f == first
        first = f
        guard sure else { return nil }
        hunch = t
        return text
    }
    public mutating func say(_ t: String) { said += " " + t; hunch = "" }
}
