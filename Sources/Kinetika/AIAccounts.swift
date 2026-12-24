import AppKit
import KinetikaCore
import KinetikaKit

/// Connecting an AI: what is added, what is used and who may take over.
extension AppModel {
    static let needKey: [ModelChoice] = [.openai, .openrouter, .deepseek]

    func isAdded(_ who: ModelChoice) -> Bool {
        switch who {
        case .claude: hasClaudeKey || useClaudeCode
        case .chatgpt: useCodex
        case .gemini: hasKey && geminiThinks
        default: addedAIs.contains(who)
        }
    }
    var ais: [ModelChoice] { ModelChoice.allCases.filter(isAdded) }
    private var picks: [ModelPick] { variant == "B" ? [pickFast, pickStrong] : [pickOne] }
    func inUse(_ who: ModelChoice) -> Bool { picks.contains { $0.from == who } }
    var usageShown: [ModelChoice] { ModelChoice.allCases.filter { isAdded($0) || usage.all[$0.rawValue] != nil } }

    func mayTakeOver(_ who: ModelChoice) -> Bool { who == .gemini ? useSpare : heirs.contains(who) }
    func letTakeOver(_ who: ModelChoice, _ yes: Bool) {
        if who == .gemini { useSpare = yes; return }
        if yes { heirs.insert(who) } else { heirs.remove(who) }
        UserDefaults.standard.set(heirs.map(\.rawValue).sorted(), forKey: "heirs")
    }
    private func saveAdded() { UserDefaults.standard.set(addedAIs.map(\.rawValue).sorted(), forKey: "addedAIs") }

    /// An AI that was just connected starts to work where the chosen one does not exist. Existing choices are not changed.
    func adopt(_ who: ModelChoice) {
        if !isAdded(pickOne.from) { pickOne = .standard(who, .strong, in: models) }
        if !isAdded(pickFast.from) { pickFast = .standard(who, .fast, in: models) }
        if !isAdded(pickStrong.from) { pickStrong = .standard(who, .strong, in: models) }
    }

    // MARK: Connecting

