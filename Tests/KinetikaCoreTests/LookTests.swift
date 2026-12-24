import CoreGraphics
import Foundation
import Testing
@testable import KinetikaCore

@Suite struct LookTests {
    init() { Lang.now = .en }
    /// The title of the job comes with the first answer and is handed to the label.
    @Test func title() async throws {
        let r = try PlannerWire.parse(##"{"say":"","done":false,"hard":false,"look":false,"actions":[],"title":" “Letter  to Andrew”. "}"##)
        #expect(r.title == "Letter to Andrew")
        #expect(try PlannerWire.parse(##"{"say":"","done":true,"actions":[],"title":null}"##).title.isEmpty)
        #expect(try PlannerWire.parse(##"{"say":"","done":true,"actions":[]}"##).title.isEmpty)
        #expect(PlannerWire.name(String(repeating: "long ", count: 20)).count <= 37)
        #expect(PlannerWire.name(" “”. ").isEmpty)
    }

    /// Every field is required in the schema: otherwise ChatGPT does not accept it.
    @Test func schema() {
        let p = PlannerWire.schema["properties"] as? [String: Any] ?? [:]
        #expect(Set(p.keys) == Set(PlannerWire.schema["required"] as? [String] ?? []))
    }

    @Test func englishTitle() {
        #expect(PlannerWire.system(.vital, in: .es).contains("Spanish"))
        #expect(!PlannerWire.system(.vital, in: .en).contains("Spanish"))
    }

    /// On plain white or black without a panel, on busy, grey or unknown with a panel.
    @Test func paper() {
        let area = CGRect(x: 0, y: 0, width: 800, height: 600)
        var m = Room(area: area) { $0.minX >= 400 ? 1 : 0 }
        let left = CGRect(x: 40, y: 40, width: 200, height: 60), right = left.offsetBy(dx: 420, dy: 0)
        #expect(m.paper(left) == .busy(dark: false))
        m.light = { $0.minY < 300 ? 0.95 : 0.1 }
        #expect(m.paper(left) == .white)
        #expect(m.paper(left.offsetBy(dx: 0, dy: 400)) == .black)
        #expect(m.paper(right) == .busy(dark: false))
        #expect(m.paper(right.offsetBy(dx: 0, dy: 400)) == .busy(dark: true))
        m.light = { _ in 0.5 }
        #expect(m.paper(left) == .busy(dark: false))
    }
}
