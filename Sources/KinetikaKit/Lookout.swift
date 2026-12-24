import AppKit
import ApplicationServices
import IOKit.ps
import KinetikaCore

/// The eyes of the rules: they look only at what the existing rules need. Everything stays on this Mac, no AI takes part.
public actor Lookout {
    public static let shared = Lookout()
    private var textsAt = Date.distantPast, badgesAt = Date.distantPast
    private var woken: Set<pid_t> = []
    public init() {}

    public static var downloads: URL { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] }
    /// Whether the Mac allows seeing the Downloads folder. The first time, the Mac itself asks for permission.
    public static func seesDownloads() -> Bool { (try? FileManager.default.contentsOfDirectory(atPath: downloads.path)) != nil }

    /// `texts` false: Kinetika itself is working on the screen now, so texts are not looked at.
    public func look(_ rules: [Rule], texts: Bool = true) async -> Senses {
        var s = Senses()
        var wantsFiles = false, wantsBanners = false, wantsBadges = false, wantsRunning = false, wantsPower = false, texted: [(Int, String, String)] = []
        for r in rules where r.on {
            switch r.when {
            case .download: wantsFiles = true
            case .message(_, let w): wantsBanners = true; if w.isEmpty { wantsBadges = true }
            case .text(let a, let w), .gone(let a, let w): texted.append((r.id, a, w))
            case .opens, .quits: wantsRunning = true
            case .battery: wantsPower = true
            case .clock, .date, .line, .sense: break
            }
        }
        if wantsFiles { s.files = Self.files(Self.downloads) }
        if wantsRunning { s.running = Self.apps().compactMap(\.localizedName) }
        if wantsPower { s.battery = Self.power() }
        guard AXIsProcessTrusted() else { return s }
        if wantsBanners { s.banners = Self.banners() }
        if wantsBadges, s.now.timeIntervalSince(badgesAt) > 2.5 { badgesAt = s.now; s.badges = Self.badges() }
        // Reading windows costs the most, so it is done the least often.
        if texts, !texted.isEmpty, s.now.timeIntervalSince(textsAt) > 4 {
            textsAt = s.now
            for (id, app, words) in texted { if let n = count(words, in: app) { s.texts[id] = n } }
        }
        return s
    }

    static func apps() -> [NSRunningApplication] { NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular } }

    static func files(_ u: URL) -> [String: Int]? {
        guard let all = try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]) else { return nil }
        return Dictionary(all.map { f in let v = try? f.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey]); return (f.lastPathComponent, v?.isDirectory == true ? 1 : v?.fileSize ?? 0) }, uniquingKeysWith: { a, _ in a })
    }

    static func power() -> (Int, charging: Bool)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for p in list {
            guard let d = IOPSGetPowerSourceDescription(info, p)?.takeUnretainedValue() as? [String: Any], d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType, let n = d[kIOPSCurrentCapacityKey] as? Int, let most = d[kIOPSMaxCapacityKey] as? Int, most > 0 else { continue }
            return (n * 100 / most, d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    // MARK: Messages

    /// The Mac's messages visible in the corner of the screen now: the app, the title, the text.
    public static func banners() -> [String]? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.4)
        var queue = AX.elements(root, kAXWindowsAttribute), out: [String] = [], n = 0
        while !queue.isEmpty, n < 500 {
            let e = queue.removeFirst()
            n += 1
            let kids = AX.elements(e, kAXChildrenAttribute)
            if AX.string(e, kAXSubroleAttribute)?.hasPrefix("AXNotificationCenter") == true {
                var parts = [AX.string(e, kAXDescriptionAttribute) ?? ""], inner = kids, m = 0
                while !inner.isEmpty, m < 40 { let k = inner.removeFirst(); m += 1; if AX.string(k, kAXRoleAttribute) == kAXStaticTextRole { parts.append(AX.string(k, kAXValueAttribute) ?? "") }; inner += AX.elements(k, kAXChildrenAttribute) }
                let t = Text.collapse(parts.filter { !$0.isEmpty }.joined(separator: ", "))
                if !t.isEmpty { out.append(Text.clip(t, 400)) }
            } else { queue += kids }
        }
        return out
    }

    /// The numbers on the icons of the Dock.
    public static func badges() -> [String: Int]? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let root = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.4)
        guard let list = AX.elements(root, kAXChildrenAttribute).first else { return nil }
        var out: [String: Int] = [:]
        for i in AX.elements(list, kAXChildrenAttribute) {
            guard AX.string(i, kAXSubroleAttribute) == "AXApplicationDockItem", let name = AX.string(i, kAXTitleAttribute) else { continue }
            // A dot instead of a number means news too.
            let l = AX.string(i, "AXStatusLabel") ?? ""
            out[name] = l.isEmpty ? 0 : Int(l.filter(\.isNumber)) ?? 1
        }
        return out
    }

    // MARK: Text in the window of an app

    /// How many times the text is visible in the windows of an app even if it is not in front. nil: the app is off or cannot be read.
    func count(_ words: String, in name: String) -> Int? {
        guard let app = Self.apps().first(where: { Rule.same(name, $0.localizedName ?? "") }), !Risk.isForbidden(bundleID: app.bundleIdentifier ?? "") else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.4)
        if woken.insert(app.processIdentifier).inserted {
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            if AXScreen.isChromium(app.bundleIdentifier ?? "") { AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
        }
        let windows = AX.elements(root, kAXWindowsAttribute)
        guard !windows.isEmpty else { return nil }
        var queue = windows, at = 0, hits = 0, read = 0
        let end = Date().addingTimeInterval(0.8)
        while at < queue.count, at < 6_000, Date() < end {
            let e = queue[at]
            at += 1
            let role = AX.string(e, kAXRoleAttribute) ?? ""
            if role == kAXMenuBarRole { continue }
            if AX.string(e, kAXSubroleAttribute) != kAXSecureTextFieldSubrole {
                let kids = AX.elements(e, kAXChildrenAttribute)
                queue += kids
                let t = [kAXValueAttribute, kAXTitleAttribute, kids.isEmpty ? kAXDescriptionAttribute : ""].compactMap { $0.isEmpty ? nil : AX.string(e, $0) }.filter { !$0.isEmpty }
                if !t.isEmpty { read += 1 }
                if t.contains(where: { Rule.fits($0, words) }) { hits += 1 }
            }
        }
        return read < 2 ? nil : hits
    }
}
