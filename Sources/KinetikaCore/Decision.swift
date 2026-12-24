import Foundation

public struct DecisionQuestion: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case yesNo
        case choice([(key: String, about: String)])

        public static func == (a: Kind, b: Kind) -> Bool {
            switch (a, b) {
            case (.yesNo, .yesNo): return true
            case (.choice(let x), .choice(let y)): return x.elementsEqual(y) { $0.key == $1.key && $0.about == $1.about }
            default: return false
            }
        }
    }
    public var key: String
    public var text: String
    public var kind: Kind
    public init(_ key: String, _ text: String, _ kind: Kind = .yesNo) { self.key = key; self.text = text; self.kind = kind }
}

public enum DecisionAnswer: Equatable, Sendable {
    case yes(Double)                   // the probability of "yes"
    case choice(String, Double)        // the key and the confidence
}

public protocol Decider: Sendable {
    func ask(_ context: String, _ questions: [DecisionQuestion]) async throws -> [String: DecisionAnswer]
}

public enum DecisionError: LocalizedError, Equatable {
    case badKey, limit, malformed, http(Int)
    public var errorDescription: String? {
        switch self {
        case .badKey: L("Google does not accept this API key.")
        case .limit: L("Google's request limit is reached. Wait a minute.")
        case .malformed: L("Google sent an answer I can't read.")
        case .http(let c): L("Google error (HTTP \(c)).")
        }
    }
}

/// The format of the Decisions API: https://aistudio.google.com/docs/decisions-api
public enum DecisionWire {
    public static let model = "gemini-decision-2"

    public static func body(context: String, questions: [DecisionQuestion]) throws -> Data {
        var qs: [String: Any] = [:]
        for q in questions {
            var item: [String: Any] = ["instructions": q.text]
            switch q.kind {
            case .yesNo: item["type"] = "noul"
            case .choice(let options):
                item["type"] = "choice"
                item["criteria"] = Dictionary(options.map { ($0.key, $0.about) }, uniquingKeysWith: { a, _ in a })
            }
            qs[q.key] = item
        }
        return try JSONSerialization.data(withJSONObject: [
            "model": model, "input": [["type": "text", "text": context]], "questions": qs,
        ], options: [.sortedKeys])
    }

    public static func parse(_ data: Data, questions: [DecisionQuestion]) throws -> [String: DecisionAnswer] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answers = root["answers"] as? [String: Any] else { throw DecisionError.malformed }
        var out: [String: DecisionAnswer] = [:]
        for q in questions {
            guard let row = answers[q.key] as? [String: Any], let type = row["type"] as? String else { throw DecisionError.malformed }
            switch q.kind {
            case .yesNo:
                guard type == "noul", let p = (row["noul"] as? NSNumber)?.doubleValue, (0...1).contains(p) else { throw DecisionError.malformed }
                out[q.key] = .yes(p)
            case .choice(let options):
                guard type == "choice", let c = row["choice"] as? String, options.contains(where: { $0.key == c }) else { throw DecisionError.malformed }
                let probs = row["probabilities"] as? [String: Any]
                guard let p = (probs?[c] as? NSNumber)?.doubleValue ?? (row["confidence"] as? NSNumber)?.doubleValue, (0...1).contains(p) else {
                    throw DecisionError.malformed
                }
                out[q.key] = .choice(c, p)
            }
        }
        return out
    }
}
