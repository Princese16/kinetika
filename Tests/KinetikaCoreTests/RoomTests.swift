import CoreGraphics
import Testing
@testable import KinetikaCore

@Suite struct RoomTests {
    init() { Lang.now = .en }
    let area = CGRect(x: 0, y: 30, width: 1440, height: 860)
    let small = CGSize(width: 300, height: 90)

    @Test func staysNearWhenFree() {
        let r = Room(area: area) { _ in 0 }.place([small], avoid: [], near: CGPoint(x: 720, y: 130)).frame
        #expect(abs(r.midX - 720) < 12 && abs(r.midY - 130) < 12)
    }

    /// An article in the middle: the text goes to the empty side and not on it.
    @Test func goesAsideFromText() {
        let page = CGRect(x: 380, y: 30, width: 700, height: 860)
        let room = Room(area: area) { $0.intersects(page) ? 1 : 0 }
        let r = room.place([small], avoid: [], near: CGPoint(x: 720, y: 130)).frame
        #expect(!r.intersects(page) && area.contains(r) && room.busy(r) == 0)
    }

    /// Only a narrower text fits into a narrow edge.
    @Test func picksNarrowerShape() {
        let room = Room(area: area) { $0.midX > 260 ? 1 : 0 }
        let p = room.place([small, CGSize(width: 220, height: 130)], avoid: [], near: CGPoint(x: 720, y: 130))
        #expect(p.index == 1 && p.frame.maxX <= 264)
    }

    @Test func neverOnDrawings() {
        let mark = CGRect(x: 500, y: 100, width: 400, height: 40)
        let r = Room(area: area) { _ in 0 }.place([small], avoid: [mark], near: CGPoint(x: 700, y: 120)).frame
        #expect(!r.intersects(mark) && abs(r.midY - 120) < 120)
    }

    /// When there is no free place it chooses the least full one.
    @Test func leastHarmWhenFull() {
        let room = Room(area: area) { $0.midY > 700 ? 0.2 : 1 }
        let r = room.place([small], avoid: [], near: CGPoint(x: 720, y: 130)).frame
        #expect(r.minY >= 690 && area.contains(r))
    }
}
