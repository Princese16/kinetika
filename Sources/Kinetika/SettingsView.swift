import KinetikaCore
import KinetikaKit
import SwiftUI

func grouped(_ n: Int) -> String { n.formatted(.number.locale(Lang.now.locale)) }

struct SettingsView: View {
    @ObservedObject var model: AppModel
    var height: CGFloat = 680
    @State private var key = ""
    @State private var fact = ""
    @State private var factRefused = false
    private let tick = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    private func addFact() {
        guard !fact.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        factRefused = !model.memory.add(fact)
        if !factRefused { fact = ""; model.tidyMemory() }
    }

    var body: some View {
        Form {
            Section {
                Picker(selection: $model.language) { ForEach(Lang.allCases, id: \.self) { Text($0.onMac ? $0.title : $0.title + " · Google").tag($0) } } label: {
                    Text(L("Language"))
                    Text(L("Texts, listening and answers. You can also say “switch to Spanish”"))
                }
            }

            Section {
                row(L("Permission to control this Mac"), ok: model.axTrusted, detail: model.axTrusted ? L("Granted") : model.staleTrust ? Trust.advice : L("Without it I can't see buttons or press them")) {
                    if !model.axTrusted { Button(L("Allow")) { model.requestAccessibility() } }
                }
                if !Lang.now.onMac {
                    row(L("Only Google understands this language"), ok: !model.deaf, detail: L("Needs a Google key and the internet (see “More accurate voice”)")) { EmptyView() }
                }
                if Lang.now.onMac { row(L("English voice"), ok: model.voice == .ready, detail: voiceText) {
                    switch model.voice {
                    case .missing, .failed: Button(L("Download (630 MB)")) { Task { await model.loadVoice() } }
                    case .downloading(let p): ProgressView(value: p).frame(width: 90)
                    case .loading: ProgressView().controlSize(.small)
                    case .ready: if !model.useVoice { Button(L("Turn on")) { model.toggleMic() } }
                    }
                }
                row(L("Second listener"), ok: model.second == .ready, detail: secondText) {
                    switch model.second {
                    case .missing, .failed: Button(L("Download (636 MB)")) { Task { await model.loadSecond() } }.disabled(model.voice != .ready)
                    case .downloading(let p): ProgressView(value: p).frame(width: 90)
                    case .loading: ProgressView().controlSize(.small)
                    case .ready: EmptyView()
                    }
                }
                }
                row(L("See the screen"), ok: model.canSee, detail: model.canSee ? L("Looks only when text alone is not enough") : L("You may need to reopen Kinetika after allowing it")) {
                    if !model.canSee { Button(L("Allow")) { model.requestSight() } }
                }
                row(L("Self-check"), ok: !model.checks.isEmpty && model.checks.allSatisfy(\.ok), detail: L("Opens a test window and tries it out")) {
                    if model.checking { ProgressView().controlSize(.small) } else { Button(L("Check")) { model.runChecks() }.disabled(!model.axTrusted) }
                }
                ForEach(model.checks) { c in
                    Label(c.name + (c.detail.isEmpty ? "" : ": \(c.detail)"), systemImage: c.ok ? "checkmark" : "xmark").foregroundStyle(c.ok ? Color.secondary : .red).font(.callout)
                }
            } header: { Text(L("Setup")) }

            Section {
                if model.hasKey {
                    row(L("Google is listening"), ok: model.googleVoice, detail: !Lang.now.onMac ? "" : model.googleVoice ? L("This Mac takes over when you're offline") : L("This Mac is listening now")) {
                        Toggle("", isOn: $model.googleVoice).labelsHidden()
                    }
                    Toggle(isOn: $model.useDecider) {
                        Text(L("Google helps find buttons faster (Decision 2)"))
                        Text(L("For this, your request and the text of the front window are sent to Google"))
                    }
                    Button(L("Delete key")) { model.removeKey() }
                } else {
                    row(Lang.now.onMac ? L("This Mac is listening") : L("Only Google understands this language"), ok: false, detail: L("Google understands speech more accurately. Needs a free key")) { Link(L("Get a key"), destination: URL(string: "https://aistudio.google.com/apikey")!) }
                    HStack {
                        SecureField(L("Key"), text: $key, prompt: Text(L("Paste the key here"))).labelsHidden().onSubmit { model.saveKey(key); key = "" }
                        if key.isEmpty { Button(L("Paste and save")) { model.saveKey(NSPasteboard.general.string(forType: .string) ?? "") } }
                        else { Button(L("Save")) { model.saveKey(key); key = "" } }
                    }
                }
                if !model.keyNote.isEmpty { Text(model.keyNote).font(.callout).foregroundStyle(.secondary) }
            } header: { Text(L("More accurate voice")) } footer: { Text(L("Google listens live: sound is sent only while you speak, so Kinetika starts working before you finish the sentence. On the free plan Google may use this audio to improve its services. The key is kept in the Mac keychain. When you're offline, this Mac listens instead.")) }

            AISections(model: model)

            Section {
                Picker(L("Websites"), selection: $model.typeAddress) { Text(L("Type the address visibly")).tag(true); Text(L("Open at once")).tag(false) }
                Picker(L("Apps that are not in the Dock"), selection: $model.searchApps) { Text(L("Open at once")).tag(false); Text(L("Through search, visibly")).tag(true) }
            } header: { Text(L("How to open things")) } footer: { Text(L("The pointer always presses the icons of apps in the Dock. Opening at once is faster, but you see less.")) }

            Section {
                ForEach($model.memory.facts) { $f in
                    HStack {
                        TextField(L("Fact"), text: $f.text, axis: .vertical).lineLimit(1...3).labelsHidden()
                        if let u = f.until { Text(Calendar.current.isDateInToday(u.addingTimeInterval(-60)) ? L("today") : L("until ") + u.addingTimeInterval(-60).formatted(.dateTime.month(.twoDigits).day(.twoDigits).locale(Lang.now.locale))).font(.caption).foregroundStyle(.secondary) }
                        Button { let id = f.id; _ = model.memory.forget(id) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain).help(L("Forget")).accessibilityLabel(L("Forget: \(f.text)"))
                    }
                }
                HStack {
                    TextField(L("New fact"), text: $fact, prompt: Text(L("For example, Alex is my brother"))).labelsHidden().onSubmit(addFact)
                    Button(L("Add"), action: addFact).disabled(fact.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if factRefused { Text(L("I don't remember passwords, cards or ID numbers.")).font(.callout).foregroundStyle(.secondary) }
                Toggle(isOn: $model.screenMemory) {
                    Text(L("Remember what was on the screen"))
                    Text(L("Then you can ask about something you saw a moment ago. While Kinetika is on, the text of the front window is kept for 10 minutes, only in this Mac's memory and never on the disk. Password and sign-in windows and private browser windows are skipped. The service you chose gets only the parts that fit your question."))
                }
                HStack {
                    Text(L("Today's requests: \(model.past.count)"))
                    Spacer()
                    Button(L("Forget today")) { model.forgetToday() }.disabled(model.past.isEmpty)
                }
                HStack {
                    Text(L("Learned tasks: \(model.habits.all.count)"))
                    Spacer()
                    Button(L("Forget learned tasks")) { model.forgetHabits() }.disabled(model.habits.all.isEmpty)
                }
            } header: { Text(L("What Kinetika remembers")) } footer: { Text(L("Kinetika decides by itself what to remember for good and what only for a few days. You can also say “remember that…” or “forget that…”. Facts are saved on this Mac (up to \(Memory.most), then the oldest make room), and today's requests are cleared the next day. It learns the steps of tasks that worked and next time does them at once, without thinking again. Facts are sent to the chosen model together with your request.")) }

            Section {
                ForEach($model.rules.all) { $r in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.title)
                            Text((r.act.isEmpty ? L("Only tells you") : r.act) + (r.once ? L(" · once") : "") + (r.count > 0 ? L(" · fired \(r.count)×") : "")).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                        }
                        Spacer()
                        Toggle(r.title, isOn: $r.on).labelsHidden().controlSize(.small)
                        Button { let id = r.id; model.rules.drop(id) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain).help(L("Delete")).accessibilityLabel(L("Delete the rule: \(r.title)"))
                    }
                }
                if model.rules.all.isEmpty { Text(L("No rules yet.")).foregroundStyle(.secondary) }
            } header: { Text(L("Rules")) } footer: { Text(L("Say, for example, “when a file finishes downloading, open it” or “remind me at 6 pm to call Mom”. Rules work only while Kinetika is on. The Mac itself does the watching, and tokens are used only when a rule fires.")) }

            Section {
                ForEach(model.usageShown, id: \.self) { usageRow($0.title, $0) }
                Picker(L("Daily limit"), selection: $model.dayLimit) { ForEach(DayLimit.choices, id: \.self) { n in Text(n == 0 ? L("No limit") : DayLimit.short(n)).tag(n) } }
                if model.dayLimit > 0 {
                    ProgressView(value: min(1, Double(model.usage.todayTotal) / Double(model.dayLimit))) { Text(L("Today: \(DayLimit.short(model.usage.todayTotal)) of \(DayLimit.short(model.dayLimit))")).font(.callout).foregroundStyle(.secondary) }
                }
            } header: { Text(L("Tokens used")) } footer: {
                Text((model.usage.since.map { L("Counted since ") + $0.formatted(.dateTime.year().month().day().locale(Lang.now.locale)) + ". " } ?? L("Nothing used yet. "))
                    + (model.dayLimit > 0 ? L("At the limit Kinetika asks whether to keep working. ") : "")
                    + L("Simple commands, such as “Open Safari”, use no tokens."))
            }

            Section {
                Picker(L("Turn on and off"), selection: $model.hotkey) { ForEach(Hotkey.allCases, id: \.self) { Text($0.label).tag($0) } }
                if model.hotkeyFailed { Text(L("This key could not be used, choose another one.")).foregroundStyle(.red).font(.callout) } else if let w = model.hotkey.warning { Text(w).foregroundStyle(.secondary).font(.callout) }
                Picker(selection: $model.workMinutes) { ForEach(Patience.choices, id: \.self) { n in Text(n == 60 ? L("1 hour") : L("\(n) min")).tag(n) } } label: {
                    Text(L("Longest job without stopping"))
                    Text(L("How long Kinetika may work on one long job. A longer job can use more tokens"))
                }
                Toggle(L("Listen to my voice"), isOn: Binding(get: { model.useVoice }, set: { if $0 != model.useVoice { model.toggleMic() } }))
                Toggle(L("React only to the name “Kinetika”"), isOn: $model.nameOnly)
            } header: { Text(L("Controls")) }

            Section {
                ForEach(privacy, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
            } header: { Text(L("Privacy")) }
        }
        .formStyle(.grouped)
        .environment(\.layoutDirection, Lang.now.rightToLeft ? .rightToLeft : .leftToRight)
        .frame(width: 520, height: height)
        .onReceive(tick) { _ in model.axTrusted = AXIsProcessTrusted(); model.refreshUsage(); let s = AXScreen.canSee; if s != model.canSee { model.canSee = s } }
    }

