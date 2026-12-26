import AppKit
import ApplicationServices
import KinetikaCore
import Vision
@preconcurrency import ScreenCaptureKit

/// The YouTube page: the transcript shown on it is read and the video is turned to a place. Kinetika never downloads the video or its sound.
extension AXScreen {
    /// Walks through the parts of the page. `take` returns false when it is enough.
    private static func walk(_ top: AXUIElement, _ seconds: Double, _ take: (AXUIElement, String, String) -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        func go(_ e: AXUIElement, _ d: Int) -> Bool {
            guard d < 70, Date() < end else { return false }
            let role = AX.string(e, kAXRoleAttribute) ?? ""
            let text = role == kAXStaticTextRole ? AX.string(e, kAXValueAttribute) ?? "" : [kAXTitleAttribute, kAXDescriptionAttribute].lazy.compactMap { AX.string(e, $0) }.first { !$0.isEmpty } ?? ""
            guard take(e, role, text) else { return false }
            if role == kAXStaticTextRole { return true }
            for k in AX.elements(e, kAXChildrenAttribute) where !go(k, d + 1) { return false }
            return true
        }
        _ = go(top, 0)
    }
    private static func web(_ pid: pid_t) -> AXUIElement? { window(pid).flatMap { find(in: $0) { AX.string($0, kAXRoleAttribute) == "AXWebArea" } } }

    struct Panel { var lines: [Transcript.Line] = [], spots: [(Double, AXUIElement)] = [], close: AXUIElement?, loose = false }
    /// The panel with the transcript, if it is already open.
    private static func panel(_ web: AXUIElement) -> Panel? {
        var p = Panel(), texts: [String] = [], inside = false, over = false, now: Double?, rows: [Transcript.Line] = [], buttons: [(Double, AXUIElement)] = [], shut: AXUIElement?
        walk(web, 4) { e, role, t in
            if role == kAXButtonRole {
                if rows.isEmpty, Tube.isClose(t) { shut = e }
                if Tube.isTranscript(t), Tube.isClose(t) { inside = true; p.close = e; texts = []; p.spots = []; now = nil; return true }
                // A whole row is one button: the time and the words are in its name.
                if let l = Transcript.row(t), l.at >= rows.last?.at ?? 0 { rows.append(l); buttons.append((l.at, e)); return true }
            }
            guard inside, !over else { return true }
            if role == kAXStaticTextRole {
                if let s = t.contains(where: \.isNumber) && Double(t) == nil ? Clock.seconds(t) : nil {
                    // The time went down: the panel has ended, and the lengths of other videos follow.
                    if let n = now, s < n { over = true; return true }
                    now = s
                } else if let n = now, p.spots.last?.0 != n { p.spots.append((n, e)) }
                texts.append(t)
            }
            return true
        }
        if rows.count > 2 {
            // In some languages the page calls 18:25 "18 seconds": then the times are worked out from the minutes.
            if let m = Transcript.mend(rows.map(\.at)) { p.loose = true; for k in rows.indices { rows[k].at = m[k]; buttons[k].0 = m[k] } }
            p.lines = rows; p.spots = buttons; p.close = shut; return p
        }
        guard p.close != nil else { return nil }
        p.lines = Transcript.read(texts)
        return p
    }

    /// Waits until something is on the page: looks every 150 ms.
    private func until<T>(_ seconds: Double, _ get: () -> T?) async -> T? {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !Task.isCancelled { if let v = get() { return v }; try? await Task.sleep(for: .milliseconds(150)) }
        return nil
    }
    private func tapped(_ e: AXUIElement, _ text: String, _ pid: pid_t) async -> Bool {
        if AX.frame(e).map({ $0.height < 1 }) ?? true { return AXUIElementPerformAction(e, kAXPressAction as CFString) == .success }
        AXUIElementPerformAction(e, "AXScrollToVisible" as CFString)
        if let f = AX.frame(e) { await point(Cue(text: text, at: CGPoint(x: f.midX, y: f.midY), taps: true)) }
        return await press(opening: e, pid: pid)
    }

