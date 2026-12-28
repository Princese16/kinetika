import Foundation

/// Thinking in advance. As soon as the user pauses, the model is asked the same thing it would be asked when the sentence ends, but nothing is done.
/// If the sentence really is that one and the screen has not changed, the job gets an answer that has already been started; otherwise it is thrown away.
public final class HeadStart: @unchecked Sendable {
    /// The words of the sentence without punctuation: they show whether the same thing was thought about.
    public let words: String
    private let planner: any Planner, lock = NSLock(), told: @Sendable (Bool, Double) -> Void
    private var system = "", brief: Brief?, began = Date(), text = "", result: Result<String, any Error>?
    private var hears: (@Sendable (String) -> Void)?, waits: CheckedContinuation<Result<String, any Error>, Never>?
    private var over = false, task: Task<Void, Never>?

    /// `told`: whether it was of use, and for how many seconds it had already been thinking.
    public init(_ engine: Engine, request: String, planner: any Planner, more: @escaping @Sendable () async -> [String] = { [] }, told: @escaping @Sendable (Bool, Double) -> Void = { _, _ in }) {
        words = Self.key(request); self.planner = planner; self.told = told
        task = Task(priority: .userInitiated) { [weak self] in
            var engine = engine
            engine.facts = ([engine.facts] + (await more())).filter { !$0.isEmpty }.joined(separator: "\n")
            guard let (system, brief) = await engine.firstQuestion(request), let self, self.start(system, brief) else { self?.settle(.failure(CancellationError())); return }
            do { self.settle(.success(try await planner.follow(system: system, brief: brief, image: nil, tier: .fast) { [weak self] s in self?.grew(s) })) } catch { self.settle(.failure(error)) }
        }
    }

    /// Punctuation, capitals and accents do not change the meaning. Where words are written together, neither does a space.
    public static func key(_ s: String) -> String { let w = Flow.words(s).map(\.folded); return w.joined(separator: w.contains(where: Text.isGlued) ? "" : " ") }
    public func covers(_ s: String) -> Bool { words == Self.key(s) && lock.withLock { !over } }

    private func start(_ s: String, _ b: Brief) -> Bool { lock.withLock { if over || Task.isCancelled { return false }; system = s; brief = b; began = Date(); return true } }
    private func grew(_ s: String) { lock.withLock { text = s; return hears }?(s) }
    private func settle(_ r: Result<String, any Error>) { lock.withLock { result = r; defer { waits = nil }; return waits }?.resume(returning: r) }

    /// The answer, if exactly the same was asked. nil: think anew.
    func take(system: String, brief: Brief, partial: @escaping @Sendable (String) -> Void) async -> (text: String, run: UUID)? {
        let mine: (run: UUID, soFar: String, since: Date)? = lock.withLock {
            guard !over, let b = self.brief, self.system == system, b.asks(sameAs: brief) else { return nil }
            over = true; hears = partial
            return (b.run, text, began)
        }
        guard let mine else { await drop(); return nil }
        told(true, Date().timeIntervalSince(mine.since))
        if !mine.soFar.isEmpty { partial(mine.soFar) }
        let r = await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                if let done = lock.withLock({ () -> Result<String, any Error>? in if result == nil { waits = c }; return result }) { c.resume(returning: done) }
            }
        } onCancel: { lock.withLock { task }?.cancel() }
        guard case .success(let t) = r else { return nil }
        return (t, mine.run)
    }

    /// It was not needed. The conversation with this guess is forgotten, so that the model does not think it has already done something.
    public func drop() async {
        let (first, b, since) = lock.withLock { () -> (Bool, Brief?, Date) in defer { over = true }; return (!over, self.brief, began) }
        guard first else { return }
        lock.withLock { task }?.cancel()
        guard let b else { return }
        told(false, Date().timeIntervalSince(since))
        await planner.drop(b.run)
    }
}

/// A planner whose first answer may already have been started.
public final class Eager: Planner, @unchecked Sendable {
    private let base: any Planner, lock = NSLock()
    private var head: HeadStart?, run: UUID?
    public init(_ base: any Planner, _ head: HeadStart) { self.base = base; self.head = head }

    public func complete(system: String, prompt: String, image: Data?, tier: Tier) async throws -> String { try await base.complete(system: system, prompt: prompt, image: image, tier: tier) }
    public func complete(system: String, prompt: String, image: Data?, tier: Tier, partial: @escaping @Sendable (String) -> Void) async throws -> String {
        try await base.complete(system: system, prompt: prompt, image: image, tier: tier, partial: partial)
    }
    public func follow(system: String, brief: Brief, image: Data?, tier: Tier, partial: @escaping @Sendable (String) -> Void) async throws -> String {
        if let h = lock.withLock({ defer { head = nil }; return head }) {
            if image == nil, tier == .fast {
                if let r = await h.take(system: system, brief: brief, partial: partial) { lock.withLock { run = r.run }; return r.text }
            } else { await h.drop() }
            try Task.checkCancellation()
        }
        // The same request goes on that the model already heard in advance.
        var b = brief
        if let r = lock.withLock({ run }) { b.run = r }
        return try await base.follow(system: system, brief: b, image: image, tier: tier, partial: partial)
    }
    public func drop(_ run: UUID) async { await base.drop(run) }
    /// The job is done: if the guess was not needed, it is broken off.
    public func finish() async { await lock.withLock { defer { head = nil }; return head }?.drop() }
}

extension Brief {
    /// Whether the same thing is asked: only the time, the punctuation of the sentence and its capitals may differ.
    func asks(sameAs b: Brief) -> Bool {
        guard HeadStart.key(request) == HeadStart.key(b.request), alternative == b.alternative, place == b.place, !picture, !b.picture else { return false }
        var x = self, y = b
        x.now = ""; y.now = ""; x.request = ""; y.request = ""
        return x.text == y.text
    }
}

extension Engine {
    private final class Ear: Planner, @unchecked Sendable {
        var got: (system: String, brief: Brief, plain: Bool)?
        func complete(system: String, prompt: String, image: Data?, tier: Tier) async throws -> String { throw CancellationError() }
        func follow(system: String, brief: Brief, image: Data?, tier: Tier, partial: @escaping @Sendable (String) -> Void) async throws -> String {
            got = (system, brief, image == nil && tier == .fast); throw CancellationError()
        }
    }
    /// What the model would be asked first. Only reads the screen; nil: better not to think in advance.
    func firstQuestion(_ request: String) async -> (String, Brief)? {
        guard !Mind.needsThought(request), !Pointing.wanted(request), !Guide.wanted(request), let s = try? await screen.snapshot() else { return nil }
        // Tables and boards take longer to read and may move the window, and without text a picture is needed.
        guard !Risk.isForbidden(bundleID: s.bundleID), !Risk.isPrompt(bundleID: s.bundleID), !Risk.isOffice(s), !Risk.isBoard(s), !s.opaque, s.elements.count >= 4 else { return nil }
        switch Instant.parse(request, apps: apps, isBrowser: browsers.contains(s.bundleID), browser: browser) {
        case nil: break
        case .clickNamed(let n)? where Self.uniqueMatch(n, in: s) == nil: break
        default: return nil
        }
        let ear = Ear()
        var e = self
        e.planner = ear; e.decider = nil
        _ = try? await e.plan(request, first: s)
        return ear.got.flatMap { $0.plain ? ($0.system, $0.brief) : nil }
    }
}