    private func usageRow(_ title: String, _ who: ModelChoice) -> some View {
        let t = model.usage.today[who.rawValue] ?? TokenCount(), a = model.usage.all[who.rawValue] ?? TokenCount()
        return LabeledContent {
            VStack(alignment: .trailing, spacing: 1) {
                Text(L("Today \(grouped(t.total))")).monospacedDigit()
                Text(L("Total \(grouped(a.total))")).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        } label: {
            Text(title)
            Text(L("Requests today: \(t.requests)")).font(.caption)
        }
        .help(L("Total: received \(grouped(a.input)), of which from cache \(grouped(a.cached)); written \(grouped(a.output))"))
    }

    private var privacy: [String] { [
        L("Voice. Without a Google key your voice is recognised on this Mac and not sent anywhere. With the more accurate voice turned on, your speech is sent to Google while Kinetika is listening."),
        L("Screen. When thinking is needed, the service you chose gets your request, today's requests and where they happened (app, window title, address), remembered facts, and the text and button names of the front window – including e-mails or messages that are visible then. When text is not enough and you allowed Kinetika to see the screen, it also gets a picture of the screen."),
        L("Free Google use. Google may use the sound, text and pictures it receives to improve its services, and people may review them. Don't work with anything confidential on a free key."),
        L("Pictures. Kinetika does not keep them. Codex gets the picture through a temporary file that is deleted right after the answer. The camera turns on only when you want to show something and turns off right after it, or 40 seconds after the last thing if you show several. Its photos go to the same service and are kept only in memory, for up to 10 minutes."),
        L("Videos. To read what is said in a YouTube video, Kinetika opens its page once more in the background, without your account, sound or picture."),
        L("What stays on this Mac. Facts, rules, learned tasks (with the words you asked in), notes from the last search, token counts and a short list of errors are kept in Kinetika's settings file. Today's requests are kept only in memory. Keys are kept only in the Mac keychain. Kinetika has no server of its own, and nothing is sent to its makers."),
        L("Password fields and password apps are not read. But a picture of the screen shows everything that is on it at that moment."),
    ] }

    private var secondText: String {
        switch model.second {
        case .missing: L("A second model checks what the first one heard")
        case .downloading(let p): L("Downloading: \(Int(p * 100))%")
        case .loading: L("Getting ready, this can take up to half a minute")
        case .ready: L("Checks what the first model heard")
        case .failed(let m): L("Failed: \(m)")
        }
    }

    private var voiceText: String {
        switch model.voice {
        case .missing: L("Speech is recognised on this Mac. The model is downloaded from Hugging Face")
        case .downloading(let p): L("Downloading: \(Int(p * 100))%")
        case .loading: L("Getting ready")
        case .ready: model.useVoice ? L("Ready") : L("Ready, but listening is off")
        case .failed(let m): L("Failed: \(m)")
        }
    }

    private func row(_ title: String, ok: Bool, detail: String, @ViewBuilder action: () -> some View) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? Color.green : .secondary)
            VStack(alignment: .leading, spacing: 1) { Text(title); if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) } }
            Spacer()
            action()
        }
    }
}
