import Foundation
import KinetikaCore

public enum ModelChoice: String, CaseIterable, Codable, Sendable {
    case claude, chatgpt, grok, copilot, google, openai, gemini, openrouter, deepseek, ollama, lmstudio, custom
    public var title: String {
        switch self {
        case .claude: "Claude"; case .chatgpt: "ChatGPT"; case .grok: "Grok"; case .copilot: "GitHub Copilot"; case .google: "Google AI"; case .openai: "OpenAI"; case .gemini: "Gemini"; case .openrouter: "OpenRouter"
        case .deepseek: "DeepSeek"; case .ollama: "Ollama"; case .lmstudio: "LM Studio"; case .custom: L("Your own address")
        }
    }
    /// Connected in the same language as OpenAI (`OpenPlanner`).
    public static let open: [ModelChoice] = [.openai, .openrouter, .deepseek, .ollama, .lmstudio, .custom]
    /// Subscriptions through an app installed by the user that speaks ACP (`AgentPlanner`).
    public static let agents: [ModelChoice] = [.grok, .copilot, .google]
}

/// A version of a model that the subscription allows.
public struct ModelInfo: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var from: ModelChoice
    public var model: String
    public var name: String
    public var efforts: [String]
    /// Does not see pictures.
    public var blind: Bool?
    public var id: String { from.rawValue + "|" + model }
    public init(from: ModelChoice, model: String, name: String, efforts: [String], blind: Bool = false) { self.from = from; self.model = model; self.name = name; self.efforts = efforts; self.blind = blind ? true : nil }

    /// Until the list has come from Claude and ChatGPT.
    public static let fallback: [ModelInfo] = [
        .init(from: .claude, model: "opus", name: "Opus", efforts: known), .init(from: .claude, model: "sonnet", name: "Sonnet", efforts: known),
        .init(from: .claude, model: "haiku", name: "Haiku", efforts: known),
        .init(from: .chatgpt, model: "gpt-6.3-astra", name: "GPT-6.3-Astra", efforts: known), .init(from: .chatgpt, model: "gpt-6-luna", name: "GPT-6-Luna", efforts: known),
    ]
    /// "ultra" and "persistent" start several agents or long jobs, and here one quick answer is needed.
    public static let known = ["low", "medium", "high", "xhigh", "max"]
    public static func effortName(_ e: String) -> String {
        ["minimal": L("Minimal"), "low": L("Low"), "medium": L("Medium"), "high": L("High"), "xhigh": L("Very high"), "max": L("Maximum")][e] ?? e
    }
}

/// The chosen version and thinking effort. Stored as "claude|opus|low".
public struct ModelPick: Equatable, Sendable, RawRepresentable {
    public var from: ModelChoice, model: String, effort: String
    /// An easy step: think as little as possible. It is not saved, it is decided anew for every step.
    public var brisk = false
    /// Whether the model may also name the steps on other screens.
    public var ahead = false
    public init(_ from: ModelChoice, _ model: String, _ effort: String = "low") { self.from = from; self.model = model; self.effort = effort }
    public init?(rawValue: String) {
        let p = rawValue.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 3, let f = ModelChoice(rawValue: p[0]), !p[1].isEmpty else { return nil }
        self.init(f, p[1], p[2])
    }
    public var rawValue: String { [from.rawValue, model, effort].joined(separator: "|") }

    /// The advice to think less was tried only with Sonnet at the lowest effort; nothing changes for the other models.
    var isBriskable: Bool { from == .claude && model.contains("sonnet") && effort == "low" }
    /// Whether several steps in one answer save time. The smallest Claude answers so fast that in trials it gained nothing from them.
    public var isForesighted: Bool { from == .claude && !model.contains("haiku") }
    /// Different instructions for the model mean a different conversation.
    var key: String { rawValue + (brisk ? "|brisk" : "") + (ahead ? "|ahead" : "") }
    func whole(_ system: String) -> String { system + (ahead ? PlannerWire.ahead : "") + (brisk ? PlannerWire.brisk : "") }

