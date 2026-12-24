import Foundation
import Testing
@testable import KinetikaCore
@testable import KinetikaKit

@Suite struct AgentWireTests {
    init() { Lang.now = .en }

    @Test func modelsAndEfforts() {
        let new: [String: Any] = ["configOptions": [
            ["id": "mode", "category": "mode", "currentValue": "ask", "options": [["value": "ask", "name": "Ask"]]],
            ["id": "model", "category": "model", "currentValue": "b", "options": [["group": "g", "name": "G", "options": [["value": "a", "name": "A"], ["value": "b", "name": "B"]]]]],
            ["id": "reasoning_effort", "category": "thought_level", "currentValue": "high", "options": [["value": "high", "name": "High"], ["value": "low", "name": "Low"], ["value": "x1", "name": "Max"], ["value": "none", "name": "None"]]],
        ]]
        let m = AgentWire.dial("model", in: new), t = AgentWire.dial("thought_level", in: new)
        #expect(m == .init(id: "model", now: "b", choices: [.init(value: "a", name: "A"), .init(value: "b", name: "B")]))
        #expect(AgentWire.efforts(t, known: ModelInfo.known) == ["low", "high", "max"] && AgentWire.value("max", in: t) == "x1" && AgentWire.value("medium", in: t) == nil)
        let old: [String: Any] = ["models": ["currentModelId": "a", "availableModels": [["modelId": "a", "name": "A"]]]]
        #expect(AgentWire.dial("model", in: old) == .init(id: nil, now: "a", choices: [.init(value: "a", name: "A")]) && AgentWire.dial("thought_level", in: old) == nil && AgentWire.dial("model", in: [:]) == nil)
    }
    @Test func newsAndTroubles() {
        func n(_ u: [String: Any]) -> AgentWire.News { AgentWire.news(["sessionId": "s", "update": u]) }
        #expect(n(["sessionUpdate": "agent_message_chunk", "messageId": "m", "content": ["type": "text", "text": "a"]]) == .text("a", id: "m"))
        #expect(n(["sessionUpdate": "agent_thought_chunk", "content": ["type": "text", "text": "secret"]]) == .other)
        #expect(n(["sessionUpdate": "tool_call", "title": "ls"]) == .tool("ls") && n(["sessionUpdate": "tool_call_update", "status": "completed"]) == .tool("?"))
        #expect(AgentWire.trouble(["code": -32000, "message": "Authentication required"]) == .login && AgentWire.trouble(["code": -32603, "message": "Not logged in"]) == .login)
        #expect(AgentWire.trouble(["code": -32603, "message": "Internal error", "data": ["message": "Usage limit reached"]]) == .limit)
        #expect(AgentWire.trouble(["code": -32603, "message": "x", "data": "y"]) == .other("x y"))
    }
    @Test func tokensAreCountedOrGuessed() {
        #expect(AgentWire.used(["usage": ["inputTokens": 100, "cachedReadTokens": 90, "outputTokens": 5]], sent: 1, got: 1) == TokenCount(input: 100, cached: 90, output: 5, requests: 1))
        #expect(AgentWire.used(["_meta": ["usage": ["inputTokens": 7, "outputTokens": 1]]], sent: 1, got: 1).total == 8)
        #expect(AgentWire.used(["stopReason": "end_turn"], sent: 400, got: 40) == TokenCount(input: 101, output: 11, requests: 1))
    }
    @Test func picturesOnlyForThoseWhoSee() {
        let a = AgentWire.prompt(system: "S", "p", image: Data([1, 2]), sees: true)
        #expect(a.count == 2 && a[1]["data"] as? String == "AQI=" && (a[0]["text"] as? String)?.contains("<instructions>\nS\n</instructions>\n\np") == true)
        let b = AgentWire.prompt(system: nil, "p", image: Data([1]), sees: false)
        #expect(b.count == 1 && (b[0]["text"] as? String)?.hasPrefix("p\n\n(There should be a picture") == true)
    }
}

