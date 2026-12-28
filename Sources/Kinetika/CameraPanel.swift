@preconcurrency import AVFoundation
import AppKit
import KinetikaCore
import KinetikaKit
import SwiftUI

/// A small panel with the camera picture: it shows what you are holding and for how long.
@MainActor final class CameraPanel {
    private var panel: NSPanel?
    private let state = CameraState()
    static let size = CGSize(width: 320, height: 224)

    /// `at`: the centre of the bubble (from the bottom of the screen).
    func show(_ eye: Eye, at c: CGPoint?) {
        let shade: CGFloat = 24, s = CGSize(width: Self.size.width + shade * 2, height: Self.size.height + shade * 2)
        let w = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        w.isFloatingPanel = true
        w.level = .statusBar
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        w.backgroundColor = .clear; w.isOpaque = false; w.hasShadow = false; w.hidesOnDeactivate = false; w.isReleasedWhenClosed = false
        w.title = "Kinetika camera"
        state.progress = 0; state.flash = false; state.waits = false
        eye.progress = { [weak self] in self?.state.progress = $0 }
        let host = CameraHost(rootView: CameraView(state: state, session: eye.session, shoot: { eye.shoot() }, close: { [weak self] in eye.cancel(); self?.close(taken: false) }).padding(shade))
        host.sizingOptions = []
        w.contentView = host
        let f = (NSScreen.screens.first { c.map($0.frame.contains) ?? false } ?? NSScreen.main)?.visibleFrame ?? .zero
        let mid = c ?? CGPoint(x: f.midX, y: f.maxY - 40), below = mid.y - 62 - Self.size.height > f.minY
        let y = below ? mid.y - 62 - Self.size.height : mid.y + 50
        w.setFrame(CGRect(x: min(max(mid.x - Self.size.width / 2, f.minX + 8), f.maxX - Self.size.width - 8) - shade, y: y - shade, width: s.width, height: s.height).integral, display: true)
        w.alphaValue = 0
        w.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; w.animator().alphaValue = 1 }
        panel = w
    }

    /// The camera stays to wait for the next thing: the panel moves to the corner, so that it does not cover the answer.
    func stand() {
        guard let w = panel else { return }
        flash()
        guard let f = w.screen?.visibleFrame else { return }
        let to = CGRect(x: f.maxX - w.frame.width + 8, y: f.maxY - w.frame.height + 8, width: w.frame.width, height: w.frame.height).integral
        NSAnimationContext.runAnimationGroup { $0.duration = 0.35; $0.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut); w.animator().setFrame(to, display: true) }
        state.waits = true
    }
    func flash() {
        state.flash = true
        Task { try? await Task.sleep(for: .milliseconds(180)); state.flash = false }
    }

    func close(taken: Bool) {
        guard let w = panel else { return }
        panel = nil
        if taken { state.flash = true }
        Task {
            if taken { try? await Task.sleep(for: .milliseconds(220)) }
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.2; w.animator().alphaValue = 0 }
            w.orderOut(nil)
            w.contentView = nil
        }
    }
}

@MainActor final class CameraState: ObservableObject { @Published var progress = 0.0; @Published var flash = false; @Published var waits = false }

private final class CameraHost<V: View>: NSHostingView<V> { override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true } }

struct CameraView: View {
    @ObservedObject var state: CameraState
    var session: AVCaptureSession?
    var shoot: () -> Void = {}
    var close: () -> Void = {}
    private let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
    var body: some View {
        ZStack {
            Color(nsColor: Palette.card)
            if let session { Preview(session: session) }
            Color.white.opacity(state.flash ? 0.9 : 0)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.35), lineWidth: 1))
        // A green frame runs around while the object is held still.
        .overlay(shape.inset(by: 2).trim(from: 0, to: state.progress).stroke(Color(nsColor: Palette.ink), style: StrokeStyle(lineWidth: 4, lineCap: .round)))
        .overlay(alignment: .bottom) {
            Text(state.progress > 0 ? L("Hold still") : state.waits ? L("Show the next thing") : L("Show it to the camera"))
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Shade.text.opacity(0.85)).padding(.horizontal, 12).frame(height: 26).modifier(Glass(shape: Capsule())).padding(.bottom, 12)
                .contentTransition(.opacity)
        }
        .overlay(alignment: .topLeading) {
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white).frame(width: 22, height: 22).background(Circle().fill(.black.opacity(0.45))).contentShape(Circle().inset(by: -5))
            }.buttonStyle(Press()).padding(10).help(L("Close the camera")).accessibilityLabel(L("Close the camera"))
        }
        .contentShape(shape)
        .onTapGesture(perform: shoot)
        .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
        .animation(.linear(duration: 0.12), value: state.progress)
        .animation(.easeOut(duration: 0.12), value: state.flash)
        .frame(width: CameraPanel.size.width, height: CameraPanel.size.height)
    }
}

/// The picture is mirrored so that it is easy to aim; the photo itself is not.
private struct Preview: NSViewRepresentable {
    var session: AVCaptureSession
    func makeNSView(context: Context) -> NSView {
        let v = NSView(), l = AVCaptureVideoPreviewLayer(session: session)
        l.videoGravity = .resizeAspectFill
        if let c = l.connection, c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = true }
        v.layer = l
        v.wantsLayer = true
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
}
