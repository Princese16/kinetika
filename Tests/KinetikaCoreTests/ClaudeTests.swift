import Foundation
import Testing
@testable import KinetikaCore
@testable import KinetikaKit

private func json(_ d: Data) throws -> [String: Any] { try #require(JSONSerialization.jsonObject(with: d) as? [String: Any]) }

@Suite struct ClaudeWireTests {
    init() { Lang.now = .en }

    @Test func shortNamesKeepWorking() {
        #expect(ClaudeWire.model("opus") == "claude-opus-5-6")
        #expect(ClaudeWire.model("haiku[1m]") == "claude-haiku-5-5")
        #expect(ClaudeWire.model("claude-sonnet-5") == "claude-sonnet-5")
    }
    @Test func bodyFitsTheModel() throws {
        let t = [ClaudeTurn(user: true, text: "hello", image: Data([1, 2]))]
        let o = try json(ClaudeWire.body(model: "opus", effort: "low", system: "s", turns: t))
        #expect(o["model"] as? String == "claude-opus-5-6" && o["stream"] as? Bool == true)
        #expect((o["output_config"] as? [String: String]) == ["effort": "low"])
        #expect(o["thinking"] == nil && o["temperature"] == nil && o["tools"] == nil)
        let c = try #require((o["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
        #expect(c.map { $0["type"] as? String } == ["image", "text"])
        let old = try json(ClaudeWire.body(model: "claude-haiku-4-5", effort: "low", system: "s", turns: t, web: true))
        #expect(old["output_config"] == nil && old["thinking"] == nil)
        #expect((old["tools"] as? [[String: Any]])?.first?["type"] as? String == "web_search_20250305")
        #expect(try json(ClaudeWire.body(model: "claude-opus-4-8", effort: "", system: "s", turns: t))["thinking"] != nil)
    }
    @Test func listShowsWhatTheKeyAllows() {
        let yes = ["supported": true], no = ["supported": false]
        let l = ClaudeWire.offered([
            ["id": "claude-opus-5-5", "display_name": "Claude Opus 5.5", "capabilities": ["effort": ["low": yes, "max": yes, "ultra": yes]]],
            ["id": "claude-haiku-5-5", "display_name": "Claude Haiku 5.5", "capabilities": ["effort": ["low": yes, "high": no]]],
            ["id": "claude-opus-5-6", "display_name": "Claude Opus 5.6"], ["id": "other"],
        ])
        #expect(l.map(\.id) == ["opus", "haiku", "claude-opus-5-5"])
        #expect(l.map(\.name) == ["Opus 5.6", "Haiku 5.5", "Opus 5.5"])
        #expect(l.map(\.efforts) == [[], ["low"], ["low", "max"]])
    }
    @Test func streamIsPutTogether() {
        var s = ClaudeStream()
        let quiet = [s.take(["type": "message_start", "message": ["usage": ["input_tokens": 10, "cache_read_input_tokens": 90, "output_tokens": 1]]]), s.take(["type": "ping"]), s.take(["type": "something_new"])]
        #expect(quiet == [false, false, false])
        _ = s.take(["type": "content_block_start", "index": 0, "content_block": ["type": "thinking", "thinking": ""]])
        _ = s.take(["type": "content_block_delta", "index": 0, "delta": ["type": "thinking_delta", "thinking": "secret"]])
        _ = s.take(["type": "content_block_start", "index": 1, "content_block": ["type": "text", "text": ""]])
        let grew = s.take(["type": "content_block_delta", "index": 1, "delta": ["type": "text_delta", "text": "{\"a\""]])
        #expect(grew)
        _ = s.take(["type": "content_block_delta", "index": 1, "delta": ["type": "text_delta", "text": ":1}"]])
        _ = s.take(["type": "message_delta", "delta": ["stop_reason": "end_turn"], "usage": ["output_tokens": 25]])
        #expect(!s.ended)
        _ = s.take(["type": "message_stop"])
        #expect(s.ended && s.stop == "end_turn" && s.text == "{\"a\":1}")
        // The last number is the total and not an addition.
        #expect(s.used == TokenCount(input: 100, cached: 90, output: 25, requests: 1))
    }
    @Test func searchIsCountedAndKept() throws {
        var s = ClaudeStream()
        _ = s.take(["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": "Searching."]])
        _ = s.take(["type": "content_block_start", "index": 1, "content_block": ["type": "server_tool_use", "id": "x", "name": "web_search", "input": [String: Any]()]])
        _ = s.take(["type": "content_block_delta", "index": 1, "delta": ["type": "input_json_delta", "partial_json": "{\"query\":"]])
        _ = s.take(["type": "content_block_delta", "index": 1, "delta": ["type": "input_json_delta", "partial_json": "\"tea\"}"]])
        _ = s.take(["type": "content_block_stop", "index": 1])
        _ = s.take(["type": "content_block_start", "index": 2, "content_block": ["type": "web_search_tool_result", "content": [Any]()]])
        _ = s.take(["type": "content_block_start", "index": 3, "content_block": ["type": "text", "text": "Found"]])
        #expect(s.lookups == 1 && s.lastText == "Found")
        let raw = try #require(s.raw), all = try #require(JSONSerialization.jsonObject(with: raw) as? [[String: Any]])
        #expect((all[1]["input"] as? [String: String]) == ["query": "tea"])
        let back = try json(ClaudeWire.body(model: "opus", effort: "", system: "s", turns: [ClaudeTurn(user: false, text: "", raw: raw)]))
        #expect(((back["messages"] as? [[String: Any]])?.first?["content"] as? [Any])?.count == 4)
    }
    @Test func troubles() {
        func e(_ t: String, _ m: String = "") -> [String: Any] { ["type": "error", "error": ["type": t, "message": m]] }
        #expect(ClaudeWire.trouble(401, e("authentication_error")) == .key)
        #expect(ClaudeWire.trouble(429, e("rate_limit_error"), wait: 12) == .limit(12))
        #expect(ClaudeWire.trouble(400, e("invalid_request_error", "Your credit balance is too low")) == .money)
        #expect(ClaudeWire.trouble(529, e("overloaded_error")) == .overloaded && ClaudeWire.trouble(0, e("overloaded_error")) == .overloaded)
        #expect(ClaudeWire.trouble(404, nil) == .unavailable)
        #expect(ClaudeWire.trouble(400, e("invalid_request_error", "bad sk-ant-api03-abc_DEF")) == .other("400 bad sk-ant-…"))
    }
    @Test func onlyOrdinaryKeysAreTaken() {
        let tail = String(repeating: "a", count: 30)
        #expect(ClaudeWire.kind("sk-ant-api03-" + tail) == .good)
        #expect(ClaudeWire.kind("sk-ant-oat01-" + tail) == .plan)
        #expect(ClaudeWire.kind("sk-ant-admin01-" + tail) == .admin)
        #expect(ClaudeWire.kind("hello") == .odd && ClaudeWire.kind("sk-ant-api03-a b" + tail) == .odd)
    }
}

