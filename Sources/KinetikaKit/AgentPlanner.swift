import Foundation
import KinetikaCore

/// A subscription through an official app that the user installed and signed in to: Grok Build, Copilot CLI or Antigravity CLI.
/// The app is run unchanged. Kinetika does not read or copy its sign-in and never signs in by itself.
public actor AgentPlanner {
    public let who: ModelChoice
    private let path: String?
    private var ready: AgentSession?
    private struct Talk { var session: AgentSession, system: String, brief: Brief, at: Date }
    private var talks: [String: Talk] = [:]

    public init?(_ who: ModelChoice) { guard ModelChoice.agents.contains(who) else { return nil }; self.who = who; path = nil }
    /// For checks: another program instead of the real one.
    init(_ who: ModelChoice, path: String) { self.who = who; self.path = path }

    // MARK: The program

    public static func program(_ who: ModelChoice) -> String { switch who { case .grok: "Grok Build"; case .copilot: "Copilot CLI"; default: "Antigravity CLI" } }
    /// What the person types in the terminal themselves to sign in.
    public static func signIn(_ who: ModelChoice) -> String { switch who { case .grok: "grok login"; case .copilot: "copilot login"; default: "agy" } }
    private static func command(_ who: ModelChoice) -> String { switch who { case .grok: "grok"; case .copilot: "copilot"; default: "agy" } }

    public static func locate(_ who: ModelChoice) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path, c = command(who), fm = FileManager.default
        var all = [home + "/.local/bin/", "/opt/homebrew/bin/", "/usr/local/bin/"].map { $0 + c }
        if who == .grok { all.insert(home + "/.grok/bin/grok", at: 0) }
        // Copilot is often installed through npm.
        if who == .copilot {
            all.append(home + "/.npm-global/bin/copilot")
            let nvm = home + "/.nvm/versions/node/"
            all += ((try? fm.contentsOfDirectory(atPath: nvm)) ?? []).sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map { nvm + $0 + "/bin/copilot" }
        }
        return all.first { fm.isExecutableFile(atPath: $0) }
    }

    /// The tools are turned off as far as the app allows it. If the model still tries to do something, `AgentSession` stops it.
    static func arguments(_ who: ModelChoice) -> [String] {
        switch who {
        // The tools are turned off by `AgentSession.quiet`, sent with every conversation.
        case .grok: ["--no-auto-update", "agent", "--no-leader", "stdio"]
        // Only "ask_user" is allowed, and that is turned off too: none is left.
        case .copilot: ["--acp", "--stdio", "--available-tools=ask_user", "--no-ask-user", "--disable-builtin-mcps", "--no-custom-instructions", "--sync-session=off", "--no-auto-update"]
        default: ["acp", "--sandbox", "--disable-telemetry"]
        }
    }
    static func environment(_ who: ModelChoice, _ path: String) -> [String: String] {
        // An app installed with npm needs the "node" next to it.
        var e = ["PATH": (path as NSString).deletingLastPathComponent + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
        // Even if something slipped through: reading and writing only in an empty folder.
        if who == .grok { e["GROK_SANDBOX"] = "strict" }
        return e
    }

    // MARK: The connection

    private func open() async throws -> AgentSession {
        guard let p = path ?? Self.locate(who) else { throw ModelError.notInstalled(Self.program(who)) }
        let s = AgentSession(who, try LineProcess(p, Self.arguments(who), environment: Self.environment(who, p)))
        do { try await withTimeout(30) { try await s.start() } } catch { s.stop(); throw error }
        return s
    }
    private func take() async throws -> AgentSession {
        if let r = ready, r.running { ready = nil; return r }
        ready = nil
        return try await open()
    }
    /// Keeps one started program ready for the next question: that saves waiting for the start.
    public func warmUp() async {
        guard ready == nil, let s = try? await open() else { return }
        if ready == nil { ready = s } else { s.stop() }
    }
    public func shutdown() { ready?.stop(); ready = nil; forget() }
    /// Conversations are ended: the next request will start anew.
    public func forget() { for t in talks.values { t.session.stop() }; talks = [:] }
    private func tidy() { for (k, t) in talks where Date().timeIntervalSince(t.at) > TalkLimit.idle { t.session.stop(); talks[k] = nil } }

    /// Which models this subscription allows. An error: not installed, not signed in or not answering. Uses no tokens.
    public func models() async throws -> [ModelInfo] {
        let s = try await open()
        defer { s.stop() }
        return try await withTimeout(40) { try await s.models() }
    }

    // MARK: Questions

    public func ask(system: String, prompt: String, image: Data?, pick: ModelPick, partial: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        let s = try await take()
        defer { s.stop(); Task { await self.warmUp() } }
        return try await withTimeout(pick.patience) {
            try await s.begin(system: system, pick: pick)
            return try await s.turn(prompt, image: image, pick: pick, partial: partial)
        }
    }

    /// Continues a conversation or starts a new one if the screen is completely different or the conversation is too long or broken off.
    public func follow(system: String, brief: Brief, image: Data?, pick: ModelPick, partial: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        let begun = Flagged(), key = pick.rawValue + "|" + brief.place
        if let t = talks.removeValue(forKey: key) {
            if t.session.running, t.system == system, Date().timeIntervalSince(t.at) < TalkLimit.idle, t.session.size < TalkLimit.size, let more = brief.after(t.brief) ?? (t.session.size < TalkLimit.short ? brief.anew(t.brief) : nil) {
                do {
                    let r = try await withTimeout(pick.patience) { try await t.session.turn(more, image: image, pick: pick, again: true) { begun.raise(); partial($0) } }
                    keep(Talk(session: t.session, system: system, brief: brief, at: Date()), for: key)
                    return r
                } catch {
                    t.session.stop()
                    guard case ModelError.ended = error, !begun.on, !Task.isCancelled else { throw error }
                }
            } else { t.session.stop() }
        }
        let s = try await take()
        defer { Task { await self.warmUp() } }
        do {
            let r = try await withTimeout(pick.patience) {
                try await s.begin(system: system, pick: pick)
                return try await s.turn(brief.text, image: image, pick: pick, partial: partial)
            }
            keep(Talk(session: s, system: system, brief: brief, at: Date()), for: key)
            return r
        } catch { s.stop(); throw error }
    }
    private func keep(_ t: Talk, for key: String) {
        talks[key]?.session.stop()
        talks[key] = t
        while talks.count > TalkLimit.places, let old = talks.min(by: { $0.value.at < $1.value.at })?.key { talks.removeValue(forKey: old)?.session.stop() }
        Task { try? await Task.sleep(for: .seconds(TalkLimit.idle + 5)); self.tidy() }
    }
}

