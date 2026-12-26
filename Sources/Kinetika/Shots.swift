#if DEBUG
import AppKit
import KinetikaCore
import KinetikaKit
import SwiftUI

/// Only for development: draws the windows into PNG files.
@MainActor enum Shots {
    static func run(_ dir: String) {
        let m = AppModel()
        let look = PointerLook()
        look.shown = true; look.still = true
        func pointer(_ name: String) { save(PointerView(look: look).background(LinearGradient(colors: [.white, Color(white: 0.25)], startPoint: .leading, endPoint: .trailing)), dir + "/7-pointer-\(name).png") }
        look.text = L("Opening"); pointer("arrow"); look.text = ""
        look.trail.tail = CGSize(width: 110, height: 76); pointer("needle"); look.trail.tail = CGSize(width: 14, height: 12); pointer("half"); look.trail.tail = .zero
        look.dot = true; pointer("dot"); look.dot = false
        look.cross = true; pointer("cross")
        m.voice = .ready; m.chatgptIn = true; m.claudeIn = true; m.axTrusted = true; m.second = .ready; m.variant = "B"
        m.usage = UsageBook()
        m.usage.add(TokenCount(input: 41_250, cached: 30_100, output: 1_830, requests: 14), to: "claude")
        m.usage.add(TokenCount(input: 5_120, cached: 0, output: 240, requests: 2), to: "chatgpt")
        save(SettingsView(model: m, height: 1500), dir + "/6-settings.png")
    }

    /// All windows in one language (chosen with "-language de"): whether the texts fit.
    static func language(_ dir: String) {
        let m = AppModel()
        m.rules = RuleBook(); m.usage = UsageBook()
        m.voice = .ready; m.claudeIn = true; m.axTrusted = true; m.on = true; m.micOn = true
        m.busy = true; m.title = L("Still working in the background"); scene(m, L("Opening"), dir + "/a1.png")
        m.pause(); scene(m, nil, dir + "/a2.png")
        m.stop(nil); m.busy = false; m.title = ""; m.toast = nil
        m.question = .init(q: Question(DayLimit.question(10_120_000, limit: 10_000_000))!); scene(m, nil, dir + "/a3.png"); m.question = nil
        m.pending = PendingApproval(approval: Approval(what: L("Press: \(ElementKind.button.title) “\("Send")”"), why: "", app: "Mail", details: ["alex@example.com"]), deadline: Date().addingTimeInterval(45)); scene(m, nil, dir + "/a4.png"); m.pending = nil
        m.pending = PendingApproval(approval: Approval(what: L("Press: \(ElementKind.button.title) “\("Buy now")”"), why: "", app: "Shop", details: ["€45"]), deadline: Date().addingTimeInterval(45)); scene(m, nil, dir + "/a9.png"); m.pending = nil
        m.pending = PendingApproval(approval: Approval(what: L("Erase on the board"), why: L("This would erase everything on the board."), app: "Safari", details: []), deadline: Date().addingTimeInterval(45)); scene(m, nil, dir + "/a10.png"); m.pending = nil
        m.typing = true; m.input = ""; scene(m, nil, dir + "/a5.png"); m.typing = false
        m.reply = .init(text: L("I don't remember passwords, cards or ID numbers.")); scene(m, nil, dir + "/a6.png"); m.reply = nil
        m.on = false; m.resting = true; scene(m, nil, dir + "/a7.png"); m.resting = false
        // The settings twice: when everything is connected and when there is nothing yet.
        m.second = .ready
        m.chatgptIn = true; m.addedAIs = [.openai, .openrouter, .ollama]; m.heirs = [.openai]
        m.aiTrouble = [.ollama: L("\("Ollama") is not running or cannot be reached")]
        save(SettingsView(model: m, height: 3500), dir + "/s1.png")
        save(AddAI(model: m), dir + "/p1.png")
        for d in [Door.openai, .custom, .ollama, .claudePlan, .grokPlan, .copilotPlan, .googlePlan] { save(AddAI(model: m, door: d), dir + "/p-\(d.rawValue).png") }
        m.voice = .missing; m.second = .missing; m.axTrusted = false; m.claudeIn = false; m.chatgptIn = false; m.addedAIs = []; m.useCodex = false
        save(SettingsView(model: m, height: 3300), dir + "/s2.png")
        UserDefaults.standard.set("an older version", forKey: "trustedVersion")
        save(SettingsView(model: m, height: 900), dir + "/s3.png")
        m.on = true; m.say(Trust.advice, bad: true, keep: true); scene(m, nil, dir + "/a8.png"); m.reply = nil
    }

