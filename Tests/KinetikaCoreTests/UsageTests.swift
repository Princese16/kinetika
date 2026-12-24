import Foundation
import Testing
@testable import KinetikaCore

@Suite struct UsageTests {
    init() { Lang.now = .en }
    @Test func countsCacheOnce() {
        let c = TokenCount(claude: ["input_tokens": 10, "cache_creation_input_tokens": 200, "cache_read_input_tokens": 1000, "output_tokens": 50])
        #expect(c == TokenCount(input: 1210, cached: 1000, output: 50, requests: 1))
        let g = TokenCount(chatgpt: ["inputTokens": 1210, "cachedInputTokens": 1000, "outputTokens": 50, "totalTokens": 1260])
        #expect(g?.total == 1260)
        #expect(TokenCount(claude: nil) == nil)
        #expect(TokenCount(claude: ["input_tokens": 0, "output_tokens": 0]) == nil)
    }

    @Test func newDayStartsFromZero() throws {
        var b = UsageBook()
        let d = Date(timeIntervalSince1970: 1_800_000_000)
        b.add(TokenCount(input: 5, output: 1, requests: 1), to: "claude", at: d)
        b.add(TokenCount(input: 7, output: 1, requests: 1), to: "claude", at: d)
        #expect(b.todayTotal == 14)
        b.roll(d.addingTimeInterval(86_400))
        #expect(b.todayTotal == 0)
        #expect(b.all["claude"] == TokenCount(input: 12, output: 2, requests: 2))
        #expect(b.since == d)
        let back = try JSONDecoder().decode(UsageBook.self, from: JSONEncoder().encode(b))
        #expect(back == b)
    }
}