    /// For checks: what the page tells other apps about itself.
    public static func dump(_ pid: pid_t) -> [String] {
        guard let w = web(pid) else { return ["no page"] }
        var out: [String] = []
        let t0 = Date()
        walk(w, 8) { e, role, t in if !t.isEmpty { out.append("\(role)|\(t.prefix(70))|\(AX.frame(e).map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "-")") }; return true }
        out.append("\(out.count) in all, \(Date().timeIntervalSince(t0)) s")
        return out
    }

    /// For checks: takes this page for its own, so others are loaded in the same tab.
    public func adopt(_ u: String) { mine.insert(u) }

    static let noTranscript = "This video has no transcript."
    func here() -> String? { NSWorkspace.shared.frontmostApplication.flatMap { Self.window($0.processIdentifier) }.flatMap { MomentJob.video(Self.address(of: $0)) } }

    struct Watch { var transcript: Transcript, url: String, why = "" }
    /// The transcript of the video in front. Opens its panel if needed.
    func watch(again: Bool = true) async -> (Watch?, String) {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier, browserIDs.contains(id) else { return (nil, "No browser is in front.") }
        let pid = app.processIdentifier
        // A window that has just opened has no address yet.
        _ = await until(3) { Self.window(pid).flatMap { Self.address(of: $0).isEmpty ? nil : true } }
        guard let w = Self.window(pid), let url = MomentJob.video(Self.address(of: w)) else { return (nil, "The page in front is not a YouTube video. Open the video first, or give in=.") }
        guard await until(6, { Self.web(pid) }) != nil else { return (nil, "The page did not load.") }
        let title = (AX.string(w, kAXTitleAttribute) ?? "").replacingOccurrences(of: #"^\(\d+\) | - YouTube.*$"#, with: "", options: .regularExpression)
        // A page that is loading is replaced by a new one, so the present one is taken every time.
        func panel() -> Panel? { Self.web(pid).flatMap(Self.panel) }
        var p = panel()
        if p?.lines.isEmpty ?? true {
            // The button hides behind "...more" in the description.
            var open = false
            func buttons() -> (show: AXUIElement?, more: AXUIElement?, title: Bool) {
                var show: AXUIElement?, more: AXUIElement?, title = false
                open = false
                guard let web = Self.web(pid) else { return (nil, nil, false) }
                Self.walk(web, 2.5) { e, role, t in
                    if role == kAXHeadingRole || role == "AXHeading" { title = true }
                    if role == kAXButtonRole, !t.isEmpty {
                        if title, Tube.isLess(t) { open = true }
                        if Tube.isTranscript(t), !Tube.isClose(t), (AX.frame(e)?.height ?? 0) > 1 { show = e; return false }
                        if title, more == nil, Tube.isMore(t) { more = e }
                    }
                    return true
                }
                return (show, more, title)
            }
            var b: (show: AXUIElement?, more: AXUIElement?, title: Bool) = (nil, nil, false), seen: Date?
            // A slow page does not mean that there is no transcript: after the heading a few more seconds are given.
            if let x = await until(14, { () -> (show: AXUIElement?, more: AXUIElement?, title: Bool)? in
                let b = buttons()
                if b.title, seen == nil { seen = Date() }
                return b.show != nil || b.more != nil || open || seen.map { Date().timeIntervalSince($0) > 5 } == true ? b : nil
            }) { b = x }
            if !b.title, b.show == nil { return (nil, "The page did not load in time. Try once more.") }
            if b.show == nil, let m = b.more {
                _ = await tapped(m, L("Opening the description"), pid)
                b.show = await until(2.5) { buttons().show }
            }
            guard let s = b.show else {
                // While an ad is playing the page may not be complete yet: then it is looked at once more after the ad.
                if again, let web = Self.web(pid), Self.isAd(web) { await adOver(pid); return await watch(again: false) }
                return (nil, Self.noTranscript)
            }
            _ = await tapped(s, L("Opening the transcript"), pid)
            // Waits until no more rows appear.
            var count = 0
            p = await until(6) { let q = panel(), n = q?.lines.count ?? 0; defer { count = n }; return n > 0 && n == count ? q : nil }
        }
        guard let p, !p.lines.isEmpty else { return (nil, "The transcript of this video did not open.") }
        spots = (url, p.spots, p.close, p.loose)
        let last = p.lines.last?.at ?? 0
        return (Watch(transcript: Transcript(title: title, lines: Transcript.join(p.lines), length: max(last, Self.web(pid).flatMap(Self.length) ?? 0)), url: url), "")
    }
    /// How long the video is and where it stands now, from the slider of the player. The volume is a slider too, but a short one.
    private static func time(_ web: AXUIElement) -> (now: Double, length: Double)? {
        var out: (Double, Double)?
        walk(web, 1) { e, role, t in
            if role == kAXSliderRole, let n = AX.raw(e, kAXValueAttribute) as? NSNumber, let m = AX.raw(e, kAXMaxValueAttribute) as? NSNumber, m.doubleValue > 1, (AX.frame(e)?.width ?? 0) > 200 { out = (n.doubleValue, m.doubleValue); return false }
            return true
        }
        return out
    }
    private static func length(_ web: AXUIElement) -> Double? { time(web)?.length }
    /// Where the video in front stands now.
    func position() -> Double? { NSWorkspace.shared.frontmostApplication.flatMap { Self.web($0.processIdentifier) }.flatMap(Self.time)?.now }

    /// Pauses a playing video. true: it is paused, or was not playing at all.
    @discardableResult public func stopVideo(_ pid: pid_t, wait: Double = 0) async -> Bool {
        let b = await until(max(0.2, wait)) { () -> AXUIElement? in
            var hit: AXUIElement?
            if let w = Self.web(pid) { Self.walk(w, 1) { e, role, t in if role == kAXButtonRole, Tube.isPause(t) { hit = e; return false }; return true } }
            return hit
        }
        guard let b else { return true }
        return [.success, .cannotComplete].contains(AXUIElementPerformAction(b, kAXPressAction as CFString))
    }

    /// Whether the player is showing an ad now. Ads beside it do not count: only the place of the player is looked at.
    static func isAd(_ web: AXUIElement) -> Bool {
        var bar: CGRect?, marks: [CGRect] = []
        walk(web, 1) { e, role, t in
            if role == kAXSliderRole { if bar == nil, let m = AX.raw(e, kAXMaxValueAttribute) as? NSNumber, m.doubleValue > 1, let f = AX.frame(e), f.width > 200 { bar = f }; return true }
            guard !t.isEmpty, t.count < 40 else { return true }
            if Tube.isSkip(t) || Tube.isAd(t), let f = AX.frame(e), f.height > 1 { marks.append(f) }
            return true
        }
        guard let b = bar else { return false }
        return marks.contains { $0.midX > b.minX - 20 && $0.midX < b.maxX + 20 && $0.midY > b.minY - b.width && $0.midY < b.maxY + 50 }
    }
    /// If an ad is playing before the video, waits for its end.
    func adOver(_ pid: pid_t) async {
        guard let w = Self.web(pid), Self.isAd(w) else { return }
        Self.trace?("ad")
        // Between two ads the player looks empty for a moment, or shows a bar of a few seconds: it counts only if it stays so for a second.
        var since: Date?
        await ad(pid, 45) { w in
            guard !Self.isAd(w), let l = Self.length(w), l > 5 else { since = nil; return false }
            let s = since ?? Date(); since = s
            return Date().timeIntervalSince(s) >= 1
        }
    }

    /// Waits for the real video. If an ad is playing before it, presses the page's own "Skip" button as soon as it appears.
    @discardableResult private func ad(_ pid: pid_t, _ seconds: Double, _ ready: (AXUIElement) -> Bool) async -> Bool {
        let begun = Date()
        var told = false, pressed = Date.distantPast
        while Date().timeIntervalSince(begun) < seconds, !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
            if let w = Self.web(pid) {
                if ready(w) { return true }
                var skip: AXUIElement?, play: AXUIElement?
                Self.walk(w, 1) { e, role, t in
                    guard role == kAXButtonRole, !t.isEmpty else { return true }
                    if Self.raw != nil, begun.timeIntervalSinceNow > -0.4, Tube.isPlay(t) || Tube.isPause(t) || Tube.isSkip(t) { Self.trace?("  button “\(t)”") }
                    if Tube.isSkip(t) { skip = e; return false }
                    // A paused ad would never end.
                    if Tube.isPlay(t) { play = e }
                    return true
                }
                let waited = Date().timeIntervalSince(begun)
                if skip != nil || waited > 0.6, Date().timeIntervalSince(pressed) > 1.5, let b = skip ?? play {
                    Self.trace?("ad: pressing \(skip != nil ? "skip" : "play") after \(String(format: "%.1f", waited)) s")
                    pressed = Date()
                    if skip != nil { _ = await tapped(b, L("Skipping the ad"), pid) } else { AXUIElementPerformAction(b, kAXPressAction as CFString) }
                }
                if waited > 3, !told { told = true; await point(Cue(text: L("Waiting for the ad to end"))) }
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    /// Turns the video to the given time and pauses it. Returns the reason if it failed.
    func turn(to t: Double, page: String?) async -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier, browserIDs.contains(id) else { return "No browser is in front." }
        let pid = app.processIdentifier, here = Self.window(pid).flatMap { MomentJob.video(Self.address(of: $0)) }, target = page.flatMap(MomentJob.video) ?? here
        guard let target else { return "The page in front is not a YouTube video." }
        let start = max(0, t.rounded(.down))
        if target == here, let web = Self.web(pid) {
            // Pressing a row of the transcript turns the video without loading the page again.
            if spots?.url == target, let end = spots?.all.last?.0, (Self.length(web) ?? end) + 8 < end { await ad(pid, 45) { Self.length($0).map { $0 + 8 >= end } ?? false } }
            if spots?.url == target, let s = spots?.all.last(where: { $0.0 <= start + 0.5 }), let loose = spots?.loose {
                AXUIElementPerformAction(s.1, "AXScrollToVisible" as CFString)
                if let f = AX.frame(s.1) { await point(Cue(text: Clock.text(t), at: CGPoint(x: f.midX, y: f.midY), taps: true)) }
                if await press(opening: s.1, pid: pid), await until(1.6, { Self.time(web).flatMap { abs($0.now - s.0) < (loose ? 45 : 4) ? true : nil } }) != nil {
                    await stopVideo(pid, wait: 0.6)
                    if let c = spots?.close { AXUIElementPerformAction(c, kAXPressAction as CFString) }
                    return nil
                }
            }
        }
        guard let u = URL(string: target + "&t=\(Int(start))s") else { return "The address is not valid." }
        // The same video, or a tab that Kinetika opened itself for this job, is loaded again; any other page of the user is left alone.
        let own = Self.window(pid).map(ownsTab) ?? false
        var there = false
        if target == here || own { there = await typeAddress(u, text: Clock.text(t), pid: pid, bundle: id, here: true) }
        if !there { there = await newTab(u) }
        guard there else { return "The video could not be opened at that time." }
        spots = nil
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? pid
        guard await ad(front, 50, { Self.time($0).map { $0.now >= start - 1 && $0.now < start + 30 && $0.length > start } ?? false }) else { return "The video was opened at that address, but its time could not be checked. Tell the user." }
        await stopVideo(front, wait: 1)
        return nil
    }

    /// Opens a video in one extra tab: the first in a new one, the others in that same tab.
    func openVideo(_ u: String) async -> Bool {
        guard let url = URL(string: u) else { return false }
        if let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier, browserIDs.contains(id), let w = Self.window(app.processIdentifier) {
            if MomentJob.video(Self.address(of: w)) == u { return true }
            if ownsTab(w) || testing, await typeAddress(url, text: L("Checking a video"), pid: app.processIdentifier, bundle: id, here: true) { return await arrived(u) }
        }
        guard await newTab(url) else { return false }
        return await arrived(u)
    }
    /// Whether the tab in front was opened by Kinetika itself for the present job.
    private func ownsTab(_ w: AXUIElement) -> Bool {
        mine.contains(Self.address(of: w)) || Self.tabs(in: w).first(where: Self.isActive).map { t in mineTabs.contains { CFEqual($0, t) } } ?? false
    }
    /// A check works only in its own window: there a page is never opened in the user's browser.
    private func newTab(_ u: URL) async -> Bool { testing ? false : await openPage(u) == .done }
    private func arrived(_ u: String) async -> Bool {
        let ok = await until(8) { NSWorkspace.shared.frontmostApplication.flatMap { Self.window($0.processIdentifier) }.flatMap { MomentJob.video(Self.address(of: $0)) == u ? true : nil } } != nil
        if ok, let app = NSWorkspace.shared.frontmostApplication, let w = Self.window(app.processIdentifier) {
            mine.insert(Self.address(of: w))
            if let t = Self.tabs(in: w).first(where: Self.isActive) { mineTabs.append(t) }
            await stopVideo(app.processIdentifier, wait: 2)
        }
        return ok
    }
}

/// Looking for a picture without text: the small frames above the bar of the player are looked at, and the video is not played.
extension AXScreen {
    /// Frames from the bar of the player: only the page is shown a pointer, and the real mouse does not move.
    func strip(_ spans: [ClosedRange<Double>], count: Int? = nil, tries: Int = 3, shot: (@Sendable (CGRect) async -> CGImage?)? = nil) async -> (frames: [(Double, CGImage)], length: Double, why: String) {
        guard let app = NSWorkspace.shared.frontmostApplication, let w = Self.window(app.processIdentifier) else { return ([], 0, "No browser is in front.") }
        let pid = app.processIdentifier
        await adOver(pid)
        // The page may still be loading.
        var bar: AXUIElement?, length = 0.0
        _ = await until(8) { () -> Bool? in
          guard let web = Self.web(pid) else { return nil }
          Self.walk(web, 1) { e, role, t in
            if role == kAXSliderRole, let m = AX.raw(e, kAXMaxValueAttribute) as? NSNumber, m.doubleValue > 1, let f = AX.frame(e), f.width > 200 { bar = e; length = m.doubleValue; return false }
            return true
          }
          return bar == nil ? nil : true
        }
        guard let bar, let f = AX.frame(bar), let wf = AX.frame(w), length > 5 else {
            if tries > 1 { try? await Task.sleep(for: .milliseconds(500)); return await strip(spans, count: count, tries: tries - 1, shot: shot) }
            return ([], 0, "The player was not found.")
        }
        var take = shot
        if take == nil {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                  let s = content.windows.first(where: { $0.owningApplication?.processID == pid && abs($0.frame.minX - wf.minX) < 2 && abs($0.frame.width - wf.width) < 2 && $0.windowLayer == 0 }),
                  let d = content.displays.first(where: { $0.frame.contains(CGPoint(x: f.midX, y: f.midY)) }) else { return ([], length, "The screen may not be recorded.") }
            let filter = SCContentFilter(display: d, including: [s])
            take = { r in
                let c = SCStreamConfiguration()
                c.sourceRect = r.offsetBy(dx: -d.frame.minX, dy: -d.frame.minY); c.width = Int(r.width * 1.5); c.height = Int(r.height * 1.5); c.showsCursor = false
                return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: c)
            }
        }
        guard let take else { return ([], length, "") }
        var out: [(Double, CGImage)] = [], reads: [(guess: Double, read: Double?)] = []
        Self.trace?("bar \(f) window \(wf) length \(length) mouse \(Hand.mouse ?? .zero)")
        let times = count.map { n in (0..<n).map { length * (Double($0) + 0.5) / Double(n) } } ?? MomentDesk.times(spans, length)
        /// The place above the bar where the player shows the small frame.
        func place(_ t: Double) -> CGRect {
            let W = 260.0, H = 226.0, x = f.minX + f.width * t / length
            return CGRect(x: min(max(x - W / 2, f.minX - 12), f.maxX + 12 - W), y: f.minY - 226, width: W, height: H)
        }
        func spot(_ t: Double, up: Double = 0) -> CGPoint { CGPoint(x: f.minX + f.width * t / length, y: f.midY - up) }
        /// The page does not feel one sudden jump, so there is one more small move before the place.
        func over(_ t: Double) -> Bool {
            let p = spot(t)
            _ = Hand.shared.hover(CGPoint(x: p.x > f.midX ? p.x - 3 : p.x + 3, y: p.y), pid: pid); usleep(12_000)
            return Hand.shared.hover(p, pid: pid)
        }
        /// Glides into the bar from above and along it, like a human hand.
        func glide(_ t: Double) async -> Bool {
            let back = t > length / 2 ? -1.0 : 1.0
            for k in 0..<14 {
                let p = spot(t), left = Double(13 - k)
                guard Hand.shared.hover(CGPoint(x: p.x + back * 5 * left, y: p.y - max(0, left - 7) * 7), pid: pid) else { return false }
                try? await Task.sleep(for: .milliseconds(35))
            }
            return true
        }
        // A video that has not started shows no frames: it is played for a moment and paused again.
        func begin() async {
            guard let w = Self.web(pid), let p = Self.time(w), p.now < 0.5 else { return }
            var play: AXUIElement?
            Self.walk(w, 1) { e, role, t in
                if role == kAXButtonRole, Tube.isPlay(t) { play = e; return false }
                return true
            }
            if let play { AXUIElementPerformAction(play, kAXPressAction as CFString) }
            _ = await until(6) { Self.web(pid).flatMap(Self.time).flatMap { $0.now >= 0.5 ? true : nil } }
        }
        await begin(); await stopVideo(pid)
        // Whether the frame really appears: the picture in that place has to change.
        var shown = false
        for _ in 0..<3 where !shown {
            guard let t = times.first, await glide(length * (t > length / 2 ? 0.03 : 0.97)) else { return ([], length, "The bar of the player is covered.") }
            try? await Task.sleep(for: .milliseconds(500))
            let before = await take(place(t))
            _ = await glide(t); try? await Task.sleep(for: .milliseconds(450))
            let after = await take(place(t))
            if let before, let after { Self.raw?(-2, before); Self.raw?(-1, after) } else { Self.trace?("no photo \(before == nil) \(after == nil)") }
            if let b = before, let a = after { shown = Self.differ(a, b) > 4; Self.trace?("difference \(Self.differ(a, b))") }
            if !shown, Self.web(pid).map(Self.isAd) == true { break }
            if !shown { await begin(); await stopVideo(pid) }
        }
        // An ad may have started after the first check, or be paused: its end is waited for, and everything starts again.
        if !shown, tries > 1, let web = Self.web(pid) {
            if let raw = Self.raw, let i = await take(wf) { raw(-20 - Double(tries), i); Self.walk(web, 1) { _, role, t in if t.count < 60, Tube.isAd(t) || Tube.isSkip(t) { Self.trace?("  \(role) \(t)") }; return true } }
            if Self.isAd(web) { await adOver(pid); return await strip(spans, count: count, tries: tries - 1, shot: shot) }
        }
        guard shown else { return ([], length, "The player of this video does not show small frames.") }
        for t in times {
            if Task.isCancelled { return ([], length, "Stopped.") }
            _ = over(t)
            try? await Task.sleep(for: .milliseconds(170))
            guard let i = await take(place(t)) else { continue }
            Self.raw?(t, i)
            out.append((t, i))
        }
        // A bar with chapters is not even, so the true time is in the label under the frame.
        // Four are read at a time and not in the common queue: otherwise the readings block one another.
        let found = await Self.labels(out, length)
        reads = zip(out, found).map { (guess: $0.0, read: $1) }
        for r in reads { Self.trace?("time \(Clock.text(r.guess)) → \(r.read.map(Clock.text) ?? "not read")") }
        out = out.map { ($0.0, $0.1.cropping(to: CGRect(x: 0, y: 0, width: $0.1.width, height: $0.1.height * 172 / 226)) ?? $0.1) }
        for (k, t) in Clock.settle(reads).enumerated() { out[k].0 = t }
        out = out.enumerated().filter { $0.offset == 0 || $0.element.0 > out[$0.offset - 1].0 }.map(\.element)
        return (out, length, "")
    }
    public static func labels(_ all: [(Double, CGImage)], _ length: Double) async -> [Double?] {
        final class Box: @unchecked Sendable { var r: [Double?]; let lock = NSLock(); let all: [(Double, CGImage)]; init(_ a: [(Double, CGImage)]) { all = a; r = .init(repeating: nil, count: a.count) } }
        let box = Box(all), line = OperationQueue()
        line.maxConcurrentOperationCount = 4; line.qualityOfService = .userInitiated
        for k in all.indices { line.addOperation { let t = label(box.all[k].1, near: box.all[k].0, length); box.lock.withLock { box.r[k] = t } } }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in line.addBarrierBlock { c.resume() } }
        return box.lock.withLock { box.r }
    }
    nonisolated(unsafe) public static var raw: ((Double, CGImage) -> Void)?
    /// The time under a small frame, read on this Mac.
    public static func label(_ i: CGImage, near t: Double, _ length: Double) -> Double? {
        let k = CGFloat(i.height) / 226
        // The label is at one of two heights; there may be subtitles around it, so only the label is cut out and enlarged.
        for (top, tall) in [(150.0, 24.0), (166, 26), (146, 60)] {
            guard let c = i.cropping(to: CGRect(x: 0, y: top * k, width: CGFloat(i.width), height: tall * k)) else { continue }
            let z = 3, W = c.width * z, H = c.height * z
            guard let g = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { continue }
            g.interpolationQuality = .high; g.draw(c, in: CGRect(x: 0, y: 0, width: W, height: H))
            guard let big = g.makeImage() else { continue }
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = .accurate; r.usesLanguageCorrection = false; r.recognitionLanguages = ["en-US"]
            try? VNImageRequestHandler(cgImage: big).perform([r])
            let all = (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.flatMap { $0.matches(of: #/\d{1,2}([:.]\d\d){1,2}/#).map { String($0.0).replacingOccurrences(of: ".", with: ":") } }.compactMap(Clock.seconds)
            if let t = all.filter({ $0 <= length + 1 && abs($0 - t) < max(20, length * 0.06) }).min(by: { abs($0 - t) < abs($1 - t) }) { return t }
        }
        return nil
    }
    /// The average difference of two pictures, 0–255.
    static func differ(_ a: CGImage, _ b: CGImage) -> Double {
        func small(_ i: CGImage) -> [UInt8] {
            var p = [UInt8](repeating: 0, count: 24 * 16)
            p.withUnsafeMutableBytes { m in
                guard let c = CGContext(data: m.baseAddress, width: 24, height: 16, bitsPerComponent: 8, bytesPerRow: 24, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
                c.interpolationQuality = .medium; c.draw(i, in: CGRect(x: 0, y: 0, width: 24, height: 16))
            }
            return p
        }
        return zip(small(a), small(b)).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / 384
    }
}
