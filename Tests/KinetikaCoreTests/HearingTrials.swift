import Foundation
import Testing
@testable import KinetikaCore
@testable import KinetikaKit

/// The end of a sentence with real sound: the voices of macOS speak, the models of this Mac listen at real speed.
/// They run only when asked: KINETIKA_HEAR=de,fr (or all) ./test.sh --filter HearingTrials
private let wanted = ProcessInfo.processInfo.environment["KINETIKA_HEAR"].map { $0 == "all" ? Lang.allCases : $0.split(separator: ",").compactMap { Lang(rawValue: String($0)) } }

@Suite(.enabled(if: wanted != nil && SpeechEngine.hearsFiles), .serialized) struct HearingTrials {
    static let voices: [Lang: String] = [.en: "Samantha", .da: "Sara", .de: "Anna", .es: "Mónica", .fr: "Thomas", .hr: "Lana", .it: "Alice", .lt: "Ona", .hu: "Tünde", .nl: "Xander", .pl: "Zosia", .pt: "Joana", .ro: "Ioana", .sk: "Laura", .fi: "Satu", .sv: "Alva", .cs: "Zuzana", .el: "Melina", .bg: "Daria", .ru: "Milena", .uk: "Lesya"]
    /// How the unfinished sentences of `PaceTests` go on after the pause: any words will do.
    static let rest = "Emma Roma"

    private func sound(_ s: String, _ voice: String) throws -> [Float] {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aiff"), p = Process()
        defer { try? FileManager.default.removeItem(at: f) }
        p.executableURL = URL(fileURLWithPath: "/usr/bin/say"); p.arguments = ["-v", voice, "-o", f.path, s]
        try p.run(); p.waitUntilExit()
        var x = try SpeechEngine.load(file: f)
        while let l = x.last, abs(l) < 0.01 { x.removeLast() }
        return Array(x.drop { abs($0) < 0.01 })
    }
    private final class Heap: @unchecked Sendable { let lock = NSLock(); var out: [(Double, String)] = []; func add(_ t: Double, _ s: String) { lock.withLock { out.append((t, s)) } } }

    /// When each sentence was understood, counted from the last sound.
    private func hear(_ e: SpeechEngine, _ x: [Float], _ judge: @escaping @Sendable (String, Int) -> Bool) async throws -> [(Double, String)] {
        let all = [Float](repeating: 0, count: 8192) + x + [Float](repeating: 0, count: 28_672), t0 = Date(), talk = 0.512 + Double(x.count) / 16_000, heap = Heap()
        let stream = AsyncStream<[Float]> { c in Task.detached {
            for (n, i) in stride(from: 0, to: all.count - Segmenter.chunk + 1, by: Segmenter.chunk).enumerated() {
                try? await Task.sleep(for: .seconds(max(0, 0.256 * Double(n + 1) - Date().timeIntervalSince(t0))))
                c.yield(Array(all[i..<i + Segmenter.chunk]))
            }
            c.finish()
        } }
        try await e.listen(stream, speaking: { _ in }, partly: { h, q in judge(h.text, q) }) { h in heap.add(Date().timeIntervalSince(t0) - talk, h.text) }
        return heap.out
    }

    @Test func endsSoonerButNotTooSoon() async throws {
        for l in wanted ?? [] {
            guard let voice = Self.voices[l] else { continue }
            Lang.now = l
            let e = SpeechEngine(); try await e.load { _ in }
            let own = PaceTests.spoken[l] ?? (["Search for flights to Rome", "Open the letter from Emma", "Turn on the light"], ["Search for flights and", "Open the letter from", "When the page opens", "Find a good", "Write to Emma hello", "Send Emma the file", "I want to buy", "Turn the light", "Open my"])
            var old: [Double] = [], new: [Double] = [], both: [Double] = [], early: [String] = []
            for s in own.whole {
                let x = try sound(s, voice)
                old += try await hear(e, x) { _, _ in false }.map(\.0)
                new += try await hear(e, x) { t, q in Flow.ends(t, live: "", quiet: q) }.map(\.0)
                // As if Google heard the same.
                both += try await hear(e, x) { t, q in Flow.ends(t, live: t, quiet: q) }.map(\.0)
            }
            let tail = try sound(Self.rest, voice)
            await withTaskGroup(of: String?.self) { g in
                for (i, s) in own.cut.enumerated() {
                    if i >= 3, let r = await g.next(), let r { early.append(r) }
                    g.addTask {
                        guard let x = try? sound(s, voice) else { return "no sound" }
                        let r = (try? await hear(e, x + [Float](repeating: 0, count: 9_600) + tail) { t, q in Flow.ends(t, live: t, quiet: q) }) ?? []
                        return r.count == 1 ? nil : "«\(s)» → \(r.map(\.1))"
                    }
                }
                for await r in g { if let r { early.append(r) } }
            }
            func mid(_ x: [Double]) -> String { x.isEmpty ? "–" : String(format: "%.0f", x.sorted()[x.count / 2] * 1000) }
            print("HEAR", l.rawValue, "whole: before \(mid(old)) ms, this Mac \(mid(new)) ms, with Google \(mid(both)) ms | too early \(early.count)/\(own.cut.count)", early.joined(separator: " ; "))
        }
        Lang.now = .en
    }
}