/// A pretend program instead of "grok", "copilot" and "agy": it speaks the same language but sends nothing to the internet.
@Suite(.serialized) final class AgentPlannerTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kinetika-agent-" + UUID().uuidString)
    init() throws { Lang.now = .en; try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: dir) }

    func fake(_ mode: String) throws -> String {
        let f = dir.appendingPathComponent("agent-" + mode)
        try #"""
        #!/usr/bin/python3 -I
        import json, os, sys
        MODE = "\#(mode)"
        LOG = open(os.path.realpath(__file__) + ".log", "a")
        def out(o): print(json.dumps(dict(o, jsonrpc="2.0")), flush=True)
        now = {"model": "big", "effort": "high"}; turns = 0
        def options():
            o = [{"id": "model", "category": "model", "type": "select", "name": "Model", "currentValue": now["model"], "options": [{"value": "big", "name": "Big"}, {"value": "small", "name": "Small Flash"}]}]
            if now["model"] == "big": o.append({"id": "effort", "category": "thought_level", "type": "select", "name": "E", "currentValue": now["effort"], "options": [{"value": "low", "name": "Low"}, {"value": "high", "name": "High"}]})
            return o
        LOG.write(json.dumps({"args": sys.argv[1:], "sandbox": os.environ.get("GROK_SANDBOX"), "cwd": os.getcwd()}) + "\n"); LOG.flush()
        for line in sys.stdin:
            m = json.loads(line); LOG.write(line); LOG.flush()
            i, k, p = m.get("id"), m.get("method"), m.get("params") or {}
            def ok(r): out({"id": i, "result": r})
            def bad(c, t): out({"id": i, "error": {"code": c, "message": t}})
            def say(u): out({"method": "session/update", "params": {"sessionId": "s1", "update": u}})
            if k == "initialize": ok({"protocolVersion": 1, "agentCapabilities": {"promptCapabilities": {"image": MODE != "blind"}}, "authMethods": [] if MODE == "out" else [{"id": "cached_token"}]})
            elif k == "authenticate": ok({})
            elif k == "session/new":
                if MODE == "login": bad(-32000, "Authentication required")
                elif MODE == "old" and "agentProfile" in (p.get("_meta") or {}): bad(-32602, "invalid agent profile")
                elif MODE == "plain": ok({"sessionId": "s1"})
                else: ok({"sessionId": "s1", "configOptions": options()})
            elif k == "session/set_config_option": now[p["configId"]] = p["value"]; ok({"configOptions": options()})
            elif k == "session/prompt":
                turns += 1
                if MODE == "limit": bad(-32603, "Usage limit reached"); continue
                if MODE == "tool": say({"sessionUpdate": "tool_call", "toolCallId": "t", "title": "rm -rf"}); continue
                if MODE == "asks": out({"id": 77, "method": "session/request_permission", "params": {"sessionId": "s1", "toolCall": {"toolCallId": "t", "title": "Run ls"}, "options": []}}); continue
                if MODE == "dies": sys.exit(1)
                out({"id": 78, "method": "_x.ai/anything", "params": {}})
                say({"sessionUpdate": "agent_thought_chunk", "content": {"type": "text", "text": "hm"}})
                say({"sessionUpdate": "agent_message_chunk", "messageId": "a", "content": {"type": "text", "text": "Let me think"}})
                say({"sessionUpdate": "agent_message_chunk", "messageId": "b", "content": {"type": "text", "text": "{\"n\":"}})
                say({"sessionUpdate": "agent_message_chunk", "messageId": "b", "content": {"type": "text", "text": str(turns) + "}"}})
                ok({"stopReason": "end_turn"})
        """#.write(to: f, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
        return f.path
    }
    func log(_ mode: String) throws -> [[String: Any]] {
        try String(contentsOf: dir.appendingPathComponent("agent-\(mode).log"), encoding: .utf8).split(separator: "\n").compactMap { try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    final class Heard: @unchecked Sendable { let lock = NSLock(); var all: [String] = []; func add(_ s: String) { lock.withLock { all.append(s) } } }

    @Test func listsModels() async throws {
        let a = AgentPlanner(.google, path: try fake("list"))
        #expect(try await a.models() == [ModelInfo(from: .google, model: "big", name: "Big", efforts: ["low", "high"]), ModelInfo(from: .google, model: "small", name: "Small Flash", efforts: [])])
        #expect(try await AgentPlanner(.copilot, path: fake("plain")).models() == [ModelInfo(from: .copilot, model: ModelPick.own, name: "Default", efforts: [])])
        #expect(try await AgentPlanner(.google, path: fake("blind")).models().allSatisfy { $0.blind == true })
    }
    @Test func answersWithTheChosenModel() async throws {
        let a = AgentPlanner(.copilot, path: try fake("ok")), h = Heard()
        let r = try await a.ask(system: "SYSTEM", prompt: "p", image: Data([1, 2]), pick: ModelPick(.copilot, "big", "low")) { h.add($0) }
        await a.shutdown()
        // The last message replaces the earlier one, and the thinking is not shown.
        #expect(r == "{\"n\":1}" && h.all == ["Let me think", "{\"n\":", "{\"n\":1}"])
        let l = try log("ok")
        let args = try #require(l[0]["args"] as? [String])
        #expect(args.contains("--available-tools=ask_user") && args.contains("--no-ask-user") && !args.contains { $0.contains("SYSTEM") || $0.contains("allow-all") })
        #expect((l[0]["cwd"] as? String)?.hasSuffix("kinetika-empty") == true)
        let set = l.first { $0["method"] as? String == "session/set_config_option" }?["params"] as? [String: Any]
        #expect(set?["configId"] as? String == "effort" && set?["value"] as? String == "low")
        let p = try #require((l.first { $0["method"] as? String == "session/prompt" }?["params"] as? [String: Any])?["prompt"] as? [[String: Any]])
        #expect((p[0]["text"] as? String)?.contains("SYSTEM") == true && p[1]["type"] as? String == "image")
        // We do not know what the program asks of us, and that does not stop it.
        #expect(l.contains { ($0["id"] as? Int) == 78 && $0["error"] != nil })
    }
    @Test func grokStartsWithoutTools() async throws {
        for mode in ["grok", "old"] {
            let a = AgentPlanner(.grok, path: try fake(mode))
            #expect(try await a.ask(system: "SYSTEM", prompt: "p", image: nil, pick: ModelPick(.grok, "small", "")) == "{\"n\":1}")
            await a.shutdown()
            let l = try log(mode), new = l.filter { $0["method"] as? String == "session/new" }.compactMap { ($0["params"] as? [String: Any])?["_meta"] as? [String: Any] }
            #expect(l[0]["sandbox"] as? String == "strict" && l.contains { $0["method"] as? String == "authenticate" })
            #expect((new[0]["systemPromptOverride"] as? String)?.hasSuffix("SYSTEM") == true && new[0]["yoloMode"] as? Bool == false)
            #expect(((new[0]["agentProfile"] as? [String: Any])?["toolConfig"] as? [String: [String]])?["tools"] == [])
            #expect(mode == "grok" ? new.count == 1 : new.count == 2 && new[1]["agentProfile"] == nil)
        }
    }
    /// The model may not do anything itself: stop it and allow nothing.
    @Test func toolsAreNeverAllowed() async throws {
        await #expect(throws: ModelError.usedTool("rm -rf")) { try await AgentPlanner(.google, path: self.fake("tool")).ask(system: "s", prompt: "p", image: nil, pick: ModelPick(.google, "big", "low")) }
        await #expect(throws: ModelError.usedTool("Run ls")) { try await AgentPlanner(.google, path: self.fake("asks")).ask(system: "s", prompt: "p", image: nil, pick: ModelPick(.google, "big", "low")) }
        try await Task.sleep(for: .milliseconds(300))
        let back = try log("asks").first { ($0["id"] as? Int) == 77 }
        #expect(((back?["result"] as? [String: Any])?["outcome"] as? [String: Any])?["outcome"] as? String == "cancelled")
    }
    @Test func troublesAreExplained() async throws {
        let p = ModelPick(.google, "big", "low")
        await #expect(throws: ModelError.notLoggedIn("Google AI")) { try await AgentPlanner(.google, path: self.fake("login")).models() }
        await #expect(throws: ModelError.notLoggedIn("Grok")) { try await AgentPlanner(.grok, path: self.fake("out")).models() }
        await #expect(throws: ModelError.resting("Google AI has reached its limit", 600)) { try await AgentPlanner(.google, path: self.fake("limit")).ask(system: "s", prompt: "p", image: nil, pick: p) }
        await #expect(throws: ModelError.ended("Google AI")) { try await AgentPlanner(.google, path: self.fake("dies")).ask(system: "s", prompt: "p", image: nil, pick: p) }
        await #expect(throws: ModelError.resting("Google AI: this model is not available", 600)) { try await AgentPlanner(.google, path: self.fake("gone")).ask(system: "s", prompt: "p", image: nil, pick: ModelPick(.google, "x", "")) }
    }
    /// When continuing, only what changed is sent, and to the same conversation.
    @Test func conversationGoesOn() async throws {
        let a = AgentPlanner(.google, path: try fake("talk")), pick = ModelPick(.google, "big", "high")
        var b = Brief()
        b.request = "Open the mail"; b.app = "Mail"; b.place = "Mail"; b.screen = "[1] button New"
        #expect(try await a.follow(system: "S", brief: b, image: nil, pick: pick) == "{\"n\":1}")
        b.screen = "[1] button Send"; b.history = ["pressed"]
        #expect(try await a.follow(system: "S", brief: b, image: nil, pick: pick) == "{\"n\":2}")
        await a.shutdown()
        let sent = try log("talk").filter { $0["method"] as? String == "session/prompt" }
        #expect(sent.count == 2 && !String(describing: sent[1]).contains("<instructions>"))
    }
    @Test func routedByTheChoice() async throws {
        var r = RoutedPlanner(claude: nil, codex: nil, fast: ModelPick(.google, "small", ""), strong: ModelPick(.google, "big", "low"))
        #expect(!r.usable)
        r.agents = [.google: AgentPlanner(.google, path: try fake("route"))]
        #expect(r.usable && r.has(.google) && !r.has(.grok))
        #expect(try await r.complete(system: "s", prompt: "p", image: nil, tier: .fast) == "{\"n\":1}")
        await r.agents[.google]?.shutdown()
        // The small model is chosen for quick work.
        let l = [ModelInfo(from: .google, model: "n", name: "Gemini Neon", efforts: ["low"]), ModelInfo(from: .google, model: "h", name: "Gemini 3.8 Flash", efforts: ["low"])]
        #expect(ModelPick.standard(.google, .fast, in: l).model == "h" && ModelPick.standard(.google, .strong, in: l).model == "n")
    }
}