/// One connection with the program. Questions go through it one after another, so one reader reads the lines.
final class AgentSession: @unchecked Sendable {
    private let who: ModelChoice, process: LineProcess
    private var iterator: AsyncStream<[String: Any]>.Iterator
    private var nextID = 0
    private var session = ""
    /// Instructions that the program cannot accept separately: they are put into the first message.
    private var first: String?
    private var sees = false
    private(set) var size = 0

    init(_ who: ModelChoice, _ p: LineProcess) { self.who = who; process = p; iterator = p.lines.makeAsyncIterator() }
    var running: Bool { process.running }
    func stop() { process.stop() }

    func start() async throws {
        // File and terminal abilities are not offered: the program cannot ask us for them.
        let r = try await call("initialize", ["protocolVersion": 1, "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false] as [String: Any],
                                              "clientInfo": ["name": "kinetika", "title": "Kinetika", "version": "0.1.2"]])
        sees = ((r["agentCapabilities"] as? [String: Any])?["promptCapabilities"] as? [String: Any])?["image"] as? Bool ?? false
        // Grok wants to be told that the existing sign-in will be used. Other ways are not offered because they would open a browser.
        if who == .grok {
            guard (r["authMethods"] as? [[String: Any]] ?? []).contains(where: { $0["id"] as? String == "cached_token" }) else { throw ModelError.notLoggedIn(who.title) }
            _ = try await call("authenticate", ["methodId": "cached_token", "_meta": ["headless": true]])
        }
    }

    /// A Grok conversation without tools and add-ons, with our instructions.
    static func quiet(_ system: String, bare: Bool) -> [String: Any] {
        var m: [String: Any] = ["systemPromptOverride": AgentWire.frame + system, "yoloMode": false, "autoMode": false]
        if !bare {
            m["agentProfile"] = ["name": "kinetika", "description": "Answers with text only", "toolConfig": ["tools": [Any]()], "injectDefaultTools": false,
                                 "discoverSkills": false, "agentsMd": false, "permissionMode": "dontAsk", "mcpInheritance": "none"] as [String: Any]
        }
        return m
    }

    private func new(_ system: String) async throws -> [String: Any] {
        var p: [String: Any] = ["cwd": LineProcess.emptyFolder.path, "mcpServers": [Any]()]
        var r: [String: Any]
        if who == .grok {
            p["_meta"] = Self.quiet(system, bare: false)
            // If another version does not understand such a description, the strict folder and the stopping remain.
            do { r = try await call("session/new", p) } catch ModelError.server { p["_meta"] = Self.quiet(system, bare: true); r = try await call("session/new", p) }
            first = nil
        } else { r = try await call("session/new", p); first = system }
        guard let id = r["sessionId"] as? String else { throw ModelError.server(L("\(who.title) did not answer.")) }
        session = id
        return r
    }

