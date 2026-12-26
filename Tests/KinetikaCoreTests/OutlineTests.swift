import CoreGraphics
import Testing
@testable import KinetikaCore

@Suite struct OutlineTests {
    func mask(_ rows: [String]) -> Outline.Mask { Outline.Mask(width: rows[0].count, height: rows.count, at: rows.flatMap { $0.map { UInt8(String($0)) ?? 0 } }) }
    func disc(_ n: Int, _ c: [(Double, Double, Double)]) -> Outline.Mask {
        Outline.Mask(width: n, height: n, at: (0..<n * n).map { i in UInt8((c.firstIndex { hypot(Double(i % n) + 0.5 - $0.0, Double(i / n) + 0.5 - $0.1) < $0.2 } ?? -1) + 1) })
    }
    @Test func followsTheEdge() {
        let l = Outline.lines(disc(200, [(100, 90, 60)]), [1])
        #expect(l.count == 1)
        #expect(l[0].allSatisfy { abs(hypot($0.x - 100, $0.y - 90) - 60) < 1.6 })
        // It goes all the way round, and not only a part of it.
        #expect(Set(l[0].map { Int((atan2($0.y - 90, $0.x - 100) + .pi) / .pi * 4) }).count >= 8)
    }
    @Test func thinPartsAreClosed() {
        // A thin tail: the line goes along it and comes back.
        let l = Outline.lines(mask(["0000000000", "0111100000", "0111111110", "0111100000", "0111100000", "0000000000"]), [1], smooth: 0.3)
        #expect(l.count == 1 && l[0].contains { $0.x > 7 })
    }
    @Test func edgeOfTheScreen() {
        let l = Outline.lines(Outline.Mask(width: 40, height: 30, at: .init(repeating: 1, count: 1200)), [1])
        #expect(l.count == 1 && l[0].allSatisfy { $0.x > -1 && $0.x < 41 && $0.y > -1 && $0.y < 31 })
    }
    @Test func picks() {
        let two = disc(200, [(50, 50, 30), (150, 150, 30)]), one = disc(200, [(80, 80, 50), (180, 180, 6)])
        #expect(Outline.pick(two, box: nil) == .several(2))
        #expect(Outline.pick(one, box: nil) == .found([1]))
        #expect(Outline.pick(two, box: CGRect(x: 118, y: 122, width: 60, height: 60)) == .found([2]))
        #expect(Outline.pick(two, box: CGRect(x: 90, y: 10, width: 40, height: 40)) == .none)
        #expect(Outline.pick(disc(20, []), box: nil) == .none)
    }
    @Test func small() { #expect(Outline.lines(disc(20, []), [1]).isEmpty) }
    @Test func asked() throws {
        func plan(_ a: String) throws -> [Action] { try PlannerWire.parse(#"{"say":"","done":true,"hard":false,"look":false,"actions":[\#(a)]}"#).actions.map(\.action) }
        #expect(try plan(#"{"do":"outline","id":null,"text":null,"at":null}"#) == [.mark(Mark(.outline))])
        #expect(try plan(#"{"do":"outline","id":null,"text":"|| red || Racing car","at":[300,200,950,800]}"#) == [.mark(Mark(.outline, box: [300, 200, 950, 800], tint: .red, note: "Racing car"))])
    }
}
