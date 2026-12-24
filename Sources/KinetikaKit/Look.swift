import AppKit
import KinetikaCore
import ScreenCaptureKit

/// A quick look at where the screen is empty. The picture is not sent or stored anywhere.
public enum Look {
    /// `area`: a part of the screen from the top left corner.
    public static func room(_ area: CGRect) async -> Room? {
        guard AXScreen.canSee, let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let d = content.displays.first(where: { $0.frame.contains(CGPoint(x: area.midX, y: area.midY)) }) else { return nil }
        let secret = content.applications.filter { Risk.isForbidden(bundleID: $0.bundleIdentifier) }.map(\.processID)
        let hide = content.applications.filter { $0.processID == getpid() || secret.contains($0.processID) }
        let c = SCStreamConfiguration()
        c.width = Int(d.frame.width / 2); c.height = Int(d.frame.height / 2); c.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, excludingApplications: hide, exceptingWindows: []), configuration: c) else { return nil }
        let windows = content.windows.filter { $0.windowLayer == 0 && $0.owningApplication?.processID != getpid() }
        return room(image, of: d.frame, area: area, windows: windows.map(\.frame), closed: windows.filter { w in secret.contains(w.owningApplication?.processID ?? 0) }.map(\.frame))
    }

    /// Where the picture is busy there is something to read. The desktop behind the windows matters less, and `closed` counts as completely full.
    public static func room(_ image: CGImage, of frame: CGRect, area: CGRect, windows: [CGRect], closed: [CGRect] = []) -> Room? {
        let w = Int(frame.width / 2), h = Int(frame.height / 2)
        var px = [UInt8](repeating: 0, count: w * h)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var map = Room(area: area) { cell in
            let mid = CGPoint(x: cell.midX, y: cell.midY)
            if closed.contains(where: { $0.contains(mid) }) { return 1 }
            let x0 = max(0, Int((cell.minX - frame.minX) / 2)), x1 = min(w, Int((cell.maxX - frame.minX) / 2) + 1), y0 = max(0, Int((cell.minY - frame.minY) / 2)), y1 = min(h, Int((cell.maxY - frame.minY) / 2) + 1)
            var low: UInt8 = 255, high: UInt8 = 0
            for y in y0..<max(y0, y1) { for x in x0..<max(x0, x1) { let v = px[y * w + x]; low = min(low, v); high = max(high, v) } }
            guard high > low, high - low > 16 else { return 0 }
            return windows.contains { $0.contains(mid) } ? 1 : 0.25
        }
        let gray = px
        map.light = { r in
            let x0 = max(0, Int((r.minX - frame.minX) / 2)), x1 = min(w, Int((r.maxX - frame.minX) / 2)), y0 = max(0, Int((r.minY - frame.minY) / 2)), y1 = min(h, Int((r.maxY - frame.minY) / 2))
            guard x1 > x0, y1 > y0 else { return nil }
            var sum = 0, n = 0
            for y in stride(from: y0, to: y1, by: 3) { for x in stride(from: x0, to: x1, by: 3) { sum += Int(gray[y * w + x]); n += 1 } }
            return CGFloat(sum) / CGFloat(max(1, n)) / 255
        }
        return map
    }
}

extension AXScreen {
    /// Without permission to see the screen: by the elements that the app itself shows.
    public func room(_ area: CGRect) -> Room {
        let f = ((try? read())?.refs.values.map(\.frame) ?? []).filter { $0.width * $0.height < area.width * area.height * 0.4 }
        return Room(area: area) { c in f.contains { $0.intersects(c) } ? 1 : 0 }
    }
}
