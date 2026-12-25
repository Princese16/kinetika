import Testing
@testable import KinetikaCore

/// The permission of an older version is in the way after an update.
@Suite struct TrustTests {
    @Test(arguments: [
        (false, "version 1", "version 2", true),   // updated: the old entry blocks the new version
        (false, nil, "version 2", true),           // updated from a version that kept no note
        (false, "new", "version 1", false),        // first launch: nothing to remove
        (false, "version 1", "version 1", false),  // the user switched it off
        (true, "version 1", "version 2", false),   // it already works
        (false, "version 1", nil, false),
    ] as [(Bool, String?, String?, Bool)]) func onlyAfterAnUpdate(_ trusted: Bool, _ known: String?, _ current: String?, _ stale: Bool) {
        #expect(Trust.isStale(trusted: trusted, known: known, current: current) == stale)
    }
}

/// The pointer shows the settings only when the message sends the user there.
@Suite struct WaymarkTests {
    @Test(arguments: Lang.allCases) func knowsMessagesAboutSettings(_ l: Lang) {
        defer { Lang.now = .en }
        Lang.now = l
        for m in [Trust.advice, L("This task needs an AI. Add one or choose a model in Settings."), L("\("Claude") is not connected. Connect it in Kinetika's settings."),
                  L("The \("OpenAI") key was not accepted. Check it in Kinetika's settings.")] { #expect(Waymark.isAboutSettings(m), "\(l): \(m)") }
        for m in ["", "Claude", L("Done"), L("Could not connect."), L("\("Claude") was not found on this Mac.")] { #expect(!Waymark.isAboutSettings(m), "\(l): \(m)") }
    }
}
