import Foundation

/// How many tokens were used. Claude and ChatGPT report the numbers themselves.
public struct TokenCount: Codable, Equatable, Sendable {
    /// All the input, together with what was taken from the cache (`cached`).
    public var input: Int, cached: Int, output: Int, requests: Int
    public init(input: Int = 0, cached: Int = 0, output: Int = 0, requests: Int = 0) { self.input = input; self.cached = cached; self.output = output; self.requests = requests }
    public var total: Int { input + output }

    public static func + (a: TokenCount, b: TokenCount) -> TokenCount {
        TokenCount(input: a.input + b.input, cached: a.cached + b.cached, output: a.output + b.output, requests: a.requests + b.requests)
    }

    /// Claude counts the cache separately from `input_tokens`.
    public init?(claude u: [String: Any]?) {
        guard let u else { return nil }
        func n(_ k: String) -> Int { (u[k] as? NSNumber)?.intValue ?? 0 }
        let read = n("cache_read_input_tokens")
        self.init(input: n("input_tokens") + n("cache_creation_input_tokens") + read, cached: read, output: n("output_tokens"), requests: 1)
        if total == 0 { return nil }
    }

    /// ChatGPT already includes the cache in `inputTokens`.
    public init?(chatgpt u: [String: Any]?) {
        guard let u else { return nil }
        func n(_ k: String) -> Int { (u[k] as? NSNumber)?.intValue ?? 0 }
        self.init(input: n("inputTokens"), cached: n("cachedInputTokens"), output: n("outputTokens"), requests: 1)
        if total == 0 { return nil }
    }
}

public struct UsageBook: Codable, Equatable, Sendable {
    public var since: Date?
    public var day = ""
    public var today: [String: TokenCount] = [:]
    public var all: [String: TokenCount] = [:]
    public init() {}

    public static func dayKey(_ d: Date, _ c: Calendar = .current) -> String {
        let p = c.dateComponents([.year, .month, .day], from: d)
        return "\(p.year ?? 0)-\(p.month ?? 0)-\(p.day ?? 0)"
    }

    public mutating func add(_ t: TokenCount, to who: String, at d: Date = Date()) {
        roll(d)
        if since == nil { since = d }
        today[who] = (today[who] ?? TokenCount()) + t
        all[who] = (all[who] ?? TokenCount()) + t
    }

    /// On a new day today's total starts from zero.
    public mutating func roll(_ d: Date = Date()) {
        let k = Self.dayKey(d)
        if k != day { day = k; today = [:] }
    }

    /// Models that run on this Mac cost nothing, so they do not count towards the daily limit.
    public static let free: Set<String> = ["ollama", "lmstudio"]
    public var todayTotal: Int { today.reduce(0) { Self.free.contains($1.key) ? $0 : $0 + $1.value.total } }
}

/// The daily summary: how much each model used, how many times a conversation was continued and why a stronger one was called.
public struct Tally: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Sendable { public var new: [String: TokenCount] = [:], again: [String: TokenCount] = [:], why: [String: Int] = [:]; public init() {} }
    public var days: [String: Day] = [:]
    public init() {}
    static let keep = 14

    private mutating func edit(_ d: Date, _ f: (inout Day) -> Void) {
        let p = Calendar.current.dateComponents([.year, .month, .day], from: d), k = String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
        f(&days[k, default: Day()])
        for old in days.keys.sorted().dropLast(Self.keep) { days[old] = nil }
    }
    public mutating func add(_ t: TokenCount, to model: String, again: Bool, at d: Date = Date()) {
        edit(d) { if again { $0.again[model] = ($0.again[model] ?? TokenCount()) + t } else { $0.new[model] = ($0.new[model] ?? TokenCount()) + t } }
    }
    public mutating func note(_ tier: Tier, _ why: String, at d: Date = Date()) { edit(d) { $0.why[tier.rawValue + (why.isEmpty ? "" : ": " + why), default: 0] += 1 } }
}