    /// The bubble with sample text in a window beyond the edge of the screen: the user sees nothing.
    static func quiet(_ dir: String) {
        let m = AppModel()
        m.voice = .ready; m.claudeIn = true; m.axTrusted = true; m.on = true; m.micOn = true
        scene(m, nil, dir + "/1-listening.png")
        m.busy = true; m.title = L("Email to Andrew")
        scene(m, L("Typing"), dir + "/2-working.png")
        m.busy = false; m.title = ""
        m.reply = .init(text: L("I'd take the first one: it costs €45, arrives tomorrow and you can return it for free."))
        scene(m, nil, dir + "/3-answer.png")
        m.reply = nil
        m.question = .init(q: Question(L("There is no Excel. Where should the table go?|Numbers|In the browser"))!)
        scene(m, nil, dir + "/4-question.png")
        m.question = nil
        m.pending = PendingApproval(approval: Approval(what: L("Press: button “Send”"), why: "", app: "Mail", details: [L("To: alex@example.com")]), deadline: Date().addingTimeInterval(45))
        scene(m, nil, dir + "/5-confirm.png")
        m.pending = nil; m.typing = true; m.input = L("Write to Alex"); scene(m, nil, dir + "/6-typing.png"); m.typing = false
        m.on = false; m.resting = true; scene(m, nil, dir + "/6-off.png")
    }

