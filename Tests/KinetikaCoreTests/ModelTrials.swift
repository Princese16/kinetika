import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import KinetikaCore
@testable import KinetikaKit

/// Trials with a real model. They run only when asked: KINETIKA_TRIAL=claude (or chatgpt) ./test.sh --filter ModelTrials
private let trial = ProcessInfo.processInfo.environment["KINETIKA_TRIAL"].flatMap(ModelChoice.init(rawValue:))

@Suite(.enabled(if: trial != nil), .serialized) struct ModelTrials {
    init() { Lang.now = .en }
    private func planner() -> RoutedPlanner { RoutedPlanner(claude: ClaudePlanner(), codex: CodexPlanner(), fast: .standard(trial!, .fast), strong: .standard(trial!, .strong)) }

    /// What people really answer to the card, in several languages.
    @Test func answersByMeaning() async {
        let wipe = "Erase on the board", send = "Press: button “Send”"
        let said: [(String, String, [Consent])] = [
            ("yes", send, [.yes]), ("oh go on then", send, [.yes]), ("no no, rather make the text bigger", wipe, [.change]), ("yes but fix the ending first", send, [.change]), ("what will it erase?", wipe, [.change, .other]),
            ("mum, is dinner ready?", send, [.other]), ("na gut, mach das", send, [.yes]), ("lieber doch nicht", wipe, [.no]), ("vas-y, envoie-le", send, [.yes]), ("non, plutôt à Emma", send, [.change]), ("venga, dale", send, [.yes]),
            ("espera un momento", send, [.no, .change]), ("ну давай, отправляй", send, [.yes]), ("いいよ、お願い", send, [.yes]), ("算了，不用了", wipe, [.no]), ("لا، ليس الآن", send, [.no]),
        ]
        await withTaskGroup(of: (String, Consent?, [Consent], Double).self) { g in
            for (s, w, want) in said { g.addTask { let t = Date(); return (s, await Senser().consent(s, what: w, why: "", details: w == send ? ["To: alex@example.com"] : [], job: w == send ? "write to Alex that I'll be late" : "tidy up the board", like: planner()), want, Date().timeIntervalSince(t)) } }
            for await (s, got, want, t) in g { print(String(format: "TRIAL %.1f s", t), got.map { want.contains($0) } == true ? "OK  " : "MISS", s, "→", got.map { "\($0)" } ?? "nothing") }
        }
    }

    /// A board on paper: corrections are worked out exactly as on the real one.
    private actor PaperBoard: Screen {
        var raw: String, log: [String] = []
        let state = ScreenState(appName: "Safari", bundleID: "com.apple.Safari", windowTitle: "Excalidraw", url: "https://excalidraw.com/", elements: ["Rectangle", "Diamond", "Ellipse", "Arrow", "Line", "Draw", "Text", "Undo", "Redo", "Help"].enumerated().map { ScreenElement(id: $0 + 1, kind: .button, label: $1) })
        init(_ r: String) { raw = r }
        var read: BoardRead { BoardRead(place: "x", items: BoardRead.items(raw) ?? []) }
        func snapshot() async throws -> ScreenState { state }
        func settle(after a: KinetikaCore.Action) async {}
        func whiteboard(fresh: Bool) async -> [String]? { read.lines + ["The window shows a part about 1130 wide and 730 high (zoom 100 %)."] }
        func ownsWhat(_ a: KinetikaCore.Action, on s: ScreenState) async -> Bool { if case .board(let t) = a { !BoardPlan(t, on: read).wipes(read) } else { false } }
        func asked(_ s: String) { log.append("ASKED: " + s) }
        func perform(_ a: KinetikaCore.Action, on s: ScreenState) async -> ActionResult {
            guard case .board(let t) = a else { log.append("OTHER: \(a.brief(on: s))"); return .done }
            let p = BoardPlan(t, on: read); log.append("\(t.split(separator: "\n").count) lines, not understood \(p.bad), new \(p.shapes.count), links \(p.links.count), erased \(p.delete.count), all \(p.clear)")
            guard let e = BoardEdit(p, raw) else { return .failed("The board did not react.") }
            raw = e.json
            let f = read.faults
            log.append("   now wrong: \(f)\n      " + t.split(separator: "\n").joined(separator: "\n      "))
            return f.isEmpty ? .done : .failed("Drawn, but it does not look right: \(f.prefix(12).joined(separator: "; ")). Repair just that, with the numbers and places from the board lines.")
        }
    }
    private static func paper(_ rows: String) -> String {
        let p = BoardPlan(rows, on: BoardRead(place: "", items: []))
        var e: [[String: Any]] = []
        for (k, s) in p.shapes.enumerated() {
            var d: [String: Any] = ["id": "s\(k)", "x": s.rect.minX, "y": s.rect.minY, "width": s.rect.width, "height": s.rect.height, "strokeColor": BoardInk.stroke(s.tint), "backgroundColor": s.filled ? "#a5d8ff" : "transparent"]
            switch s.form { case .box: d["type"] = "rectangle"; case .oval: d["type"] = "ellipse"; case .diamond: d["type"] = "diamond"; case .path: continue; case .text(let h): d["type"] = "text"; d["fontSize"] = h; d["text"] = s.text }
            e.append(d)
            if s.text.isEmpty { continue }; if case .text = s.form { continue }
            let w = CGFloat(s.text.count) * 11
            e.append(["id": "l\(k)", "type": "text", "containerId": "s\(k)", "x": s.rect.midX - w / 2, "y": s.rect.midY - 12, "width": w, "height": 25, "fontSize": 20, "text": s.text])
        }
        for (k, l) in p.links.enumerated() {
            guard case .new(let a) = l.from, case .new(let b) = l.to else { continue }
            let (x, y) = BoardPlan.edges(p.shapes[a].rect, p.shapes[b].rect)
            e.append(["id": "r\(k)", "type": "arrow", "x": x.x, "y": x.y, "width": abs(y.x - x.x), "height": abs(y.y - x.y), "points": [[0, 0], [y.x - x.x, y.y - x.y]], "endArrowhead": "arrow", "strokeColor": "#1e1e1e", "startBinding": ["elementId": "s\(a)"], "endBinding": ["elementId": "s\(b)"]])
        }
        return String(decoding: try! JSONSerialization.data(withJSONObject: ["type": "excalidraw/clipboard", "elements": e]), as: UTF8.self)
    }

    /// A photo instead of the user's screen: whether the model chooses the outline and hits the thing.
    /// KINETIKA_TRIAL_PHOTOS: a folder with zebra.jpg (one animal) and three.jpg (a parrot, a guitar and a flower next to each other).
    private actor PhotoDesk: Screen {
        let file: String; var log: [String] = [], traced = 0, sketched = 0, circled = 0
        init(_ f: String) { file = f }
        func snapshot() async throws -> ScreenState { ScreenState(appName: "Finder", bundleID: "com.apple.finder", windowTitle: "", elements: [ScreenElement(id: 1, kind: .button, label: "New folder", x: 1300, y: 60)]) }
        func settle(after a: KinetikaCore.Action) async {}
        func picture(window: Bool) async -> Data? { log.append("picture"); return try? Data(contentsOf: URL(fileURLWithPath: file)) }
        func perform(_ a: KinetikaCore.Action, on s: ScreenState) async -> ActionResult {
            if case .sketch = a { sketched += 1 }
            if case .mark(let m) = a, m.shape == .circle { circled += 1 }
            guard case .mark(let m) = a, m.shape == .outline else { log.append(String("\(a)".prefix(160))); return .done }
            guard let i = (try? Data(contentsOf: URL(fileURLWithPath: file))).flatMap(NSBitmapImageRep.init(data:))?.cgImage else { return .failed("no picture") }
            let b = m.box.map { CGRect(x: Double($0[0]) / 1000, y: Double($0[1]) / 1000, width: Double($0[2] - $0[0]) / 1000, height: Double($0[3] - $0[1]) / 1000) }, r = Contour.search(i, box: b)
            if case .found(let f) = r { traced += 1; log.append("OUTLINE \(m.box ?? []) \(m.tint.map(\.rawValue) ?? "") \(m.note ?? "") → " + String(format: "%.0f %.0f %.0f %.0f, fits %.2f", f.box.minX * 1000, f.box.minY * 1000, f.box.maxX * 1000, f.box.maxY * 1000, f.fit)); return .done }
            log.append("outline \(m.box ?? []) → not found"); return .failed(Contour.trouble(r, boxed: b != nil))
        }
    }
    @Test func outlineOrSketch() async {
        guard let dir = ProcessInfo.processInfo.environment["KINETIKA_TRIAL_PHOTOS"] else { return }
        let asked: [(String, String, String)] = [("zebra", "trace the zebra", "traced"), ("three", "draw the outline of the parrot", "traced"), ("three", "zeichne die Umrisse der Gitarre in Rot nach und schreib dazu, was es ist", "traced"), ("zebra", "draw a rocket", "sketched"), ("three", "circle the new folder button", "circled")]
        await withTaskGroup(of: String.self) { g in
            for (f, q, want) in asked { g.addTask {
                let desk = PhotoDesk(dir + "/" + f + ".jpg"), r = planner(), t = Date()
                var e = Engine(screen: desk, decider: nil, planner: r, apps: ["Notes", "Safari"], browsers: [], now: { "2026-01-05 12:00" }, approve: { _ in true }, report: { _ in })
                e.caution = .vital
                let o = try? await e.run(q), n = ["traced": await desk.traced, "sketched": await desk.sketched, "circled": await desk.circled]
                await r.claude?.shutdown(); await r.codex?.shutdown()
                let ok = n[want, default: 0] == 1 && n.filter { $0.key != want }.values.allSatisfy { $0 == 0 }
                return "TRIAL \(ok ? "OK  " : "MISS") “\(q)” \(String(format: "%.1f s", Date().timeIntervalSince(t)))\n   " + (await desk.log).joined(separator: "\n   ") + "\n   “\(o?.message ?? "error")”"
            } }
            for await x in g { print(x) }
        }
    }

    @Test func boardOnPaper() async {
        let good = Self.paper("""
        p1 box 0 0 460 220 blue
        p2 box 520 0 460 220 purple
        p3 box 260 270 460 220 green
        text 490 -50 28 | A weekend at the lake
        text 230 32 20 | 1. What to pack
        text 230 90 16 | Tent and sleeping bags
        text 230 125 16 | Warm clothes for the evening
        text 750 32 20 | 2. Who brings what
        a1 box 540 90 120 70 yellow fill | Food
        a2 box 690 90 120 70 orange fill | Boat
        a3 box 840 90 120 70 green fill | Music
        arrow a1 > a2
        arrow a2 > a3
        text 490 302 20 | 3. The plan
        text 490 360 16 | Leave on Friday at five
        text 490 395 16 | Swim before breakfast
        """)
        var o = try! JSONSerialization.jsonObject(with: Data(good.utf8)) as! [String: Any], e = o["elements"] as! [[String: Any]]
        for k in e.indices where e[k]["type"] as? String == "text" && e[k]["containerId"] == nil {
            func n(_ s: String) -> Double { (e[k][s] as! NSNumber).doubleValue }
            let w = n("width") * 1.4, h = n("height") * 1.4
            e[k]["x"] = n("x") - w * 0.6; e[k]["y"] = n("y") - h * 0.5; e[k]["fontSize"] = n("fontSize") * 1.4; e[k]["width"] = w; e[k]["height"] = h
        }
        o["elements"] = e
        let broken = String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self)
        await withTaskGroup(of: String.self) { g in
            for (l, q, r) in [(Lang.en, "make the table bigger, the text is too small", good), (.de, "räum auf, die Texte ragen aus den Kästen", broken), (.es, "el texto es demasiado pequeño, no lo puedo leer", good)] {
                g.addTask {
                    let f = PaperBoard(r), t = Date(), before = BoardRead(place: "", items: BoardRead.items(r)!)
                    var x = Engine(screen: f, decider: nil, planner: planner(), apps: ["Safari"], browsers: ["com.apple.Safari"], now: { "2026-12-26 12:00" }, approve: { a in await f.asked(a.what + " " + a.why); return false }, report: { _ in })
                    x.caution = .vital
                    let o = try? await x.run(q), log = await f.log, end = await f.read
                    func small(_ b: BoardRead) -> Int { b.items.filter { $0.kind == .text }.map { Int($0.size) }.min() ?? 0 }
                    return "TRIAL \(l) “\(q)” \(String(format: "%.1f s", Date().timeIntervalSince(t))) “\(o?.message ?? "error")” faults \(before.faults.count) → \(end.faults.count), smallest letters \(small(before)) → \(small(end)), things \(before.items.count) → \(end.items.count)\n   " + log.joined(separator: "\n   ")
                }
            }
            for await s in g { print(s) }
        }
    }
}
