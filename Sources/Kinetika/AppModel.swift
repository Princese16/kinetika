import AppKit
import ApplicationServices
import KinetikaCore
import KinetikaKit
import SwiftUI

struct PendingApproval: Identifiable { let id = UUID(); var approval: Approval; var shown = Date(); var deadline: Date }

@MainActor final class AppModel: ObservableObject {
    /// The answer on the screen.
    struct Reply: Identifiable, Equatable { let id = UUID(); var text: String; var bad = false; var keep = false; var turn = 0 }
    /// The label under the bubble.
    struct Pill: Equatable { var text: String; var icon: String?; var stops = false
        /// Paused: a "continue" button is shown instead of the shimmer.
        var plays = false }

    enum Voice: Equatable { case missing, downloading(Double), loading, ready, failed(String) }

    // The panel
    @Published var on = false
    @Published var micOn = false
    @Published var speaking = false
    @Published var busy = false
    @Published var status = ""
    @Published var input = ""
    @Published var reply: Reply?
    /// What Kinetika is doing now, in its own words: the same as next to the pointer. The user's words are not shown here.
    @Published var doing: String?
    @Published var toast: Pill?
    /// The title of the whole job: once it is known, it is shown under the bubble.
    @Published var title = ""
    /// Just turned on: the bubble is still grey and is flying to its place.
    @Published var waking = false
    /// Turned off, but a small bar stays for a moment, from which it can be called back.
    @Published var resting = false
    /// While the mouse is on the bar, it does not disappear.
    var holdingRest = false
    private var restEnd: Task<Void, Never>?
    /// While the mouse is on the answer, it does not disappear.
    @Published var readingReply = false
    /// The size of Kinetika's text: it stays until asked otherwise.
    @AppStorage("textScale") var textScale = 1.0
    private var lastSize: (at: Date, size: Instant.TextSize)?
    private var lastScroll: (at: Date, pages: Double)?
    private var fade: Task<Void, Never>?
    @Published var hint = ""
    @Published var typing = false
    @Published var focusCount = 0
    /// The arrow has flown out of the bubble and works on the screen.
    @Published var away = false
    @Published var place = PanelPlace()
    @Published var pending: PendingApproval?
    /// A short question that waits for an answer.
    @Published var question: Asked?
    struct Asked: Identifiable { let id = UUID(); var q: Question; var shown = Date() }
    private var replying: CheckedContinuation<String?, Never>?
    private var questionEnd: Task<Void, Never>?
    /// Notes of a long job: they stay even if the job is interrupted.
    private var notes = UserDefaults.standard.data(forKey: "notes").flatMap { try? JSONDecoder().decode(Notes.self, from: $0) } ?? Notes()
    /// The job in the background.
    @Published var hidden: Hidden?
    struct Hidden { var pages = 0; var about: String }
    private var hiddenTask: Task<Void, Never>?
    /// A long job on the screen: touching the mouse or keyboard does not end it, it only waits a moment.
    private var longRun = false
    var userBusy = Date.distantPast
    // State
    @Published var voice: Voice = SpeechEngine.downloaded ? .loading : .missing
    @Published var axTrusted = AXIsProcessTrusted() { didSet { if axTrusted != oldValue { noteTrust() } } }
    /// The permission in the list belongs to an older version of Kinetika.
    var staleTrust: Bool { Trust.isStale(trusted: axTrusted, known: UserDefaults.standard.string(forKey: "trustedVersion"), current: Self.identity) }
    /// How macOS recognises this version when it checks a permission.
    static let identity: String? = {
        var me: SecCode?, still: SecStaticCode?, r: SecRequirement?, text: CFString?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &still) == errSecSuccess, let still,
              SecCodeCopyDesignatedRequirement(still, [], &r) == errSecSuccess, let r, SecRequirementCopyString(r, [], &text) == errSecSuccess else { return nil }
        return text as String?
    }()
    private func noteTrust() {
        let d = UserDefaults.standard
        if AXIsProcessTrusted(), let v = Self.identity {
            if d.string(forKey: "trustedVersion") != v { d.set(v, forKey: "trustedVersion") }
            if reply?.text == Trust.advice || reply?.text == ScreenError.noPermission.localizedDescription { reply = kept; scheduleFade() }
        } else if d.string(forKey: "trustedVersion") == nil, d.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?.isEmpty ?? true { d.set(Trust.new, forKey: "trustedVersion") }
    }
    @Published var claudeIn = false
    @Published var chatgptIn = false
    @Published var checkingLogins = false
    /// A Claude API key has been entered (the key itself is kept only in the keychain and is not shown here).
    @Published var hasClaudeKey = false
    /// Other connected AIs: with an own key, on this Mac or at an own address.
    @Published var addedAIs: Set<ModelChoice> = Set((UserDefaults.standard.stringArray(forKey: "addedAIs") ?? []).compactMap(ModelChoice.init))
    @Published var open: [ModelChoice: OpenPlanner] = [:]
    /// Connected subscriptions through other official apps (Grok, Copilot, Google).
    @Published var agents: [ModelChoice: AgentPlanner] = [:]
    @Published var aiTrouble: [ModelChoice: String] = [:]
    @Published var customAddress = UserDefaults.standard.string(forKey: "customAddress") ?? ""
    /// Who may take over when the chosen AI cannot work. Nobody at first.
    @Published var heirs: Set<ModelChoice> = Set((UserDefaults.standard.stringArray(forKey: "heirs") ?? []).compactMap(ModelChoice.init))
    /// The Google key is also for thinking, not only for listening.
    @AppStorage("geminiThinks") var geminiThinks = false
    @Published var hasKey = false
    @Published var keyNote = ""
    @Published var checks: [CheckResult] = []
    @Published var checking = false
    @Published var hotkeyFailed = false
    @Published var models: [ModelInfo] = UserDefaults.standard.data(forKey: "models").flatMap { try? JSONDecoder().decode([ModelInfo].self, from: $0) } ?? ModelInfo.fallback
    @Published var second: Voice = SpeechEngine.secondDownloaded ? .loading : .missing
    @Published var canSee = AXScreen.canSee
    @Published var usage = UsageStore.shared.read()
    /// Asks only before sending, posting, deleting, buying or paying.
    static let caution = Caution.vital
    // Settings
    /// A: one strong model thinks about everything; B: a fast one, and a strong one for hard jobs.
    @AppStorage("variant") var variant = "A"
    /// Whether Kinetika may raise the thinking effort by itself for harder work.
    @AppStorage("autoEffort") var autoEffort = true
    @AppStorage("leastEffort") private var leastEffort = "low"
    @AppStorage("mostEffort") private var mostEffort = "high"
    /// From how much to how much.
    var effortRange: EffortRange {
        get { EffortRange(leastEffort, mostEffort) }
        set { objectWillChange.send(); leastEffort = newValue.least; mostEffort = newValue.most }
    }
    /// The language of the labels, of listening and of the answers.
    @AppStorage("language") var language = Lang.standard { didSet { if language != Lang.now { applyLanguage() } } }
    var languageChanged: () -> Void = {}
    private func applyLanguage() {
        Lang.now = language
        objectWillChange.send()
        status = ""
        languageChanged()
        let p = planner
        // Some languages do not need the voice models on the Mac, others still have to download or load them.
        let had = voice
        if case .downloading = had {} else if had != .loading { voice = .missing }
        Task {
            if voice == .missing, SpeechEngine.downloaded { await loadVoice() }
            // Hearing learns the language only when it starts to listen, so listening is restarted.
            if listening != nil { stopMic(); if on, useVoice { startMic() } }
            if on { await p.warmUp(system: PlannerWire.system(Self.caution)) }
        }
    }
    @AppStorage("pickOne") var pickOne = ModelPick.standard(oldChoice("strong"), .strong)
    @AppStorage("pickFast") var pickFast = ModelPick.standard(oldChoice("fast"), .fast)
    @AppStorage("pickStrong") var pickStrong = ModelPick.standard(oldChoice("strong"), .strong)
    @AppStorage("facts") var facts = ""
    /// The first version only let you choose between Claude and ChatGPT: that choice is kept.
    private static func oldChoice(_ key: String) -> ModelChoice { UserDefaults.standard.string(forKey: key).flatMap(ModelChoice.init) ?? .claude }
    /// The user's choices: the address is typed visibly, and an app that is not in the Dock opens at once.
    @AppStorage("typeAddress") var typeAddress = true
    @AppStorage("searchApps") var searchApps = false
    private var showing: Showing { Showing(typeAddress: typeAddress, searchApps: searchApps) }
    @AppStorage("nameOnly") var nameOnly = false
    /// Whether to remember what was on the screen during the last 10 minutes. Off until the user switches it on.
    @AppStorage("screenMemory") var screenMemory = false { didSet { rememberScreen() } }
    /// The model that does simple requests now.
    var fastPick: ModelPick { variant == "B" ? pickFast : pickOne }
    /// Several foreseen steps at once. When off, the model is asked after every step, as before.
    @AppStorage("stepsAhead") var stepsAhead = true { didSet { let p = planner; if on { Task { await p.warmUp(system: PlannerWire.system(Self.caution)) } } } }
    func rememberScreen() { let go = on && screenMemory, catalog = catalog; Task { if go { await ScreenMemory.shared.start(catalog) } else { await ScreenMemory.shared.stop() } } }
    @AppStorage("useVoice") var useVoice = true
    @AppStorage("hotkey") var hotkey = Hotkey.optionShiftSpace

    /// The panel gives up the keyboard so that typed text goes to the app being controlled.
    var releaseKeyboard: () -> Void = {}
    var blobMoved: () -> Void = {}
    var stepAside: (CGPoint) async -> Void = { _ in }
    /// Where the bubble is: the pointer flies out of it and returns to it.
    var blobCenter: () -> CGPoint? = { nil }
    var showPanel: (Bool) -> Void = { _ in }
    var openSettings: () -> Void = {}

    let catalog = AppCatalog()
    private let speech = SpeechEngine()
    private let mic = Microphone()
    let pointer = Pointer()
    let ink = Ink()
    var pointerTip: CGPoint? { pointer.isOut ? pointer.tip : nil }
    private var toastEnd: Task<Void, Never>?
    private var claude = ClaudePlanner()
    /// Working through Claude Code or Codex that the user installed. Off at first: it is their subscription and their decision.
    @AppStorage("useClaudeCode") var useClaudeCode = false { didSet { if useClaudeCode != oldValue { Task { await refreshLogins() } } } }
    @AppStorage("useCodex") var useCodex = false { didSet { if useCodex != oldValue { Task { await refreshLogins() } } } }
    private let codex = CodexPlanner()
    private var decider: GeminiDecider?
    /// More accurate hearing through Google; without it or without the internet this Mac listens.
    private var ears: GeminiEars?
    private var earsRest = Date.distantPast
    @AppStorage("googleVoice") var googleVoice = true
    @AppStorage("decision2") var useDecider = false
    /// A free Gemini in reserve when the others reach their limit. Off at first: Google may use the text it receives for its own purposes.
    @AppStorage("geminiSpare") var useSpare = false
    private var spare: GeminiPlanner?
    let bench = Bench()
    private var tookOver = ""
    let snaps = SnapFx()
    private var task: Task<Void, Never>?
    private var listening: Task<Void, Never>?
    var runID = UUID()
    private var answer: CheckedContinuation<Bool, Never>?
    private var countdown: Task<Void, Never>?
    /// What was said while working: handed to the current job or done after it.
    var waiting: [(text: String, alt: String?, note: String)] = []
    /// Today's requests: only in memory, never written to disk.
    @Published private(set) var past: [Past] = []
    /// Where the last request took place.
    private var lastPlace = ""
    /// Long-term memory.
    @Published var memory = Memory() { didSet { Instant.mail = Instant.mail(in: memory.lines.components(separatedBy: "\n")); if memory != oldValue { UserDefaults.standard.set(try? JSONEncoder().encode(memory), forKey: "memory") } } }

    /// Remembered jobs: what has worked once is done at once the next time.
    // Rules and video recording: see Duty.swift.
    @Published var rules = UserDefaults.standard.data(forKey: "rules").flatMap { try? JSONDecoder().decode(RuleBook.self, from: $0) } ?? RuleBook() {
        didSet { if rules != oldValue { UserDefaults.standard.set(try? JSONEncoder().encode(rules), forKey: "rules"); watchRules() } }
    }
    @Published var recordTime: String?
    /// Texts that are read continuously because the user asked for it without a rule.
    @Published var following: [FeedPlace] = []
    var unseen: Set<FeedPlace> = [], sensed: [Int: String] = [:], senseTask: Task<Void, Never>?, senseNext = Date.distantPast, senseSince = Date.distantPast
    // "Wait / continue", pointing with the mouse, teaching, the limit and the camera: see Control.swift.
    @Published var paused = false
    @Published var yourTurn = false
    var pausedAt = Date.distantPast, heldTotal = 0.0, brake = Brake(), shelf: Shelf?
    /// What the job has done and what was added to it: needed when it is set aside.
    var steps: [String] = [], extras: [String] = []
    var trail: [(at: Double, p: CGPoint)] = [], trailTask: Task<Void, Never>?, lastSpots: (points: [CGPoint], spots: [Spot])?
    var guiding = false, touched: (at: Date, typed: Bool)?
    @AppStorage("dayLimit") var dayLimit = DayLimit.standard
    /// How many minutes one job may run without stopping.
    @AppStorage("workMinutes") var workMinutes = Patience.standard
    @AppStorage("overDay") var overDay = ""
    let eye = Eye(), cameraPanel = CameraPanel()
    /// What was just shown to the camera: only in memory, up to 10 minutes.
    var album: [(at: Date, photo: Data)] = [], held: (at: Date, photo: Data)?
    var lingering: Task<Void, Never>?, forgetting: Task<Void, Never>?
    /// Whether the user is speaking now.
    var hearing: Bool { speaking || stillTalking }
    let recorder = Recorder()
    var ruleTask: Task<Void, Never>?, ruleWatch = RuleWatch(), due: [(fired: RuleWatch.Fired, at: Date)] = []
    @Published var habits = UserDefaults.standard.data(forKey: "habits").flatMap { try? JSONDecoder().decode(Habits.self, from: $0) } ?? Habits() { didSet { if habits != oldValue { UserDefaults.standard.set(try? JSONEncoder().encode(habits), forKey: "habits") } } }
    private var lastLearned: (request: String, at: Date)?

    init() {
        noteTrust()
        pointer.home = { [weak self] in self?.blobCenter() }
        pointer.out = { [weak self] in self?.away = $0 }
        let catalog = self.catalog
        pointer.room = { area in
            if let r = await Look.room(area) { return r }
            return await AXScreen(catalog: catalog).room(area)
        }
        NotificationCenter.default.addObserver(forName: KinetikaKit.Hand.used, object: nil, queue: .main) { [weak self] n in
            let scrolled = n.object as? String == "scroll"
            // The system monitor does not see our own clicks, so we tell the drawings ourselves.
            MainActor.assumeIsolated { if scrolled { self?.ink.scrolled() } else { self?.ink.clicked() } }
        }
        if let d = UserDefaults.standard.data(forKey: "memory"), let m = try? JSONDecoder().decode(Memory.self, from: d) { memory = m } else {
            // The first time, what was stored in the settings is moved over.
            memory = Memory(text: facts)
        }
        Instant.mail = Instant.mail(in: memory.lines.components(separatedBy: "\n"))
        if UserDefaults.standard.object(forKey: "geminiThinks") == nil, useSpare || [pickOne, pickFast, pickStrong].contains(where: { $0.from == .gemini }) { geminiThinks = true }
        // After an update the Mac may ask whether the key may be read. Until that is answered, everything else works.
        Task {
            // Checks that need no voice do not ask for the key, so that the Mac does not ask for nothing.
            let quietly = ["--check", "--check-window", "--check-text", "--check-picture", "--check-browser", "--check-pointer", "--check-mouse", "--check-board", "--demo", "--pictures", "--shots"].contains { CommandLine.arguments.contains($0) }
            guard !quietly else { return }
            let (g, c) = await Task.detached(operation: { (KeyStore.load(.gemini), KeyStore.load(.claude)) }).value
            if let g, !hasKey { decider = GeminiDecider(key: g); spare = GeminiPlanner(key: g); ears = GeminiEars(key: g); hasKey = true; hearsNow() }
            if let c, !hasClaudeKey { claude = ClaudePlanner(api: ClaudeAPI(key: c)); hasClaudeKey = true; await refreshLogins() }
            if hasKey { await refreshGemini() }
            await wakeOpen()
        }
        UsageStore.shared.changed = { Task { @MainActor in self.refreshUsage() } }
        Task { await refreshLogins() }
        // Prepared even when listening is off: there is no wait when the microphone is turned on.
        if SpeechEngine.downloaded { Task { await loadVoice() } }
        Bar.refresh()
    }

    var readyToWork: Bool { axTrusted }

    // MARK: The bubble

    var mood: BlobLayerView.Mood { pending != nil || question != nil ? .asking : paused || yourTurn ? (speaking ? .speaking : micOn ? .listening : .idle) : busy || writing ? .thinking : speaking ? .speaking : micOn ? .listening : .idle }

    var pill: Pill? {
        if pending != nil || question != nil || eye.isWaiting { return nil }
        if paused { return Pill(text: Self.pausedWords, stops: true, plays: true) }
        if yourTurn, toast == nil { return Pill(text: L("Your turn"), icon: "hand.tap.fill", stops: true, plays: false) }
        if let t = toast { return Pill(text: t.text, icon: t.icon, stops: busy) }
        if busy, !title.isEmpty, doing != Self.yield { return Pill(text: title, stops: true) }
        if let d = doing, busy || writing { return Pill(text: d, stops: true) }
        if busy || writing { return nil }
        if let h = hidden, status.isEmpty { return Pill(text: h.pages > 0 ? L("Searching in the background · \(h.pages)") : L("Searching in the background"), stops: true) }
        if let r = recordTime { return Pill(text: r, icon: "record.circle.fill", stops: true) }
        return status.isEmpty ? nil : Pill(text: status)
    }

    private static var yield: String { L("Waiting until you finish") }

    func toast(_ text: String, icon: String? = nil, for s: Double = 2.4) {
        toastEnd?.cancel()
        toast = Pill(text: text, icon: icon)
        toastEnd = Task { try? await Task.sleep(for: .seconds(s)); if !Task.isCancelled { toast = nil } }
    }

    /// `keep`: an answer. It stays also when another job starts, until there was time to read it, the user says "that's all", a new answer takes its place, or the window it was written for changes.
    /// Errors and short messages go away by themselves, and the earlier answer comes back after them.
    func say(_ text: String, bad: Bool = false, keep: Bool = false) {
        guard !text.isEmpty else { return }
        readingReply = false
        let r = Reply(text: text, bad: bad, keep: keep, turn: now.turn)
        if keep || pinNext, !bad {
            last = (r, Date())
            if pinNext { pinNext = false; pin(r); return }
            kept = r; watchText(r)
        }
        reply = r
        scheduleFade()
        if Waymark.isAboutSettings(text) { showWhereSettingsAre() }
    }

    /// The answer that is still valid, even if an error is shown over it for a while.
    private(set) var kept: Reply?
    private var texted: Task<Void, Never>?
    /// Texts the user asked to keep: they stay in every window until the user says it is enough. New answers appear beside them.
    @Published private(set) var pinned: [Reply] = []
    /// The last answer, even if it has already gone.
    private var last: (reply: Reply, at: Date)?
    private var pinNext = false
    private func pin(_ r: Reply) {
        if !pinned.contains(where: { $0.id == r.id }) { pinned.append(r) }
        if kept?.id == r.id || reply?.id == r.id { dropText() }
        toast(L("It stays until you say “that's enough”"), icon: "pin.fill", for: 3)
    }
    func unpin(_ id: UUID? = nil) { pinned.removeAll { id == nil || $0.id == id } }

    /// Removes only the text, the drawings stay.
    func dropText() { kept = nil; reply = nil; texted?.cancel() }

    /// Compares twice a second whether the same window and page are still in front. Nothing is sent to the model.
    private func watchText(_ r: Reply) {
        texted?.cancel()
        texted = Task {
            // At the end of a job the page may still be loading and windows returning to their places: what settles is remembered.
            let settled = Date().addingTimeInterval(1.5)
            var home: Home?, away = 0
            while !Task.isCancelled, kept?.id == r.id {
                if let n = await Home.now() {
                    guard !Task.isCancelled, kept?.id == r.id else { return }
                    if guiding || Date() < settled || home == nil { home = n; away = 0 }
                    else if home!.left(for: n) { away += 1; if away >= 2 { kept = nil; if reply?.id == r.id { reply = nil }; return } } else { away = 0 }
                }
                try? await Task.sleep(for: .milliseconds(away > 0 ? 200 : 500))
            }
        }
    }

    /// A request about the text itself. Returns the reason if it did not work.
    func change(_ t: OwnText) -> String? {
        ownTouched = true
        switch t {
        case .size(let s): resize(s)
        case .scale(let k):
            let was = textScale
            textScale = min(2.2, max(0.7, k))
            lastSize = (Date(), k == 1 ? .normal : textScale < was ? .smaller : .bigger)
        case .move(let to):
            guard reply != nil || !pinned.isEmpty else { return "None of your own text is on the screen now." }
            moveText(to)
        case .hide: if kept == nil, reply == nil { unpin() } else { dropText() }
        case .release:
            guard !pinned.isEmpty else { return "No text of yours is being kept." }
            unpin()
        case .keep(let next):
            let recent = kept ?? last.flatMap { Date().timeIntervalSince($0.at) < 900 ? $0.reply : nil }
            if !next, let r = recent, pinned.contains(where: { $0.id == r.id }) { return nil }
            guard pinned.count < 4 else { return "Four texts are kept already. Release them first." }
            if next { ownTouched = false; pinNext = true; return nil }
            guard let r = recent else { return "There is no text of yours to keep." }
            pin(r)
        case .back:
            guard let l = last, Date().timeIntervalSince(l.at) < 900 else { return "There is no recent text. Say it again in say." }
            if pinned.contains(where: { $0.id == l.reply.id }) { return "That text is still on the screen." }
            say(l.reply.text, keep: true)
        }
        return nil
    }
    /// This job changed the text itself: a new sentence does not take its place.
    private var ownTouched = false
    var moveText: (OwnText.Side) -> Void = { _ in }

    /// The middle of Kinetika's icon at the top of the screen; nil: it cannot be seen now.
    var iconPlace: () -> CGPoint? = { nil }
    private var waymark: Task<Void, Never>?

    /// The pointer flies to the icon at the top: the settings open from there.
    private func showWhereSettingsAre() {
        waymark?.cancel()
        waymark = Task {
            // The bubble first appears, and an ending job says its "failed".
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled, on, !busy, let p = iconPlace() else { return }
            await pointer.guide(L("Click here, then \(L("Settings…"))"), to: p)
        }
    }

    /// The list in System Settings opens later, when the user agrees to it, so it is waited for.
    /// Without the permission its buttons cannot be seen, only where the window is: the pointer shows the list, not the row.
    private func showInSystemSettings() {
        waymark?.cancel()
        let text = staleTrust ? L("Select Kinetika in this list, then press −") : L("Find Kinetika in this list")
        waymark = Task {
            for _ in 0..<60 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, !busy, !AXIsProcessTrusted() else { return }
                guard let w = Self.systemSettings() else { continue }
                try? await Task.sleep(for: .seconds(0.8))
                guard !Task.isCancelled, !busy else { return }
                let r = Self.systemSettings() ?? w
                await pointer.guide(text, to: CGPoint(x: r.minX + min(r.width * 0.62, 460), y: r.midY), for: 10)
                return
            }
        }
    }

    /// The window of System Settings when it is in front, in Cocoa coordinates.
    private static func systemSettings() -> CGRect? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.apple.systempreferences",
              let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in all where w[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier && w[kCGWindowLayer as String] as? Int == 0 {
            guard let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.width > 400, r.height > 300 else { continue }
            let top = Pointer.flip(CGPoint(x: r.minX, y: r.maxY))
            return CGRect(origin: top, size: r.size)
        }
        return nil
    }

    /// The text goes away by itself when there was time to read it: the time is counted by its words.
    /// It is not counted while the mouse is on the text, while a question covers it, and while teaching step by step.
    private func scheduleFade() {
        fade?.cancel()
        // How to give the permission stays until it is given.
        guard let r = reply, r.text != Trust.advice, r.text != ScreenError.noPermission.localizedDescription else { return }
        fade = Task {
            // A second for the text to find its place and be written.
            var left = OwnText.seconds(r.text) + 1, last = Date()
            while left > 0 {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled || reply?.id != r.id { return }
                let t = Date()
                if !readingReply, !guiding, question == nil, pending == nil { left -= t.timeIntervalSince(last) }
                last = t
            }
            if kept?.id == r.id { dropText() } else { reply = kept; if kept != nil { scheduleFade() } }
        }
    }

    /// Removes the answer and the drawings.
    func tidy(all: Bool = true) { dropText(); ink.clear(); if all { unpin() } }

    func resize(_ s: Instant.TextSize) {
        lastSize = (Date(), s)
        switch s {
        case .bigger: textScale = min(2.2, textScale * 1.18)
        case .smaller: textScale = max(0.7, textScale / 1.18)
        case .normal: textScale = 1
        }
        if reply == nil { toast(s == .normal ? L("Normal text") : s == .bigger ? L("Bigger text") : L("Smaller text")) } else { scheduleFade() }
    }

    func toggleTyping() { if typing { typing = false; releaseKeyboard() } else { startTyping() } }
    func startTyping() { typing = true; focusCount += 1; takeKeyboard() }
    var takeKeyboard: () -> Void = {}

    // MARK: Turning on and off

    func toggle() { on ? turnOff() : turnOn() }

    func turnOn(typing write: Bool = false) {
        axTrusted = AXIsProcessTrusted()
        toast = nil
        dropText()
        title = ""
        restEnd?.cancel()
        resting = false
        showPanel(true)
        on = true
        watchRules()
        rememberScreen()
        if !axTrusted { say(staleTrust ? Trust.advice : ScreenError.noPermission.localizedDescription, bad: true, keep: true) }
        // Without a voice the bubble needs a field to type in.
        if useVoice, voice != .missing { startMic(); if write { startTyping() } } else { startTyping() }
        let p = planner
        Task { await p.warmUp(system: PlannerWire.system(Self.caution)) }
    }

    var planner: RoutedPlanner {
        let one = variant != "B"
        var r = RoutedPlanner(claude: claudeIn ? claude : nil, codex: chatgptIn ? codex : nil, fast: one ? pickOne : pickFast, strong: one ? pickOne : pickStrong, range: autoEffort ? effortRange : nil, models: models)
        r.gemini = geminiThinks ? spare : nil
        r.spare = geminiThinks && useSpare ? spare : nil
        r.open = open
        r.agents = agents
        r.heirs = heirs
        r.foresees = stepsAhead
        r.bench = bench
r.took = { who, why in Task { @MainActor in if self.tookOver != who { self.tookOver = who; self.toast(L("\(why). \(who) takes over"), for: 4) } } }
        return r
    }

    func turnOff() {
        stop(nil)
        closeCamera(); album = []
        if recorder.active { stopRecording() }
        due = []
        waiting = []
        stopMic()
        endWriting()
        on = false
        rememberScreen()
        input = ""
        typing = false
        tidy()
        pointer.dismiss()
        rest()
        showPanel(false)
        let others = Array(agents.values)
        Task { await claude.shutdown(); await codex.shutdown(); for a in others { await a.shutdown() } }
    }

    /// The bubble melts into a bar; if nobody touches it, it soon disappears.
    private func rest() {
        restEnd?.cancel()
        holdingRest = false
        resting = true
        restEnd = Task {
            var left = 5.0
            while left > 0 {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
                if holdingRest { left = 2 } else { left -= 0.25 }
            }
            resting = false
            showPanel(false)
        }
    }

    // MARK: Voice

    func loadVoice() async {
        let start = Date()
        switch voice { case .downloading, .ready: return; default: break }
        voice = SpeechEngine.downloaded ? .loading : .downloading(0)
        do {
            try await speech.load { p in Task { @MainActor in if case .downloading = self.voice { self.voice = .downloading(p) } } }
            voice = .ready
            let first = Date().timeIntervalSince(start)
            defer { UserDefaults.standard.set(String(format: "first %.1f s, both %.1f s, ", first, Date().timeIntervalSince(start)) + "\(second) " + Date().formatted(.iso8601), forKey: "lastVoiceLoad") }
            if on, useVoice { startMic() }
            if SpeechEngine.secondDownloaded { await loadSecond() }
        } catch { voice = .failed(error.localizedDescription) }
    }

    func loadSecond() async {
        guard Lang.now.onMac else { return }
        switch second { case .downloading, .ready: return; default: break }
        second = SpeechEngine.secondDownloaded ? .loading : .downloading(0)
        do {
            try await speech.loadSecond { p in Task { @MainActor in if case .downloading = self.second { self.second = .downloading(p) } } }
            second = .ready
        } catch { second = .failed(error.localizedDescription) }
    }

    /// The Mac does not understand the chosen language and Google is not turned on: there is nobody to listen.
    var deaf: Bool { !Lang.now.onMac && !(hasKey && googleVoice) }

    /// The key appeared while already on: a language that only Google understands can now be heard.
    private func hearsNow() { if on, useVoice, !Lang.now.onMac { startMic() } }

    private func startMic() {
        guard listening == nil else { return }
        if deaf { say(L("Only Google understands this language. Add a Google key in Settings and turn on the more accurate voice. For now you can type.")); return }
        switch voice {
        case .ready: break
        case .missing: say(L("The voice isn't ready yet: download it in Settings. For now you can type.")); return
        case .failed(let m): say(L("The voice doesn't work: \(m)"), bad: true); return
        default: status = L("Getting the voice ready"); return
        }
        if !busy { status = L("Connecting…") }
        listening = Task {
            guard await Microphone.allowed() else {
                say(L("I need permission to use the microphone: System Settings → Privacy & Security → Microphone."), bad: true); listening = nil; return
            }
            guard !Task.isCancelled else { return }
            do {
                let audio = try mic.start()
                micOn = true
                Chime.listen()
                if !busy { status = ""; toast(L("Listening"), for: 2) }
                let live = openLive()
                try await speech.listen(audio, speaking: { s in Task { @MainActor in self.speaking = s; self.spoke = Date(); if s { self.warmEars() } } },
                                        sound: live.map { l in { l.push($0) } }, partly: { h, quiet in await self.partly(h, quiet) }, heard: { h in await self.heard(h) })
            } catch { if !Task.isCancelled { say(L("Microphone: \(error.localizedDescription)"), bad: true) } }
            if !Task.isCancelled, on { say(L("No sound is coming from the microphone. Check which one is chosen in the Mac's Sound settings, then press the bubble and the microphone button."), bad: true) }
            // If a newer task has already taken over listening, its state is left alone.
            if !Task.isCancelled { micOn = false; speaking = false; listening = nil; if !busy { status = "" } }
        }
    }

    private func stopMic() {
        listening?.cancel()
        listening = nil
        mic.stop()
        micOn = false
        speaking = false
        closeLive()
    }

    func toggleMic() {
        useVoice.toggle()
        guard useVoice else { stopMic(); return }
        if voice == .missing { openSettings() } else if on { startMic() }
    }

    // MARK: Listening while the user is still speaking

    /// The sentence being spoken now.
    private struct Saying {
        var turn: Int
        /// Parts that were already begun or handed to the working part although the sentence is not finished.
        var begun: [String] = []
        /// The newest text heard live.
        var hearing = ""
        /// How many quarters of a second it has been quiet.
        var quiet = 0
        /// If live listening fails, Google is asked at the very start of the pause.
        var guess: (count: Int, task: Task<String, any Error>)?
        var guesses = 0
        /// How many parts were heard when it was asked the last time.
        var askedParts = 0
        /// The sentence is already understood (for example "stop") or finished.
        var spent = false
        /// Dictated text is typed at once.
        var writer: LiveWriter?
        var base = ""
        var noField = false
        /// What this Mac heard, and how many times it was already guessed in advance.
        var mac = "", heads = 0
    }
    private var now = Saying(turn: 0)
    /// The last sentence that was heard to the end.
    private var closed = 0
    /// The sentence whose first words started the job, and the sentence whose words the current job takes.
    private var openTurn = 0, runTurn = 0
    private var liveEars: LiveEars?
    /// How many sentences in a row could not be heard live.
    private var liveMissed = 0
    private var liveWorks: Bool { liveEars != nil && liveMissed < 2 }

    private func follow(_ turn: Int) -> Bool {
        if turn > now.turn { now = Saying(turn: turn) }
        return turn == now.turn && turn > closed && !now.spent
    }

    private func openLive(log: (@Sendable (String) -> Void)? = nil) -> LiveEars? {
        closeLive()
        guard googleVoice, let e = ears else { return nil }
        let words = Self.vocabulary + catalog.names.prefix(400)
        let l = e.live(words: words, log: log) { id, text, final in Task { @MainActor in self.live(id, text, final) } }
        liveEars = l
        liveMissed = 0
        Task { await l.start() }
        return l
    }
    private func closeLive() { if let l = liveEars { Task { await l.close() } }; liveEars = nil }

    /// Words arrive while the user is speaking: whatever is already clear is done at once.
    private func live(_ turn: Int, _ text: String, _ final: Bool) {
        guard on, micOn || probe != nil, !final, follow(turn), pending == nil, question == nil else { return }
        if busy, !paused, Pause.wants(text) { pause(); return }
        if busy, Instant.soundsLikeStop(text) { now.spent = true; stop(L("Stopped")); return }
        guard case .yes(let t) = Addressing.judge(text, nameOnly: nameOnly) else { return }
        now.hearing = t
        act(t)
        lookAhead()
    }

    // MARK: Thinking in advance

    private var head: HeadStart?
    /// How many guesses in a row were of no use, and until when nothing is guessed because of that.
    private var headMisses = 0, headRest = Date.distantPast

    private func dropHead() { if let h = head { head = nil; Task { await h.drop() } } }

    /// There was a pause, but it is not clear yet whether the sentence is finished: the model is asked already, and nothing is done.
    private func lookAhead() {
        guard now.quiet > 0 else { return }
        // Google sends the last words only when the sentence has ended, so the end is taken from what this Mac already hears.
        guard let whole = Flow.joined(live: now.hearing, mac: now.mac) else { return }
        let t = Flow.trimmed(whole)
        if let h = head { if h.covers(t) { return }; dropHead() }
        guard now.heads < 2, on, micOn || probe != nil, !busy, !paused, pending == nil, question == nil, !yourTurn, now.begun.isEmpty, now.writer == nil else { return }
        guard Text.size(t) >= 2, !Flow.hangs(t), !Flow.isLater(t), !isClear(t), habits.find(t) == nil else { return }
        guard liveWorks, Date() > headRest, album.isEmpty, !eye.isOpen, !recorder.active, Dictation.text(t) == nil, !Background.wanted(t) else { return }
        if let p = Flow.parts(t, opens: { Self.opens($0, catalog) }).first, Self.opens(p, catalog) { return }
        if let probe { now.heads += 1; probe("guesses: \(t)"); return }
        let planner = self.planner
        guard planner.usable, planner.guesses,
              !DayLimit.asks(UsageStore.shared.read().todayTotal, limit: dayLimit, allowed: overDay, today: UsageBook.dayKey(Date())) else { return }
        now.heads += 1
        // The window is only read here: the pointer, the drawings and the questions are not connected to this one.
        var e = Engine(screen: AXScreen(catalog: catalog), decider: nil, planner: nil, apps: catalog.names, browsers: catalog.browsers, now: Self.clock, approve: { _ in false }, report: { _ in })
        e.caution = Self.caution
        e.browser = catalog.browser
        e.numbers = numbers
        e.longest = Patience.seconds(workMinutes)
        e.facts = plainFacts
        e.earlier = Past.lines(past.filter { $0.isFresh(Date()) }, now: Date()) + shelfHint + memoryHint
        e.notes = notes
        e.mouse = { @MainActor in await self.mouseNow() }
        e.drawn = { @MainActor in self.ink.drawn }
        e.ownText = { @MainActor in OwnText.line(self.kept?.text ?? "", scale: self.textScale, kept: self.pinned.map(\.text)) }
        e.feeds = { s in FeedBook.shared.brief(front: s.appName, url: s.url) }
        head = HeadStart(e, request: t, planner: planner, more: Self.deskFacts) { hit, _ in
            Task { @MainActor in
                self.headMisses = hit ? 0 : self.headMisses + 1
                // Speech with many pauses: for a while no tokens are spent in vain.
                if self.headMisses >= 3 { self.headMisses = 0; self.headRest = Date().addingTimeInterval(600) }
            }
        }
    }
    private static let clock: @Sendable () -> String = { Date().formatted(.dateTime.weekday(.wide).year().month().day().hour().minute()) }
    private var plainFacts: String { [memory.lines, rules.lines, catalog.facts()].filter { !$0.isEmpty }.joined(separator: "\n") }
    private var shelfHint: [String] { if let s = shelf, s.isFresh() { [s.hint] } else { [] } }
    private var memoryHint: [String] { screenMemory ? ["The screen memory is on: seen can look back up to 10 minutes."] : [] }
    /// What was just looked for in a video, so that "not this one, the other" is clear.
    private static let deskFacts: @Sendable () async -> [String] = { [await MomentDesk.shared.note()].filter { !$0.isEmpty } }

    private func act(_ t: String) {
        let paused = now.quiet >= 2
        if dictate(t, paused: paused) { return }
        begin(t, sure: true, paused: paused)
    }

    // MARK: Dictation

    @Published private var writing = false
    /// What was just dictated: it can be continued after a short pause.
    private var dictated: (writer: LiveWriter, text: String, at: Date)?
    private var order = 0

    /// true: this is dictated text and it is already being typed into the selected field.
    private func dictate(_ t: String, paused: Bool) -> Bool {
        guard !busy, !typing, !now.noField else { return false }
        let old = dictated.flatMap { Date().timeIntervalSince($0.at) < 7 && now.begun.isEmpty && Dictation.goesOn(t, apps: catalog.names) ? $0 : nil }
        guard let raw = Dictation.text(t) ?? (old == nil ? nil : t) else {
            // It turned out to be a request and not text: what was typed is erased.
            if let w = now.writer { let base = now.base; now.writer = nil; now.noField = true; order += 1; let n = order; Task { _ = await w.finish(base, n); self.endWriting() } }
            return false
        }
        let part = Dictation.live(raw, paused: paused)
        if now.writer == nil {
            guard Flow.words(part).count >= (paused || t.contains(":") ? 1 : 2) else { return true }
            if probe != nil { probe?("types: \(part)"); return true }
            guard let w = old?.writer ?? LiveWriter() else { now.noField = true; return false }
            now.writer = w
            now.base = old?.text ?? ""
            writing = true
            pointer.begin()
            Task { await self.point(Cue(text: L("Typing"), at: w.place, writes: true)) }
        }
        let want = now.base.isEmpty ? part : now.base + " " + part, w = now.writer
        order += 1
        let n = order
        Task { await w?.update(want, n) }
        return true
    }

    /// The sentence is finished: the text is compared and corrected if needed.
    private func finishDictation(_ t: String, _ s: Saying) async {
        guard let w = s.writer else { return }
        let (body, tail) = Dictation.split(Dictation.text(t) ?? t)
        let whole = s.base.isEmpty ? body : s.base + " " + body
        order += 1
        let ok = await w.finish(whole, order)
        if ok { dictated = (w, whole, Date()) }
        if now.writer == nil || now.turn == s.turn { endWriting() }
        remember("type: " + Text.clip(body, 200), ok ? "typed into the focused field" : "interrupted while typing")
        if ok, let tail { submit(tail) }
    }

    private func endWriting() {
        guard writing else { return }
        writing = false
        if !busy { doing = nil; pointer.finish(ok: true) }
    }

    private var warmed = Date.distantPast
    /// For checks: instead of acting, it only notes what would be begun and when.
    var probe: ((String) -> Void)?

    private var googleEars: GeminiEars? { googleVoice && Date() > earsRest ? ears : nil }

    private func warmEars() {
        guard let e = googleEars, Date().timeIntervalSince(warmed) > 45 else { return }
        warmed = Date()
        Task { await e.warm() }
    }

    /// How many times Google was asked today: 300 are free, so after 200 it is no longer asked in advance.
    private var askedToday: Int {
        get { let d = UserDefaults.standard; return d.string(forKey: "earsDay") == Self.day ? d.integer(forKey: "earsCount") : 0 }
        set { let d = UserDefaults.standard; d.set(Self.day, forKey: "earsDay"); d.set(newValue, forKey: "earsCount") }
    }
    private static var day: String { Date().formatted(.iso8601.year().month().day()) }

    private func ask(_ e: GeminiEars, _ samples: [Float]) -> Task<String, any Error> {
        askedToday += 1
        warmed = Date()
        let words = Self.vocabulary + catalog.names.prefix(UserDefaults.standard.object(forKey: "earsApps") as? Int ?? 400)
        return Task { try await e.transcribe(samples, words: words) }
    }

    /// What was understood before the end of the speech. `quiet`: how many quarters of a second it has been quiet.
    /// true: the sentence is whole, no longer silence is needed.
    func partly(_ h: Heard, _ quiet: Int) async -> Bool {
        guard on, micOn || probe != nil, follow(h.turn), question == nil else { return false }
        if let p = pending {
            // A plain "no" is heard at once; after "yes" it waits a little more: perhaps it will be "yes, but…".
            switch Consent.plain(h.text, what: p.approval.what) { case .no?: return quiet >= 1; case .yes?: return quiet >= 2; default: return false }
        }
        now.quiet = quiet
        if case .yes(let t) = Addressing.judge(h.text, nameOnly: nameOnly) { now.mac = t }
        if busy, !paused, quiet > 0, Pause.wants(h.text) { pause(); return false }
        if busy, quiet > 0, Instant.soundsLikeStop(h.text) { now.spent = true; stop(L("Stopped")); return false }
        // There was a pause: what was already heard live has been said to the end.
        if quiet >= 2, !now.hearing.isEmpty { lookAhead(); act(now.hearing) }
        guard case .yes(let t) = Addressing.judge(h.text, nameOnly: nameOnly), now.writer == nil else { return false }
        // This Mac begins only a clear opening at once: it misunderstands other things too often.
        begin(t, sure: false, paused: quiet > 0)
        lookAhead()
        let ended = quiet > 0 && isWhole(t)
        let parts = Flow.parts(t) { Self.opens($0, catalog) }.count
        // With long speech the work is going on anyway, so Google is asked only about finished sentences: the limit is small.
        guard !liveWorks, let e = googleEars, now.guesses < 4, askedToday < 200, !(busy && added >= 3), !isClear(t) else { return ended }
        // Google is asked in a pause, when a new part is heard, and the first time as soon as a few words are said.
        guard quiet == 1 || (quiet == 0 && (parts > max(now.askedParts, now.begun.count + 1) || (now.guesses == 0 && now.begun.isEmpty && Text.words(t).count >= 4))) else { return ended }
        now.guesses += 1
        now.askedParts = max(now.askedParts, parts)
        let task = ask(e, h.samples), turn = h.turn
        now.guess = (h.samples.count, task)
        Task {
            guard let better = try? await task.value, on, follow(turn), pending == nil, question == nil, case .yes(let t) = Addressing.judge(better, nameOnly: nameOnly) else { return }
            now.hearing = t
            begin(t, sure: true, paused: quiet > 0)
        }
        return ended
    }

    /// Whether the sentence is whole although it has been quiet only briefly. The text heard live must not show that the thought goes on.
    private func isWhole(_ t: String) -> Bool {
        // The working part already takes the words of this sentence: its end need not be hurried.
        guard !(busy && runTurn == now.turn), !longerName(t), !longerName(now.hearing) else { return false }
        return Flow.ends(t, live: now.hearing, quiet: now.quiet, clear: isClear)
    }

    /// Begins what has already been said.
    private func begin(_ t: String, sure: Bool, paused: Bool) {
        // The working part takes the newest words of this sentence by itself, before every step.
        if busy, runTurn == now.turn { return }
        // A rule ("when…, do…") needs the whole sentence.
        if now.begun.isEmpty, Flow.isLater(t) || Guide.wanted(t) { return }
        // "Put this file here" while the mouse moves: wait until all the places have been shown.
        if now.begun.isEmpty, mouseMoved, Pointing.wanted(t), Text.words(t).count < 25 { return }
        guard let rest = Flow.rest(t, after: now.begun) else { return }
        // This has been done before: once the whole sentence is heard, it is repeated at once without thinking.
        if now.begun.isEmpty, habits.find(Flow.trimmed(rest)) != nil, !paused { return }
        let parts = Flow.parts(rest) { Self.opens($0, catalog) }
        for (i, p) in parts.enumerated() {
            let opens = Self.opens(p, catalog), last = i == parts.count - 1
            // "Open Claude and…": opened without waiting for what comes next.
            if last || !opens, let o = Flow.openNow(p, opens: { Self.opens($0, catalog) }, longer: longerName), Flow.canBegin(o) {
                now.begun.append(o)
                submit(o, more: true)
                begin(t, sure: sure, paused: paused)
                return
            }
            guard Flow.canBegin(p), sure || opens else { return }
            if last, !opens || !paused {
                // The whole of this sentence is already being thought about: the end is a quarter of a second away.
                if paused, now.begun.isEmpty, head != nil { return }
                // The last part may still go on: begin with what is already clear in it.
                guard sure, !busy, let o = Flow.opening(p, paused: paused), !Self.opens(o, catalog) || paused, !habits.starts(with: o) else { return }
                now.begun.append(o)
                openTurn = now.turn
                submit(o, more: true, early: true)
                return
            }
            now.begun.append(p)
            submit(p, more: true)
        }
    }

    /// Whether there is an app with a longer name, part of which has already been said.
    private func longerName(_ s: String) -> Bool {
        let w = Text.words(s).drop { Instant.polite.contains($0) }.dropFirst().joined(separator: " ")
        return !w.isEmpty && catalog.names.contains { Text.words($0).joined(separator: " ").hasPrefix(w) }
    }

    /// New words of the same sentence for the working part.
    private func fresh(least: Int) -> String? {
        guard runTurn != 0, now.turn == runTurn, !now.spent, !now.hearing.isEmpty, let rest = Flow.rest(now.hearing, after: now.begun) else { return nil }
        return Flow.fresh(rest, paused: now.quiet >= 2, least: least)
    }
    private func takeFresh() -> String? {
        guard let f = fresh(least: 2), let rest = Flow.rest(now.hearing, after: now.begun) else { return nil }
        now.begun = [String(now.hearing.dropLast(rest.count)) + f]
        return f
    }

    /// A quick step is done and the sentence goes on: keep going.
    private func goOn() { if now.turn > closed, !now.spent, !now.hearing.isEmpty { act(now.hearing) } }

    /// Whether the user is still saying the same sentence: then the job is not finished yet.
    private var stillTalking: Bool { (unfinished && (speaking || Date().timeIntervalSince(spoke) < 2.5)) || (busy && added >= 2 && (speaking || Date().timeIntervalSince(spoke) < 4)) }
    private var unfinished: Bool { openTurn != 0 }
    /// When speech was heard the last time.
    private var spoke = Date.distantPast

    /// An app or a page can be opened at once: that spoils nothing.
    private static func opens(_ t: String, _ c: AppCatalog) -> Bool {
        if case .action(let a)? = Instant.parse(t, apps: c.names, isBrowser: false, browser: c.browser) { return a.needsNoScreen }
        return false
    }

    /// The whole sentence is finished: only what has not been begun is left to do.
    private func finish(_ t: String, alt: String? = nil, begun: [String], turn: Int = 0) {
        guard !begun.isEmpty else { submit(t, alt: alt); return }
        // The same job, only now the whole sentence is known.
        if busy, runTurn == turn, turn != 0 {
            guard let rest = Flow.rest(t, after: begun) else { waiting.append((Flow.goesOn + "(the sentence is finished) (the whole sentence was: \(t))", nil, "")); return }
            if !Flow.trimmed(rest).isEmpty { waiting.append((Flow.goesOn + rest + " (the whole sentence, now finished, was: \(t))", nil, "")) }
            return
        }
        guard let rest = Flow.rest(t, after: begun) else { submit(t, alt: alt, did: begun.joined(separator: ", ")); return }
        if !Flow.trimmed(rest).isEmpty, case .yes = Addressing.judge(rest, nameOnly: false) { submit(rest, more: true, whole: busy ? t : nil) }
    }

    /// An answer to the confirmation card. true: the sentence was meant for it.
    private func consent(_ text: String, from said: Date) -> Bool {
        guard let p = pending else { return false }
        // Only what is plain in a word or two; everything else is decided by its meaning (`meant`).
        guard let v = Consent.plain(text, what: p.approval.what) else { return false }
        return settle(v, text, p, from: said)
    }
    /// An answer in one's own words: "well go on then", "rather just make it bigger". A fast model decides what it means.
    private func meant(_ text: String, from said: Date) async -> Bool {
        guard let p = pending, !Text.words(text).isEmpty else { return false }
        if consent(text, from: said) { return true }
        hint = L("Working out what you mean…")
        let v = await Senser.shared.consent(text, what: p.approval.what, why: p.approval.why, details: p.approval.details, job: running, like: planner) ?? Consent.judge(text, what: p.approval.what)
        // The button may have been pressed in the meantime.
        guard pending?.id == p.id else { return true }
        hint = ""
        return settle(v, text, p, from: said)
    }
    private func settle(_ v: Consent, _ text: String, _ p: PendingApproval, from said: Date) -> Bool {
        var v = v
        // Money needs a clear "yes, buy".
        if v == .yes, Consent.strict(p.approval.what), Consent.judge(text, what: p.approval.what) != .yes { v = .unsure }
        switch v {
        case .no: decide(false)
        case .change:
            waiting.append((text, nil, ""))
            decide(false)
        case .unsure: hint = p.approval.tricky ? L("Confirm this one with the button") : L("Say: “\(Consent.phrase(p.approval.what))”")
        case .yes:
            // On a suspicious page only the button counts. And what was said before the card appeared is not meant for it.
            if p.approval.tricky { hint = L("Confirm this one with the button") } else if said < p.shown { hint = L("Say: “\(Consent.phrase(p.approval.what))”") } else { decide(true) }
        case .other: return false
        }
        return true
    }

    /// The most accurate whole sentence: heard live or asked about separately.
    private func exact(_ h: Heard, _ early: (count: Int, task: Task<String, any Error>)?) async throws -> String? {
        if let l = liveEars, liveMissed < 4 || h.turn % 5 == 0 {
            if let t = await l.result(h.turn, within: 1.3), !(t.isEmpty && h.clear && !h.text.isEmpty) { liveMissed = 0; return t }
            liveMissed += 1
        }
        guard let e = googleEars else { return nil }
        // If only silence was added since the guess, the guess is enough.
        let reuse = early.flatMap { h.samples.count - $0.count <= 2 * Segmenter.chunk ? $0.task : nil }
        return try await (reuse ?? ask(e, h.samples)).value
    }

    func heard(_ h: Heard) async {
        let s = now.turn == h.turn ? now : Saying(turn: h.turn)
        let started = s.begun, done = s.spent
        closed = max(closed, h.turn)
        if now.turn == h.turn { now.spent = true }
        // About half a second of sound before the first word is included.
        let said = Date().addingTimeInterval(0.5 - Double(h.samples.count) / 16_000)
        defer { if openTurn == h.turn { openTurn = 0 }; if !(now.turn > h.turn) { dropHead() } }
        guard on, micOn || probe != nil, !done else { return }
        if s.writer != nil {
            let t = (try? await exact(h, nil)).flatMap { $0 } ?? s.hearing
            await finishDictation(Dictation.text(t) == nil && Dictation.text(s.hearing) != nil ? s.hearing : t, s)
            return
        }
        if consent(h.text, from: said) { return }
        if pending != nil {
            // An important answer: listen as accurately as possible and look at the meaning.
            let better = (try? await exact(h, s.guess)).flatMap { $0 }
            if await meant(better.flatMap { $0.isEmpty ? nil : $0 } ?? h.text, from: said) { return }
            // Not an answer: the card goes on waiting, and other people's talk does not become a job.
            if pending != nil {
                if better == nil, h.text.isEmpty, h.clear, !Lang.now.onMac { toast(L("Google isn't answering, say it again"), for: 4) }
                return
            }
        }
        if let q = question, said >= q.shown {
            if Instant.soundsLikeStop(h.text) { answer(nil); if busy { stop(L("Stopped")) }; return }
            // The answer can be anything, so listen as accurately as possible.
            var t = h.text
            if let better = (try? await exact(h, nil)).flatMap({ $0 }), !better.isEmpty { t = better }
            guard question?.id == q.id, case .yes(let a) = Addressing.judge(t, nameOnly: false) else { return }
            answer(a)
            return
        }
        // While working it is better to stop for nothing than to miss a "stop".
        if busy, Instant.soundsLikeStop(h.text) { stop(L("Stopped")); return }
        var text = h.text, alt: String?
        let clear = isClear(text) && started.isEmpty
        if !clear, liveEars != nil || googleEars != nil {
            do {
                // Google and this Mac already hear the same words: the final text is not waited for.
                var sure: String?
                if case .yes(let t) = Addressing.judge(h.text, nameOnly: nameOnly), Flow.agree(s.hearing, t) { sure = s.hearing }
                if sure == nil { sure = try await exact(h, s.guess) }
                if let better = sure {
                guard on, micOn || probe != nil else { return }
                // There was no speech: only background noise.
                if better.isEmpty { return }
                if consent(better, from: said) { return }
                if busy, Instant.soundsLikeStop(better) { stop(L("Stopped")); return }
                if case .yes(let t) = Addressing.judge(better, nameOnly: nameOnly) {
                    // Just dictated and still going on.
                    if started.isEmpty, now.turn == h.turn, dictate(t, paused: true), now.writer != nil { var x = s; x.writer = now.writer; x.base = now.base; await finishDictation(t, x); now.writer = nil; return }
                    finish(t, begun: started, turn: h.turn)
                }
                return
                }
            } catch let e as DecisionError {
                // The limit is reached or the key does not work: for a while this Mac listens by itself.
                earsRest = Date().addingTimeInterval(e == .badKey ? 3600 : 60)
                keyNote = e.localizedDescription
            } catch { if Task.isCancelled { return }; earsRest = Date().addingTimeInterval(15) }
            guard on else { return }
        }
        if !clear {
            let other = await speech.secondOpinion(h.samples)
            guard on else { return }
            if consent(other, from: said) { return }
            if busy, Instant.soundsLikeStop(other) { stop(L("Stopped")); return }
            if text.isEmpty || (!other.isEmpty && isClear(other)) { (text, alt) = (other, text) } else { alt = other }
            if text.isEmpty {
                if !Lang.now.onMac, h.clear { toast(L("Google isn't answering, say it again"), for: 4) } else if h.clear, !nameOnly { toast(L("I didn't catch that, say it again"), for: 3) }
                return
            }
        }
        if case .yes(let t) = Addressing.judge(text, nameOnly: nameOnly) { finish(t, alt: alt.flatMap { $0.isEmpty || $0 == text ? nil : $0 }, begun: started, turn: h.turn) }
    }

    /// Words that Google should recognise although they are names.
    static var vocabulary: [String] { Lang.now == .en ? names + ["tab", "browser", "screenshot", "underline", "circle", "scroll down", "switch to Spanish"] : names }
    private static let names = ["Kinetika", "VPN", "Safari", "Chrome", "Gmail", "YouTube", "Google", "ChatGPT", "Claude", "Facebook", "Instagram", "Spotify", "Wi-Fi", "Bluetooth"]

    /// A quick command that needs no refining.
    private func isClear(_ t: String) -> Bool {
        switch Instant.parse(t, apps: catalog.names, isBrowser: inBrowser, browser: catalog.browser) { case nil, .clickNamed?: false; default: true }
    }

    private var inBrowser: Bool { Front.working()?.bundleIdentifier.map(catalog.browsers.contains) ?? false }

    // MARK: The task

    func submitInput() {
        let t = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        input = ""
        typing = false
        if question != nil { answer(t); return }
        if pending != nil { Task { if await !meant(t, from: Date()) { submit(t) } }; return }
        submit(t)
    }

    /// `more`: a continuation of what is being done; `did`: which part of this sentence has already been begun.
    func submit(_ said: String, alt: String? = nil, more: Bool = false, did: String? = nil, early: Bool = false, whole: String? = nil, queued: Bool = false, rule: RuleWatch.Fired? = nil, resumed: Shelf? = nil) {
        if let probe { let what: String = if case .action(let a)? = Instant.parse(Flow.trimmed(said), apps: catalog.names, isBrowser: inBrowser, browser: catalog.browser) { " = \(a)" } else { "" }
            probe(said + what + (did.map { " [already begun: \($0)]" } ?? "") + (early ? " …" : "")); return }
        if eye.isOpen { if Camera.shoots(said) { eye.shoot(); return }; if Instant.soundsLikeStop(said) || Pause.wants(said) { closeCamera(); return } }
        // "No, not like that": the way that was just remembered was wrong.
        // If nothing is said, the way is taken as right and repeated.
        if let l = lastLearned, Date().timeIntervalSince(l.at) < (Habit.scolds(said) ? 600 : 25), Habit.scolds(said) || Flow.replaces(said, "") { habits.forget(l.request); lastLearned = nil }
        // The first clear step is done at once, the rest after it in order.
        var text = Flow.trimmed(said), rest: String?
        if text.isEmpty { return }
        if did == nil, alt == nil, rule == nil, resumed == nil, !paused, !Flow.isLater(text), let first = Flow.parts(text, opens: { Self.opens($0, catalog) }).first, first.count < text.count, Self.opens(first, catalog), let r = Flow.rest(text, after: [first]), !Flow.trimmed(r).isEmpty { (text, rest) = (first, r) }
        // "More", "even bigger", "put it back" right after changing the size.
        if let l = lastSize, Date().timeIntervalSince(l.at) < 60, let s = Instant.sizeFollowUp(text, last: l.size) { resize(s); return }
        lastSize = nil
        // "A bit more", "too far", "a little higher" right after scrolling.
        if let l = lastScroll, !busy, Date().timeIntervalSince(l.at) < 45, let p = Amount.followUp(text, last: l.pages) { text = Amount.phrase(p) } else if !busy { lastScroll = nil }
        // While teaching, "done" means "I pressed it".
        if yourTurn, ["done", "i m done", "that s it"].contains(Text.words(said).joined(separator: " ")) { touched = (.distantPast, false); return }
        if busy, Instant.quits(said) { tidy(all: false); stop(L("Stopped")); return }
        switch Instant.parse(text, apps: catalog.names, isBrowser: inBrowser, browser: catalog.browser) {
        case .pause?: pause(); if !busy { releaseKeyboard() }; return
        case .goOn? where paused: goOnWorking(); return
        case .goOn? where yourTurn: touched = (.distantPast, false); return
        case .goOn? where !busy && shelf != nil: if takeFromShelf() { return }
        case .stop?: if busy { stop(L("Stopped")) } else if recorder.active { stopRecording() } else if hidden != nil { stopHidden() } else { tidy() }; return
        case .recordOff?: if recorder.active { stopRecording() } else { toast(L("Not recording now")) }; if !busy { releaseKeyboard() }; return
        // When Kinetika has no text on the screen, "make the text bigger" can mean the page or a document: the model understands that.
        case .text(let s)? where reply != nil || !pinned.isEmpty || Instant.ownsText(text): resize(s); if !busy { releaseKeyboard() }; return
        case .listenOff?: turnOff(); return
        case .language(let l)?:
            language = l
            toast(L("Language: English"), for: 3)
            if !busy { releaseKeyboard() }
            return
        // The pointer steps aside at once, even while working.
        case .aside(let to)?: Task { await pointer.aside(to) }; if !busy { releaseKeyboard() }; return
        case .tidy?: tidy(all: !Instant.onlyThanks(text)); if !busy { releaseKeyboard() }; return
        default: break
        }
        if busy, paused {
            // "Continue, but…", "wait, not that one": a correction for the same job; anything else is a new job, and this one waits.
            if let r = Pause.rest(said) ?? (Flow.replaces(said, running) && !isClear(text) ? said : nil) { waiting.append((r, alt, "")); extras.append(r); title = ""; goOnWorking(); return }
            shelve()
        }
        guard !busy else {
            if guiding, Guide.handsOver(said) { guiding = false }
            // If the user changes their mind, the old job is dropped; everything else joins the queue and is done in order.
            let changed = Flow.replaces(said, ([running] + waiting.map(\.text)).joined(separator: " "))
            // A big job is not dropped because of one sentence: the job itself gets it as a correction.
            if pending == nil, changed, isClear(text), !longRun, added < 2, running.count < 300 { stop(nil); submit(said, alt: alt); return }
            added += 1
            extras.append(said)
            // The old title may no longer fit: the model gives a new one when it starts a new part.
            title = ""
            // With a joining word at the start ("then close it"): it shows that this is a continuation.
            waiting.append((said, alt, (did.map { " (already started: \($0))" } ?? "") + (whole.map { " (the whole sentence was: \($0))" } ?? "")))
            if !more { toast(L("Okay, adding that"), for: 1.6) }
            return
        }
        if reply?.bad == true { reply = kept; scheduleFade() }
        ownTouched = false; pinNext = false
        releaseKeyboard()
        toast = nil
        running = text
        added = 0
        extras = []; steps = resumed?.steps ?? []
        heldTotal = 0; brake = Brake(); paused = false
        guiding = false; touched = nil
        if let rest { waiting.insert((rest, nil, ""), at: 0) }
        runTurn = early ? now.turn : 0
        tookOver = ""
        dictated = nil
        doing = nil
        title = ""
        busy = true
        status = L("Looking at the screen")
        think("")
        pointer.begin()
        let id = UUID()
        runID = id
        lastLearned = nil
        let planner = self.planner
        // If this request is already being thought about, the first answer comes from there.
        let eager = rule == nil && resumed == nil && !early && alt == nil && did == nil ? head.flatMap { $0.covers(text) ? Eager(planner, $0) : nil } : nil
        if eager != nil { head = nil } else { dropHead() }
        var engine = Engine(
            screen: AXScreen(catalog: catalog, showing: showing, beforeKeys: { @MainActor in self.releaseKeyboard() }, point: { @MainActor c in await self.point(c) },
                             draw: { @MainActor d in if self.runID == id { self.ink.add(d) } }, wipe: { @MainActor in self.ink.clear() }, snap: { @MainActor s in self.snaps.show(s) },
                             stepAside: { @MainActor p in await self.stepAside(p) }, aside: { @MainActor a in await self.pointer.aside(a) }), decider: useDecider ? decider : nil, planner: planner.usable ? planner : nil, apps: catalog.names, browsers: catalog.browsers,
            now: Self.clock,
            approve: { a in await self.ask(a, run: id) }, report: { e in await self.show(e, run: id) })
        engine.caution = Self.caution
        engine.longest = Patience.seconds(workMinutes)
        engine.unattended = rule != nil
        engine.manage = { @MainActor a in self.runID == id ? await self.manage(a) : "Stopped." }
        engine.browser = catalog.browser
        engine.earlyStart = early
        engine.raises = autoEffort
        engine.numbers = numbers
        engine.asks = { UsageStore.shared.note($0, $1) }
        engine.oops = { s in let d = UserDefaults.standard; d.set(Array(((d.stringArray(forKey: "badReplies") ?? []) + ["\(Date().formatted(.iso8601)) \(s)"]).suffix(20)), forKey: "badReplies") }
        engine.lighter = planner.canEase
        Bar.refresh()
        memory.prune()
        rules.prune()
        if let eager { engine.planner = eager }
        engine.facts = plainFacts
        past.removeAll { !$0.isFresh(Date()) }
        engine.earlier = Past.lines(past, now: Date())
        if let rule { engine.earlier.append(Self.cause(rule)) }
        if let resumed { engine.earlier.append(resumed.line) } else if rule == nil, !shelfHint.isEmpty { engine.earlier += shelfHint; engine.shelved = true }
        if rule == nil { engine.earlier += memoryHint }
        afterwards = nil
        lastPlace = ""
        engine.moved = { @MainActor p in if self.runID == id { self.lastScroll = (Date(), p) } }
        engine.saw = { @MainActor s in if self.runID == id { self.lastPlace = Past.place(s); Task { await ScreenMemory.shared.see(s) } } }
        engine.recollect = { q in await ScreenMemory.shared.find(q) }
        engine.learn = { @MainActor a in self.runID == id && self.learn(a) }
        if early { engine.earlier.append(Flow.whileSpeaking) }
        engine.speaking = { @MainActor in self.runID == id && early && self.stillTalking }
        engine.recall = { @MainActor r in
            guard self.runID == id, resumed == nil, let h = self.habits.find(r) else { return nil }
            self.lastLearned = (r, Date())
            return h
        }
        engine.learned = { @MainActor r, h in
            guard self.runID == id else { return }
            if let h { self.habits.learn(r, h.steps, place: h.place, asks: h.asks == true); self.lastLearned = (r, Date()) } else { self.habits.forget(r) }
        }
        if let did { engine.earlier.append("You have just started this part of the request, do not repeat it: \(did)") }
        longRun = false
        engine.brake = brake
        engine.waitIfPaused = { @MainActor in await self.waitIfPaused(id) }
        engine.heldFor = { @MainActor in self.heldTotal }
        engine.mouse = { @MainActor in self.runID == id && rule == nil ? await self.mouseNow() : nil }
        engine.spots = { @MainActor in self.runID == id && rule == nil && resumed == nil ? await self.spots() : [] }
        engine.allow = { @MainActor in await self.maySpend(id) }
        engine.follow = { @MainActor in await self.followed(id) }
        engine.photograph = { @MainActor use in self.runID == id ? await self.photograph(id, use) : .none("Stopped.") }
        if rule == nil {
            pruneAlbum()
            if resumed == nil, eye.isOpen { engine.shown = takeHeld() }
            engine.showsThings = !album.isEmpty || eye.isOpen
            if let h = Camera.hint(shown: album.count, ago: album.last.map { Date().timeIntervalSince($0.at) } ?? 0, open: eye.isOpen) { engine.earlier.append(h) }
            let before = past.suffix(4).map(\.request)
            engine.wantsCamera = { s in await Senser.shared.camera(s, before: before, like: planner) }
        }
        engine.notes = notes
        engine.noted = { @MainActor n in if self.runID == id { self.keep(n); self.longRun = true } }
        engine.askUser = { @MainActor q in self.runID == id ? await self.put(q) : nil }
        engine.background = { @MainActor job in self.runID == id && self.startHidden(job) }
        engine.moments = { @MainActor [screen = engine.screen as? AXScreen] j in
            guard self.runID == id, let screen else { return MomentResult(ok: false, "Not available in the background.") }
            return await MomentDesk.shared.run(j, screen: screen, ears: { try await self.fileEars() }, progress: { @MainActor s in if self.runID == id { self.doing = s; self.pointer.say(s, .think) } })
        }
        engine.clear = { @MainActor in
            guard self.runID == id else { return false }
            self.longRun = true
            var waited = false
            while self.runID == id, Date().timeIntervalSince(self.userBusy) < 6, !Task.isCancelled {
                if self.status != Self.yield { self.status = Self.yield; self.doing = self.status }
                waited = true
                try? await Task.sleep(for: .milliseconds(300))
            }
            return waited
        }
        engine.drawn = { @MainActor in self.ink.drawn }
        engine.ownText = { @MainActor in OwnText.line(self.kept?.text ?? "", scale: self.textScale, kept: self.pinned.map(\.text)) }
        engine.feeds = { s in FeedBook.shared.brief(front: s.appName, url: s.url) }
        engine.readback = { q in FeedBook.shared.read(q) }
        engine.inbox = { @MainActor in
            guard self.runID == id else { return [] }
            defer { self.waiting = [] }
            if self.waiting.isEmpty, let f = self.takeFresh() { return [Flow.goesOn + f] }
            return self.waiting.map { w in w.text + w.note + (w.alt.map { " (or: \($0))" } ?? "") }
        }
        engine.interrupted = { @MainActor in self.runID == id && self.waiting.contains { Flow.doubts($0.text, text) } }
        // A clear command is done faster by a new run without the model.
        engine.more = { @MainActor in
            // The sentence is still being spoken: wait for its end so that the job stays one.
            for _ in 0..<300 where self.runID == id && self.waiting.isEmpty && self.stillTalking && self.fresh(least: 4) == nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard self.runID == id else { return false }
            if self.waiting.isEmpty { return self.fresh(least: 2) != nil }
            if self.waiting[0].text.hasPrefix(Flow.goesOn) { return true }
            return self.waiting.first.map { self.longRun || self.added >= 2 || !self.isClear($0.text) } ?? false
        }
        task = Task { [engine] in
            defer { Task { await eager?.finish(); await engine.screen.rest() } }
            var engine = engine
            if rule == nil { engine.facts = ([engine.facts] + (await Self.deskFacts())).filter { !$0.isEmpty }.joined(separator: "\n") }
            let out: Outcome
            do { out = try await engine.run(text, alternative: alt) } catch is CancellationError { return } catch {
                if Task.isCancelled { return }
                if case ModelError.notLoggedIn = error { Task { await self.refreshLogins(); await self.refreshAgents() } }
                out = Outcome(ok: false, message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
            guard runID == id else { return }
            // The next part often happens in what was just opened: wait until it opens.
            if !waiting.isEmpty, case .action(let a)? = Instant.parse(text, apps: catalog.names, isBrowser: false, browser: catalog.browser), a.needsNoScreen {
                await engine.screen.settle(after: a)
                guard runID == id, !Task.isCancelled else { return }
            }
            let wasLong = longRun, taught = guiding
            paused = false; guiding = false
            longRun = false
            busy = false
            status = ""
            ponder?.cancel()
            doing = nil
            title = ""
            pointer.finish(ok: out.ok)
            // It was understood from the context that the job should be dropped or the shelved one resumed.
            if let j = afterwards {
                afterwards = nil
                pointer.hide()
                remember(text, j == .drop ? "the user no longer wants it" : "went back to the job that was set aside")
                if case .resume(let more) = j, takeFromShelf(adding: more) { return }
                if waiting.isEmpty { if j == .drop { toast(L("Okay, dropped"), for: 2.4) } } else { let w = waiting.removeFirst(); submit(w.text, alt: w.alt, more: true, queued: true) }
                return
            }
            if wasLong { Chime.done() }
            if ownTouched, out.ok, out.message.count < 80 {} else if !out.quiet { say(out.message, bad: !out.ok, keep: out.keep) } else if !out.message.isEmpty, !out.ok {
                // Jobs that worked are not commented on: the result can be seen anyway.
                toast(out.message.trimmingCharacters(in: ["."]), for: 1.6)
            }
            if taught, out.message.isEmpty { dropText() }
            remember(text, out.message.isEmpty ? "done" : out.message)
            if waiting.isEmpty, shelf?.isFresh() == true, reply == nil, toast == nil { toast(L("Say “continue” and I'll go back to the earlier job"), for: 4) }
            if !waiting.isEmpty { let w = waiting.removeFirst(); submit(w.text.hasPrefix(Flow.goesOn) ? String(w.text.dropFirst()).components(separatedBy: " (the whole")[0] : w.text, alt: w.alt, more: true, queued: true) } else { goOn() }
        }
    }

    var running = ""
    /// A decision about the job itself, carried out when it ends.
    var afterwards: JobWord?
    /// How many times the running job was added to.
    private var added = 0

    /// Goes quiet: next to the pointer and under the bubble it no longer says that something is being done.
    func quietDown() { ponder?.cancel(); doing = nil; pointer.endWriting(); pointer.say("", .wait) }

    func stop(_ message: String?, shelving: Bool = false) {
        if writing { let w = now.writer; now.writer = nil; now.spent = true; dictated = nil; Task { await w?.cancel() }; endWriting(); if let message { toast(message, for: 3) }; return }
        ponder?.cancel()
        if busy, !shelving, let l = lastLearned, Text.fold(l.request) == Text.fold(running) { habits.forget(l.request) }
        guard busy || pending != nil else { if recorder.active { stopRecording() } else { stopHidden() }; return }
        answer(nil)
        longRun = false
        if busy { remember(running, shelving ? "set aside half done; it goes on when the user says “continue”" : "the user stopped it") }
        paused = false; guiding = false; yourTurn = false
        closeCamera()
        runID = UUID()
        waiting = []
        task?.cancel()
        task = nil
        decide(false)
        busy = false
        status = ""
        doing = nil
        title = ""
        pointer.hide()
        if let message { toast(message, for: 3) }
    }

    /// Called when the user touches the keyboard or clicks in another app.
    func userTookOver(typed: Bool = false) {
        // Answering a question of the Mac is not taking over: the job is waiting for exactly that.
        if busy, Risk.isPrompt(bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "") { return }
        dictated = nil
        if writing { stop(nil); return }
        if busy, paused || eye.isWaiting { return }
        if busy, guiding { touched = (Date(), typed); return }
        // A long job does not have to be disturbed: it waits until the user is finished and goes on. It can be stopped with a word or the button.
        if longRun || added >= 2, busy { userBusy = Date(); return }
        if busy, pending == nil, question == nil { pause() }
    }

    private func remember(_ request: String, _ result: String) {
        past.append(Past(at: Date(), request: Text.clip(request, 300), result: Text.clip(result, 300), place: lastPlace))
        if past.count > 100 { past.removeFirst() }
    }

    /// Stable element numbers, so that the next request can continue the same conversation.
    private let numbers = Numbers()
    func forgetToday() { past = []; album = []; let others = Array(agents.values); Task { await claude.forget(); await codex.forget(); for a in others { await a.forget() } } }
    func forgetHabits() { habits = Habits() }

    private var tidying: Task<Void, Never>?
    /// When the memory has filled up: in a quiet moment, joins the facts that say the same thing. If asking fails, nothing is dropped and it tries again later.
    /// Nothing is asked while Kinetika is off or the day's limit is reached.
    func tidyMemory() {
        guard memory.isFull, tidying == nil else { return }
        tidying = Task {
            defer { tidying = nil }
            for _ in 0..<3 {
                repeat { try? await Task.sleep(for: .seconds(3)) } while !Task.isCancelled && (busy || hearing)
                let asked = memory, planner = planner
                guard !Task.isCancelled, on, asked.isFull else { return }
                if planner.usable, !DayLimit.asks(UsageStore.shared.read().todayTotal, limit: dayLimit, allowed: overDay, today: UsageBook.dayKey(Date())),
                   let all = await Senser.shared.merge(asked, like: planner) {
                    var m = memory
                    let n = m.apply(all, asked: asked.facts)
                    m.trim()
                    memory = m
                    if n > 0, !busy { toast(L("Joined similar facts in the memory"), icon: "bookmark", for: 3) }
                    return
                }
                try? await Task.sleep(for: .seconds(600))
            }
        }
    }

    /// Remembers or forgets; a short label shows what changed.
    private func learn(_ a: Action) -> Bool {
        switch a {
        case .remember(let t, let days):
            guard memory.add(t, days: days) else { toast(L("I don't remember passwords or codes"), for: 3); return false }
            toast("\(days == nil ? L("Remembered") : days == 0 ? L("For today") : L("For a while")): \(Text.clip(t, 60))", icon: "bookmark", for: 3)
            tidyMemory()
        case .forget(let i):
            guard let f = memory.forget(i) else { return false }
            toast(L("Forgot: \(Text.clip(f.text, 60))"), icon: "bookmark.slash", for: 3)
        default: return false
        }
        return true
    }

    private func show(_ e: Event, run id: UUID) {
        guard runID == id else { return }
        switch e {
        case .thinking(let s): status = s; think(s)
        case .step(let s):
            status = s
            steps.append(s)
        case .note(let s): doing = s
        case .title(let s): title = s
        case .teaching(let on): guiding = on; touched = nil; if on { toast(L("I'll show each step, you press"), icon: "hand.tap.fill", for: 3) }
        case .tell(let s): guiding = true; if s.isEmpty { dropText() } else { say(s, keep: true) }
        }
    }

    private var ponder: Task<Void, Never>?
    /// During short thinking nothing is written. Only when it really takes long, it says what is being done.
    private func think(_ s: String) {
        ponder?.cancel()
        pointer.endWriting()
        if let now = Activity.worth(s) { doing = now; pointer.say(now, .think); return }
        let word = Activity.long(running, thinking: s, big: longRun || added >= 2)
        // In a long job the label does not flicker: it stays the same.
        if longRun { doing = word; pointer.say(word, .think); return }
        if doing == word { return }
        ponder = Task {
            try? await Task.sleep(for: .seconds(Activity.linger))
            guard !Task.isCancelled else { return }
            doing = nil; pointer.say("", .think)
            try? await Task.sleep(for: .seconds(Activity.patience - Activity.linger))
            guard !Task.isCancelled, busy else { return }
            doing = word; pointer.say(word, .think)
        }
    }

    /// A short label next to the pointer: what it is doing now. Under the bubble: the title of the whole job or the same.
    /// Hearing for recordings: the same as for the voice, so that a second model does not take up memory.
    private func fileEars() async throws -> SpeechEngine {
        guard SpeechEngine.hearsFiles else { throw MomentDesk.NoEars() }
        try await speech.loadForFiles()
        return speech
    }
    private func point(_ c: Cue) async {
        ponder?.cancel()
        var c = c
        c.text = Activity.worth(c.text) ?? ""
        doing = c.text.isEmpty ? nil : c.text
        await pointer.show(c)
    }

    // MARK: Short questions

    /// Shows a question and waits for an answer by voice, typing or a button. nil if there is none within a minute.
    func put(_ q: Question) async -> String? {
        answer(nil)
        status = L("Waiting for your answer")
        pointer.say(status, .wait)
        Chime.ask()
        return await withCheckedContinuation { k in
            replying = k
            let a = Asked(q: q)
            question = a
            questionEnd = Task {
                try? await Task.sleep(for: .seconds(60))
                // If the user is just typing the answer, wait.
                while !Task.isCancelled, typing, !input.isEmpty { try? await Task.sleep(for: .seconds(2)) }
                if !Task.isCancelled, question?.id == a.id { answer(nil) }
            }
        }
    }

    func answer(_ text: String?) {
        questionEnd?.cancel()
        questionEnd = nil
        let k = replying
        replying = nil
        if question != nil { question = nil; typing = false; releaseKeyboard() }
        k?.resume(returning: text)
    }

    // MARK: A long job

    private func keep(_ n: Notes) {
        notes = n
        if let d = try? JSONEncoder().encode(n) { UserDefaults.standard.set(d, forKey: "notes") }
    }

    /// Only Claude can work in the background: it can search the internet by itself.
    private func startHidden(_ job: String) -> Bool {
        guard claudeIn, inUse(.claude) || heirs.contains(.claude), hidden == nil else { return false }
        hidden = Hidden(about: job)
        let base = [pickStrong, pickFast, pickOne].first { $0.from == .claude } ?? .standard(.claude, .strong)
        hiddenTask = Task {
            do {
                let r = try await claude.research(job, pick: planner.fit(base, .deep), seconds: Patience.seconds(workMinutes)) { n in Task { @MainActor in self.hidden?.pages = n } }
                guard !Task.isCancelled else { return }
                hidden = nil
                keep(r.notes)
                await deliver(r.say, job)
            } catch {
                guard !Task.isCancelled else { return }
                hidden = nil
                Chime.done()
                say(L("The background search failed: ") + ((error as? LocalizedError)?.errorDescription ?? L("error")), bad: true)
            }
        }
        return true
    }

    func stopHidden() {
        guard hidden != nil else { return }
        hiddenTask?.cancel()
        hiddenTask = nil
        hidden = nil
        toast(L("I stopped the background search"), for: 3)
    }

    /// The result is ready. While the user is working the screen is not taken over: ask first.
    private func deliver(_ words: String, _ job: String) async {
        while busy || pending != nil || question != nil { try? await Task.sleep(for: .seconds(1)); if Task.isCancelled { return } }
        guard on else { return }
        past.append(Past(at: Date(), request: Text.clip(job, 300), result: "found in the background, kept in the notes: " + Text.clip(words, 200), place: ""))
        guard !notes.table.isEmpty else { Chime.done(); say(([words] + notes.lines).filter { !$0.isEmpty }.joined(separator: "\n"), keep: true); return }
        guard let q = Question(L("Found: \(notes.count). Write the table now?|Yes|Later")) else { return }
        let a = await put(q)
        status = ""
        if let a, ["ok", "yes", "yeah", "yep", "sure", "okay", "write", "now"].contains(Text.words(a).first ?? "") || Words.agreed(a) {
            submit(L("Write the collected table from the notes. The job was: \(Text.clip(job, 500))"))
        } else if let a, Text.words(a).count > 2 { submit(a) } else { say((words.isEmpty ? "" : words + "\n") + L("When you need it, say “write down what you found”."), keep: true) }
    }

    // MARK: Confirmation

    private func ask(_ a: Approval, run id: UUID) async -> Bool {
        guard runID == id, pending == nil, !Task.isCancelled else { return false }
        let p = PendingApproval(approval: a, shown: Date(), deadline: Date().addingTimeInterval(45))
        status = L("Waiting for your answer")
        hint = ""
        pointer.say(status, .wait)
        return await withCheckedContinuation { k in
            answer = k
            pending = p
            countdown = Task {
                try? await Task.sleep(for: .seconds(45))
                if !Task.isCancelled, pending?.id == p.id { decide(false) }
            }
        }
    }

    func decide(_ yes: Bool) {
        countdown?.cancel()
        countdown = nil
        pending = nil
        let k = answer
        answer = nil
        if yes { releaseKeyboard() }
        k?.resume(returning: yes)
    }

    // MARK: Settings

    func refreshUsage() { let u = UsageStore.shared.read(); if u != usage { usage = u } }

    func refreshLogins() async {
        checkingLogins = true
        // Until it is allowed, Claude Code and Codex are not even started. An entered key matters more than Claude Code.
        async let a = hasClaudeKey ? true : useClaudeCode ? ClaudePlanner.loggedIn() : false
        async let b = useCodex ? CodexPlanner.loggedIn() : false
        (claudeIn, chatgptIn) = await (a, b)
        checkingLogins = false
        async let c = claudeIn ? claude.models() : []
        async let g = chatgptIn ? codex.models() : []
        let (cm, gm) = await (c, g)
        // If a list could not be fetched, the earlier one stays.
        setModels((cm.isEmpty ? models.filter { $0.from == .claude } : cm) + (gm.isEmpty ? models.filter { $0.from == .chatgpt } : gm) + models.filter { ![.claude, .chatgpt].contains($0.from) })
        // For those who used an earlier version, the connected subscription keeps working.
        if !UserDefaults.standard.bool(forKey: "aiSettled"), let who = claudeIn ? ModelChoice.claude : chatgptIn ? .chatgpt : nil { UserDefaults.standard.set(true, forKey: "aiSettled"); adopt(who) }
    }

    /// Gemini versions are shown only when there is a key.
    func refreshGemini() async {
        guard geminiThinks, let g = spare else { return setModels(models.filter { $0.from != .gemini }) }
        let l = await g.models(), old = models.filter { $0.from == .gemini }
        setModels(models.filter { $0.from != .gemini } + (!l.isEmpty ? l : old.isEmpty ? ModelInfo.gemini : old))
    }

    func setModels(_ new: [ModelInfo]) {
        if new != models { models = new; if let d = try? JSONEncoder().encode(new) { UserDefaults.standard.set(d, forKey: "models") } }
    }

    /// nil: it worked, otherwise an explanation.
    func connectClaude(_ raw: String) async -> String? {
        let k = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch ClaudeWire.kind(k) {
        case .good: break
        case .plan: return L("This is a subscription token, not an API key. Use a key from the Claude Console.")
        case .admin: return L("This is an admin key. Create an ordinary API key.")
        case .odd: return L("This does not look like a key.")
        }
        let api = ClaudeAPI(key: k)
        do {
            _ = try await api.models()
            guard !Task.isCancelled else { return "" }
            guard KeyStore.save(k, .claude) else { return L("The key works, but it could not be saved to the keychain.") }
            let old = claude
            claude = ClaudePlanner(api: api)
            hasClaudeKey = true
            useClaudeCode = false
            await old.shutdown()
            bench.wake(.claude)
            await refreshLogins()
            adopt(.claude)
            return nil
        } catch { return Task.isCancelled ? "" : (error as? LocalizedError)?.errorDescription ?? L("Could not connect.") }
    }

    func removeClaudeKey() {
        KeyStore.save(nil, .claude)
        claude = ClaudePlanner()
        hasClaudeKey = false
        Task { await refreshLogins() }
    }

    func saveKey(_ raw: String) {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        keyNote = L("Checking…")
        Task { keyNote = await takeGoogleKey(raw, voice: true) ?? L("The key works and is saved.") }
    }

    /// nil: it worked. `voice`: whether to listen through Google at once.
    func takeGoogleKey(_ raw: String, voice: Bool) async -> String? {
        let k = raw.trimmingCharacters(in: .whitespacesAndNewlines), e = GeminiEars(key: k)
        guard !k.isEmpty else { return L("This does not look like a key.") }
        do {
            try await e.check()
            guard !Task.isCancelled else { return "" }
            guard KeyStore.save(k, .gemini) else { return L("The key works, but it could not be saved to the keychain.") }
            decider = GeminiDecider(key: k); spare = GeminiPlanner(key: k)
            ears = e
            earsRest = .distantPast
            googleVoice = voice
            hasKey = true
            hearsNow()
            await refreshGemini()
            return nil
        } catch { return Task.isCancelled ? "" : (error as? LocalizedError)?.errorDescription ?? L("Could not connect.") }
    }

    func removeKey() { KeyStore.save(nil, .gemini); decider = nil; ears = nil; spare = nil; hasKey = false; geminiThinks = false; useSpare = false; keyNote = L("The key is deleted."); Task { await refreshGemini() } }

    func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if staleTrust { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) }
        axTrusted = AXIsProcessTrusted()
        if !axTrusted { showInSystemSettings() }
    }

    func requestSight() {
        if !CGRequestScreenCaptureAccess() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) }
        canSee = AXScreen.canSee
    }

    func runWindowCheck() async {
        guard let app = Bundle.main.url(forResource: "TestWindow", withExtension: "app") else { return }
        let r = await SelfTest.settings(app: app, catalog: catalog)
        UserDefaults.standard.set(r.map { "\($0.ok ? "OK" : "ERROR") \($0.name) \($0.detail)" }.joined(separator: "\n") + "\n" + Date().formatted(.iso8601), forKey: "lastWindowTest")
    }

    func runBrowserCheck() async {
        guard let page = Bundle.main.url(forResource: "test-letter", withExtension: "html") else { return }
        await refreshLogins()
        pointer.begin()
        let r = await SelfTest.browser(page: page, catalog: catalog, planner: planner, system: catalog.facts(), point: { @MainActor c in await self.pointer.show(c) },
                                       draw: { @MainActor d in self.ink.add(d) }, wipe: { @MainActor in self.ink.clear() })
        pointer.finish(ok: r.allSatisfy(\.ok))
        UserDefaults.standard.set("\(planner.strong.rawValue)\n" + r.map { "\($0.ok ? "OK" : "ERROR") \($0.name) \($0.detail)" }.joined(separator: "\n") + "\n" + Date().formatted(.iso8601), forKey: "lastBrowserTest")
    }

    /// Compares the hearing of Google and of this Mac. In the file: a sound file, a tab, what is said.
    func runVoiceCheck(_ list: String, short: Bool = false) async {
        for _ in 0..<600 where !hasKey { try? await Task.sleep(for: .milliseconds(200)) }
        let engine = SpeechEngine(), rows = ((try? String(contentsOfFile: list, encoding: .utf8)) ?? "").split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }.filter { $0.count == 2 }
        var out: [String] = []
        do { if !short { try await engine.load { _ in } } } catch { out.append("hearing on this Mac: \(error)") }
        func off(_ a: String, _ b: String) -> Int { Text.words(a) == Text.words(b) ? 0 : 1 }
        for noisy in short ? [] : [false, true] {
            var g = 0, m = 0, tg = 0.0, tm = 0.0
            for r in rows {
                guard var x = try? SpeechEngine.load(file: URL(fileURLWithPath: r[0])) else { continue }
                if noisy { let p = (x.map(abs).max() ?? 1) * 0.12; x = x.map { $0 + Float.random(in: -p...p) } }
                let t0 = Date(), mac = (try? await engine.transcribe(x)) ?? "-", t1 = Date()
                var google = "-"
                do { google = try await ears?.transcribe(x, words: Self.vocabulary + catalog.names) ?? "no key" } catch { google = "error: \(error)" }
                tm += t1.timeIntervalSince(t0); tg += Date().timeIntervalSince(t1)
                g += off(r[1], google); m += off(r[1], mac)
                out.append("\(r[1]) | GOOGLE: \(google) | MAC: \(mac)")
            }
            let n = Double(max(1, rows.count))
            out.append(String(format: "== %@: with mistakes Google %d, Mac %d of %d; time Google %.2f s, Mac %.2f s", noisy ? "in noise" : "in silence", g, m, rows.count, tg / n, tm / n))
        }
        // What slows Google down: the length of the word list or the connection itself.
        if let ears {
            let sets = [("all apps", Self.vocabulary + catalog.names), ("only the main ones", Self.vocabulary), ("no list", [])]
            var t = [Double](repeating: 0, count: 3), bad = [0, 0, 0], n = 0.0
            for r in rows.prefix(8) {
                guard let x = try? SpeechEngine.load(file: URL(fileURLWithPath: r[0])) else { continue }
                n += 1
                for (i, v) in sets.enumerated() { let a = Date(); let s = (try? await ears.transcribe(x, words: v.1)) ?? "-"; t[i] += Date().timeIntervalSince(a); bad[i] += off(r[1], s) }
            }
            for (i, v) in sets.enumerated() { out.append(String(format: "== %@ (%d words): %.2f s, with mistakes %d", v.0, v.1.count, t[i] / max(1, n), bad[i])) }
        }
        UserDefaults.standard.set(out.joined(separator: "\n"), forKey: "lastVoiceTest")
    }

    /// A trial of the free Gemini models with invented windows: the user's screen is not sent.
    func runGeminiCheck() async {
        for _ in 0..<600 where !hasKey { try? await Task.sleep(for: .milliseconds(200)) }
        final class Page: @unchecked Sendable { let lock = NSLock(); var all: [String] = []; func add(_ s: String) { lock.withLock { all.append(s); UserDefaults.standard.set(all.joined(separator: "\n"), forKey: "lastGeminiTest") } } }
        let page = Page()
        await refreshLogins()
        await GeminiTrial.run(key: KeyStore.load(.gemini) ?? "", claude: claudeIn ? claude : nil, codex: chatgptIn ? codex : nil, current: variant == "B" ? [pickFast, pickStrong] : [pickOne]) { page.add($0) }
    }

    /// A comparison of models: tasks from a file, the result in `lastModelTest`, the end in `lastModelTestDone`.
    func runModelCheck(_ file: String) async {
        for _ in 0..<150 where !hasKey { try? await Task.sleep(for: .milliseconds(200)) }
        await refreshLogins()
        await ModelTrial.run(file: file, claude: claudeIn ? claude : nil, codex: chatgptIn ? codex : nil, gemini: spare) { s, end in
            if end { UserDefaults.standard.set(true, forKey: "lastModelTestDone") } else { UserDefaults.standard.set(s, forKey: "lastModelTest") }
        }
    }

    /// Long sentences at real speed: when it begins and what is left in the queue. Does nothing on the screen.
    func runFlowCheck(_ list: String) async {
        for _ in 0..<600 where !hasKey { try? await Task.sleep(for: .milliseconds(200)) }
        let rows = ((try? String(contentsOfFile: list, encoding: .utf8)) ?? "").split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }.filter { $0.count >= 2 }
        var out: [String] = [], t0 = Date()
        // When and what live listening sent: this can later be checked without the internet too.
        final class Raw: @unchecked Sendable { let lock = NSLock(); var all: [String] = []; func add(_ s: String) { lock.withLock { all.append(s) } } }
        let raw = Raw(), zero = Date()
        for _ in 0..<100 where voice != .ready { try? await Task.sleep(for: .milliseconds(200)) }
        on = true
        probe = { out.append(String(format: "   %.1f s → %@", Date().timeIntervalSince(t0), $0)) }
        let live = openLive { raw.add(String(format: "%.2f ", Date().timeIntervalSince(zero)) + $0) }
        out.append(live == nil ? "live listening: no key" : "live listening: yes")
        for r in rows {
            guard let x = try? SpeechEngine.load(file: URL(fileURLWithPath: r[0])) else { continue }
            raw.add(String(format: "%.2f == ", Date().timeIntervalSince(zero)) + r[1])
            out.append(String(format: "%@ (%.1f s of speech)", r[1], Double(x.count) / 16_000))
            let all = [Float](repeating: 0, count: 8192) + x + [Float](repeating: 0, count: 28_672)
            t0 = Date().addingTimeInterval(0.51)
            let voice = AsyncStream<[Float]> { c in
                Task.detached {
                    let start = ContinuousClock.now
                    for (n, i) in stride(from: 0, to: all.count - Segmenter.chunk + 1, by: Segmenter.chunk).enumerated() {
                        try? await Task.sleep(until: start + .milliseconds(256 * (n + 1)))
                        c.yield(Array(all[i..<i + Segmenter.chunk]))
                    }
                    c.finish()
                }
            }
            // The third column is a confirmation card that is being answered.
            var card: Task<Bool, Never>?
            if r.count > 2 { card = Task { await self.ask(Approval(what: r[2], why: "TestWindow", app: ""), run: self.runID) }; await Task.yield() }
            defer { _ = card }
            do { try await speech.listen(voice, speaking: { s in Task { @MainActor in self.speaking = s; self.spoke = Date(); if s { self.warmEars(); self.watchMouse() } } }, sound: live.map { l in { l.push($0) } }, partly: { h, q in await self.partly(h, q) }, heard: { h in await self.heard(h) }) } catch { out.append("error \(error)") }
            out.append("   final: \(await live?.result(closed, within: 1) ?? "–")")
            if let card {
                let open = pending != nil
                if open { out.append("   the card is waiting: \(hint)"); decide(false) }
                let yes = await card.value
                if !open { out.append(yes ? "   CONFIRMED" : "   REFUSED") }
                hint = ""
            }
        }
        probe = nil
        on = false
        closeLive()
        speaking = false
        UserDefaults.standard.set(raw.all.joined(separator: "\n"), forKey: "lastLiveLog")
        UserDefaults.standard.set(out.joined(separator: "\n"), forKey: "lastFlowTest")
    }

    /// Kinetika's pointer: moves away from text, obeys a request and returns after 10 s, while the real mouse does not move.
    func runPointerCheck() async {
        guard let url = Bundle.main.url(forResource: "TestWindow", withExtension: "app") else { return }
        var out: [String] = []
        func note(_ n: String, _ ok: Bool, _ d: String) { out.append("\(ok ? "OK" : "ERROR") \(n) \(d)") }
        let c = NSWorkspace.OpenConfiguration()
        c.createsNewApplicationInstance = true
        guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else { return }
        try? await Task.sleep(for: .seconds(1.5))
        showPanel(true)
        let screen = AXScreen(catalog: catalog), mouse = KinetikaKit.Hand.mouse
        if let s = try? await screen.snapshot(), s.bundleID == app.bundleIdentifier,
           let t = s.elements.filter({ $0.kind == .text }).max(by: { $0.label.count < $1.label.count }), let f = await screen.frame(of: t.id) {
            pointer.begin()
            await pointer.show(Cue(text: "", at: CGPoint(x: f.midX, y: f.midY)))
            let was = pointer.tip.map(Pointer.flip)
            try? await Task.sleep(for: .seconds(2.5))
            let now = pointer.tip.map(Pointer.flip)
            let cover = now.map { CGRect(x: $0.x, y: $0.y, width: 20, height: 24).intersects(f) } ?? false
            note("Moves away from the text", !cover, "was \(was.map { "\($0)" } ?? "-"), now \(now.map { "\($0)" } ?? "in the bubble"), text \(f)")
            await pointer.show(Cue(text: "", at: CGPoint(x: f.midX, y: f.maxY + 120)))
            let a = pointer.tip
            await pointer.aside(.right)
            note("Moves right when asked", (pointer.tip?.x ?? 0) > (a?.x ?? 0) + 100, "\(a.map { "\($0)" } ?? "-") → \(pointer.tip.map { "\($0)" } ?? "-")")
            await pointer.aside(.away)
            note("Returns when asked", !pointer.shown, "")
            await pointer.show(Cue(text: "", at: CGPoint(x: f.midX, y: f.maxY + 120)))
            note("Flies out again", pointer.shown, "")
            pointer.finish(ok: true)
            let t0 = Date()
            while pointer.shown, Date().timeIntervalSince(t0) < 20 { try? await Task.sleep(for: .milliseconds(50)) }
            let took = Date().timeIntervalSince(t0)
            note("Returns by itself", took > 9 && took < 13, String(format: "after %.1f s", took))
        } else { note("Test window", false, "not read") }
        let end = KinetikaKit.Hand.mouse
        note("The real mouse stays in place", mouse == end, "\(mouse.map { "\($0)" } ?? "-") → \(end.map { "\($0)" } ?? "-")")
        app.terminate()
        UserDefaults.standard.set(out.joined(separator: "\n") + "\n" + Date().formatted(.iso8601), forKey: "lastPointerTest")
    }

    func runBlindCheck() async {
        guard let url = Bundle.main.url(forResource: "TestWindow", withExtension: "app") else { return }
        await refreshLogins()
        pointer.begin()
        var r = await SelfTest.hands(app: url, catalog: catalog, point: { @MainActor c in await self.pointer.show(c) })
        r += await SelfTest.blind(app: url, catalog: catalog, planner: planner, point: { @MainActor c in await self.pointer.show(c) }, snap: { @MainActor s in self.snaps.show(s) })
        pointer.finish(ok: r.allSatisfy(\.ok))
        UserDefaults.standard.set("\(planner.fast.rawValue)\n" + r.map { "\($0.ok ? "OK" : "ERROR") \($0.name) \($0.detail)" }.joined(separator: "\n") + "\n" + Date().formatted(.iso8601), forKey: "lastBlindTest")
    }

    func runMouseCheck() async {
        guard let url = Bundle.main.url(forResource: "TestWindow", withExtension: "app") else { return }
        pointer.begin()
        let r = await SelfTest.mouse(app: url, catalog: catalog, point: { @MainActor c in await self.pointer.show(c) })
        pointer.finish(ok: r.allSatisfy(\.ok))
        UserDefaults.standard.set(r.map { "\($0.ok ? "OK" : "ERROR") \($0.name) \($0.detail)" }.joined(separator: "\n") + "\n" + Date().formatted(.iso8601), forKey: "lastMouseTest")
    }

    /// In a real browser: opens and closes its own test tab. Does not use the model.
    func runVisibleCheck(app: String, _ showing: Showing) async {
        pointer.begin()
        let r = await SelfTest.visible(catalog: catalog, showing: showing, app: app, beforeKeys: { @MainActor in self.releaseKeyboard() }, point: { @MainActor c in await self.pointer.show(c) })
        pointer.finish(ok: r.allSatisfy(\.ok))
        UserDefaults.standard.set(r.map { "\($0.ok ? "OK" : "ERROR") \($0.name) \($0.detail)" }.joined(separator: "\n") + "\n" + Date().formatted(.iso8601), forKey: "lastVisibleTest")
    }

    /// In its own window with a page: the answer stays after another job and an error, and leaves with the page and with the window.
    func textCheck(_ url: URL) async -> CheckResult {
        let name = L("The answer stays until the window changes"), c = NSWorkspace.OpenConfiguration()
        c.activates = true; c.createsNewApplicationInstance = true; c.arguments = ["--pages"]
        guard let a = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else { return CheckResult(name: name, ok: false, detail: "There is no window.") }
        defer { a.terminate(); dropText(); unpin(); toast = nil }
        func nap(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func gone(_ s: Double) async -> Double? { let t = Date(); while Date().timeIntervalSince(t) < s { if kept == nil { return Date().timeIntervalSince(t) }; await nap(0.05) }; return nil }
        var page = ""
        for _ in 0..<60 { page = await Home.now()?.at.url ?? ""; if page.hasPrefix("https://recipes.example") { break }; await nap(0.1) }
        guard page.hasPrefix("https://recipes.example") else { return CheckResult(name: name, ok: false, detail: "The page did not appear: “\(page)”") }
        say("A test answer", keep: true); await nap(2.2)
        let still = kept != nil
        submit("scroll down"); await nap(0.3)
        for _ in 0..<50 where busy { await nap(0.1) }
        say("A test error", bad: true)
        let size = textScale
        _ = change(.scale(1.5)); await nap(0.8)
        let after = kept != nil && textScale == 1.5
        textScale = size; lastSize = nil
        DistributedNotificationCenter.default().postNotificationName(.init(SelfTest.bundleID + ".next"), object: nil, userInfo: nil, deliverImmediately: true)
        let tab = await gone(3)
        await nap(0.5)
        say("Another answer", keep: true); await nap(2.2)
        let second = kept != nil
        c.arguments = []
        let b = try? await NSWorkspace.shared.openApplication(at: url, configuration: c)
        let window = await gone(5)
        b?.terminate(); await nap(0.5)
        // A short text goes away by itself after 5 s and a second for appearing.
        say("A short text", keep: true)
        let alone = await gone(9)
        // A text that was asked to stay is there after a window change and past its time, and a new answer does not take its place.
        say("A kept text", keep: true); await nap(0.4)
        _ = change(.keep(next: false))
        let held = pinned.count == 1 && kept == nil
        a.activate(); await nap(1)
        say("A new answer", keep: true); await nap(6.8)
        let stayed = pinned.map(\.text) == ["A kept text"] && kept == nil
        submit("thanks"); let thanks = pinned.count == 1
        submit("that's enough"); let enough = pinned.isEmpty
        let keeps = held && stayed && thanks && enough
        func secs(_ t: Double?) -> String { t.map { String(format: "%.1f s", $0) } ?? "NO" }
        return CheckResult(name: name, ok: still && after && tab != nil && second && window != nil && keeps && alone.map { $0 > 5 && $0 < 7.5 } == true, detail: "stays \(still), after another job and an error \(after), leaves with the page \(secs(tab)), is back \(second), leaves with the window \(secs(window)), by itself after \(secs(alone)), asked to stay \(held), stayed \(stayed), after thanks \(thanks), gone after enough \(enough)")
    }

    func runChecks() {
        guard !checking, !busy, let url = Bundle.main.url(forResource: "TestWindow", withExtension: "app") else { return }
        checking = true
        checks = []
        Task {
            pointer.begin()
            checks = await SelfTest.run(app: url, catalog: catalog, point: { @MainActor c in await self.pointer.show(c) }, tip: { @MainActor in self.pointer.tip.map(Pointer.flip) })
            checks += await SelfTest.drawing(app: url, catalog: catalog, point: { @MainActor c in await self.pointer.show(c) }, draw: { @MainActor d in self.ink.add(d) }, wipe: { @MainActor in self.ink.clear() })
            checks += await SelfTest.contour(app: url, catalog: catalog, point: { @MainActor c in await self.pointer.show(c) }, draw: { @MainActor d in self.ink.add(d) })
            ink.clear()
            checks.append(await textCheck(url))
            checks.append(await SelfTest.recall(app: url, catalog: catalog))
            pointer.finish(ok: checks.allSatisfy(\.ok))
            if !micOn, !CommandLine.arguments.contains("--no-microphone") { checks.append(await SelfTest.microphone()) }
            checking = false
            let report = checks.map { "\($0.ok ? "OK" : "ERROR") \($0.name) \($0.detail)" }.joined(separator: "\n") + "\n" + Date().formatted(.iso8601)
            UserDefaults.standard.set(report, forKey: "lastSelfTest")
        }
    }
}
