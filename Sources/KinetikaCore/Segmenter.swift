import Foundation

/// Cuts sentences out of a continuous stream of sound: from the start of speech to silence.
public struct Segmenter: Sendable {
    public static let chunk = 4096          // 256 ms, 16 kHz
    public var start: Float = 0.55
    public var stop: Float = 0.35
    public var silentChunks = 3             // about 0.77 s of silence = the end of the sentence
    public var leadChunks = 2               // about 0.5 s before the speech, so that the first word is not cut off
    public var minVoiced = 1
    public var maxChunks = 100              // ~25 s

    private var lead: [[Float]] = []
    private var voice: [[Float]] = []
    private var silent = 0
    private var voiced = 0
    public private(set) var speaking = false
    /// How many pieces of the last sentence were really speech.
    public private(set) var lastVoiced = 0

    /// How many pieces in a row are silent (only during speech).
    public var quiet: Int { speaking ? silent : 0 }
    /// What has been said so far.
    public var length: Int { voice.count }
    public var soFar: [Float] { voice.flatMap { $0 } }

    public init() {}

    public mutating func reset() { lead = []; voice = []; silent = 0; voiced = 0; speaking = false }

    /// The sentence is ended early, because the words show that it is whole. Only during silence.
    public mutating func cut() -> [Float]? {
        guard speaking, silent > 0 else { return nil }
        lastVoiced = voiced
        let out = voiced >= minVoiced ? voice.flatMap { $0 } : nil
        reset()
        return out
    }

    /// Returns the whole sentence when it ends.
    public mutating func feed(_ samples: [Float], probability p: Float) -> [Float]? {
        if !speaking {
            lead.append(samples)
            if lead.count > leadChunks + 1 { lead.removeFirst() }
            guard p >= start else { return nil }
            speaking = true
            voice = lead
            lead = []
            silent = 0
            voiced = 1
            return nil
        }
        voice.append(samples)
        if p < stop { silent += 1 } else { silent = 0; if p >= start { voiced += 1 } }
        // When someone speaks for long without stopping, it is cut at a short breath so that no word is cut in half.
        guard silent >= (voice.count > maxChunks * 6 / 10 ? 1 : silentChunks) || voice.count >= maxChunks else { return nil }
        lastVoiced = voiced
        let out = voiced >= minVoiced ? voice.flatMap { $0 } : nil
        reset()
        return out
    }
}
