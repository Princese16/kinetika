import KinetikaCore
import KinetikaKit
import SwiftUI

/// How the bubble stands on the screen: near an edge the content opens to the side with more room.
struct PanelPlace: Equatable {
    var side: HorizontalAlignment = .center
    var up = false
    /// An empty margin for the shadows.
    static let margin: CGFloat = 18, cap: CGFloat = 6
    var alignment: Alignment { Alignment(horizontal: side, vertical: up ? .bottom : .top) }

    /// Where the window must be so that the centre of the bubble stays in place.
    func frame(_ size: CGSize, blob c: CGPoint) -> CGRect {
        let half = BlobLayerView.side / 2
        let x = side == .leading ? c.x - Self.margin - half : side == .trailing ? c.x + Self.margin + half - size.width : c.x - size.width / 2
        let y = up ? c.y - half - Self.cap : c.y + half + Self.cap - size.height
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }
}

struct PanelView: View {
    @ObservedObject var model: AppModel
    var blobMenu: () -> NSMenu? = { nil }
    var body: some View {
        // An overlay does not change the place: the bubble does not move even while the window has not grown yet.
        Color.clear.overlay(alignment: model.place.alignment) { PanelContent(model: model, blobMenu: blobMenu) }
    }
}

struct PanelContent: View {
    @ObservedObject var model: AppModel
    /// Only for measuring the size: does not draw a living bubble.
    var measuring = false
    var blobMenu: () -> NSMenu? = { nil }

    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.78)
    private var up: Bool { model.place.up }

    var body: some View {
        VStack(alignment: model.place.side, spacing: 8) {
            if up { cards; blobAndPill } else { blobAndPill; cards }
        }
        .padding(.horizontal, PanelPlace.margin)
        .padding(up ? .bottom : .top, PanelPlace.cap)
        .padding(up ? .top : .bottom, 24)
        .fixedSize()
        .animation(Self.spring, value: model.pill)
        .animation(Self.spring, value: model.typing)
        .animation(Self.spring, value: model.textScale)
        .animation(Self.spring, value: model.pending?.id)
        .animation(Self.spring, value: model.on)
        .animation(Self.spring, value: model.resting)
        .environment(\.colorScheme, .light)
    }

    @ViewBuilder private var blobAndPill: some View {
        // The bubble slightly overlaps the label.
        VStack(alignment: model.place.side, spacing: -17) {
            if up { pill }
            blob.zIndex(2)
            if !up { pill }
        }.zIndex(2)
    }

    /// When turned off, the bubble melts into a bar in the same place. The bar is part of the content, so the window grows with it.
    private var blob: some View {
        ZStack(alignment: Alignment(horizontal: model.place.side, vertical: .center)) {
            Group {
                if measuring { Color.clear } else {
                    BlobView(mood: model.mood, muted: !model.micOn, away: model.away, waking: model.waking, click: { model.toggleTyping() }, moved: { model.blobMoved() }, menu: blobMenu)
                }
            }
            .frame(width: BlobLayerView.side, height: BlobLayerView.side)
            .scaleEffect(model.on ? 1 : 0.3)
            .opacity(model.on ? 1 : 0)
            .allowsHitTesting(model.on)
            if model.resting, !model.on { RestBar(model: model).fixedSize().reading().transition(.scale(scale: 0.2).combined(with: .opacity)) }
        }
    }

    @ViewBuilder private var pill: some View {
        if model.on, let p = model.pill {
            StatusPill(pill: p, scale: model.textScale, play: { model.goOnWorking() }) { model.stop(L("Stopped")) }.reading()
                .transition(.scale(scale: 0.6, anchor: up ? .bottom : .top).combined(with: .opacity))
        }
    }

    @ViewBuilder private var cards: some View {
        if model.on {
            if let a = model.question, model.pending == nil { QuestionCard(q: a.q, voice: model.micOn, typing: model.typing, scale: model.textScale, write: { model.startTyping() }) { model.answer($0) }.reading().transition(grow) }
            if model.typing, model.pending == nil { InputBar(model: model).reading().transition(grow) }
            if let p = model.pending { ApprovalCard(pending: p, hint: model.hint, voice: model.micOn, scale: model.textScale) { model.decide($0) }.reading().transition(grow) }
        }
    }

    private var grow: AnyTransition {
        .asymmetric(insertion: .scale(scale: 0.82, anchor: up ? .bottom : .top).combined(with: .opacity), removal: .scale(scale: 0.94, anchor: up ? .bottom : .top).combined(with: .opacity))
    }
}