    /// nil: it worked, otherwise an explanation of what is wrong.
    func connect(_ who: ModelChoice, key raw: String = "", address: String = "", model name: String = "") async -> String? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines), name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var home: URL?
        if who == .custom {
            home = OpenWire.address(address)
            if home == nil { return L("This address won't work. On the internet it must start with https://.") }
        }
        guard key.allSatisfy({ $0.isASCII && !$0.isWhitespace }), let p = OpenPlanner(who, home: home, key: key) else { return L("This does not look like a key.") }
        do {
            var list: [ModelInfo] = []
            do { list = try await p.models() } catch { if name.isEmpty { throw error } }
            // The user wrote the name themselves: their model comes first.
            if !name.isEmpty { list = [list.first { $0.model == name } ?? ModelInfo(from: who, model: name, name: name, efforts: [])] + list.filter { $0.model != name } }
            guard !Task.isCancelled else { return "" }
            guard !list.isEmpty else { return who == .custom ? L("Connected, but there is no list of models. Type the model name.") : L("Connected, but there are no models. Download at least one first.") }
            guard KeyStore.save(key.isEmpty ? nil : key, slot(who)) else { return L("The key works, but it could not be saved to the keychain.") }
            if let home { UserDefaults.standard.set(home.absoluteString, forKey: "customAddress"); customAddress = home.absoluteString }
            open[who] = p
            aiTrouble[who] = nil
            bench.wake(who)
            setModels(models.filter { $0.from != who } + list)
            addedAIs.insert(who); saveAdded()
            adopt(who)
            return nil
        } catch { return Task.isCancelled ? "" : (error as? LocalizedError)?.errorDescription ?? L("Could not connect.") }
    }

    /// A subscription through an app the user installed. The sign-in stays inside that app.
    func connectPlan(_ who: ModelChoice) async -> String? {
        if ModelChoice.agents.contains(who) { return await connectAgent(who) }
        if who == .claude { useClaudeCode = true } else { useCodex = true }
        await refreshLogins()
        if who == .claude ? claudeIn : chatgptIn { bench.wake(who); adopt(who); return nil }
        return planHint(who)
    }
    private func connectAgent(_ who: ModelChoice) async -> String? {
        guard let p = AgentPlanner(who) else { return "" }
        do {
            let list = try await p.models()
            guard !Task.isCancelled else { return "" }
            guard !list.isEmpty else { return L("Connected, but there are no models.") }
            agents[who] = p
            aiTrouble[who] = nil
            bench.wake(who)
            setModels(models.filter { $0.from != who } + list)
            addedAIs.insert(who); saveAdded()
            adopt(who)
            return nil
        } catch { return Task.isCancelled ? "" : agentHint(who, error) }
    }
    private func agentHint(_ who: ModelChoice, _ e: any Error) -> String {
        switch e as? ModelError {
        case .notInstalled(let n): L("\(n) was not found on this Mac")
        case .notLoggedIn: L("Sign in yourself: type “\(AgentPlanner.signIn(who))” in Terminal, then press Refresh")
        case .ended, .timeout: L("\(AgentPlanner.program(who)) is not answering. Update it and try again")
        default: (e as? LocalizedError)?.errorDescription ?? L("Could not connect.")
        }
    }

    /// Whether the connected subscription apps still work and which models they offer.
    func refreshAgents() async {
        await withTaskGroup(of: (ModelChoice, [ModelInfo], (any Error)?).self) { g in
            for (who, p) in agents { g.addTask { do { return (who, try await p.models(), nil) } catch { return (who, [], error) } } }
            for await (who, l, bad) in g where agents[who] != nil {
                aiTrouble[who] = bad.map { agentHint(who, $0) }
                if !l.isEmpty { setModels(models.filter { $0.from != who } + l) }
            }
        }
    }

    func planHint(_ who: ModelChoice) -> String {
        if who == .claude { return ClaudePlanner.locate() == nil ? L("Claude Code was not found on this Mac") : L("Sign in in Claude Code itself (claude auth login), then press Refresh") }
        return L("Sign in in Codex or the ChatGPT app itself, then press Refresh")
    }

    /// Gemini uses the same Google key as the voice, but it does not turn the voice on by itself.
    func connectGemini(_ raw: String) async -> String? {
        if !hasKey {
            if let bad = await takeGoogleKey(raw, voice: !Lang.now.onMac) { return bad }
        }
        geminiThinks = true
        bench.wake(.gemini)
        await refreshGemini()
        adopt(.gemini)
        return nil
    }

    func disconnect(_ who: ModelChoice) {
        letTakeOver(who, false)
        switch who {
        case .claude: if hasClaudeKey { removeClaudeKey() }; useClaudeCode = false
        case .chatgpt: useCodex = false
        // If the key is still used for listening, it stays.
        case .gemini: geminiThinks = false; if !googleVoice, !useDecider { removeKey() } else { Task { await refreshGemini() } }
        case .grok, .copilot, .google:
            if let a = agents[who] { Task { await a.shutdown() } }
            agents[who] = nil; aiTrouble[who] = nil
            addedAIs.remove(who); saveAdded()
            setModels(models.filter { $0.from != who })
        default:
            KeyStore.save(nil, slot(who))
            open[who] = nil; aiTrouble[who] = nil
            addedAIs.remove(who); saveAdded()
            if who == .custom { UserDefaults.standard.removeObject(forKey: "customAddress"); customAddress = "" }
            setModels(models.filter { $0.from != who })
        }
    }

    private func slot(_ who: ModelChoice) -> KeyStore.Slot { KeyStore.Slot(rawValue: who.rawValue) ?? .custom }

    /// At launch: keys are read from the keychain only for those that were added.
    func wakeOpen() async {
        // Until they are added, these apps are not even started.
        for who in addedAIs where ModelChoice.agents.contains(who) && agents[who] == nil { agents[who] = AgentPlanner(who) }
        async let plans: Void = refreshAgents()
        let list = addedAIs.filter { !ModelChoice.agents.contains($0) }, need = list.filter { Self.needKey.contains($0) || $0 == .custom }.map { ($0, slot($0)) }
        let keys = await Task.detached { need.reduce(into: [ModelChoice: String]()) { $0[$1.0] = KeyStore.load($1.1) } }.value
        for who in list where open[who] == nil {
            if Self.needKey.contains(who), keys[who] == nil { aiTrouble[who] = L("Could not read the key from the keychain"); continue }
            open[who] = OpenPlanner(who, home: who == .custom ? URL(string: customAddress) : nil, key: keys[who])
        }
        await refreshOpen()
        await plans
    }

    /// Refreshes the lists of models. Where that fails, the old list stays and the reason is shown.
    func refreshOpen() async {
        await withTaskGroup(of: (ModelChoice, [ModelInfo], String?).self) { g in
            for (who, p) in open { g.addTask { do { return (who, try await p.models(), nil) } catch { return (who, [], (error as? LocalizedError)?.errorDescription ?? "") } } }
            for await (who, l, bad) in g where open[who] != nil {
                aiTrouble[who] = bad
                let old = models.filter { $0.from == who }
                if !l.isEmpty { setModels(models.filter { $0.from != who } + old.filter { o in who == .custom && !l.contains { $0.model == o.model } } + l) }
            }
        }
    }

    func recheck(_ who: ModelChoice) async {
        switch who {
        case .claude, .chatgpt: await refreshLogins()
        case .gemini: await refreshGemini()
        case .grok, .copilot, .google: await refreshAgents()
        default: if open[who] == nil { await wakeOpen() } else { await refreshOpen() }
        }
    }
}
