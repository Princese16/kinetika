import AppKit

/// Quiet bells: when Kinetika starts to listen, asks something or has finished a long job.
@MainActor enum Chime {
    private static let asking = make([(587.33, 0), (880, 0.13)])
    private static let ready = make([(659.25, 0), (783.99, 0.11), (1046.5, 0.22)])
    private static let open = make([(698.46, 0), (1046.5, 0.09)])
    static func listen() { play(open) }
    static func ask() { play(asking) }
    static func done() { play(ready) }
    private static func play(_ s: NSSound?) { s?.stop(); s?.play() }

    /// Soft bells: a gentle start, a long fade.
    static func wave(_ notes: [(Double, Double)]) -> Data {
        let rate = 44_100.0, n = Int(rate * ((notes.map(\.1).max() ?? 0) + 0.75))
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + n * 2)); d.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16)); d.append(contentsOf: Array("data".utf8)); put(UInt32(n * 2))
        for i in 0..<n {
            let t = Double(i) / rate
            var v = 0.0
            for (f, at) in notes where t >= at {
                let x = t - at, soft = min(1, x / 0.012)
                v += soft * exp(-x * 6) * (sin(2 * .pi * f * x) + 0.18 * sin(4 * .pi * f * x) * exp(-x * 9))
            }
            let end = min(1, Double(n - i) / (rate * 0.05))
            put(Int16(max(-1, min(1, v * 0.16 * end)) * 32_767))
        }
        return d
    }
    private static func make(_ n: [(Double, Double)]) -> NSSound? { NSSound(data: wave(n)) }
}
