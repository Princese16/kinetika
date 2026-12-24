import Foundation
import Testing
@testable import KinetikaCore

@Suite struct MouseTests {
    init() { Lang.now = .en }
    let finder = ScreenState(appName: "Finder", bundleID: "com.apple.finder", windowTitle: "Downloads", elements: [
        .init(id: 1, kind: .row, label: "contract.pdf"), .init(id: 2, kind: .row, label: "Work"), .init(id: 3, kind: .row, label: "Trash"), .init(id: 4, kind: .row, label: "Setup.pkg"),
        .init(id: 5, kind: .slider, label: "Volume"), .init(id: 6, kind: .menuItem, label: "Move to Trash"), .init(id: 7, kind: .menuItem, label: "Rename"), .init(id: 8, kind: .button, label: ""),
        .init(id: 9, kind: .slider, label: "Slide to pay"), .init(id: 10, kind: .field, label: "Password", secure: true), .init(id: 11, kind: .field, label: "Letter"), .init(id: 12, kind: .button, label: "Send"),
    ])
    func act(_ json: String) throws -> Action? { try PlannerWire.parse(#"{"say":"","done":false,"hard":false,"look":false,"title":null,"actions":["# + json + "]}").actions.first?.action }
    func verdict(_ a: Action, _ s: ScreenState? = nil) -> Verdict { Risk.assess(a, on: s ?? finder, origin: .planner, request: "") }
    func asks(_ a: Action) -> Bool { if case .ask = verdict(a) { true } else { false } }
    func denied(_ a: Action, _ s: ScreenState? = nil) -> Bool { if case .deny = verdict(a, s) { true } else { false } }

    @Test func replies() throws {
        #expect(try act(#"{"do":"double","id":1,"text":null,"at":null,"risky":false}"#) == .mouse(.double, .element(1)))
        #expect(try act(#"{"do":"right","id":null,"text":"file","at":[1,2,30,40],"risky":false}"#) == .mouse(.right, .place([1, 2, 30, 40], "file")))
        #expect(try act(#"{"do":"drag","id":null,"text":null,"at":[1,2],"risky":false}"#) == .drag(.element(1), .element(2)))
        #expect(try act(#"{"do":"drag","id":null,"text":"card|column","at":[1,2,30,40,500,2,600,90],"risky":false}"#) == .drag(.place([1, 2, 30, 40], "card"), .place([500, 2, 600, 90], "column")))
        #expect(try act(#"{"do":"drag","id":5,"text":"70%","at":null,"risky":false}"#) == .slide(5, 70))
        #expect((try? act(#"{"do":"drag","id":5,"text":"rightwards","at":null,"risky":false}"#)) == nil)
        #expect((try? act(#"{"do":"drag","id":null,"text":null,"at":[1,1],"risky":false}"#)) == nil)
        #expect((try? act(#"{"do":"drag","id":null,"text":null,"at":[1,2,3],"risky":false}"#)) == nil)
        #expect(try act(#"{"do":"select","id":11,"text":"tomorrow|2","at":null,"risky":false}"#) == .select(11, "tomorrow|2"))
        #expect(try act(#"{"do":"format","id":11,"text":"bold+italic: tomorrow 18:30","at":null,"risky":false}"#) == .select(11, "tomorrow 18:30", [.bold, .italic]))
        #expect((try? act(#"{"do":"format","id":11,"text":"redly: tomorrow","at":null,"risky":false}"#)) == nil)
        #expect(try act(#"{"do":"attach","id":11,"text":null,"at":null,"risky":false}"#) == .attach(11))
    }

    @Test func words() {
        let t = "Bring in and bring in, then rest."
        #expect(Passage("in").places(in: t).map(\.location) == [6, 19])
        #expect(Passage("in|2") == { var p = Passage("in"); p.nth = 2; return p }())
        #expect(Passage("bring").places(in: t) == [NSRange(location: 13, length: 5)])
        #expect(Passage("BRING").places(in: t).count == 2)
        #expect(Passage("*").places(in: "😀 a") == [NSRange(location: 0, length: 4)])
        #expect(Passage("rest.").places(in: t).count == 1)
        #expect(Passage("missing").places(in: t).isEmpty && Passage("*").places(in: "").isEmpty)
        #expect(Passage("a|b").words == "a|b")
    }

    @Test func safety() {
        #expect(verdict(.drag(.element(1), .element(2))) == .allow)
        #expect(verdict(.mouse(.right, .element(8))) == .allow && verdict(.click(7)) == .allow)
        #expect(verdict(.mouse(.double, .element(1))) == .allow && verdict(.slide(5, 10)) == .allow)
        for a in [Action.drag(.element(1), .element(3)), .mouse(.double, .element(4)), .click(6), .slide(9, 100), .drag(.element(1), .place([1, 1, 9, 9], "")), .mouse(.double, .element(12)), .drag(.element(1), .place([1, 1, 9, 9], "Trash"))] {
            #expect(asks(a) && Risk.stillAsks(a, on: finder), "\(a)")
        }
        #expect(!Risk.stillAsks(.drag(.element(1), .element(2)), on: finder) && !Risk.stillAsks(.mouse(.right, .element(1)), on: finder))
        for a in [Action.attach(10), .select(10, "*"), .mouse(.right, .element(99)), .drag(.element(1), .element(99)), .slide(1, 5)] { #expect(denied(a), "\(a)") }
        #expect(denied(.attach(nil), ScreenState(appName: "Terminal", bundleID: "com.apple.Terminal")))
        #expect(denied(.drag(.place([1, 1, 2, 2], "a"), .place([3, 3, 4, 4], "b")), ScreenState(appName: "Passwords", bundleID: "com.apple.Passwords")))
    }

    @Test func numbersStayRight() {
        #expect(Action.drag(.element(1), .element(2)).real([1: 7, 2: 8]) == .drag(.element(7), .element(8)))
        #expect(Action.mouse(.right, .element(1)).real([:]) == .mouse(.right, .element(-2)))
        #expect(Action.select(3, "a", [.bold]).real([3: 9]) == .select(9, "a", [.bold]))
    }
}