    private func turnDial(_ d: AgentWire.Dial, to v: String) async throws -> [String: Any] {
        guard let id = d.id else { return try await call("session/set_model", ["sessionId": session, "modelId": v]) }
        return try await call("session/set_config_option", ["sessionId": session, "configId": id, "value": v])
    }

    func begin(system: String, pick: ModelPick) async throws {
        var now = try await new(system)
        if let d = AgentWire.dial("model", in: now), d.now != pick.model, pick.model != ModelPick.own {
            guard d.choices.contains(where: { $0.value == pick.model }) else { throw ModelError.resting(L("\(who.title): this model is not available"), 600) }
            let r = try await turnDial(d, to: pick.model)
            if r["configOptions"] != nil { now = r }
        }
        if let d = AgentWire.dial("thought_level", in: now), let v = AgentWire.value(pick.effort, in: d), v != d.now { _ = try await turnDial(d, to: v) }
    }

    func models() async throws -> [ModelInfo] {
        let r = try await new("Reply with one word.")
        guard let d = AgentWire.dial("model", in: r) else { return [ModelInfo(from: who, model: ModelPick.own, name: L("Default"), efforts: AgentWire.efforts(AgentWire.dial("thought_level", in: r), known: ModelInfo.known), blind: !sees)] }
        var out: [ModelInfo] = []
        // The efforts depend on the model, so each is selected for a moment. That costs nothing.
        for c in d.choices {
            var e: [String] = []
            if d.id != nil {
                let now: [String: Any]? = c.value == d.now && out.isEmpty ? r : try await { do { return try await turnDial(d, to: c.value) } catch ModelError.server { return nil } }()
                guard let now else { continue }
                e = AgentWire.efforts(AgentWire.dial("thought_level", in: now), known: ModelInfo.known)
            }
            out.append(ModelInfo(from: who, model: c.value, name: c.name, efforts: e, blind: !sees))
        }
        return out
    }

    func turn(_ text: String, image: Data?, pick: ModelPick, again: Bool = false, partial: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        let prompt = AgentWire.prompt(system: first, text, image: image, sees: sees), sent = (prompt[0]["text"] as? String)?.utf8.count ?? 0
        first = nil
        var written = "", piece: String?
        // Written down also when the task is stopped or fails.
        var used: TokenCount?
        defer { UsageStore.shared.add(used ?? AgentWire.used([:], sent: sent, got: written.utf8.count), to: who, model: pick.model, again: again) }
        let r = try await call("session/prompt", ["sessionId": session, "prompt": prompt]) { m in
            guard m["method"] as? String == "session/update", let p = m["params"] as? [String: Any], p["sessionId"] as? String == self.session else { return }
            switch AgentWire.news(p) {
            case .text(let t, let id):
                if let id, let old = piece, id != old { written = "" }
                piece = id ?? piece
                written += t
                partial(written)
            case .tool(let t): throw ModelError.usedTool(t)
            case .other: break
            }
        }
        let u = AgentWire.used(r, sent: sent, got: written.utf8.count)
        used = u
        size += u.input - u.cached + u.output
        switch r["stopReason"] as? String {
        case "refusal": throw ModelError.server(L("\(who.title) declined to answer."))
        case "cancelled": throw ModelError.ended(who.title)
        default: break
        }
        guard !written.isEmpty else { throw ModelError.ended(who.title) }
        return written
    }

    private func call(_ method: String, _ params: [String: Any], heard: ([String: Any]) throws -> Void = { _ in }) async throws -> [String: Any] {
        nextID += 1
        let id = nextID
        try process.send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        while true {
            let m = await iterator.next()
            try Task.checkCancellation()
            guard let m else { throw ModelError.ended(who.title) }
            if let asked = m["method"] as? String {
                guard let back = m["id"] else { try heard(m); continue }
                // The program asks for permission to do something: never allow it, and finish.
                if asked == "session/request_permission" {
                    try? process.send(["jsonrpc": "2.0", "id": back, "result": ["outcome": ["outcome": "cancelled"]]])
                    throw ModelError.usedTool((((m["params"] as? [String: Any])?["toolCall"] as? [String: Any])?["title"] as? String) ?? asked)
                }
                try process.send(["jsonrpc": "2.0", "id": back, "error": ["code": -32601, "message": "Method not found"] as [String: Any]])
                continue
            }
            guard (m["id"] as? NSNumber)?.intValue == id else { continue }
            if let e = m["error"] as? [String: Any] {
                switch AgentWire.trouble(e) {
                case .login: throw ModelError.notLoggedIn(who.title)
                case .limit: throw ModelError.resting(L("\(who.title) has reached its limit"), 600)
                case .other(let t): throw ModelError.server("\(who.title): " + Text.clip(t.isEmpty ? L("error") : t, 200))
                }
            }
            return m["result"] as? [String: Any] ?? [:]
        }
    }
}
