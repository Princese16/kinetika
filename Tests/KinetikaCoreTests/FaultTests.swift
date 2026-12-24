import Foundation
import Testing
@testable import KinetikaCore

/// A malformed answer of the model: what is fine is done, and the rest is explained exactly.
@Suite struct FaultTests {
    init() { Lang.now = .en }
    @Test func oneBadActionDoesNotSpoilTheRest() throws {
        let r = try PlannerWire.parse(#"{"say":"Done","done":true,"actions":[{"do":"open","text":"Mail"},{"do":"right","text":"Steam"},{"do":"wait","text":"1"}]}"#)
        #expect(r.actions.map(\.action) == [.openApp("Mail")] && !r.done && r.say.isEmpty && r.fault?.contains("quit") == true)
    }
    @Test func smallMistakesAreUnderstood() throws {
        let r = try PlannerWire.parse(#"{"say":"","done":false,"actions":[{"do":"click","id":"12"},{"do":"right","id":null,"at":[500,990],"text":"Steam"},{"do":"wait","text":1},{"do":"bar","text":"ChatGPT"}]}"#)
        #expect(r.actions.map(\.action) == [.click(12), .mouse(.right, .place([496, 986, 504, 994], "Steam")), .wait(1), .bar("ChatGPT")] && r.fault == nil)
    }
    @Test func reasonIsTold() {
        #expect(PlannerWire.trouble("I cannot do that").contains("JSON"))
        #expect(PlannerWire.trouble(#"{"actions":[]}"#).contains("done"))
        #expect(PlannerWire.trouble(#"{"done":false,"actions":[{"do":"fly"}]}"#).contains("fly"))
        #expect(!PlannerError.unreadable("x").localizedDescription.contains("not understand"))
    }
    /// After a bad answer the model gets the reason and corrects itself.
    @Test func engineRecovers() async throws {
        final class Two: Planner, @unchecked Sendable {
            var n = 0, briefs: [String] = []
            func complete(system: String, prompt user: String, image: Data?, tier: Tier) async throws -> String {
                n += 1; briefs.append(user)
                return n == 1 ? #"{"say":"","done":false,"actions":[{"do":"right","text":"Steam"}]}"# : #"{"say":"Fine.","done":true,"actions":[]}"#
            }
        }
        struct Page: Screen {
            func snapshot() async throws -> ScreenState { ScreenState(appName: "Notes", bundleID: "com.apple.Notes", windowTitle: "x", elements: [ScreenElement(id: 1, kind: .button, label: "A")]) }
            func perform(_ a: Action, on s: ScreenState) async -> ActionResult { .done }
            func settle(after: Action) async {}
        }
        let two = Two()
        let e = Engine(screen: Page(), decider: nil, planner: two, apps: [], browsers: [], now: { "" }, approve: { _ in true }, report: { _ in })
        let o = try await e.run("arrange something interesting with that app")
        #expect(o.ok && two.n == 2 && two.briefs[1].contains("it needs the id of an element"))
    }
}
