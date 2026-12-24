import Foundation
import KinetikaCore

/// A comparison of models from a file: the same short tasks for all. The windows are invented, nothing is done.
public enum ModelTrial {
    struct Element: Decodable { var kind: String, label: String, value: String?, at: [Int]? }
    struct Ask: Decodable { var id: String, request: String, system: String?, window: String?, elements: [Element]?, app: String?, bundle: String?, columns: [[Int]]?, drawn: [[Int]]?, history: [String]? }
    struct Plan: Decodable { var picks: [String], asks: [Ask] }
    struct Row: Encodable { var pick: String, ask: String, first: Double?, all: Double, raw: String, error: String?, input = 0, cached = 0, output = 0 }

    /// The models of each provider are tried one after another, and the providers at the same time, so that they do not slow each other down.
    public static func run(file: String, claude: ClaudePlanner?, codex: CodexPlanner?, gemini: GeminiPlanner?, save: @escaping @Sendable (String, Bool) -> Void) async {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: file)), let plan = try? JSONDecoder().decode(Plan.self, from: d) else { save("[]", true); return }
        final class Rows: @unchecked Sendable { let lock = NSLock(); var all: [Row] = []; func add(_ r: Row) -> String { lock.withLock { all.append(r); return String(decoding: (try? JSONEncoder().encode(all)) ?? Data(), as: UTF8.self) } } }
        let rows = Rows()
        await withTaskGroup(of: Void.self) { g in
            for who in [ModelChoice.claude, .chatgpt, .gemini] { g.addTask {
                for p in plan.picks.compactMap(ModelPick.init(rawValue:)) where p.from == who {
                    // Only this provider: another one will not answer for it.
                    var r = RoutedPlanner(claude: who == .claude ? claude : nil, codex: who == .chatgpt ? codex : nil, fast: p, strong: p, range: nil)
                    r.gemini = who == .gemini ? gemini : nil
                    for a in plan.asks {
                        r.bench = Bench()
                        let system = a.system ?? PlannerWire.system(.vital)
                        var state = ScreenState(appName: a.app ?? "Safari", bundleID: a.bundle ?? "com.apple.Safari", windowTitle: a.window ?? "", url: a.elements == nil || a.app != nil ? "" : "https://mail.google.com/",
                                                elements: (a.elements ?? []).enumerated().map { ScreenElement(id: $0.offset + 1, kind: ElementKind(rawValue: $0.element.kind) ?? .text, label: $0.element.label, value: $0.element.value ?? "") })
                        // Places in the window: parts and drawings.
                        func rect(_ b: [Int]) -> CGRect { b.count == 4 ? CGRect(x: b[0], y: b[1], width: b[2], height: b[3]) : .zero }
                        for (i, e) in (a.elements ?? []).enumerated() { let f = rect(e.at ?? []); state.elements[i].x = Int(f.minX); state.elements[i].y = Int(f.minY); state.elements[i].width = Int(f.width); state.elements[i].height = Int(f.height) }
                        if let c = a.columns { _ = Parts.mark(&state.elements, columns: c.map(rect), in: CGRect(x: 0, y: 0, width: 1330, height: 795)) }
                        let drawn = Drawn.lines((a.drawn ?? []).map { Drawn(.circle, rect($0)) }, on: state)
                        let prompt = a.system == nil ? PlannerWire.prompt(request: a.request, state: state, drawn: drawn, history: a.history ?? [], apps: ["Safari", "Mail"], now: "2026-12-22 14:00") : a.request
                        await r.warmUp(system: system)
                        try? await Task.sleep(for: .seconds(who == .gemini ? 0.2 : 1.5))
                        final class Seen: @unchecked Sendable { let lock = NSLock(); var at: Double?; func mark(_ t: Double) { lock.withLock { if at == nil { at = t } } } }
                        let seen = Seen(), before = UsageStore.shared.read().all[who.rawValue] ?? TokenCount(), t = Date()
                        // The models of one provider go in order, so the difference is the tokens of one request.
                        func row(_ first: Double?, _ raw: String, _ error: String?) -> Row {
                            let u = UsageStore.shared.read().all[who.rawValue] ?? TokenCount()
                            return Row(pick: p.rawValue, ask: a.id, first: first, all: Date().timeIntervalSince(t), raw: raw, error: error, input: u.input - before.input, cached: u.cached - before.cached, output: u.output - before.output)
                        }
                        do {
                            let one = r, raw = try await withTimeout(a.system == nil ? 25 : 75) { try await one.complete(system: system, prompt: prompt, image: nil, tier: .fast) { if PlannerWire.partial($0) != nil { seen.mark(Date().timeIntervalSince(t)) } } }
                            save(rows.add(row(seen.lock.withLock { seen.at }, raw, nil)), false)
                        } catch { save(rows.add(row(nil, "", error.localizedDescription)), false) }
                    }
                }
            } }
        }
        save("", true)
    }
}
