import Foundation
import KinetikaCore

/// A ChatGPT subscription through the official Codex (`codex app-server`). Here the model only writes an answer: all tools are turned off.
public actor CodexPlanner {
    static let off = [
        "shell_tool", "unified_exec", "apps", "plugins", "remote_plugin", "hooks", "browser_use", "in_app_browser", "computer_use", "image_generation",
        "multi_agent", "code_mode_host", "goals", "tool_suggest", "view_image", "sleep_tool",
    ]
    static let harmless: Set<String> = ["userMessage", "agentMessage", "reasoning", "plan", "contextCompaction"]

    private var ready: CodexSession?
    /// A conversation that can be continued: the model has already seen the screen, so it is enough to say what changed.
    private struct Talk { var session: CodexSession, thread: String, system: String, brief: Brief, at: Date }
    private var talks: [String: Talk] = [:]
    private var addOns: [String]?

    public init() {}

    public static func locate() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex", home + "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                "/opt/homebrew/bin/codex", "/usr/local/bin/codex", home + "/.local/bin/codex"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func loggedIn() async -> Bool {
        guard let p = locate(), let r = await LineProcess.run(p, ["login", "status"]) else { return false }
        return r.code == 0 && r.out.contains("ChatGPT")
    }

    /// Keeps one connection ready for the next request. Every request has its own process, so a stopped task does not disturb a new one.
    public func warmUp() async {
        guard ready == nil, let s = try? await open() else { return }
        if ready == nil { ready = s } else { s.stop() }
    }

    public func shutdown() { ready?.stop(); ready = nil; forget() }
    /// Conversations are ended: the next request will start anew.
    public func forget() { for t in talks.values { t.session.stop() }; talks = [:] }
    private func tidy() { for (k, t) in talks where Date().timeIntervalSince(t.at) > TalkLimit.idle { t.session.stop(); talks[k] = nil } }

    private func open() async throws -> CodexSession {
        guard let path = Self.locate() else { throw ModelError.notInstalled("Codex") }
        if addOns == nil { addOns = await Self.addOns(path) }
        var args = ["app-server"]
        for f in Self.off { args += ["--disable", f] }
        args += ["-c", "web_search=\"disabled\""]
        // The user's Codex add-ons (MCP) are not needed by this app: each is turned off separately.
        for name in addOns ?? [] { args += ["-c", "mcp_servers.\(name).enabled=false"] }
        let s = CodexSession(try LineProcess(path, args))
        do { try await withTimeout(15) { try await s.start() } } catch { s.stop(); throw error }
        return s
    }

    /// Which versions and efforts this subscription allows. Uses no tokens.
    public func models() async -> [ModelInfo] {
        guard let s = try? await open() else { return [] }
        defer { s.stop() }
        return (try? await withTimeout(15) { try await s.models() }) ?? []
    }

    /// Continues a conversation or starts a new one if the screen is completely different or the conversation is too long or broken off.
    public func follow(system: String, brief: Brief, image: Data?, pick: ModelPick, partial: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        let begun = Flagged()
        let heard: @Sendable (String) -> Void = { begun.raise(); partial($0) }
        // The conversation is taken out of the list: after an interruption or a failure it does not come back.
        let key = pick.model + "|" + brief.place
        if let t = talks.removeValue(forKey: key) {
            if t.session.running, t.system == system, Date().timeIntervalSince(t.at) < TalkLimit.idle, t.session.size < TalkLimit.size, let more = brief.after(t.brief) ?? (t.session.size < TalkLimit.short ? brief.anew(t.brief) : nil) {
                do {
                    let r = try await withTimeout(pick.patience) { try await t.session.turn(t.thread, prompt: more, image: image, pick: pick, again: true, partial: heard) }
                    keep(Talk(session: t.session, thread: t.thread, system: system, brief: brief, at: Date()), for: key)
                    return r
                } catch {
                    t.session.stop()
                    // Only the connection was lost and the model has not answered anything yet: ask the same again.
                    guard case ModelError.ended = error, !begun.on, !Task.isCancelled else { throw error }
                }
            } else { t.session.stop() }
        }
        let s: CodexSession
        if let r = ready, r.running { s = r; ready = nil } else { s = try await open() }
        defer { Task { await self.warmUp() } }
        do {
            let (thread, r) = try await withTimeout(pick.patience) { () -> (String, String) in
                let t = try await s.begin(system: system, pick: pick)
                return (t, try await s.turn(t, prompt: brief.text, image: image, pick: pick, partial: partial))
            }
            keep(Talk(session: s, thread: thread, system: system, brief: brief, at: Date()), for: key)
            return r
        } catch { s.stop(); throw error }
    }
    private func keep(_ t: Talk, for key: String) {
        talks[key]?.session.stop()
        talks[key] = t
        while talks.count > TalkLimit.places, let old = talks.min(by: { $0.value.at < $1.value.at })?.key { talks.removeValue(forKey: old)?.session.stop() }
        Task { try? await Task.sleep(for: .seconds(TalkLimit.idle + 5)); self.tidy() }
    }

    public func ask(system: String, prompt: String, image: Data?, pick: ModelPick, partial: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        let s: CodexSession
        if let r = ready, r.running { s = r; ready = nil } else { s = try await open() }
        defer { s.stop(); Task { await self.warmUp() } }
        return try await withTimeout(pick.patience) { try await s.ask(system: system, prompt: prompt, image: image, pick: pick, partial: partial) }
    }

    static func addOns(_ path: String) async -> [String] {
        guard let r = await LineProcess.run(path, ["mcp", "list", "--json"]), let start = r.out.firstIndex(of: "["),
              let list = try? JSONSerialization.jsonObject(with: Data(r.out[start...].utf8)) as? [[String: Any]] else { return [] }
        // Only those written in the settings: the servers of plugins are already turned off together with "plugins".
        let config = (try? String(contentsOf: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/config.toml"), encoding: .utf8)) ?? ""
        return list.compactMap { $0["name"] as? String }
            .filter { n in n.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") } && config.contains("[mcp_servers.\(n)") }
    }
}

/// One connection with "codex app-server". Questions go through it one after another, so one reader reads the lines.
final class CodexSession: @unchecked Sendable {
    private let process: LineProcess
    private var iterator: AsyncStream<[String: Any]>.Iterator
    private var nextID = 0
    /// How many tokens this connection has already used (the provider reports the total) and how long the conversation is now.
    private var counted = TokenCount()
    private(set) var size = 0

    init(_ p: LineProcess) { process = p; iterator = p.lines.makeAsyncIterator() }
    var running: Bool { process.running }
    func stop() { process.stop() }

    func start() async throws {
        _ = try await call("initialize", ["clientInfo": ["name": "kinetika", "title": "Kinetika", "version": "0.1.4"]])
        try process.send(["method": "initialized", "params": [String: Any]()])
        let status = try await call("mcpServerStatus/list", [:])
        for s in status["data"] as? [[String: Any]] ?? [] where !((s["tools"] as? [String: Any])?.isEmpty ?? true) {
            throw ModelError.usedTool(s["name"] as? String ?? "MCP")
        }
    }

    private func next() async throws -> [String: Any] {
        let m = await iterator.next()
        try Task.checkCancellation()
        guard let m else { throw ModelError.ended("Codex") }
        // The server asks to allow something: never allow it.
        if m["id"] != nil, let method = m["method"] as? String { throw ModelError.usedTool(method) }
        return m
    }

    private func call(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        nextID += 1
        let id = nextID
        try process.send(["id": id, "method": method, "params": params])
        while true {
            let m = try await next()
            guard (m["id"] as? NSNumber)?.intValue == id else { continue }
            if let e = m["error"] as? [String: Any] { throw ModelError.server("ChatGPT: " + Text.clip(e["message"] as? String ?? L("error"), 200)) }
            return m["result"] as? [String: Any] ?? [:]
        }
    }

    func models() async throws -> [ModelInfo] {
        let r = try await call("model/list", [:])
        return (r["data"] as? [[String: Any]] ?? []).compactMap { d in
            guard let id = d["id"] as? String, d["hidden"] as? Bool != true else { return nil }
            let e = (d["supportedReasoningEfforts"] as? [[String: Any]] ?? []).compactMap { $0["reasoningEffort"] as? String }
            return ModelInfo(from: .chatgpt, model: id, name: (d["displayName"] as? String ?? id).replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "GPT ", with: "GPT-"), efforts: e.filter(ModelInfo.known.contains))
        }
    }

    func ask(system: String, prompt: String, image: Data?, pick: ModelPick, partial: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        try await turn(try await begin(system: system, pick: pick), prompt: prompt, image: image, pick: pick, free: !PlannerWire.plans(system), partial: partial)
    }

    func begin(system: String, pick: ModelPick) async throws -> String {
        let started = try await call("thread/start", [
            "model": pick.model, "cwd": LineProcess.emptyFolder.path, "sandbox": "read-only",
            "approvalPolicy": "never", "ephemeral": true, "baseInstructions": system,
        ])
        guard let thread = (started["thread"] as? [String: Any])?["id"] as? String else { throw ModelError.server(L("ChatGPT did not answer.")) }
        return thread
    }

    /// `free`: a plain answer and not the actions of the app.
    func turn(_ thread: String, prompt: String, image: Data?, pick: ModelPick, again: Bool = false, free: Bool = false, partial: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        var input: [[String: Any]] = [["type": "text", "text": prompt]]
        // A picture is handed over in a temporary file and deleted at once.
        var file: URL?
        defer { if let file { try? FileManager.default.removeItem(at: file) } }
        if let image {
            let u = LineProcess.emptyFolder.appendingPathComponent(UUID().uuidString + ".jpg")
            try image.write(to: u, options: .atomic)
            file = u
            input.append(["type": "localImage", "path": u.path])
        }
        var start: [String: Any] = ["threadId": thread, "input": input, "effort": pick.effort.isEmpty ? "low" : pick.effort]
        if !free { start["outputSchema"] = PlannerWire.schema }
        _ = try await call("turn/start", start)
        var answer = "", written = "", piece = ""
        var used: TokenCount?
        // Written down also when the task is stopped or fails.
        defer {
            if let used {
                let now = TokenCount(input: used.input - counted.input, cached: used.cached - counted.cached, output: used.output - counted.output, requests: 1)
                counted = used
                if now.total > 0 { UsageStore.shared.add(now, to: .chatgpt, model: pick.model, again: again) }
            }
        }
        while true {
            let m = try await next()
            guard let params = m["params"] as? [String: Any], params["threadId"] as? String == thread else { continue }
            switch m["method"] as? String {
            case "item/agentMessage/delta":
                let id = params["itemId"] as? String ?? ""
                if id != piece { piece = id; written = "" }
                written += params["delta"] as? String ?? ""
                partial(written)
            case "item/started", "item/completed":
                let item = params["item"] as? [String: Any]
                let type = item?["type"] as? String ?? "?"
                guard CodexPlanner.harmless.contains(type) else { throw ModelError.usedTool(type) }
                if type == "agentMessage", let t = item?["text"] as? String, !t.isEmpty { answer = t }
            case "thread/tokenUsage/updated":
                let u = params["tokenUsage"] as? [String: Any]
                used = TokenCount(chatgpt: u?["total"] as? [String: Any]) ?? used
                size = TokenCount(chatgpt: u?["last"] as? [String: Any])?.total ?? size
            case "turn/completed":
                let turn = params["turn"] as? [String: Any]
                if turn?["status"] as? String == "completed", !answer.isEmpty { return answer }
                let e = (turn?["error"] as? [String: Any])?["message"] as? String
                throw ModelError.server("ChatGPT: " + Text.clip(e ?? L("there was no answer"), 200))
            default: continue
            }
        }
    }
}