/// A pretend service: nothing is sent to the internet.
private final class Fake: URLProtocol, @unchecked Sendable {
    struct Reply { var code = 200, body = "", headers: [String: String] = [:] }
    nonisolated(unsafe) static var replies: [Reply] = [], asked: [(URLRequest, [String: Any])] = []
    static let lock = NSLock()
    static func set(_ r: [Reply]) { lock.withLock { replies = r; asked = [] } }
    static var seen: [(URLRequest, [String: Any])] { lock.withLock { asked } }
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        var d = Data()
        if let s = request.httpBodyStream {
            s.open(); var b = [UInt8](repeating: 0, count: 65_536)
            while case let n = s.read(&b, maxLength: b.count), n > 0 { d.append(contentsOf: b[0..<n]) }
            s.close()
        }
        let o = (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
        let r = Self.lock.withLock { Self.asked.append((request, o)); return Self.replies.isEmpty ? Reply(code: 500) : Self.replies.removeFirst() }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: r.code, httpVersion: nil, headerFields: r.headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(r.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    static func stream(_ text: String, stop: String = "end_turn", extra: [String] = []) -> Reply {
        func q(_ s: String) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: s, options: .fragmentsAllowed), as: UTF8.self) }
        let l = [#"{"type":"message_start","message":{"usage":{"input_tokens":50,"output_tokens":1}}}"#] + extra
            + [#"{"type":"content_block_start","index":9,"content_block":{"type":"text","text":""}}"#, #"{"type":"content_block_delta","index":9,"delta":{"type":"text_delta","text":\#(q(text))}}"#,
               #"{"type":"content_block_stop","index":9}"#, #"{"type":"message_delta","delta":{"stop_reason":"\#(stop)"},"usage":{"output_tokens":7}}"#, #"{"type":"message_stop"}"#]
        return Reply(body: l.map { "event: x\ndata: \($0)\n\n" }.joined())
    }
}

@Suite(.serialized) struct ClaudeAPITests {
    init() { Lang.now = .en }
    static let key = "sk-ant-api03-" + String(repeating: "b", count: 30)
    func api() -> ClaudeAPI {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [Fake.self]
        return ClaudeAPI(key: Self.key, session: c)
    }
    let pick = ModelPick(.claude, "opus", "low")
    func brief(_ screen: String, _ request: String) -> Brief { var b = Brief(); b.app = "Safari"; b.place = "a"; b.screen = screen; b.request = request; return b }

