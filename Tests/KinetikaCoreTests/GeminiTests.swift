import Testing
@testable import KinetikaCore

@Suite struct GeminiTests {
    init() { Lang.now = .en }
    @Test func offersOnlyKnownFreeTextModels() {
        let l: [[String: Any]] = [
            ["name": "models/gemini-3.5-flash-lite", "supportedGenerationMethods": ["generateContent"]],
            ["name": "models/gemini-4-neon", "supportedGenerationMethods": ["generateContent"]],
            ["name": "models/gemini-4-live", "supportedGenerationMethods": ["bidiGenerateContent"]],
            ["name": "models/gemini-3.8-flash", "supportedGenerationMethods": ["countTokens"]],
        ]
        #expect(GeminiWire.offered(l).map(\.id) == ["gemini-3.5-flash-lite"])
        #expect(GeminiWire.offered([]).isEmpty)
    }
    @Test func usesOnlyLevelsTheModelHas() {
        #expect(GeminiWire.level("low", for: "gemini-3.8-flash") == "LOW")
        #expect(GeminiWire.level("minimal", for: "gemini-3.8-flash") == "LOW")
        #expect(GeminiWire.level("minimal", for: "gemini-helium") == "MINIMAL")
        #expect(GeminiWire.level("max", for: "gemini-3.6-flash") == "HIGH")
        #expect(GeminiWire.level("max", for: "gemini-4-hydrogen") == "XHIGH")
        #expect(GeminiWire.level("", for: "new") == "LOW")
    }
    @Test func readsTextWithoutThoughtsAndCountsTokens() {
        let p = GeminiWire.piece(["candidates": [["content": ["parts": [["text": "thinking", "thought": true], ["text": "{\"a\""], ["text": ":1}"]]]]],
                                  "usageMetadata": ["promptTokenCount": 100, "cachedContentTokenCount": 40, "candidatesTokenCount": 5, "thoughtsTokenCount": 7]])
        #expect(p.text == "{\"a\":1}")
        #expect(p.used == TokenCount(input: 100, cached: 40, output: 12, requests: 1))
        #expect(GeminiWire.piece([:]).text.isEmpty && GeminiWire.piece([:]).used == nil)
    }
    @Test func tellsWhyItCannotWork() {
        #expect(GeminiWire.trouble(429, ["error": ["details": [["retryDelay": "34s"]]]]) == .limit(34))
        #expect(GeminiWire.trouble(429, ["error": ["details": [["violations": [["quotaId": "GenerateRequestsPerDayPerProject"]]], ["retryDelay": "5s"]]]]) == .limit(3600))
        #expect(GeminiWire.trouble(429, nil) == .limit(60))
        #expect(GeminiWire.trouble(503, nil) == .overloaded); #expect(GeminiWire.trouble(404, nil) == .unavailable)
        #expect(GeminiWire.trouble(400, ["error": ["message": "bad"]]) == .other("400 bad"))
    }
}
