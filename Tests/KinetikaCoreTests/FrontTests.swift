import Testing
@testable import KinetikaCore

/// Kinetika's own settings leave the front only for work that needs the window below them.
@Suite struct FrontTests {
    @Test func settingsStayWhenNothingIsDoneBelow() {
        for a in [Action.wait(1), .clearMarks, .screenshot(.screen), .screenshot(.window), .aside(.away), .aside(.left), .aside(.mouse), .openApp("Notes"), .openURL("https://example.com"), .bar("Wi-Fi")] {
            #expect(!a.needsFront, "\(a)")
        }
    }
    @Test func workBelowNeedsTheFront() {
        for a in [Action.click(1), .type(1, "a"), .replace(1, "a"), .fill("a"), .press(KeyChord("cmd+w")!), .find("a"), .aside(.element(2))] {
            #expect(a.needsFront, "\(a)")
        }
    }
}