    public static func standard(_ who: ModelChoice, _ tier: Tier) -> ModelPick {
        switch (who, tier) {
        case (.claude, .fast), (.claude, .light): .init(.claude, "haiku")
        case (.claude, _): .init(.claude, "opus")
        case (.chatgpt, .fast), (.chatgpt, .light): .init(.chatgpt, "gpt-6-luna")
        case (.chatgpt, _): .init(.chatgpt, "gpt-6.3-astra")
        case (.gemini, .fast), (.gemini, .light): .init(.gemini, "gemini-3.1-flash-lite")
        case (.gemini, _): .init(.gemini, "gemini-3-flash-preview")
        case (.openai, .fast), (.openai, .light): .init(.openai, "gpt-6-luna")
        case (.openai, _): .init(.openai, "gpt-6.3-astra")
        case (.openrouter, .fast), (.openrouter, .light): .init(.openrouter, "anthropic/claude-haiku-5.5")
        case (.openrouter, _): .init(.openrouter, "anthropic/claude-opus-5.6")
        // This one sees pictures too.
        case (.deepseek, _): .init(.deepseek, "deepseek-flash")
        // Only the service itself knows what is installed here.
        case (.ollama, _), (.lmstudio, _), (.custom, _), (.grok, _), (.copilot, _), (.google, _): .init(who, "", "")
        }
    }
    /// The app does not show its list of models: the one chosen in it is used.
    public static let own = "own"
    /// Like `standard`, but only from what the service really offers.
    public static func standard(_ who: ModelChoice, _ tier: Tier, in models: [ModelInfo]) -> ModelPick {
        let p = standard(who, tier), all = models.filter { $0.from == who }
        // A subscription app offers models of all sizes: the small one suits quick work.
        let small = ModelChoice.agents.contains(who) && [.fast, .light].contains(tier) ? all.first { m in !Set(m.name.lowercased().split { !$0.isLetter }).isDisjoint(with: ["flash", "mini", "haiku", "fast", "luna", "helium"]) } : nil
        guard let m = small ?? all.first(where: { $0.model == p.model }) ?? all.first(where: { $0.blind != true }) ?? all.first else { return p }
        return .init(who, m.model, m.efforts.contains("low") ? "low" : m.efforts.first ?? "")
    }

    var patience: Double { ["minimal": 35, "low": 35, "medium": 75, "high": 180][effort] ?? (effort.isEmpty ? 60 : 420) }
}

/// For how long and up to what length a conversation is worth continuing. In a very long one the cache costs more than starting anew.
enum TalkLimit {
    static let idle = 600.0, size = 60_000
    /// While the conversation is short, even a completely different screen is cheaper to send in it than to start a new one.
    static let short = 32_000
    /// For how many places (apps or sites) conversations are kept at the same time.
    static let places = 3
}

final class Flagged: @unchecked Sendable {
    private let lock = NSLock(); private var up = false
    var on: Bool { lock.withLock { up } }
    func raise() { lock.withLock { up = true } }
}

/// Each level has its own choice. If the chosen provider is not connected, another is used.
public struct RoutedPlanner: Planner {
    public var claude: ClaudePlanner?, codex: CodexPlanner?
    public var fast: ModelPick, strong: ModelPick
    /// How far the effort may change. nil: it works only with the one that is set.
    public var range: EffortRange?
    /// Which efforts a model knows ("claude|opus" → the list).
    public var efforts: [String: [String]] = [:]
    public init(claude: ClaudePlanner?, codex: CodexPlanner?, fast: ModelPick, strong: ModelPick, range: EffortRange? = EffortRange(), models: [ModelInfo] = []) {
        self.models = models; self.range = range; self.claude = claude; self.codex = codex; self.fast = fast; self.strong = strong
        efforts = Dictionary(models.map { ($0.id, $0.efforts) }, uniquingKeysWith: { a, _ in a })
    }
    let models: [ModelInfo]
    /// The other connected ones: with an own key, on this Mac or at an own address.
    public var open: [ModelChoice: OpenPlanner] = [:]
    /// Subscriptions through other official apps.
    public var agents: [ModelChoice: AgentPlanner] = [:]
    /// Whom the user allowed to take over when the chosen one cannot work. Others are not asked: they may cost money and would get the text of the screen.
    public var heirs: Set<ModelChoice> = []
    /// Gemini when it is chosen itself; nil: there is no key.
    public var gemini: GeminiPlanner?
    /// The free Gemini in reserve; nil: not turned on.
    public var spare: GeminiPlanner?
    public var bench = Bench()
    /// Whether to ask for as little thinking as possible in easy steps. Turned off only in trials, to have something to compare with.
    public var easing = true
    /// Several steps at once (a switch in the settings).
    public var foresees = false
    /// Whether it may think while the user is still finishing the sentence: only through the Claude subscription. With an own key every guess that is not used would cost money.
    public var guesses: Bool { line(.fast).first?.from == .claude && claude?.isPaidByUse == false }
    /// Reported when another one takes over: who and why.
    public var took: @Sendable (String, String) -> Void = { _, _ in }
    public var usable: Bool { spare != nil || !line(.fast).isEmpty || !line(.strong).isEmpty }
    public func has(_ who: ModelChoice) -> Bool { switch who { case .claude: claude != nil; case .chatgpt: codex != nil; case .gemini: gemini != nil; case .grok, .copilot, .google: agents[who] != nil; default: open[who] != nil } }
    /// Whether there is a lower level for a simple step.
    public var canEase: Bool { pick(.light) != pick(.fast) }

    public func fit(_ p: ModelPick, _ tier: Tier) -> ModelPick {
        guard let range else { return p }
        var p = p
        // "The lowest" is below the limits: it is kept for simple work, and for hard work the effort is raised from low.
        if p.effort == "minimal" { guard [.deep, .most].contains(tier) else { return p }; p.effort = "low" }
        p.effort = range.effort(p.effort, tier, allowed: efforts[p.from.rawValue + "|" + p.model] ?? EffortRange.levels)
        return p
    }
    public func pick(_ tier: Tier) -> ModelPick { fit([.fast, .light].contains(tier) ? fast : strong, tier) }