    /// An underline, a circle and an arrow on an invented window. The lines are the same as in the app.
    static func marks(_ dir: String) {
        let m = AppModel()
        m.voice = .ready; m.axTrusted = true; m.on = true; m.micOn = true
        func width(_ t: String, _ size: CGFloat, _ w: NSFont.Weight = .regular) -> CGFloat { NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: size, weight: w)]).size().width }
        let x: CGFloat = 80, body: CGFloat = 16
        let a = "Hi Emma, ", b = "I will be their at five", c = "."
        let under = CGRect(x: x + width(a, body), y: 203, width: width(b, body), height: 20)
        page(m, "New message", "Underlining", under, .underline, CGPoint(x: under.maxX + 6, y: under.maxY), "“Their” should be “there”.", dir + "/7-underline.png") {
            label("To: emma@example.com", 13, .gray, x, 140); label("Subject: Tomorrow", 13, .gray, x, 166)
            label(a + b + c, body, .black, x, 203); label("Could you bring the tickets?", body, .black, x, 233); label("Thanks, Alex", body, .black, x, 263)
            button("Send", true, 80, 340, 84)
        }
        let rows = ["Wi-Fi", "Bluetooth", "Dark mode", "Notifications"]
        func settings(_ on: Int) -> some View {
            ForEach(0..<4) { i in
                label(rows[i], 15, .black, x, 150 + CGFloat(i) * 48)
                Capsule().fill(i == on ? Color.blue : Color(white: 0.8)).frame(width: 40, height: 22).overlay(alignment: i == on ? .trailing : .leading) { Circle().fill(.white).padding(2) }.offset(x: 330, y: 148 + CGFloat(i) * 48)
            }
        }
        let knob = CGRect(x: 330, y: 244, width: 40, height: 22)
        page(m, "Settings", "Circling", knob, .circle, CGPoint(x: knob.maxX + 20, y: knob.maxY + 14), "Here: this switch turns on dark mode.", dir + "/8-circle.png") { settings(0) }
        page(m, "Settings", "Showing", knob, .arrow, nil, nil, dir + "/9-arrow.png") { settings(0) }
        page(m, "Settings", "Showing", knob, .arrow, nil, "Dark mode is here.", dir + "/10-link.png") { settings(0) }
    }

    private static func label(_ t: String, _ size: CGFloat, _ c: Color, _ x: CGFloat, _ y: CGFloat) -> some View { Text(t).font(.system(size: size)).foregroundStyle(c).fixedSize().offset(x: x, y: y) }
    private static func button(_ t: String, _ main: Bool, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> some View {
        Text(t).font(.system(size: 13, weight: .semibold)).foregroundStyle(main ? .white : .black).frame(width: w, height: 30).background(Capsule().fill(main ? Color.blue : Color(white: 0.88))).offset(x: x, y: y)
    }

    private static func page(_ m: AppModel, _ title: String, _ says: String, _ r: CGRect, _ shape: Mark.Shape, _ tip: CGPoint?, _ reply: String?, _ path: String, @ViewBuilder _ content: () -> some View) {
        let size = CGSize(width: 760, height: 470), look = PointerLook()
        look.shown = true; look.still = true; look.text = says; look.mood = .act
        let hand = Hand(UUID(uuidString: "8F2C1A34-77B1-4E60-9D11-52A7C3E9B604")!), all = CGRect(origin: .zero, size: size)
        var lines = Path()
        switch shape {
        case .underline: lines.addPath(Path(InkShape.underline(r, hand)))
        case .circle: let s = InkShape.circle(r, hand); lines.addPath(Path(InkShape.stroke(s.line, s.half)))
        case .arrow: for s in reply != nil ? InkShape.link(from: CGRect(x: 436, y: 334, width: 150, height: 30), to: r, hand) : InkShape.arrow(to: r, in: all, hand) { lines.addPath(Path(InkShape.stroke(s.line, s.half))) }
        default: break
        }
        let v = ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.80, green: 0.86, blue: 0.90), Color(red: 0.62, green: 0.72, blue: 0.80)], startPoint: .top, endPoint: .bottom)
            RoundedRectangle(cornerRadius: 12).fill(.white).shadow(color: .black.opacity(0.3), radius: 14, y: 6).frame(width: 660, height: 350).offset(x: 50, y: 84)
            HStack(spacing: 7) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 11, height: 11) }; Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.black).padding(.leading, 8) }.offset(x: 64, y: 100)
            content()
            lines.fill(Color(nsColor: Palette.ink)).shadow(color: Color(nsColor: Palette.ink).opacity(0.75), radius: 4)
            PanelContent(model: m).frame(width: size.width).padding(.top, 2)
            if let reply { ReplyBubble(reply: .init(text: reply), paper: .white) {}.offset(x: 420, y: 330) }
            if let tip { PointerView(look: look).offset(x: tip.x - PointerView.size.width / 2, y: tip.y - PointerView.size.height / 2) }
        }.frame(width: size.width, height: size.height, alignment: .topLeading).clipped()
        render(v, size, path)
    }

    private static func scene(_ m: AppModel, _ pointer: String?, _ path: String) {
        let look = PointerLook(); look.shown = true; look.still = true; look.text = pointer ?? ""; look.mood = .act
        let v = ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.80, green: 0.86, blue: 0.90), Color(red: 0.62, green: 0.72, blue: 0.80)], startPoint: .top, endPoint: .bottom)
            PanelContent(model: m).padding(.top, 14)
            if let r = m.reply { ReplyBubble(reply: r) {}.padding(.top, 130) }
        }.frame(width: 460, height: 270).overlay(alignment: .top) { if pointer != nil { PointerView(look: look).offset(y: 200 - PointerView.size.height / 2) } }.clipped()
        render(v, CGSize(width: 460, height: 270), path)
    }

    /// Whether the glow and the arrow always stay at the tip: measured in a window beyond the edge of the screen.
    static func glow(_ dir: String) {
        let look = PointerLook(), z = PointerView.size
        let w = NSWindow(contentRect: NSRect(origin: CGPoint(x: -5000, y: -5000), size: z), styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.isReleasedWhenClosed = false
        let h = NSHostingView(rootView: PointerView(look: look)); h.sizingOptions = []
        w.contentView = h; w.orderFrontRegardless()
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        /// How far from the tip it is coloured to the left and up (the tail always stretches to the right).
        func away(_ name: String?) -> CGFloat {
            guard let r = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return -1 }
            h.cacheDisplay(in: h.bounds, to: r)
            if let name { try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png")) }
            let k = CGFloat(r.pixelsWide) / z.width
            var far: CGFloat = 0
            for y in stride(from: 0, to: r.pixelsHigh, by: 3) { for x in stride(from: 0, to: r.pixelsWide, by: 3) where (r.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.06 { far = max(far, max(z.width / 2 - CGFloat(x) / k, z.height / 2 - CGFloat(y) / k)) } }
            return far
        }
        func fly(_ n: Int, _ name: String) -> CGFloat {
            var worst: CGFloat = 0
            for i in 0..<n { look.trail.tail = CGSize(width: 20 + CGFloat(min(i, n - i)) * 25, height: 0); wait(0.03); worst = max(worst, away(i == 2 ? name : nil)) }
            look.trail.tail = .zero
            for i in 0..<8 { wait(0.04); worst = max(worst, away(i == 1 ? name + "-po" : nil)) }
            return worst
        }
        var out: [(String, CGFloat)] = []
        look.shown = true; look.mood = .act; wait(0.5)
        out.append(("stands still", away("s-still")))
        out.append(("flies", fly(8, "s-flies")))
        look.mood = .think; wait(1.0)
        out.append(("thinks", away("s-thinks")))
        out.append(("flies while thinking", fly(8, "s-flythink")))
        look.mood = .act; look.dot = true; wait(0.6); look.dot = false
        out.append(("flies after writing", fly(8, "s-written")))
        wait(0.6); look.dot = true
        out.append(("starts writing in flight", fly(8, "s-starts")))
        look.dot = false; wait(0.5)
        for (n, v) in out { print(v < 40 ? "OK    " : "ERROR", n, String(format: "%.0f pt from the tip", v)) }
        w.close()
    }

    /// Pausing, teaching, the camera and the daily limit.
    static func modes(_ dir: String) {
        let m = AppModel()
        m.voice = .ready; m.claudeIn = true; m.axTrusted = true; m.on = true; m.micOn = true
        func check(_ n: String, _ ok: Bool) { print(ok ? "OK" : "ERROR", n) }
        m.busy = true; m.running = "find a laptop"; m.title = L("Laptop search")
        m.userTookOver()
        check("a mouse click pauses the job", m.busy && m.paused && m.brake.isOn)
        scene(m, nil, dir + "/r-1.png")
        m.submit("continue")
        check("“continue” goes back to the job", m.busy && !m.paused && !m.brake.isOn)
        m.submit("wait")
        check("“wait” pauses it", m.paused)
        m.submit("continue, but only up to 500 dollars")
        check("a correction is added", !m.paused && m.waiting.map(\.text) == ["but only up to 500 dollars"])
        m.waiting = []
        m.pause(); m.shelve()
        check("another job sets the paused one aside", !m.busy && m.shelf?.request == "find a laptop / but only up to 500 dollars")
        m.shelf = nil; m.busy = true; m.running = "a"; m.pause(); m.submit("stop")
        check("“stop” ends it for good", !m.busy && !m.paused && m.shelf == nil)
        m.busy = true; m.running = "write a letter to Santa"; m.title = "Letter to Santa"
        m.submit("and also find a pancake recipe")
        check("the old title goes when another job is asked for", m.busy && m.title.isEmpty && m.waiting.count == 1)
        m.title = "Letter to Santa"; m.waiting = []
        m.submit("Stop")
        check("“stop” stops the job", !m.busy && m.title.isEmpty)
        m.busy = true; m.running = "write a letter to Santa"; m.title = "Letter to Santa"; m.pause()
        m.submit("leave it")
        check("a paused one too", !m.busy && !m.paused && m.pill?.text == L("Stopped"))
        m.busy = true; m.guiding = true; m.yourTurn = true; m.submit("done")
        check("while teaching, “done” means “I pressed it”", m.busy && m.touched != nil)
        m.stop(nil)
        // The AI decided from the context to pause, drop or resume.
        func order(_ j: JobWord) { Task { @MainActor in _ = await m.manage(.job(j)) }; RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        m.extras = []; m.busy = true; m.running = "write a letter"; order(.pause)
        check("AI pauses", m.paused && m.pill?.plays == true)
        m.shelve(); order(.resume("shorter"))
        check("the AI goes back to the shelved job", m.afterwards == .resume("shorter") && m.shelf != nil)
        order(.drop); check("the AI drops the shelved job", m.afterwards == .drop && m.shelf == nil)
        m.afterwards = nil
        m.toast = nil
        m.busy = true; m.guiding = true; m.yourTurn = true
        m.userTookOver()
        check("while teaching, a click does not pause", !m.paused && m.touched != nil)
        m.say(L("Press “Appearance” in the sidebar."), keep: true)
        scene(m, nil, dir + "/r-2.png")
        m.busy = false; m.guiding = false; m.yourTurn = false; m.reply = nil
        m.question = .init(q: Question(DayLimit.question(10_120_000, limit: 10_000_000))!)
        scene(m, nil, dir + "/r-3.png")
        m.question = nil; m.on = false
        for (i, p) in [0.0, 0.6].enumerated() {
            let s = CameraState(); s.progress = p
            render(ZStack { LinearGradient(colors: [Color(red: 0.80, green: 0.86, blue: 0.90), Color(red: 0.62, green: 0.72, blue: 0.80)], startPoint: .top, endPoint: .bottom); CameraView(state: s) }.frame(width: 460, height: 270), CGSize(width: 460, height: 270), dir + "/r-\(4 + i).png")
        }
        save(SettingsView(model: m, height: 2300), dir + "/r-settings.png")
    }

    /// Rules: settings, labels and the real way from a rule to a message.
    static func duty(_ dir: String) {
        let m = AppModel()
        m.rules = RuleBook()
        m.voice = .ready; m.claudeIn = true; m.axTrusted = true; m.on = true; m.micOn = true
        var said: String?
        Task { @MainActor in said = await m.manage(.rule(Rule.parse("when after 0.03\ntell " + L("Take the cake out"))!)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        print("remembered:", said ?? "ok", "| label:", m.toast?.text ?? "-")
        scene(m, nil, dir + "/t-1.png")
        RunLoop.main.run(until: Date().addingTimeInterval(2.5))
        print("fired:", m.reply?.text ?? "no", "| rules left:", m.rules.all.count)
        scene(m, nil, dir + "/t-2.png")
        m.reply = nil; m.toast = nil; m.recordTime = L("Recording 0:12")
        scene(m, nil, dir + "/t-3.png")
        m.recordTime = nil; m.on = false
        for t in [L("when download invoice\ndo open the invoice and tell me how much it is"), L("when message Discord | Alex\ntell Alex wrote"), L("when time 09:00 weekdays\ndo open the calendar")] { m.rules.add(Rule.parse(t)!) }
        m.rules.fired(m.rules.all[1].id, Date())
        save(SettingsView(model: m, height: 2700), dir + "/t-settings.png")
        m.rules = RuleBook()
    }

    /// The real way from a test chat (the app "page") to a message, with a measurement of the load.
    static func chat(_ dir: String) {
        func used() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
        let m = AppModel()
        m.rules = RuleBook()
        m.voice = .ready; m.claudeIn = true; m.axTrusted = true; m.on = true
        func run(_ s: Double) -> (cpu: Double, stall: Double) {
            let c = used(), t = Date()
            var worst = 0.0
            while Date().timeIntervalSince(t) < s { let a = Date(); RunLoop.main.run(until: a.addingTimeInterval(0.01)); worst = max(worst, Date().timeIntervalSince(a) - 0.01) }
            return ((used() - c) / s * 100, worst * 1000)
        }
        _ = run(1.5)
        let idle = run(4)
        var out = ["…", "…", "…"]
        Task { @MainActor in out[0] = await m.manage(.follow("page")) ?? "ok" }
        _ = run(6)
        let reading = run(6)
        // Waiting for something that will not happen: only the cost of the checking itself is seen, without the message.
        Task { @MainActor in _ = await m.manage(.rule(Rule.parse("when about page | someone sells a tractor\ntell x")!)) }
        let asking = run(5)
        m.rules = RuleBook()
        Task { @MainActor in m.say("A test message without any reading", keep: true) }
        let notice = run(3)
        m.reply = nil
        Task { @MainActor in out[1] = await m.manage(.rule(Rule.parse("when line page | john22\ntell You were mentioned")!)) ?? "ok" }
        _ = run(0.5)
        print("read:", out[0], "rule:", out[1])
        for (n, x) in [("not reading", idle), ("reading", reading), ("asking the model", asking), ("showing a message", notice)] { print(String(format: "%@: CPU %.2f %%, longest pause %.0f ms", n, x.cpu, x.stall)) }
        print(String(format: "memory %.0f MB", { var i = rusage(); getrusage(RUSAGE_SELF, &i); return Double(i.ru_maxrss) / 1e6 }()))
        var t = Date()
        for _ in 0..<100 { _ = FeedBook.shared.brief(front: "page", url: nil) }
        print(String(format: "preparing a request: %.2f ms", Date().timeIntervalSince(t) * 10), "|", FeedBook.shared.brief(front: "page", url: nil).count, "characters")
        t = Date()
        while m.reply == nil, Date().timeIntervalSince(t) < 12 { _ = run(0.3) }
        print("the word fired:", m.reply?.text ?? "NO"); scene(m, nil, dir + "/c-1.png")
        m.reply = nil
        Task { @MainActor in out[2] = await m.manage(.rule(Rule.parse("when about page | starts giving away gifts\ntell Gifts are being given away")!)) ?? "ok" }
        t = Date()
        while !(m.reply?.text.contains("ift") ?? false), Date().timeIntervalSince(t) < 42 { _ = run(0.3) }
        print("the meaning fired:", m.reply?.text ?? "NO", String(format: "after %.0f s", Date().timeIntervalSince(t))); scene(m, nil, dir + "/c-2.png")
        m.stopFollowing(m.following); m.rules = RuleBook(); m.on = false
    }

    /// Ticks, colours, labels and sketches: the real drawing code in a window beyond the edge of the screen.
    static func art(_ dir: String) {
        func stage(_ size: CGSize, _ rows: [(String, CGFloat, CGFloat, CGFloat)], _ dark: Bool = false) -> (NSWindow, NSView) {
            let v = InkCanvas(frame: CGRect(origin: .zero, size: size)), w = NSWindow(contentRect: NSRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
            v.wantsLayer = true
            w.contentView = v
            w.orderFrontRegardless()
            v.layer?.backgroundColor = (dark ? NSColor(white: 0.13, alpha: 1) : .white).cgColor
            for (t, x, y, z) in rows {
                let l = CATextLayer(), a = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: z, weight: z > 18 ? .semibold : .regular), .foregroundColor: dark ? NSColor.white : .black])
                l.string = a; l.contentsScale = 2; l.frame = CGRect(x: x, y: y, width: 700, height: z * 1.3)
                v.layer?.addSublayer(l)
            }
            return (w, v)
        }
        func width(_ t: String, _ z: CGFloat) -> CGFloat { NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: z)]).size().width }
        func at(_ t: String, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat = 15) -> CGRect { CGRect(x: x, y: y, width: width(t, z), height: z * 1.2) }
        for dark in [false, true] {
            let size = CGSize(width: 620, height: 400), list = [L("Tickets bought"), L("Hotel booked"), L("Insurance"), L("Car from 9 am"), L("Price €240")]
            let (w, v) = stage(size, [(L("Trip to Rome"), 40, 30, 22)] + list.enumerated().map { ($0.element, 60, 90 + CGFloat($0.offset) * 48, 15) }, dark)
            let ink = Ink()
            ink.canvas = v
            for (n, t) in list.enumerated() {
                let r = at(t, 60, 90 + CGFloat(n) * 48)
                switch n {
                case 0, 1: ink.add(.demo(.check, r))
                case 2: ink.add(.demo(.cross, r, nil, L("missing")))
                case 3: ink.add(.demo(.highlight, r, .yellow)); ink.add(.demo(.arrow, r, .blue, L("Pick up at the airport")))
                default: ink.add(.demo(.circle, CGRect(x: 60 + width(L("Price "), 15), y: r.minY, width: 45, height: 18), .red, L("too much")))
                }
            }
            for k in 0..<5 { RunLoop.main.run(until: Date().addingTimeInterval(k == 0 ? 0.25 : 0.9)); if k == 0 || k == 1 || k == 4 { snap(v, size, "\(dir)/z-\(dark ? "dark" : "light")-\(k).png") } }
            w.orderOut(nil)
        }
        var all = [
            "schema": L("text 500 40 45 | How Kinetika works\nbox 0 110 260 120 | You speak\nbox 420 110 260 120 blue fill | AI thinks\nbox 840 110 260 120 | Kinetika acts\narrow 1 > 2 | voice\narrow 2 > 3 | plan\noval 400 360 300 130 orange | Did it work?\narrow 3 > 4\narrow 4 > 1 red | no"),
            "cat": "path M 300 330 C 240 180 260 120 290 90 L 360 190 C 440 165 520 165 600 190 L 670 90 C 700 120 720 180 660 330 C 700 520 600 640 480 640 C 360 640 260 520 300 330 Z orange fill\noval 370 330 60 80 black fill\noval 530 330 60 80 black fill\npath M 455 450 L 505 450 L 480 480 Z pink fill\npath M 480 480 C 470 530 420 530 400 505 M 480 480 C 490 530 540 530 560 505\npath M 340 460 L 200 440 M 340 490 L 205 510 M 620 460 L 760 440 M 620 490 L 755 510\ntext 480 720 45 | " + L("Cat"),
        ]
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".txt") { all[f] = try? String(contentsOfFile: dir + "/" + f, encoding: .utf8) }
        // A game on the card: the board, the user's cross and its nought, then a thing beyond the edge, then erasing.
        let game = SheetPanel(), far = CGRect(x: -9000, y: 0, width: 1440, height: 900)
        var now = "line 200 0 200 600\nline 400 0 400 600\nline 0 200 600 200\nline 0 400 600 400", first = Sketch(now)!, z = SheetPanel.size(first, in: far, 1)
        game.show(first, CGRect(x: far.midX, y: 200, width: z.width, height: z.height), still: false)
        RunLoop.main.run(until: Date().addingTimeInterval(2.2))
        for (n, more) in ["line 230 230 370 370 red\nline 370 230 230 370 red\noval 30 30 140 140 blue", "text 300 700 45 | My turn", "- text 300 700", "box 20 420 160 160 purple fill\noval 130 490 30 30 yellow fill", "- box 20 420\nbox 20 420 160 160 red fill"].enumerated() {
            let v = game.view!, before = v.bounds.size
            snap(v, before, "\(dir)/z-\(n)-a.png")
            now = Sketch.revised(now, changed: more)!; first = Sketch(now)!
            game.change(first, in: far, still: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3)); snap(v, v.bounds.size, "\(dir)/z-\(n)-b.png")
            RunLoop.main.run(until: Date().addingTimeInterval(2)); snap(v, v.bounds.size, "\(dir)/z-\(n)-c.png")
        }
        game.close()
        z = .zero
        for (name, t) in all {
            let s = Sketch(t)!, area = CGRect(x: 0, y: 0, width: 1440, height: 900), z = SheetPanel.size(s, in: area, 1), size = CGSize(width: z.width + 40, height: z.height + 40)
            let v = SheetView(sketch: s, still: false) {}, w = NSWindow(contentRect: NSRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
            w.contentView = v
            w.orderFrontRegardless()
            v.draw()
            RunLoop.main.run(until: Date().addingTimeInterval(1.4)); snap(v, size, "\(dir)/s-\(name)-1.png")
            RunLoop.main.run(until: Date().addingTimeInterval(5)); snap(v, size, "\(dir)/s-\(name)-2.png")
            w.orderOut(nil)
        }
    }

    /// Outlines on real photos. `outlines.txt`: "file|name|x0 y0 x1 y1" (thousandths), or without a place.
    static func edges(_ dir: String) {
        for row in ((try? String(contentsOfFile: dir + "/outlines.txt", encoding: .utf8)) ?? "").split(separator: "\n") {
            let p = row.split(separator: "|", omittingEmptySubsequences: false).map(String.init), n = p.count > 2 ? p[2].split(separator: " ").compactMap { Double($0) } : []
            guard let i = NSImage(contentsOfFile: p[0].hasPrefix("/") ? p[0] : dir + "/" + p[0])?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { print(p[0], "missing"); continue }
            let k = 1000 / CGFloat(max(i.width, i.height)), size = CGSize(width: CGFloat(i.width) * k, height: CGFloat(i.height) * k), t = Date()
            let got = Contour.search(i, box: n.count == 4 ? CGRect(x: n[0] / 1000, y: n[1] / 1000, width: (n[2] - n[0]) / 1000, height: (n[3] - n[1]) / 1000) : nil), took = Date().timeIntervalSince(t)
            let host = InkCanvas(frame: CGRect(origin: .zero, size: size)), back = CALayer(), w = NSWindow(contentRect: NSRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
            host.wantsLayer = true; w.contentView = host; w.orderFrontRegardless()
            back.frame = host.bounds; back.contents = i; host.layer?.addSublayer(back)
            switch got {
            case .found(let f):
                print(p[1], String(format: "%.2f s, fits %.2f, %d lines, %d points", took, f.fit, f.lines.count, f.lines.map(\.count).reduce(0, +)))
                let r = CGRect(x: f.box.minX * size.width, y: f.box.minY * size.height, width: f.box.width * size.width, height: f.box.height * size.height), ink = Ink()
                ink.canvas = host
                ink.add(.demo(edge: f.lines.map { $0.map { CGPoint(x: ($0.x - f.box.minX) / f.box.width, y: ($0.y - f.box.minY) / f.box.height) } }, r))
                RunLoop.main.run(until: Date().addingTimeInterval(0.8)); snap(host, size, dir + "/" + p[1] + "-half.png")
                RunLoop.main.run(until: Date().addingTimeInterval(1.6)); snap(host, size, dir + "/" + p[1] + ".png")
            case .several(let n): print(p[1], String(format: "%.2f s", took), "several things:", n)
            case .none: print(p[1], String(format: "%.2f s", took), "not found")
            }
            w.orderOut(nil)
        }
    }

    /// How the text is written: frames every 0.1 s.
    static func writing(_ dir: String) {
        let t = L("I don't remember passwords, cards or ID numbers.")
        let v = HStack(spacing: 0) {
            ReplyBubble(reply: .init(text: t), paper: .white, writes: true) {}.frame(width: 340, height: 100).background(.white)
            ReplyBubble(reply: .init(text: t), paper: .black, writes: true) {}.frame(width: 340, height: 100).background(Color(white: 0.2))
        }
        let size = CGSize(width: 680, height: 100), h = NSHostingView(rootView: v), w = NSWindow(contentRect: NSRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = h
        w.orderFrontRegardless()
        let begun = Date()
        for i in 0..<24 {
            RunLoop.main.run(until: begun.addingTimeInterval(0.1 * Double(i + 1)))
            snap(h, size, "\(dir)/w-\(String(format: "%02d", i)).png")
        }
        w.orderOut(nil)
    }

    static func render(_ v: some View, _ size: CGSize, _ path: String) {
        let h = NSHostingView(rootView: v)
        let w = NSWindow(contentRect: NSRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = h
        w.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        snap(h, size, path)
        w.orderOut(nil)
    }

    private static func snap(_ h: NSView, _ size: CGSize, _ path: String) {
        guard let i = picture(h, size, 2) else { return }
        try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    static func picture(_ h: NSView, _ size: CGSize, _ k: CGFloat) -> CGImage? {
        let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * k), pixelsHigh: Int(size.height * k), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let c = NSGraphicsContext(bitmapImageRep: r)!.cgContext
        c.scaleBy(x: k, y: k)
        if let l = h.layer { if l.isGeometryFlipped || h.isFlipped { c.translateBy(x: 0, y: size.height); c.scaleBy(x: 1, y: -1) }; (l.presentation() ?? l).render(in: c) }
        return r.cgImage
    }

    private static func save(_ v: some View, _ path: String) {
        for (scheme, suffix) in [(NSAppearance.Name.aqua, ""), (.darkAqua, "-dark")] {
            let h = NSHostingView(rootView: v)
            let w = NSWindow(contentRect: NSRect(origin: CGPoint(x: -5000, y: -5000), size: h.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: scheme)
            w.contentView = h
            w.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            guard let r = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { continue }
            h.cacheDisplay(in: h.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: suffix + ".png")))
            w.orderOut(nil)
        }
    }
}
#endif
