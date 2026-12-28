import Foundation
import KinetikaCore

/// Claude through the user's API key or through Claude Code that they installed and signed in to (`claude -p`).
/// Claude Code is run unchanged; tools, add-ons and file settings are turned off. This app does not touch its sign-in.
public actor ClaudePlanner {
    private var ready: (pick: ModelPick, system: String, process: LineProcess)?
    /// A conversation that can be continued: only what changed is sent.
    private struct Talk { var process: LineProcess, system: String, brief: Brief, size: Int, at: Date }
    /// The model and the place → the conversation: it goes on after switching to another app and back.
    private var talks: [String: Talk] = [:]

    /// `warm`: whether to keep a process ready for the next question. For rare questions in the background it would only take memory.
    private let warm: Bool
    /// The user's key; nil: work through their Claude Code.
    let api: ClaudeAPI?
    public init(warm: Bool = true, api: ClaudeAPI? = nil) { self.warm = warm; self.api = api }
    /// A separate equal one: connected the same way but with its own conversations.
    public nonisolated func aside() -> ClaudePlanner { ClaudePlanner(warm: false, api: api) }

    public static func locate() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let fixed = [home + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", home + "/.claude/local/claude"]
        if let p = fixed.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) { return p }
        // The Claude app brings the same official Claude Code with it.
        let root = URL(fileURLWithPath: home + "/Library/Application Support/Claude/claude-code")
        let fm = FileManager.default
        let versions = ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).filter { $0.first?.isNumber == true }
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        for v in versions {
            let dir = root.appendingPathComponent(v)
            for sub in [""] + ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []) {
                for tail in ["claude.app/Contents/MacOS/claude", "claude"] {
                    let p = dir.appendingPathComponent(sub).appendingPathComponent(tail)
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: p.path, isDirectory: &isDir), !isDir.boolValue, fm.isExecutableFile(atPath: p.path) { return p.path }
                }
            }
        }
        return nil
    }

    public static func loggedIn() async -> Bool {
        guard let p = locate(), let r = await LineProcess.run(p, ["auth", "status"]), let i = r.out.firstIndex(of: "{"),
              let d = try? JSONSerialization.jsonObject(with: Data(r.out[i...].utf8)) as? [String: Any] else { return false }
        return d["loggedIn"] as? Bool ?? false
    }

    /// Which versions and efforts this subscription allows. Uses no tokens.
    public nonisolated func models() async -> [ModelInfo] {
        if let api { return (try? await api.models()) ?? [] }
        return await Self.codeModels()
    }
    static func codeModels() async -> [ModelInfo] {
        guard let path = locate(), let p = try? LineProcess(path, ["-p", "--tools", "", "--strict-mcp-config", "--setting-sources", "", "--no-session-persistence",
                                                                  "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"]) else { return [] }
        defer { p.stop() }
        return (try? await withTimeout(20) {
            try p.send(["type": "control_request", "request_id": "models", "request": ["subtype": "initialize"]])
            for await m in p.lines where m["type"] as? String == "control_response" {
                let r = (m["response"] as? [String: Any])?["response"] as? [String: Any]
                return (r?["models"] as? [[String: Any]] ?? []).compactMap { d in
                    guard let v = d["value"] as? String, v != "default", let n = d["displayName"] as? String else { return nil }
                    return ModelInfo(from: .claude, model: v, name: n, efforts: (d["supportedEffortLevels"] as? [String] ?? []).filter(ModelInfo.known.contains))
                }
            }
            return []
        }) ?? []
    }

    public static func arguments(system: String, pick: ModelPick) -> [String] {
        ["-p", "--model", pick.model] + (pick.effort.isEmpty ? [] : ["--effort", pick.effort]) + ["--tools", "", "--strict-mcp-config", "--setting-sources", "",
         "--disable-slash-commands", "--no-session-persistence", "--system-prompt", pick.whole(system),
         "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages"]
    }

    private func take(_ system: String, _ pick: ModelPick) throws -> LineProcess {
        if let r = ready, r.pick.key == pick.key, r.system == system, r.process.running { ready = nil; return r.process }
        guard let path = Self.locate() else { throw ModelError.notInstalled("Claude Code") }
        return try LineProcess(path, Self.arguments(system: system, pick: pick))
    }

    /// Keeps one started process waiting for the next request: that saves waiting for the start.
    public func warmUp(system: String, pick: ModelPick) {
        guard warm, api == nil else { return }
        if let r = ready, r.pick.key == pick.key, r.system == system, r.process.running { return }
        ready?.process.stop()
        ready = nil
        if let p = try? take(system, pick) { ready = (pick, system, p) }
    }

    public func shutdown() { ready?.process.stop(); ready = nil; forget() }
    /// Conversations are ended: the next request will start anew.
    public func forget() { for t in talks.values { t.process.stop() }; talks = [:]; threads = [:] }
    /// The conversation of this request is no longer good: the next request starts a new one.
    public func drop(_ run: UUID) {
        for (k, t) in talks where t.brief.run == run { t.process.stop(); talks[k] = nil }
        for (k, t) in threads where t.brief.run == run { threads[k] = nil }
    }
    public nonisolated var isPaidByUse: Bool { api != nil }
    private func tidy() {
        for (k, t) in threads where Date().timeIntervalSince(t.at) > TalkLimit.idle { threads[k] = nil }
        for (k, t) in talks where Date().timeIntervalSince(t.at) > TalkLimit.idle { t.process.stop(); talks[k] = nil } }

    /// Continues a conversation or starts a new one if the screen is completely different or the conversation is too long or broken off.
    public func follow(system: String, brief: Brief, image: Data?, pick: ModelPick, partial: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        if let api { return try await follow(api, system: system, brief: brief, image: image, pick: pick, partial: partial) }
        let begun = Flagged()
        let heard: @Sendable (String) -> Void = { begun.raise(); partial($0) }
        let key = pick.key + "|" + brief.place
        if let t = talks.removeValue(forKey: key) {
            if t.process.running, t.system == system, Date().timeIntervalSince(t.at) < TalkLimit.idle, t.size < TalkLimit.size, let more = brief.after(t.brief) ?? (t.size < TalkLimit.short ? brief.anew(t.brief) : nil) {
                do {
                    let (r, size) = try await turn(t.process, prompt: more, image: image, pick: pick, again: true, partial: heard)
                    try Task.checkCancellation()
                    keep(Talk(process: t.process, system: system, brief: brief, size: size, at: Date()), for: key)
                    return r
                } catch {
                    t.process.stop()
                    guard case ModelError.ended = error, !begun.on, !Task.isCancelled else { throw error }
                }
            } else { t.process.stop() }
        }
        let p = try take(system, pick)
        do {
            async let answer = turn(p, prompt: brief.text, image: image, pick: pick, again: false, partial: partial)
            // The next process is prepared now: if a new start is needed, there will be no wait.
            warmUp(system: system, pick: pick)
            let (r, size) = try await answer
            try Task.checkCancellation()
            keep(Talk(process: p, system: system, brief: brief, size: size, at: Date()), for: key)
            return r
        } catch { p.stop(); throw error }
    }
    private func keep(_ t: Talk, for key: String) {
        talks[key]?.process.stop()
        talks[key] = t
        while talks.count > TalkLimit.places, let old = talks.min(by: { $0.value.at < $1.value.at })?.key { talks.removeValue(forKey: old)?.process.stop() }
        Task { try? await Task.sleep(for: .seconds(TalkLimit.idle + 5)); self.tidy() }
    }

    // MARK: Through an API key

    /// The same conversation, only sent whole every time: what was sent before, the service takes from its cache at a lower price.
    private struct Thread { var system: String, turns: [ClaudeTurn], brief: Brief, size: Int, at: Date }
    private var threads: [String: Thread] = [:]
    /// This many pictures (in bytes) fit into one conversation.
    private static let pictures = 12_000_000

    private func follow(_ api: ClaudeAPI, system: String, brief: Brief, image: Data?, pick: ModelPick, partial: @escaping @Sendable (String) -> Void) async throws -> String {
        let key = pick.key + "|" + brief.place, begun = Flagged()
        func go(_ turns: [ClaudeTurn], again: Bool) async throws -> String {
            let a = try await withTimeout(pick.patience) { try await api.send(model: pick.model, effort: pick.effort, system: pick.whole(system), turns: turns, again: again) { begun.raise(); partial($0) } }
            // The thinking parts are not kept: to continue, what was said is enough.
            if !a.text.isEmpty { keep(Thread(system: system, turns: turns + [ClaudeTurn(user: false, text: a.text)], brief: brief, size: a.used?.total ?? 0, at: Date()), for: key) }
            return a.text
        }
        if let t = threads.removeValue(forKey: key), t.system == system, Date().timeIntervalSince(t.at) < TalkLimit.idle, t.size < TalkLimit.size,
           t.turns.reduce(image?.count ?? 0, { $0 + ($1.image?.count ?? 0) }) < Self.pictures,
           let more = brief.after(t.brief) ?? (t.size < TalkLimit.short ? brief.anew(t.brief) : nil) {
            do { return try await go(t.turns + [ClaudeTurn(user: true, text: more, image: image)], again: true) } catch let e as ModelError {
                // Continuing failed before anything was answered: try from the start. A limit or a bad key would not change because of that.
                guard case .server = e, !e.spent, !begun.on, !Task.isCancelled else { throw e }
            }
        }
        return try await go([ClaudeTurn(user: true, text: brief.text, image: image)], again: false)
    }
    private func keep(_ t: Thread, for key: String) {
        threads[key] = t
        while threads.count > TalkLimit.places, let old = threads.min(by: { $0.value.at < $1.value.at })?.key { threads[old] = nil }
        Task { try? await Task.sleep(for: .seconds(TalkLimit.idle + 5)); self.tidy() }
    }

    public func ask(system: String, prompt: String, image: Data?, pick: ModelPick, partial: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        if let api {
            return try await withTimeout(pick.patience) { try await api.send(model: pick.model, effort: pick.effort, system: pick.whole(system), turns: [ClaudeTurn(user: true, text: prompt, image: image)], partial: partial).text }
        }
        let p = try take(system, pick)
        defer { p.stop() }
        async let answer = turn(p, prompt: prompt, image: image, pick: pick, again: false, partial: partial)
        // The next process is prepared now: the next step, or a new start after an interruption, will not have to wait.
        warmUp(system: system, pick: pick)
        return try await answer.0
    }

    /// One question and its answer in a process that is already running; `size`: how long the conversation became.
    private nonisolated func turn(_ p: LineProcess, prompt: String, image: Data?, pick: ModelPick, again: Bool, partial: @escaping @Sendable (String) -> Void) async throws -> (String, Int) {
        var content: [[String: Any]] = [["type": "text", "text": prompt]]
        if let image { content.insert(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": image.base64EncodedString()]], at: 0) }
        let message: [String: Any] = ["type": "user", "message": ["role": "user", "content": content] as [String: Any], "parent_tool_use_id": NSNull()]
        try p.send(message)
        return try await withTimeout(pick.patience) {
            var written = ""
            for await m in p.lines {
                try Task.checkCancellation()
                switch m["type"] as? String {
                case "system":
                    if m["subtype"] as? String == "init", let tools = m["tools"] as? [Any], !tools.isEmpty { throw ModelError.usedTool("\(tools[0])") }
                case "stream_event":
                    guard let e = m["event"] as? [String: Any] else { continue }
                    if e["type"] as? String == "message_start" { written = "" }
                    if let d = e["delta"] as? [String: Any], d["type"] as? String == "text_delta", let t = d["text"] as? String { written += t; partial(written) }
                case "result":
                    let used = TokenCount(claude: m["usage"] as? [String: Any])
                    UsageStore.shared.add(used, to: .claude, model: pick.model, again: again)
                    let text = m["result"] as? String ?? ""
                    if m["is_error"] as? Bool ?? true {
                        if text.contains("Not logged in") || text.contains("/login") { throw ModelError.notLoggedIn("Claude") }
                        throw ModelError.server("Claude: " + Text.clip(text.isEmpty ? L("error") : text, 200))
                    }
                    return (text, used?.total ?? 0)
                default: continue
                }
            }
            try Task.checkCancellation()
            throw ModelError.ended("Claude")
        }
    }
}
