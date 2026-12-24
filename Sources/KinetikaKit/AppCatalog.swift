import AppKit
import KinetikaCore

/// The list of installed apps and opening them.
public final class AppCatalog: Sendable {
    private let paths: [String: URL]
    public let names: [String]
    /// Apps that can open web pages.
    public let browsers: Set<String>

    /// The default browser.
    public var browser: String? { NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)?.deletingPathExtension().lastPathComponent }

    public init() {
        var found: [String: URL] = [:]
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let roots = ["/Applications", "/Applications/Utilities", home + "/Applications", "/System/Applications", "/System/Applications/Utilities",
                     "/System/Volumes/Preboot/Cryptexes/App/System/Applications"]
        for root in roots {
            for url in (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil)) ?? [] where url.pathExtension == "app" {
                let n = url.deletingPathExtension().lastPathComponent
                if found[n] == nil { found[n] = url }
            }
        }
        found["Finder"] = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        found["Kinetika"] = nil
        paths = found
        names = found.keys.sorted()
        var ids: Set<String> = []
        for url in NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!) {
            if let id = Bundle(url: url)?.bundleIdentifier { ids.insert(id) }
        }
        browsers = ids
    }

    /// What is used on this Mac now: for the model, so that it does not guess.
    public func facts() -> String {
        var out: [String] = []
        if let browser { out.append("Default browser: " + browser) }
        let open = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        if !open.isEmpty { out.append("Open apps: " + open.prefix(30).joined(separator: ", ")) }
        let icons = Bar.names
        if !icons.isEmpty { out.append("Icons at the top right of the screen (use the action bar): " + icons.joined(separator: ", ")) }
        return out.joined(separator: "\n")
    }

    /// The same app even if it runs from another place: Steam and some others start their own copy whose file has another name.
    func running(_ url: URL) -> NSRunningApplication? {
        let id = Bundle(url: url)?.bundleIdentifier, file = url.lastPathComponent, name = Text.fold(url.deletingPathExtension().lastPathComponent)
        let all = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited && !$0.isTerminated }.sorted { $0.activationPolicy == .regular && $1.activationPolicy != .regular }
        return all.first { id != nil && $0.bundleIdentifier == id } ?? all.first { $0.bundleURL?.lastPathComponent == file } ?? all.first { $0.activationPolicy == .regular && Text.fold($0.localizedName ?? "") == name }
    }

    func find(_ name: String) -> (name: String, url: URL)? {
        guard let real = paths[name] != nil ? name : Instant.resolveApp(name, apps: names, browser: browser), let url = paths[real] else { return nil }
        return (real, url)
    }

    func open(_ name: String) async -> ActionResult {
        guard let (real, url) = find(name) else {
            return .failed(L("I didn't find the app “\(name)”."))
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        do {
            let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            let id = Bundle(url: url)?.bundleIdentifier
            for _ in 0..<60 {
                if let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier == app.processIdentifier || (id != nil && f.bundleIdentifier == id) { return .done }
                if Task.isCancelled { return .failed("Stopped.") }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return .failed(L("\(real) is running, but it did not come to the front."))
        } catch { return .failed(L("I could not open \(real).")) }
    }
}
