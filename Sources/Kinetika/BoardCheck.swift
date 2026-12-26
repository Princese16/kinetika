import AppKit
import KinetikaCore
import KinetikaKit

/// `--check-board LIST FOLDER`: works on the real Excalidraw page, but in its own test window with a temporary memory.
/// Each line of the list is one request, done the whole way as if the user had said it. A line that begins with "=" is drawn as it is, without the model ("; " parts the lines).
/// The answer to a confirmation card stands after a tab; without one the card is refused.
extension AppModel {
    func runBoardCheck(_ list: String, folder: String) async {
        var out: [String] = []
        func note(_ s: String) { out.append(s); try? (out.joined(separator: "\n") + "\n").write(toFile: folder + "/report.txt", atomically: true, encoding: .utf8) }
        guard axTrusted, let url = Bundle.main.url(forResource: "TestWindow", withExtension: "app") else { note("no permission or no test window"); NSApp.terminate(nil); return }
        let c = NSWorkspace.OpenConfiguration(), png = folder + "/board.png"
        c.arguments = ["--board", png]; c.createsNewApplicationInstance = true
        guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else { note("the test window did not open"); NSApp.terminate(nil); return }
        let screen = AXScreen(catalog: catalog, beforeKeys: { @MainActor in self.releaseKeyboard() }, point: { @MainActor c in await self.pointer.show(c) })
        // Nothing is ever done anywhere else: if another window is in front, the check ends.
        func mine() async -> ScreenState? {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier, let s = try? await screen.snapshot(), s.windowTitle == "Kinetika test board", Risk.isBoard(s) else { return nil }
            return s
        }
        for _ in 0..<60 { if let s = await mine(), s.elements.count >= 12 { break }; try? await Task.sleep(for: .milliseconds(300)) }
        try? await Task.sleep(for: .seconds(1))
        let rows = ((try? String(contentsOfFile: list, encoding: .utf8)) ?? "").split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }
        for (n, r) in rows.enumerated() {
            guard let s = await mine() else { note("another window is in front, stopped"); break }
            let t = Date()
            if r[0].hasPrefix("=") {
                _ = await screen.whiteboard(fresh: false)
                let done = await screen.perform(.board(String(r[0].dropFirst()).replacingOccurrences(of: "; ", with: "\n")), on: s)
                note("\(n + 1). \(r[0].prefix(60)) → \(done) \(Self.secs(t))")
            } else {
                input = r[0]
                submitInput()
                var card = ""
                for _ in 0..<900 {
                    try? await Task.sleep(for: .milliseconds(100))
                    if let p = pending, card.isEmpty {
                        card = " | card: \(Consent.question(p.approval.what)) / \(Consent.invite(p.approval.what, voice: true))"
                        if r.count > 1 { card += " / answered: " + r[1]; input = r[1]; submitInput() } else { decide(false) }
                    }
                    if question != nil { card += " | asked: \(question?.q.text ?? "")"; answer(nil) }
                    if !busy { break }
                }
                note("\(n + 1). “\(r[0])” \(Self.secs(t)) “\(reply?.text ?? toast?.text ?? "")”\(card)")
            }
            try? await Task.sleep(for: .milliseconds(1_600))
            try? FileManager.default.removeItem(atPath: folder + "/\(n + 1).png")
            try? FileManager.default.copyItem(atPath: png, toPath: folder + "/\(n + 1).png")
            guard await mine() != nil else { note("another window is in front, stopped"); break }
            note((await screen.whiteboard(fresh: true) ?? ["the board could not be read"]).map { "     " + $0 }.joined(separator: "\n"))
        }
        note("log:\n" + (UserDefaults.standard.stringArray(forKey: "boardLog") ?? []).suffix(30).joined(separator: "\n"))
        app.terminate()
        NSApp.terminate(nil)
    }
    private static func secs(_ t: Date) -> String { String(format: "%.1f s", Date().timeIntervalSince(t)) }
}
