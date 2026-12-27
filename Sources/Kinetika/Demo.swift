#if DEBUG
import AppKit
import KinetikaCore
import KinetikaKit
import SwiftUI

/// Only for development: the real panel over its own background, to see how everything really looks.
@MainActor enum Demo {
    static func run(_ m: AppModel, _ panel: NSPanel, _ words: ReplyPanel, _ dir: String) async {
        let f = NSScreen.main!.visibleFrame, box = CGRect(x: f.midX - 330, y: f.maxY - 400, width: 660, height: 400)
        let back = NSWindow(contentRect: box, styleMask: .borderless, backing: .buffered, defer: false)
        back.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 2)
        back.contentView = NSHostingView(rootView: Backdrop())
        back.orderFrontRegardless()
        // Free space is looked for in the preview window and not on the real screen.
        words.area = { box }
        words.room = { area in
            let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(box.width), pixelsHigh: Int(box.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            back.contentView!.cacheDisplay(in: back.contentView!.bounds, to: r)
            return Look.room(r.cgImage!, of: area, area: area, windows: [area])!
        }
        func nap(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func shot(_ name: String) {
            // Only our own windows: no screen permission is needed for that.
            let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(box.width * 2), pixelsHigh: Int(box.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let c = NSGraphicsContext(bitmapImageRep: r)!.cgContext
            c.scaleBy(x: 2, y: 2)
            for w in [back] + NSApp.windows.filter({ $0 !== back && $0 !== panel && $0.isVisible && $0.frame.intersects(box) }) + [panel] {
                guard let v = w.contentView, let l = v.layer else { continue }
                c.saveGState()
                c.translateBy(x: w.frame.minX - box.minX, y: w.frame.minY - box.minY)
                if l.isGeometryFlipped || v.isFlipped { c.translateBy(x: 0, y: w.frame.height); c.scaleBy(x: 1, y: -1) }
                // As on the screen: what does not fit into the window is not visible.
                c.clip(to: CGRect(origin: .zero, size: w.frame.size))
                (l.presentation() ?? l).render(in: c)
                c.restoreGState()
            }
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        // Short: only turning on and off.
        if CommandLine.arguments.contains("--start") {
            await nap(0.5)
            var log = ""
            m.showPanel(true); m.on = true; m.micOn = true
            let t0 = Date()
            for i in 0..<9 { await nap(0.055); shot(String(format: "p-%02d", i)); log += String(format: "%.2f s: x %.0f y %.0f grey %@\n", Date().timeIntervalSince(t0), panel.frame.midX - f.midX, f.maxY - panel.frame.maxY, m.waking ? "yes" : "no") }
            await nap(0.5); shot("p-10-in-place")
            m.turnOff()
            for i in 0..<5 { await nap(0.07); shot("p-2\(i)-ends") }
            await nap(0.9); shot("p-30-bar")
            log += String(format: "bar window %.0f × %.0f\n", panel.frame.width, panel.frame.height)
            let t1 = Date()
            while panel.isVisible, Date().timeIntervalSince(t1) < 8 { await nap(0.05) }
            log += String(format: "the bar was gone after %.1f s, visible: %@\n", Date().timeIntervalSince(t1) + 0.95, panel.isVisible ? "yes" : "no")
            try? log.write(toFile: dir + "/p.txt", atomically: true, encoding: .utf8)
            NSApp.terminate(nil); return
        }
        // Short: the texts that were asked to stay, next to a new answer.
        if CommandLine.arguments.contains("--kept") {
            m.showPanel(true); m.on = true
            func places() -> String { NSApp.windows.filter { $0.title == "Kinetika answer" && $0.isVisible }.map { "\(Int($0.frame.minX - box.minX)),\(Int($0.frame.minY - box.minY)) \(Int($0.frame.width))x\(Int($0.frame.height))" }.sorted().joined(separator: " | ") }
            var log = ""
            func step(_ name: String, _ s: Double = 1.6) async { await nap(s); shot(name); log += "\(name): \(places())\n" }
            await nap(0.8)
            m.say("Shopping:\n• milk\n• bread\n• butter", keep: true); await step("1-answer")
            _ = m.change(.keep(next: false)); await step("2-kept")
            m.say("It will be cloudy tomorrow, about 4 degrees.", keep: true); await step("3-new-answer")
            _ = m.change(.size(.bigger)); await step("4-bigger")
            _ = m.change(.keep(next: false)); await step("5-two-kept")
            _ = m.change(.move(.left)); await step("6-moved")
            if let id = m.pinned.first?.id { m.unpin(id) }; await step("7-one-closed")
            m.tidy(all: false); await step("8-after-thanks")
            m.tidy(); await step("9-enough")
            m.textScale = 1
            try? log.write(toFile: dir + "/places.txt", atomically: true, encoding: .utf8)
            NSApp.terminate(nil); return
        }
        do {
            let old = m.memory
            m.memory = Memory(text: L("Email: Gmail in the browser (https://mail.google.com). VPN app: Windscribe. Alex is my brother"))
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 2600), styleMask: .borderless, backing: .buffered, defer: false)
            let v = NSHostingView(rootView: SettingsView(model: m, height: 2600))
            w.contentView = v
            await nap(0.6)
            let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/settings.png"))
            m.memory = old
            if CommandLine.arguments.contains("--settings") { NSApp.terminate(nil); return }
        }
        do {
            let l = PointerLook(); l.shown = true;
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: PointerView.size.width, height: PointerView.size.height), styleMask: .borderless, backing: .buffered, defer: false)
            let v = NSHostingView(rootView: PointerView(look: l).background(.white))
            w.contentView = v
            await nap(0.6)
            let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/f-pointer.png"))
            if CommandLine.arguments.contains("--pointer") { NSApp.terminate(nil); return }
        }
        UserDefaults.standard.removeObject(forKey: "blobX"); UserDefaults.standard.removeObject(forKey: "blobY")
        m.showPanel(true); m.on = true; m.micOn = true
        await nap(0.9); shot("1-waits")
        m.speaking = true; await nap(0.6); shot("2-hears"); m.speaking = false
        m.doing = L("Thinking"); m.busy = true; m.away = true
        for i in 0..<4 { await nap(0.07); shot("3-appears-\(i)") }
        await nap(0.7); shot("4-works")
        m.busy = false; m.away = false
        m.reply = .init(text: L("Hi! I can help and mark the place on the screen"))
        for i in 0..<3 { await nap(0.07); shot("5-answer-\(i)") }
        await nap(0.8); shot("5-answer")
        let y = NSScreen.screens[0].frame.maxY - box.maxY
        for (n, d) in [Drawing.demo(.underline, CGRect(x: box.minX + 40, y: y + 300, width: 230, height: 20)), .demo(.circle, CGRect(x: box.minX + 400, y: y + 296, width: 90, height: 26)), .demo(.arrow, CGRect(x: box.minX + 40, y: y + 40, width: 60, height: 22)), .demo(.underline, CGRect(x: box.minX + 40, y: y + 240, width: 45, height: 20)), .demo(.underline, CGRect(x: box.minX + 95, y: y + 240, width: 90, height: 20)), .demo(.underline, CGRect(x: box.minX + 40, y: y + 340, width: 560, height: 20)), .demo(.circle, CGRect(x: box.minX + 520, y: y + 230, width: 60, height: 22))].enumerated() { m.ink.add(d); await nap(0.25); shot("6-draws-\(n)") }
        await nap(3); shot("6-drawings")
        m.tidy(); m.toast(L("Opened Safari"), icon: "checkmark"); await nap(0.7); shot("7-brief")
        m.toast = nil; m.micOn = false; m.typing = true; m.input = L("Tell Alex I will be late"); await nap(0.9); shot("8-typing"); m.typing = false
        m.busy = true
        m.micOn = true; m.pending = PendingApproval(approval: Approval(what: L("Press: button “Send”"), why: L("This action may send something."), app: "Mail", details: [L("To: alex@example.com")]), deadline: Date().addingTimeInterval(45))
        await nap(0.9); shot("9-asks")
        let was = m.pending; m.pending = nil
        m.question = .init(q: Question(L("There is no Excel. Where should the table go?|Numbers|In the browser"))!); await nap(0.8); shot("d-question")
        m.question = .init(q: Question(L("Up to what price?"))!); await nap(0.6); shot("d-question-2")
        m.question = nil; m.hidden = .init(pages: 7, about: ""); m.busy = false; await nap(0.6); shot("d-background"); m.hidden = nil
        m.pending = was; await nap(0.4); m.pending = nil; m.busy = false
        m.reply = .init(text: L("Two shops have it in stock. I would take the first one: it costs €45, arrives tomorrow and you can return it for free. The second is €3 cheaper, but delivery takes a week."), bad: false)
        await nap(0.9); shot("a-long")
        m.reply = .init(text: L("I am waiting. I can't hear the microphone."), bad: true); await nap(0.9); shot("b-error")
        m.reply = .init(text: "A short summary:\n• the first line about what matters most\n• the second line with the price, 45 dollars\n• the third line with a date", keep: true); m.textScale = 1.18; await nap(0.9); shot("b-bigger"); m.textScale = 1; await nap(0.3)
        m.reply = nil; await nap(0.5)
        for round in 0..<2 {
            for k in 0..<8 { m.ink.add(.demo(.arrow, CGRect(x: box.minX + (k % 4 < 2 ? 20 : 470) + CGFloat(k % 2) * 90, y: y + (k < 4 ? 30 : 350), width: 60, height: 20))) }
            await nap(5.5); shot("d-arrows-\(round)"); m.ink.clear(); await nap(0.5)
        }
        let fx = SnapFx(), part = CGRect(x: box.minX + 380, y: y + 280, width: 150, height: 60)
        fx.area = box
        let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(box.width), pixelsHigh: Int(box.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        back.contentView!.cacheDisplay(in: back.contentView!.bounds, to: r)
        fx.show(Snap(rect: part, image: r.cgImage!.cropping(to: CGRect(x: 380, y: 280, width: 150, height: 60))!, file: URL(fileURLWithPath: "/tmp/x.png")))
        for i in 0..<12 { await nap(0.1); shot("e-picture-\(String(format: "%02d", i))") }
        m.on = false; m.showPanel(false); await nap(0.15); shot("c-goes"); await nap(0.5)
        NSApp.terminate(nil)
    }

    private struct Backdrop: View {
        var body: some View {
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(white: 0.13), Color(white: 0.13), Color(white: 0.95), Color(white: 0.95)], startPoint: .leading, endPoint: .trailing)
                Text(L("My mistake, it is fixed.")).font(.system(size: 17)).foregroundStyle(.white).frame(width: 230, height: 20, alignment: .leading).offset(x: 40, y: 300)
                Text(L("Settings")).foregroundStyle(.black).frame(width: 90, height: 26).background(Capsule().fill(.white)).offset(x: 400, y: 296)
                Text(L("File")).foregroundStyle(.white).frame(width: 60, height: 22).offset(x: 40, y: 40)
            }.frame(width: 660, height: 400)
        }
    }
}
#endif
