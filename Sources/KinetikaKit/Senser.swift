import Foundation
import KinetikaCore

/// Asks a fast model whether the new lines have what is waited for. Separate from commands: an own process that closes after the answer.
public actor Senser {
    public static let shared = Senser()
    public init() {}

    /// Which wait → which line, nil: asking failed. `like`: the models the user chose, the same fast model is asked.
    public func check(_ waits: [String], _ lines: [String], like main: RoutedPlanner, with other: ModelPick? = nil) async -> [Int: Int]? {
        guard !waits.isEmpty, !lines.isEmpty else { return [:] }
        let pick = other ?? Self.pick(main), claude = main.claude?.aside(), codex = main.codex == nil ? nil : CodexPlanner()
        var r = RoutedPlanner(claude: claude, codex: codex, fast: pick, strong: pick, range: nil, models: main.models)
        r.gemini = main.gemini; r.spare = main.spare; r.open = main.open; r.heirs = main.heirs
        // An own count of errors: if something fails here, commands do not stop because of it.
        let answer = try? await r.complete(system: Sense.system, prompt: Sense.prompt(waits, lines), image: nil, tier: .light)
        await claude?.shutdown(); await codex?.shutdown()
        guard let answer else { return nil }
        return Sense.hits(answer, waits: waits.count, lines: lines.count)
    }
    /// What the person answered to "may I?", by its meaning. nil: asking failed.
    public func consent(_ said: String, what: String, why: String, details: [String], job: String, like main: RoutedPlanner) async -> Consent? {
        let pick = Self.pick(main), claude = main.claude?.aside(), codex = main.codex == nil ? nil : CodexPlanner()
        var r = RoutedPlanner(claude: claude, codex: codex, fast: pick, strong: pick, range: nil, models: main.models)
        r.gemini = main.gemini; r.spare = main.spare; r.open = main.open; r.heirs = main.heirs; r.agents = main.agents
        let one = r, answer = try? await withTimeout(9) { try await one.complete(system: Consent.system, prompt: Consent.prompt(said, what: what, why: why, details: details, job: job), image: nil, tier: .light) }
        await claude?.shutdown(); await codex?.shutdown()
        return answer.flatMap(Consent.read)
    }
    /// Whether the person wants to show something to the camera: decided only from their own words.
    public func camera(_ said: String, before: [String], like main: RoutedPlanner) async -> Camera.Meaning? {
        let pick = Self.pick(main), claude = main.claude?.aside(), codex = main.codex == nil ? nil : CodexPlanner()
        var r = RoutedPlanner(claude: claude, codex: codex, fast: pick, strong: pick, range: nil, models: main.models)
        r.gemini = main.gemini; r.spare = main.spare; r.open = main.open; r.heirs = main.heirs; r.agents = main.agents
        let one = r, answer = try? await withTimeout(9) { try await one.complete(system: Camera.system, prompt: Camera.prompt(said, before: before), image: nil, tier: .light) }
        await claude?.shutdown(); await codex?.shutdown()
        return answer.flatMap(Camera.read)
    }
    /// Which facts in the memory say the same thing. nil: asking failed.
    public func merge(_ m: Memory, like main: RoutedPlanner) async -> [Memory.Merge]? {
        let pick = Self.pick(main), claude = main.claude?.aside(), codex = main.codex == nil ? nil : CodexPlanner()
        var r = RoutedPlanner(claude: claude, codex: codex, fast: pick, strong: pick, range: nil, models: main.models)
        r.gemini = main.gemini; r.spare = main.spare; r.open = main.open; r.heirs = main.heirs; r.agents = main.agents
        let one = r, answer = try? await withTimeout(40) { try await one.complete(system: Memory.mergeSystem, prompt: m.mergePrompt, image: nil, tier: .light) }
        await claude?.shutdown(); await codex?.shutdown()
        return answer.flatMap(Memory.merges)
    }
    public static func pick(_ main: RoutedPlanner) -> ModelPick { main.pick(.light) }
}
