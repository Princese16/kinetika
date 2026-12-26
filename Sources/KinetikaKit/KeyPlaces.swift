import AppKit
import Carbon.HIToolbox

/// Where the letters are on the keyboard the user has chosen. Shortcuts go by the letter, but keys are pressed by their place.
public enum KeyPlaces {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var plain: [String: Int]?, command: [String: Int]?
    nonisolated(unsafe) private static var watcher: NSObjectProtocol?

    /// nil: this keyboard has no such letter. Before `start` the usual American places are used.
    static func of(_ letter: String, command c: Bool) -> Int? {
        lock.withLock { c ? command : plain }.map { $0[letter] } ?? Keyboard.codes[letter]
    }

    /// The system allows asking about the keyboard only on the main thread, so it is remembered and renewed when it changes.
    @MainActor public static func start() {
        renew()
        guard watcher == nil else { return }
        watcher = DistributedNotificationCenter.default().addObserver(forName: .init(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { _ in MainActor.assumeIsolated { renew() } }
    }
    @MainActor private static func renew() {
        guard let s = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(), let p = TISGetInputSourceProperty(s, kTISPropertyUnicodeKeyLayoutData) else { return }
        let d = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data, a = letters(d, command: false), b = letters(d, command: true)
        lock.withLock { plain = a; command = b }
    }

    /// The letters a to z and the places that type them.
    static func letters(_ layout: Data, command: Bool) -> [String: Int] {
        var out: [String: Int] = [:]
        layout.withUnsafeBytes { raw in
            guard let l = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            for code in 0..<51 {
                var dead: UInt32 = 0, n = 0, c = [UniChar](repeating: 0, count: 4)
                guard UCKeyTranslate(l, UInt16(code), UInt16(kUCKeyActionDown), command ? UInt32(cmdKey >> 8) : 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &n, &c) == noErr, n == 1 else { continue }
                let s = String(utf16CodeUnits: c, count: 1)
                if s >= "a", s <= "z", s.count == 1, out[s] == nil { out[s] = code }
            }
        }
        return out
    }
}