/// Ink on light glass.
enum Shade {
    static let text = Color(white: 0.16), soft = Color.black.opacity(0.55), faint = Color.black.opacity(0.08)
    static let warn = Color(red: 0.72, green: 0.34, blue: 0)
}

/// A small light label under the bubble: what is being done, and a stop button.
struct StatusPill: View {
    var pill: AppModel.Pill
    var scale = 1.0
    var play: () -> Void = {}
    var stop: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            if pill.plays {
                Button(action: play) {
                    Image(systemName: "play.fill").font(.system(size: 6.5, weight: .bold)).foregroundStyle(.white).offset(x: 0.5).frame(width: 14, height: 14).background(Circle().fill(Color(nsColor: Palette.ink))).contentShape(Circle().inset(by: -7))
                }.buttonStyle(Press()).help(L("Continue")).accessibilityLabel(L("Continue"))
            }
            if let i = pill.icon { Image(systemName: i).font(.system(size: 10, weight: .bold)).foregroundStyle(i.hasPrefix("record") ? Color(nsColor: Palette.color(.red)) : Shade.text.opacity(0.8)) }
            Hug(width: 230) {
                Text(pill.text).font(.system(size: 11 * scale, weight: .semibold)).foregroundStyle(Shade.text.opacity(0.78)).lineLimit(1).truncationMode(.tail)
                    .contentTransition(.opacity).modifier(Shimmer(on: pill.stops && !pill.plays && pill.icon == nil))
            }
            if pill.stops {
                Button(action: stop) {
                    ZStack {
                        Circle().fill(.black).frame(width: 14, height: 14)
                        RoundedRectangle(cornerRadius: 1.3, style: .continuous).fill(.white).frame(width: 5.5, height: 5.5)
                    }.contentShape(Circle().inset(by: -7))
                }
                .buttonStyle(Press()).help(L("Stop (Esc Esc)")).accessibilityLabel(L("Stop"))
            }
        }
        .padding(.leading, pill.plays ? 4.5 : 10).padding(.trailing, pill.stops ? 4.5 : 10)
        .frame(height: max(22, 11 + 12 * scale))
        .modifier(Glass(shape: Capsule()))
    }
}

/// While working, light slowly runs across the label.
private struct Shimmer: ViewModifier {
    var on: Bool
    @State private var go = false
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        if on, !still {
            content.overlay {
                GeometryReader { g in
                    LinearGradient(colors: [.white.opacity(0), .white.opacity(0.9), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: max(36, g.size.width * 0.45)).offset(x: go ? g.size.width : -max(36, g.size.width * 0.45))
                        .onAppear { withAnimation(.linear(duration: 1.5).delay(0.5).repeatForever(autoreverses: false)) { go = true } }
                }.mask(content).allowsHitTesting(false).accessibilityHidden(true)
            }
        } else { content }
    }
}

