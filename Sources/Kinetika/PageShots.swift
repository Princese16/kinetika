#if DEBUG
import AppKit
import ImageIO
import KinetikaCore
import KinetikaKit
import SwiftUI
import UniformTypeIdentifiers

/// The pictures of the project page: `--pictures FOLDER --page -language en`. The windows are real, the content is invented.
@MainActor enum PageShots {
    private static let green = Color(nsColor: Palette.ink), deep = Color(red: 0.02, green: 0.33, blue: 0.29), dark = Color(red: 0.05, green: 0.11, blue: 0.10)
    private static let icon = NSImage(contentsOfFile: "Resources/Kinetika.icns") ?? NSImage()

    static func run(_ dir: String) {
        hero(dir + "/hero.png")
        how(dir + "/how-it-works.png")
        choose(dir + "/choose-ai.png")
        film(dir + "/demo.gif")
    }

    private static func ready() -> AppModel {
        let m = AppModel()
        m.rules = RuleBook(); m.usage = UsageBook()
        m.voice = .ready; m.second = .ready; m.claudeIn = true; m.axTrusted = true; m.on = true; m.micOn = true
        return m
    }
    private static var sky: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.72, green: 0.93, blue: 0.85), Color(red: 0.91, green: 0.97, blue: 0.95), Color(red: 0.55, green: 0.83, blue: 0.76)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(0.85), .clear], center: UnitPoint(x: 0.25, y: 0.55), startRadius: 0, endRadius: 330)
        }
    }
    private static func window(_ title: String, _ size: CGSize, @ViewBuilder _ content: () -> some View) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white).shadow(color: .black.opacity(0.24), radius: 16, y: 8)
            HStack(spacing: 6) { ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) { Circle().fill($0).frame(width: 10, height: 10) }; text(title, 12, .semibold).padding(.leading, 7) }.offset(x: 14, y: 12)
            Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1).offset(y: 36)
            content()
        }.frame(width: size.width, height: size.height, alignment: .topLeading)
    }
    private static func text(_ t: String, _ size: CGFloat, _ w: Font.Weight = .regular, _ c: Color = Color(red: 0.05, green: 0.11, blue: 0.10)) -> SwiftUI.Text { SwiftUI.Text(t).font(.system(size: size, weight: w)).foregroundStyle(c) }

    // MARK: The top

    private static func hero(_ path: String) {
        let m = ready(), look = PointerLook()
        look.shown = true; look.still = true; look.mood = .act; look.text = "Showing"
        let trains = [("7:12", "8:34", "1 h 22 min", "$8"), ("8:05", "9:10", "1 h 05 min", "$9"), ("8:40", "10:06", "1 h 26 min", "$8"), ("9:30", "10:41", "1 h 11 min", "$11")]
        let row = CGRect(x: 20, y: 143, width: 38, height: 22)
        var line = Path()
        let s = InkShape.circle(row, Hand(UUID(uuidString: "8F2C1A34-77B1-4E60-9D11-52A7C3E9B604")!)); line.addPath(Path(InkShape.stroke(s.line, s.half)))
        let v = ZStack(alignment: .topLeading) {
            sky
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) { Image(nsImage: icon).resizable().frame(width: 34, height: 34); text("Kinetika", 19, .bold) }
                text("Say it.\nWatch it\nhappen.", 54, .heavy).kerning(-1.8).lineSpacing(-4).padding(.top, 30)
                text("Open-source voice and screen agent\nfor your Mac. Works with the AI you choose.", 14, .regular, dark.opacity(0.75)).lineSpacing(3).padding(.top, 18)
            }.fixedSize().offset(x: 48, y: 42)
            ZStack(alignment: .topLeading) {
                window("Trains to Boston", CGSize(width: 390, height: 250)) {
                    text("Tomorrow morning", 17, .bold).offset(x: 20, y: 50)
                    HStack(spacing: 0) { ForEach(["Leaves", "Arrives", "Trip", "Price"], id: \.self) { text($0, 10.5, .medium, .gray).frame(width: 90, alignment: .leading) } }.offset(x: 22, y: 84)
                    ForEach(0..<4) { i in
                        HStack(spacing: 0) {
                            text(trains[i].0, 14, .semibold).frame(width: 90, alignment: .leading); text(trains[i].1, 14).frame(width: 90, alignment: .leading)
                            text(trains[i].2, 14).frame(width: 90, alignment: .leading); text(trains[i].3, 14).frame(width: 90, alignment: .leading)
                        }.frame(height: 32).offset(x: 22, y: 104 + CGFloat(i) * 34)
                        Rectangle().fill(Color.black.opacity(0.06)).frame(width: 350, height: 1).offset(x: 20, y: 137 + CGFloat(i) * 34)
                    }
                    line.fill(green).shadow(color: green.opacity(0.7), radius: 4)
                }
                PointerView(look: look).offset(x: 78 - PointerView.size.width / 2, y: 170 - PointerView.size.height / 2)
            }.offset(x: 368, y: 112)
            PanelContent(model: m).frame(width: 390).offset(x: 368, y: 10)
            text("The 8:05 is the fastest: 1 h 5 min, and it costs $9.", 14).lineSpacing(3).frame(width: 220, alignment: .leading).padding(.horizontal, 15).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(.white).shadow(color: .black.opacity(0.26), radius: 13, y: 5)).offset(x: 522, y: 318)
        }.frame(width: 800, height: 400, alignment: .topLeading).clipped()
        Shots.render(v, CGSize(width: 800, height: 400), path)
    }

    // MARK: How it works

    private static func card(_ icon: String, _ title: String, _ says: String, _ r: CGRect, _ strong: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(strong ? .white : green).frame(width: 30, height: 30).background(strong ? green : green.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            text(title, 14, .bold).padding(.top, 3)
            text(says, 11.5, .regular, dark.opacity(0.68)).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12).frame(width: r.width, height: r.height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.white).shadow(color: .black.opacity(0.10), radius: 9, y: 4))
        .offset(x: r.minX, y: r.minY)
    }
    private static func arrow(_ p: [CGPoint]) -> some View {
        Path { a in
            a.move(to: p[0]); for q in p.dropFirst() { a.addLine(to: q) }
            let e = p[p.count - 1], b = p[p.count - 2], t = atan2(e.y - b.y, e.x - b.x)
            for d in [2.55, -2.55] { a.move(to: e); a.addLine(to: CGPoint(x: e.x + 7 * cos(t + d), y: e.y + 7 * sin(t + d))) }
        }.stroke(green, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }
    private static func how(_ path: String) {
        let y: CGFloat = 136, h: CGFloat = 138, w: CGFloat = 162, x = (0..<4).map { 40 + CGFloat($0) * 186 }
        func box(_ i: Int) -> CGRect { CGRect(x: x[i], y: y, width: w, height: h) }
        let v = ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.97, green: 0.985, blue: 0.98), Color(red: 0.84, green: 0.95, blue: 0.91)], startPoint: .topLeading, endPoint: .bottomTrailing)
            text("How it works", 32, .heavy).kerning(-0.8).offset(x: 40, y: 38)
            text("It reads the window, takes a step, looks again, and stops when the job is done.", 14, .regular, dark.opacity(0.7)).offset(x: 41, y: 84)
            card("mic.fill", "You ask", "Out loud or by typing, in one of 29 languages.", box(0))
            card("macwindow", "It reads the screen", "Text and buttons first. A picture only when text is not enough.", box(1))
            card("sparkles", "Your AI decides", "A subscription, an API key or a model on your own Mac.", box(2))
            card("cursorarrow.motionlines", "It does the step", "Its green pointer presses, types and scrolls.", box(3), true)
            ForEach(0..<3) { i in arrow([CGPoint(x: x[i] + w + 5, y: y + h / 2), CGPoint(x: x[i + 1] - 6, y: y + h / 2)]) }
            arrow([CGPoint(x: x[3] + w / 2, y: y + h + 5), CGPoint(x: x[3] + w / 2, y: y + h + 27), CGPoint(x: x[1] + w / 2, y: y + h + 27), CGPoint(x: x[1] + w / 2, y: y + h + 6)])
            text("looks again after each step", 11, .semibold, deep).padding(.horizontal, 8).background(Color(red: 0.925, green: 0.97, blue: 0.955)).fixedSize().offset(x: x[2] + 2, y: y + h + 20)
            card("hand.raised.fill", "It asks first", "Before it presses a button that would send, post, delete, buy or pay.", CGRect(x: 40, y: 326, width: 348, height: 114))
            card("stop.fill", "You stay in charge", "Say “stop” or press Esc twice. Click or type yourself, and it pauses.", CGRect(x: 412, y: 326, width: 348, height: 114))
        }.frame(width: 800, height: 476, alignment: .topLeading).clipped()
        Shots.render(v, CGSize(width: 800, height: 476), path)
    }

    // MARK: Choose an AI

    private static func choose(_ path: String) {
        let m = ready(); m.claudeIn = false; m.chatgptIn = false; m.useCodex = false; m.addedAIs = []
        let v = ZStack {
            sky
            HStack(alignment: .center, spacing: 34) {
                VStack(alignment: .leading, spacing: 14) {
                    text("Use the AI\nyou already\nhave.", 38, .heavy).kerning(-1)
                    text("A subscription, an API key, or a model\nthat runs on your own Mac.", 14, .regular, dark.opacity(0.75)).lineSpacing(3)
                    text("Nothing is connected until you choose it.", 12, .semibold, deep)
                }.fixedSize()
                AddAI(model: m).fixedSize().background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.white).shadow(color: .black.opacity(0.2), radius: 16, y: 8))
            }
        }.frame(width: 880, height: 780).environment(\.colorScheme, .light)
        Shots.render(v, CGSize(width: 880, height: 780), path)
    }

    // MARK: The moving example

    private final class Scene: ObservableObject { 
        @Published var said = ""
        @Published var typed = ""
        @Published var at = CGPoint(x: 590, y: 78)
        @Published var sent = false
        @Published var down = false
    }
    private struct Film: View {
        @ObservedObject var s: Scene
        let m: AppModel, look: PointerLook
        var body: some View {
            ZStack(alignment: .topLeading) {
                Color(red: 0.77, green: 0.92, blue: 0.86)
                window("New message", CGSize(width: 520, height: 232)) {
                    text("To:", 13, .regular, .gray).offset(x: 20, y: 50); text("alex@example.com", 13).offset(x: 78, y: 50)
                    text("Subject:", 13, .regular, .gray).offset(x: 20, y: 76); text("Tonight", 13).offset(x: 78, y: 76)
                    Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1).offset(y: 102)
                    text(s.typed, 15).lineSpacing(4).frame(width: 470, alignment: .leading).offset(x: 20, y: 116)
                    text(s.sent ? "Sent" : "Send", 13, .semibold, .white).frame(width: 78, height: 28).background(Capsule().fill(s.sent ? Color.gray : Color.blue)).scaleEffect(s.down ? 0.92 : 1).offset(x: 20, y: 190)
                }.offset(x: 60, y: 118)
                PanelContent(model: m).frame(width: 640).padding(.top, 8)
                if !s.said.isEmpty {
                    HStack(spacing: 8) { Image(systemName: "waveform").foregroundStyle(green); text(s.said, 15, .semibold) }
                        .padding(.horizontal, 15).padding(.vertical, 9).background(.white, in: Capsule()).frame(width: 640).offset(y: 372)
                }
                PointerView(look: look).offset(x: s.at.x - PointerView.size.width / 2, y: s.at.y - PointerView.size.height / 2)
            }.frame(width: 640, height: 424, alignment: .topLeading).clipped()
        }
    }
    private static func film(_ path: String) {
        let m = ready(), look = PointerLook(), s = Scene(), size = CGSize(width: 640, height: 424), fps = 14.0
        look.shown = true; look.still = true; look.mood = .act
        let h = NSHostingView(rootView: Film(s: s, m: m, look: look))
        let w = NSWindow(contentRect: NSRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .aqua); w.contentView = h; w.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        var frames: [(CGImage, Double)] = [], next = Date()
        func frame() {
            next = max(next.addingTimeInterval(1 / fps), Date().addingTimeInterval(0.005))
            RunLoop.main.run(until: next)
            if let i = Shots.picture(h, size, 1.5) { frames.append((i, 1 / fps)) }
        }
        func hold(_ t: Double) { for _ in 0..<Int(t * fps) { frame() } }
        func say(_ t: String) { let l = t.split(separator: " "); for n in 1...l.count { s.said = l.prefix(n).joined(separator: " "); frame(); frame(); frame() } }
        func fly(_ to: CGPoint) {
            let from = s.at, n = 11
            for i in 1...n {
                let k = Double(i) / Double(n), e = k * k * (3 - 2 * k), old = s.at
                s.at = CGPoint(x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e - 26 * sin(k * .pi))
                look.trail.tail = i == n ? .zero : CGSize(width: (old.x - s.at.x) * 1.6, height: (old.y - s.at.y) * 1.6)
                frame()
            }
        }
        hold(0.6)
        say("Write to Alex that I'll be late"); hold(0.6)
        s.said = ""; m.busy = true; m.title = "Email to Alex"; look.text = "Typing"; hold(0.3)
        fly(CGPoint(x: 84, y: 246)); look.taps += 1; look.dot = true; hold(0.3)
        let words = "Hi Alex,\nI'll be about 20 minutes late. Please order without me.".split(separator: " ", omittingEmptySubsequences: false)
        for n in 1...words.count {
            s.typed = words.prefix(n).joined(separator: " ")
            let last = s.typed.split(separator: "\n").last.map(String.init) ?? "", lines = s.typed.split(separator: "\n").count
            s.at = CGPoint(x: 84 + NSAttributedString(string: last, attributes: [.font: NSFont.systemFont(ofSize: 15)]).size().width, y: 244 + CGFloat(lines - 1) * 22)
            frame(); frame()
        }
        look.dot = false; look.text = "Send?"; look.mood = .wait; hold(0.3)
        fly(CGPoint(x: 128, y: 324))
        m.pending = PendingApproval(approval: Approval(what: "Press: button “Send”", why: "", app: "Mail", details: ["To: alex@example.com"]), deadline: Date().addingTimeInterval(45)); hold(1.7)
        say("yes, send it"); hold(0.5)
        m.pending = nil; s.said = ""; look.mood = .act; look.text = "Sending"; look.taps += 1; s.down = true; hold(0.2); s.down = false; s.sent = true; look.mood = .done; look.text = "Sent"; hold(1.0)
        m.busy = false; m.title = ""; hold(1.2)
        w.orderOut(nil)
        let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.gif.identifier as CFString, frames.count, nil)!
        CGImageDestinationSetProperties(out, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for (i, t) in frames { CGImageDestinationAddImage(out, i, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: t, kCGImagePropertyGIFDelayTime: t]] as CFDictionary) }
        print("frames:", frames.count, CGImageDestinationFinalize(out))
        for n in [0.12, 0.45, 0.78, 0.97] { let i = frames[Int(Double(frames.count) * n)].0; try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".gif", with: "-\(Int(n * 100)).png"))) }
    }
}
#endif