    /// Who will think: the chosen one, then those that may take over. Gemini is here only when it is chosen itself (it takes over through `spare`).
    func line(_ tier: Tier) -> [ModelPick] {
        let want = pick(tier), other = [.fast, .light].contains(tier) ? strong : fast
        let rest = ModelChoice.allCases.filter { $0 != want.from && $0 != .gemini && heirs.contains($0) }.map { fit($0 == other.from ? other : .standard($0, tier, in: models), tier) }
        return ([want] + rest).filter { has($0.from) && !$0.model.isEmpty }
    }
    /// The limit of a subscription is common to all its versions, but Gemini and OpenRouter have one for each.
    static func seat(_ p: ModelPick) -> String { [.claude, .chatgpt, .grok, .copilot, .google, .openai, .deepseek].contains(p.from) ? p.from.rawValue : p.from.rawValue + "|" + p.model }

    public func complete(system: String, prompt: String, image: Data?, tier: Tier) async throws -> String { try await complete(system: system, prompt: prompt, image: image, tier: tier) { _ in } }

    public func complete(system: String, prompt: String, image: Data?, tier: Tier, partial: @escaping @Sendable (String) -> Void) async throws -> String {
        try await send(system: system, prompt: prompt, brief: nil, image: image, tier: tier, partial: partial)
    }
    public func follow(system: String, brief: Brief, image: Data?, tier: Tier, partial: @escaping @Sendable (String) -> Void) async throws -> String {
        try await send(system: system, prompt: brief.text, brief: brief, image: image, tier: tier, partial: partial)
    }
    private func send(system: String, prompt: String, brief: Brief?, image: Data?, tier: Tier, partial: @escaping @Sendable (String) -> Void) async throws -> String {
        let want = pick(tier)
        // Long jobs, pictures and questions outside a conversation are thought over as always.
        let light = [.fast, .light].contains(tier) && image == nil && brief.map { !$0.isLong } ?? false
        let who = line(tier).map { p in var p = p; p.brisk = easing && light && p.isBriskable; p.ahead = foresees && light && p.isForesighted; return p }
        // When all of them are resting and there is no reserve, try anyway: perhaps one has recovered.
        let anyway = spare == nil && who.allSatisfy { !bench.free(Self.seat($0)) }
        var last: (any Error)?
        for p in who where anyway || bench.free(Self.seat(p)) {
            do {
                let r = switch p.from {
                case .claude: if let brief { try await claude!.follow(system: system, brief: brief, image: image, pick: p, partial: partial) } else { try await claude!.ask(system: system, prompt: prompt, image: image, pick: p, partial: partial) }
                case .chatgpt: if let brief { try await codex!.follow(system: system, brief: brief, image: image, pick: p, partial: partial) } else { try await codex!.ask(system: system, prompt: prompt, image: image, pick: p, partial: partial) }
                case .grok, .copilot, .google: if let brief { try await agents[p.from]!.follow(system: system, brief: brief, image: image, pick: p, partial: partial) } else { try await agents[p.from]!.ask(system: system, prompt: prompt, image: image, pick: p, partial: partial) }
                case .gemini: try await gemini!.ask(system: system, prompt: prompt, image: image, pick: p, partial: partial)
                default: try await open[p.from]!.ask(system: system, prompt: prompt, image: image, pick: p, blind: models.first { $0.from == p.from && $0.model == p.model }?.blind == true, partial: partial)
                }
                if p.rawValue != want.rawValue, let why = bench.why(Self.seat(want)) { took(p.from.title, why) }
                return r
            } catch let e as ModelError where e.elsewhere {
                last = e
                // It did not answer once: try again soon; a limit that was reached does not go away quickly.
                let (s, why) = e.pause(p.from.title)
                bench.rest(Self.seat(p), for: s, why: why)
            }
        }
        if let spare {
            for m in GeminiPlanner.backups {
                let p = fit(ModelPick(.gemini, m, [.light, .fast].contains(tier) ? "low" : "medium"), tier)
                guard p.model != want.model, bench.free(Self.seat(p)) else { continue }
                do {
                    let r = try await spare.ask(system: system, prompt: prompt, image: image, pick: p, partial: partial)
                    took(ModelInfo.gemini.first { $0.model == m }?.name ?? "Gemini", bench.why(Self.seat(want)) ?? L("The others are not connected"))
                    return r
                } catch let e as ModelError where e.elsewhere {
                    last = last ?? e
                    let (s, why) = e.pause("Gemini")
                    bench.rest(Self.seat(p), for: s, why: why)
                }
            }
        }
        throw last ?? ModelError.notLoggedIn(want.from.title)
    }

    public func drop(_ run: UUID) async { await claude?.drop(run) }

    public func warmUp(system: String) async {
        guard var first = line(.fast).first else { return }
        first.brisk = easing && first.isBriskable
        first.ahead = foresees && first.isForesighted
        switch first.from {
        case .claude: await claude?.warmUp(system: system, pick: first)
        case .chatgpt: await codex?.warmUp()
        case .grok, .copilot, .google: await agents[first.from]?.warmUp()
        default: break
        }
    }
}
