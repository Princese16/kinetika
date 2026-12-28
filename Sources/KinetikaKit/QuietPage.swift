import AppKit
import KinetikaCore
import WebKit

/// Reads the transcript of a video in the background: the same page is opened in a window that is never shown, without an account and without kept cookies, and the user's browser is not touched.
/// The picture and the sound of the video are not loaded: only the text that the page shows is read.
@MainActor public final class QuietPage: NSObject {
    /// For checks: what is going on.
    public static var trace: ((String) -> Void)?
    private static var rules: WKContentRuleList?
    private let web: WKWebView, window: NSWindow

    private init(_ rules: WKContentRuleList) {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.mediaTypesRequiringUserActionForPlayback = .all
        c.userContentController.add(rules)
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 900), configuration: c)
        web.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        window = NSWindow(contentRect: web.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = web
        super.init()
    }

    /// What is on the page: whether the button is there, and how many rows have appeared.
    private static let step = """
    const T = e => (e.innerText || e.textContent || '').trim();
    const rows = [...document.querySelectorAll('ytd-transcript-segment-renderer, transcript-segment-view-model')];
    if (rows.length) {
      const out = rows.map(r => { const t = r.querySelector('.segment-timestamp, [class*="Timestamp"]'), x = r.querySelector('.segment-text, [class*="text"], span[role="text"]');
        const all = T(r).split('\\n').map(s => s.trim()).filter(Boolean); return [t ? T(t) : all[0] || '', x && x !== t ? T(x) : all.slice(1).join(' ')]; });
      return {rows: out, title: document.title, length: ((window.ytInitialPlayerResponse || {}).videoDetails || {}).lengthSeconds || '', about: ((window.ytInitialPlayerResponse || {}).videoDetails || {}).shortDescription || ''};
    }
    const show = document.querySelector('ytd-video-description-transcript-section-renderer button');
    const more = document.querySelector('ytd-watch-metadata #expand, tp-yt-paper-button#expand');
    const now = Date.now(); window.__r = window.__r || {};
    if (show && now - (window.__r.show || 0) > 2500) { window.__r.show = now; show.click(); return {state: 'show'}; }
    if (!show && more && !window.__r.more) { window.__r.more = now; more.click(); return {state: 'more'}; }
    const p = window.ytInitialPlayerResponse || {};
    return {state: 'wait', tracks: p.videoDetails ? (((p.captions || {}).playerCaptionsTracklistRenderer || {}).captionTracks || []).length : -1, play: (p.playabilityStatus || {}).status || '', title: document.title, length: (p.videoDetails || {}).lengthSeconds || '', about: (p.videoDetails || {}).shortDescription || ''};
    """

    /// nil: it could not be read in the background. `none`: the video really has no transcript, only a title and a description.
    public static func transcript(_ address: String, seconds: Double = 12) async -> (transcript: Transcript?, none: Bool) {
        guard let u = URL(string: address), MomentJob.video(address) == address else { return (nil, false) }
        if rules == nil {
            let block = #"[{"trigger":{"url-filter":"^https?://[^/]*googlevideo\\.com/"},"action":{"type":"block"}},{"trigger":{"url-filter":".*","resource-type":["media","font"]},"action":{"type":"block"}}]"#
            rules = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "kinetika-quiet", encodedContentRuleList: block)
        }
        // Without these rules the video itself would be loaded too: then it is better to read the page on the screen.
        guard let rules else { return (nil, false) }
        let p = QuietPage(rules), t0 = Date()
        defer { p.web.stopLoading(); p.window.contentView = nil; p.window.close() }
        // Unnecessary cookies are refused, and the page is in English, so that its times are always written in the same way.
        for (n, v) in [("SOCS", "CAI"), ("PREF", "hl=en")] {
            if let k = HTTPCookie(properties: [.name: n, .value: v, .domain: ".youtube.com", .path: "/", .secure: "TRUE"]) { await p.web.configuration.websiteDataStore.httpCookieStore.setCookie(k) }
        }
        p.web.load(URLRequest(url: u))
        var count = 0, bare = 0, last = ""
        while Date().timeIntervalSince(t0) < seconds, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(120))
            guard let r = try? await p.web.callAsyncJavaScript(step, contentWorld: .page) as? [String: Any] else { continue }
            let name = (r["title"] as? String ?? "").replacingOccurrences(of: #"^\(\d+\) | - YouTube.*$"#, with: "", options: .regularExpression)
            let about = (r["about"] as? String).flatMap { $0.isEmpty ? nil : $0 }, long = Double(r["length"] as? String ?? "") ?? 0
            if let rows = r["rows"] as? [[String]] {
                // Waits until no more rows appear.
                if rows.count != count { count = rows.count; continue }
                let lines = rows.compactMap { x -> Transcript.Line? in x.count == 2 && !x[1].isEmpty ? Clock.seconds(x[0]).map { Transcript.Line($0, Text.collapse(x[1])) } : nil }
                trace?("\(lines.count) rows of \(rows.count) after \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
                guard lines.count * 2 > rows.count else { return (nil, false) }
                return (Transcript(title: name, lines: Transcript.join(lines), length: max(lines.last?.at ?? 0, long), about: about), false)
            }
            let s = "\(r["state"] ?? "") \(r["tracks"] ?? "") \(r["play"] ?? "")"
            if s != last { last = s; trace?("\(String(format: "%.1f", Date().timeIntervalSince(t0))) s: \(s)") }
            if r["play"] as? String == "OK", r["tracks"] as? Int == 0 { bare += 1; if bare > 8 { return (Transcript(title: name, lines: [], length: long, about: about), true) } }
        }
        return (nil, false)
    }
}
