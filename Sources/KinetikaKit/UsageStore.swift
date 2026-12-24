import Foundation
import KinetikaCore

/// The token counter, kept between launches.
public final class UsageStore: @unchecked Sendable {
    public static let shared = UsageStore()
    private let lock = NSLock()
    private var book: UsageBook
    private let key = "usage"
    public var changed: (@Sendable () -> Void)?

    init() {
        book = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(UsageBook.self, from: $0) } ?? UsageBook()
    }

    /// `again`: a continued conversation, when only the changes are sent.
    public func add(_ t: TokenCount?, to who: ModelChoice, model: String = "", again: Bool = false) {
        guard let t else { return }
        lock.lock()
        if !model.isEmpty { tally.add(t, to: model, again: again); saveTally() }
        book.add(t, to: who.rawValue)
        if let d = try? JSONEncoder().encode(book) { UserDefaults.standard.set(d, forKey: key) }
        lock.unlock()
        changed?()
    }

    private lazy var tally = UserDefaults.standard.data(forKey: "tally").flatMap { try? JSONDecoder().decode(Tally.self, from: $0) } ?? Tally()
    private func saveTally() { if let d = try? JSONEncoder().encode(tally) { UserDefaults.standard.set(d, forKey: "tally") } }
    /// Why a stronger model was needed. The words of the request are not stored.
    public func note(_ tier: Tier, _ why: String) { lock.withLock { tally.note(tier, why); saveTally() } }
    public func counts() -> Tally { lock.withLock { tally } }

    public func read() -> UsageBook {
        lock.lock(); defer { lock.unlock() }
        book.roll()
        return book
    }
}
