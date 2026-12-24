import Foundation
import Testing
@testable import KinetikaCore

@Suite struct GlanceTests {
    init() { Lang.now = .en }
    func look(_ boxes: [(Range<Int>, Range<Int>)] = [], place: [Int] = [1], base: UInt8 = 200) -> Glance {
        var p = [UInt8](repeating: base, count: Glance.size)
        for (xs, ys) in boxes { for y in ys.lowerBound * 4..<ys.upperBound * 4 { for x in xs.lowerBound * 4..<xs.upperBound * 4 { p[y * Glance.wide * 4 + x] = 40 } } }
        return Glance(place: place, pixels: p)
    }
    @Test func tellsBigSmallAndNothing() {
        var w = Watcher()
        w.see(look()); w.mark()
        #expect(w.change() == Change.none)
        w.see(look([(10..<13, 5..<6)]))
        #expect(w.change() == .small([156, 125, 203, 150]))
        w.see(look([(0..<40, 0..<20)]))
        #expect(w.change() == .big)
        w.see(look(place: [2]))
        #expect(w.change() == .big)
    }
    @Test func ignoresWhatAlwaysMoves() {
        var w = Watcher()
        for i in 0..<8 { w.see(look(i % 2 == 0 ? [(0..<20, 0..<15)] : [])) }
        w.mark()
        w.see(look([(0..<20, 0..<15)]))
        #expect(w.change() == Change.none)
        w.see(look([(0..<20, 0..<15), (40..<44, 30..<32)]))
        if case .small? = w.change() {} else { Issue.record("not noticed") }
    }
    final class Seeing: Screen, @unchecked Sendable {
        let change: Change; var photos = 0, done = 0
        init(_ c: Change) { change = c }
        func snapshot() async throws -> ScreenState { state([.init(id: 1, kind: .button, label: "Switch"), .init(id: 2, kind: .button, label: "Next"), .init(id: 3, kind: .text, label: "Hello"), .init(id: 4, kind: .text, label: "More")]) }
        func perform(_ a: Action, on: ScreenState) async -> ActionResult { done += 1; return .done }
        func settle(after: Action) async {}
        func picture(window: Bool) async -> Data? { photos += 1; return Data([1]) }
        func change() async -> Change? { change }
    }
    @Test func asksForAPictureOnlyWhenTextDoesNotExplain() async throws {
        for (c, photos, asked) in [(Change.big, 0, 1), (.small([1, 1, 9, 9]), 1, 2), (.none, 0, 2)] {
            let s = Seeing(c), p = FakePlanner([#"{"say":"","done":true,"actions":[{"do":"click","id":1,"text":null}]}"#, #"{"say":"","done":true,"actions":[]}"#])
            let e = Engine(screen: s, decider: nil, planner: p, apps: [], approve: { _ in true }, report: { _ in })
            #expect(try await e.run("neatly handle that matter in the form").ok)
            #expect(s.photos == photos, "\(c)"); #expect(p.prompts.count == asked, "\(c)"); #expect(s.done == 1)
        }
    }
}