/// Stays for a moment after turning off: a click calls it back, by voice or by typing.
struct RestBar: View {
    @ObservedObject var model: AppModel
    var body: some View {
        HStack(spacing: 8) {
            Button { model.turnOn(typing: true) } label: {
                Text(L("Control the computer")).font(.system(size: 13)).foregroundStyle(Shade.soft).frame(width: 180, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(Press()).accessibilityLabel(L("Turn Kinetika on and type"))
            Button { model.turnOn() } label: {
                Image(systemName: "mic.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).frame(width: 26, height: 26).background(Circle().fill(Color(nsColor: Palette.ink)))
            }.buttonStyle(Press()).accessibilityLabel(L("Turn Kinetika on"))
        }
        .padding(.leading, 16).padding(.trailing, 6).frame(height: 38)
        .modifier(Glass(shape: Capsule()))
        .onHover { model.holdingRest = $0 }
    }
}

/// The answer on the screen: on a plain background only text, on a busy one a small panel. The text is written before your eyes.
struct ReplyBubble: View {
    var reply: AppModel.Reply
    var scale = 1.0
    var wide: CGFloat = 300
    var paper = Room.Paper.busy(dark: false)
    /// Write gradually; otherwise the whole text is shown at once.
    var writes = false
    var reading: (Bool) -> Void = { _ in }
    var close: () -> Void
    @State private var part = 0.0
    @State private var dot = 0.0
    @State private var ready = false

    private var long: Bool { Double(reply.text.count) * scale * scale > 900 }
    private var size: CGFloat { (reply.text.count > 140 ? 13.5 : 15) * scale }
    private var boxed: Bool { if case .busy = paper { true } else { long || reply.bad } }
    private var dark: Bool { switch paper { case .white: false; case .black: true; case .busy(let d): d } }
    /// A short sentence takes about half a second, a long text no more than one and a half.
    static func time(_ t: String) -> Double { min(1.5, 0.2 + Double(t.count) * 0.006) }

    var body: some View {
        Group {
            if long { ScrollView { words.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14) }.frame(width: wide + 20, height: 330) } else { Hug(width: wide) { words }.padding(.vertical, 10) }
        }
        .padding(.horizontal, 16)
        .background {
            if boxed {
                RoundedRectangle(cornerRadius: 17, style: .continuous).fill(dark ? Color(nsColor: Palette.card) : Color(white: 0.98))
                    .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(dark ? .white.opacity(0.07) : .black.opacity(0.06)))
                    .shadow(color: .black.opacity(0.24), radius: 9, y: 3).transition(.opacity)
            }
        }
        .overlay(alignment: .topLeading) {
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 7.5, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 15, height: 15).background(Circle().fill(Color(white: 0.55))).contentShape(Circle().inset(by: -6))
            }
            .buttonStyle(Press()).help(L("Dismiss")).accessibilityLabel(L("Dismiss the answer"))
            .offset(x: (boxed ? -5 : -2) * (Lang.now.rightToLeft ? -1 : 1), y: boxed ? -5 : -2).opacity(ready || !writes ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.2), value: paper)
        .onHover { reading($0) }
        .contextMenu {
            Button(L("Copy")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(reply.text, forType: .string) }
            Button(L("Dismiss"), action: close)
        }
        .accessibilityElement(children: .contain)
        .reading()
        .task {
            guard writes else { return }
            let t = Self.time(reply.text)
            withAnimation(.easeOut(duration: 0.12)) { dot = 1 }
            withAnimation(.linear(duration: t)) { part = 1 }
            try? await Task.sleep(for: .seconds(t))
            withAnimation(.easeOut(duration: 0.2)) { ready = true }
            // The dot waits a little longer and shrinks.
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation(.easeIn(duration: 0.25)) { dot = 0 }
        }
    }

    private var words: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if reply.bad { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(.orange) }
            Text(reply.text).font(.system(size: size)).lineSpacing(3).foregroundStyle(dark ? .white : Color(white: 0.08))
                .textRenderer(Writer(part: writes ? part : 1))
                .overlayPreferenceValue(SwiftUI.Text.LayoutKey.self) { t in
                    if writes { GeometryReader { g in WritingDot(part: part, dot: dot, size: size * 0.72, spots: WritingDot.spots(t, g)).fill(PointerView.green) }.allowsHitTesting(false).accessibilityHidden(true) }
                }
                // A faint mist of the background colour: the text can still be read if something shifts below it.
                .shadow(color: boxed ? .clear : (dark ? Color.black : .white).opacity(0.85), radius: 2.5)
        }
    }
}