    @Test func keyGoesOnlyIntoTheHeader() async throws {
        Fake.set([Fake.stream("fine")])
        #expect(try await ClaudePlanner(api: api()).ask(system: "s", prompt: "p", image: nil, pick: pick) == "fine")
        let (r, body) = try #require(Fake.seen.first)
        #expect(r.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(r.value(forHTTPHeaderField: "x-api-key") == Self.key && r.value(forHTTPHeaderField: "anthropic-version") == ClaudeWire.version)
        #expect(!String(describing: body).contains(Self.key))
    }
    @Test func conversationGoesOn() async throws {
        let p = ClaudePlanner(api: api()), screen = (1...40).map { "[\($0)] button “Button \($0)”" }.joined(separator: "\n")
        Fake.set([Fake.stream("one"), Fake.stream("two"), Fake.stream("three")])
        _ = try await p.follow(system: "s", brief: brief(screen, "first"), image: nil, pick: pick)
        _ = try await p.follow(system: "s", brief: brief(screen + "\n[41] button “New”", "second"), image: nil, pick: pick)
        let m = try #require(Fake.seen.last?.1["messages"] as? [[String: Any]])
        #expect(m.map { $0["role"] as? String } == ["user", "assistant", "user"])
        let last = String(describing: m[2])
        #expect(last.contains("New") && !last.contains("Button 20"))
        await p.forget()
        _ = try await p.follow(system: "s", brief: brief(screen, "third"), image: nil, pick: pick)
        #expect((Fake.seen.last?.1["messages"] as? [Any])?.count == 1)
    }
    @Test func shortTroubleIsTriedAgain() async throws {
        Fake.set([Fake.Reply(code: 529, body: #"{"type":"error","error":{"type":"overloaded_error","message":"x"}}"#), Fake.stream("fine")])
        #expect(try await ClaudePlanner(api: api()).ask(system: "s", prompt: "p", image: nil, pick: pick) == "fine")
        #expect(Fake.seen.count == 2)
    }
    @Test func badKeyAndLimitsAreNotRepeated() async throws {
        Fake.set([Fake.Reply(code: 401, body: #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#)])
        await #expect(throws: ModelError.badKey("Claude")) { try await ClaudePlanner(api: api()).ask(system: "s", prompt: "p", image: nil, pick: pick) }
        #expect(Fake.seen.count == 1)
        Fake.set([Fake.Reply(code: 429, body: #"{"type":"error","error":{"type":"rate_limit_error","message":"x"}}"#, headers: ["retry-after": "7"])])
        do { _ = try await ClaudePlanner(api: api()).ask(system: "s", prompt: "p", image: nil, pick: pick); Issue.record("should have stopped") } catch let e as ModelError {
            guard case .resting(_, 7) = e else { Issue.record("\(e)"); return }
        }
        #expect(Fake.seen.count == 1)
    }
    @Test func cutAnswerIsNotTakenAsWhole() async throws {
        let cut = Fake.Reply(body: "data: {\"type\":\"message_start\",\"message\":{}}\n\ndata: {\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}\n\ndata: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"pus\"}}\n\n")
        Fake.set([cut, Fake.stream("ne")])
        await #expect(throws: ModelError.ended("Claude")) { try await ClaudePlanner(api: api()).ask(system: "s", prompt: "p", image: nil, pick: pick) }
        // If something has already been said (and perhaps done), it is not repeated from the start.
        #expect(Fake.seen.count == 1)
    }
    @Test func pausedResearchIsResumed() async throws {
        let search = [#"{"type":"content_block_start","index":0,"content_block":{"type":"server_tool_use","id":"t","name":"web_search","input":{}}}"#]
        Fake.set([Fake.stream("more", stop: "pause_turn", extra: search), Fake.stream(#"{"say":"found","notes":"a|b\n1|2"}"#, extra: search)])
        final class N: @unchecked Sendable { var n = 0 }
        let n = N()
        let r = try await ClaudePlanner(api: api()).research("compare teas, who@sample.example", pick: pick, seconds: 20) { n.n = max(n.n, $0) }
        #expect(r.say == "found" && r.notes.count > 0 && n.n == 2)
        #expect(Fake.seen.count == 2 && !String(describing: Fake.seen[0].1).contains("sample.example"))
        #expect((Fake.seen[1].1["messages"] as? [[String: Any]])?.last?["role"] as? String == "assistant")
    }
    @Test func listChecksTheKey() async throws {
        Fake.set([Fake.Reply(body: #"{"data":[{"id":"claude-opus-5-6","display_name":"Claude Opus 5.6"}]}"#), Fake.Reply(code: 401)])
        #expect(try await api().models().map(\.model) == ["opus"])
        await #expect(throws: ModelError.badKey("Claude")) { try await api().models() }
    }
}
