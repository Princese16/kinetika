import Foundation
import Testing
@testable import KinetikaCore

@Suite struct MindTests {
    init() { Lang.now = .en }
    @Test func knowsWhenToThink() {
        for s in ["Is it worth buying this computer", "Give me advice which phone to take", "Find the best hotel in Rome for a weekend", "Plan a trip to Paris for me"] { #expect(Mind.needsThought(s), "\(s)") }
        for s in ["Open Gmail", "Turn on the VPN", "Write to Emma that I will be late", "Close this window now"] { #expect(!Mind.needsThought(s), "\(s)") }
        #expect(Mind.givesUp("I could not find the page.")); #expect(!Mind.givesUp("I would take the “Vivobook”, it is light."))
    }
    /// A small thing is for the fast model, and for an opinion only one step is done more carefully.
    @Test func thinksOnceThenHurries() async throws {
        let p = ShakyPlanner([say("", a: act("click", id: 2)), say("", a: act("click", id: 2)), say("I would take the second one.", done: true)])
        _ = try await Engine(screen: FakeScreen(pages(9)), decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in }).run("Give advice which of these options to take")
        #expect(p.tiers == [.deep, .fast, .fast])
        let q = ShakyPlanner([say("", done: true, a: act("click", id: 2))])
        _ = try await Engine(screen: FakeScreen(pages(9)), decider: nil, planner: q, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in }).run("Do one small thing in this window")
        #expect(q.tiers == [.fast])
    }
    @Test func triesAnotherWayOnce() async throws {
        let p = ShakyPlanner([say("", a: act("click", id: 2)), say("I could not open it.", done: true), say("", a: act("click", id: 1)), say("", done: true)]), s = FakeScreen(pages(9))
        #expect(try await Engine(screen: s, decider: nil, planner: p, apps: apps, browsers: [], now: { "" }, approve: { _ in false }, report: { _ in }).run("Do one small thing in this window").ok)
        #expect(s.done.count == 2); #expect(p.tiers == [.fast, .fast, .deep, .fast]); #expect(p.prompts[2].contains("resourceful"))
    }
}