/// Shows only the part of the text that is already "written". It leaves no room at the sides: with it the lines would break differently from what was measured and the text would stick out of the bubble.
private struct Writer: TextRenderer, Animatable {
    var part: Double
    var animatableData: Double { get { part } set { part = newValue } }
    var displayPadding: EdgeInsets { EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0) }

    /// The letters in the order of writing: from right to left in Arabic.
    static func letters(_ line: SwiftUI.Text.Layout.Line) -> [SwiftUI.Text.Layout.RunSlice] {
        let all = line.flatMap { run in run.map { $0 } }
        return Lang.now.rightToLeft ? all.reversed() : all
    }

    func draw(layout: SwiftUI.Text.Layout, in ctx: inout GraphicsContext) {
        if part >= 1 { for line in layout { ctx.draw(line) }; return }
        let upto = part * Double(layout.reduce(0) { $0 + $1.reduce(0) { $0 + $1.count } })
        var i = 0.0
        for line in layout {
            for g in Self.letters(line) {
                guard i < upto else { return }
                var c = ctx
                c.opacity = min(1, upto - i)
                c.draw(g)
                i += 1
            }
        }
    }
}

/// A green dot that runs after the letters. It may go beyond the edge of the text.
private struct WritingDot: Shape {
    var part: Double, dot: Double, size: CGFloat
    /// The place after each letter; the first one is before the first letter.
    var spots: [CGPoint]
    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(part, dot) }
        set { part = newValue.first; dot = newValue.second }
    }

    /// The places are measured on the screen, so the shape does not have to be flipped for Arabic.
    var layoutDirectionBehavior: LayoutDirectionBehavior { .fixed }

    func path(in rect: CGRect) -> Path {
        guard dot > 0.01, !spots.isEmpty else { return Path() }
        let at = spots[min(spots.count - 1, Int((part * Double(spots.count - 1)).rounded(.up)))], d = size * dot
        let x = Lang.now.rightToLeft ? at.x - 3 - size / 2 : at.x + 3 + size / 2
        return Path(ellipseIn: CGRect(x: x - d / 2, y: at.y - d / 2, width: d, height: d))
    }

    static func spots(_ layouts: SwiftUI.Text.LayoutKey.Value, _ g: GeometryProxy) -> [CGPoint] {
        guard let t = layouts.first else { return [] }
        let o = g[t.origin], rtl = Lang.now.rightToLeft
        var out: [CGPoint] = []
        for line in t.layout {
            let y = o.y + line.typographicBounds.rect.midY
            for l in Writer.letters(line) {
                let r = l.typographicBounds.rect
                if out.isEmpty { out.append(CGPoint(x: o.x + (rtl ? r.maxX : r.minX), y: y)) }
                out.append(CGPoint(x: o.x + (rtl ? r.minX : r.maxX), y: y))
            }
        }
        return out
    }
}

struct InputBar: View {
    @ObservedObject var model: AppModel
    @FocusState private var focus: Bool
    var body: some View {
        HStack(spacing: 8) {
            Button { model.toggleMic() } label: {
                Image(systemName: model.micOn ? "mic.fill" : "mic.slash.fill").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(model.micOn ? .white : Shade.soft).frame(width: 26, height: 26)
                    .background(Circle().fill(model.micOn ? Color(nsColor: Palette.ink) : Shade.faint))
            }
            .buttonStyle(Press())
            .help(model.micOn ? L("I'm listening. Click to turn the microphone off.") : L("The microphone is off. Click to turn it on."))
            .accessibilityLabel(model.micOn ? L("Turn the microphone off") : L("Turn the microphone on"))
            TextField("", text: $model.input, prompt: Text(model.micOn ? L("Say it or type") : L("Type here")).foregroundStyle(Shade.soft))
                .textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(Shade.text)
                .focused($focus).onSubmit { model.submitInput() }
            Button { model.submitInput() } label: {
                Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 26, height: 26).background(Circle().fill(.black.opacity(model.input.isEmpty ? 0.25 : 1)))
            }.buttonStyle(Press()).disabled(model.input.isEmpty).accessibilityLabel(L("Send to Kinetika"))
        }
        .padding(.horizontal, 6)
        .frame(width: 290, height: 38)
        .modifier(Glass(shape: Capsule()))
        .onAppear { focus = true }
        .onChange(of: model.focusCount) { focus = true }
    }
}

struct ApprovalCard: View {
    var pending: PendingApproval
    var hint = ""
    var voice = false
    var scale = 1.0
    var decide: (Bool) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Consent.question(pending.approval.what)).font(.system(size: 14 * scale, weight: .semibold)).lineLimit(3)
            ForEach(pending.approval.details.prefix(2), id: \.self) { Text($0).font(.system(size: 12 * scale)).foregroundStyle(Shade.soft).lineLimit(1) }
            if warns { Text(pending.approval.why).font(.system(size: 12 * scale)).foregroundStyle(Shade.warn).fixedSize(horizontal: false, vertical: true) }
            if hint.isEmpty, !warns { Text(Consent.invite(pending.approval.what, voice: voice)).font(.system(size: 12 * scale)).foregroundStyle(Shade.soft).fixedSize(horizontal: false, vertical: true) }
            if !hint.isEmpty { Text(hint).font(.system(size: 12 * scale, weight: .medium)).foregroundStyle(Shade.warn) }
            HStack(spacing: 8) {
                Spacer()
                choice(L("No"), Shade.faint, Shade.text) { decide(false) }
                choice(L("Yes"), Color(nsColor: Palette.ink), .black) { decide(true) }
            }.padding(.top, 2)
        }
        .foregroundStyle(Shade.text)
        .padding(14)
        .frame(width: 270 * max(1, scale), alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(white: 0.98)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.orange.opacity(0.45)))
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
    }
    /// A warning about a scam is always shown.
    private var warns: Bool { pending.approval.tricky }

    private func choice(_ t: String, _ fill: Color, _ ink: Color, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Text(t).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink).padding(.horizontal, 14).frame(height: 28).background(Capsule().fill(fill)).contentShape(Capsule()) }.buttonStyle(Press())
    }
}

/// A short question with possible answers.
struct QuestionCard: View {
    var q: Question
    var voice: Bool
    var typing: Bool
    var scale = 1.0
    var write: () -> Void
    var answer: (String?) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(q.text).font(.system(size: 14 * scale, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            if !q.options.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(q.options, id: \.self) { o in
                        Button { answer(o) } label: {
                            Text(o).font(.system(size: 13 * scale, weight: .medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12).padding(.vertical, 6).background(Capsule().fill(Shade.faint)).contentShape(Capsule())
                        }.buttonStyle(Press())
                    }
                }
            }
            HStack {
                if voice { Text(L("Answer by voice")).font(.system(size: 12 * scale)).foregroundStyle(Shade.soft) }
                Spacer()
                if !typing { small(L("Type"), write) }
                small(L("Skip")) { answer(nil) }
            }
        }
        .foregroundStyle(Shade.text)
        .padding(14)
        .frame(width: 270 * max(1, scale), alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(white: 0.98)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color(nsColor: Palette.ink).opacity(0.55)))
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
    }
    private func small(_ t: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Text(t).font(.system(size: 12 * scale, weight: .medium)).foregroundStyle(Shade.soft).contentShape(Rectangle()) }.buttonStyle(Press())
    }
}

struct Press: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed ? 0.88 : 1).opacity(c.isPressed ? 0.8 : 1).animation(.spring(response: 0.22, dampingFraction: 0.6), value: c.isPressed)
    }
}

struct Glass<S: InsettableShape>: ViewModifier {
    var shape: S
    func body(content: Content) -> some View {
        content
            .background(shape.fill(Color(white: 0.93).opacity(0.72)))
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.45), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.2), radius: 7, y: 2.5)
    }
}

extension View {
    /// In Arabic the inside of the card runs from right to left. The place of the card itself does not change.
    func reading() -> some View { environment(\.layoutDirection, Lang.now.rightToLeft ? .rightToLeft : .leftToRight) }
}

/// The width follows the text, but is not more than allowed.
struct Hug: Layout {
    var width: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)) ?? .zero }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { 
        // The same width is offered as when measuring, so that the lines break in the same place.
        subviews.first?.place(at: b.origin, proposal: ProposedViewSize(width: width, height: nil))
    }
}
