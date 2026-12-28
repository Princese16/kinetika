import KinetikaCore
import KinetikaKit
import SwiftUI

/// The ways to connect an AI. A ChatGPT plan and an OpenAI key are two different things, so they have two cards.
enum Door: String, CaseIterable, Identifiable {
    case chatgptPlan, claudePlan, grokPlan, copilotPlan, googlePlan, openai, claudeKey, gemini, deepseek, openrouter, ollama, lmstudio, custom
    var id: String { rawValue }
    var who: ModelChoice {
        switch self {
        case .chatgptPlan: .chatgpt; case .claudePlan, .claudeKey: .claude; case .grokPlan: .grok; case .copilotPlan: .copilot; case .googlePlan: .google; case .openai: .openai; case .gemini: .gemini
        case .deepseek: .deepseek; case .openrouter: .openrouter; case .ollama: .ollama; case .lmstudio: .lmstudio; case .custom: .custom
        }
    }
    var title: String { isPlan ? L("\(who.title) plan") : who.title }
    var about: String {
        switch self {
        case .chatgptPlan, .claudePlan, .grokPlan, .copilotPlan: L("Through your \(helper)")
        case .googlePlan: L("Risky: Google's rules do not allow it")
        case .openai: L("\("GPT") models")
        case .claudeKey: L("\("Claude") models")
        case .gemini: L("Has a free tier")
        case .deepseek: L("Low-cost models")
        case .openrouter: L("One key for hundreds of models, including Grok and Mistral")
        case .ollama, .lmstudio: L("Models on this Mac")
        case .custom: L("Another service that speaks the OpenAI API")
        }
    }
    /// The official app through which the plan is used.
    var helper: String { self == .claudePlan ? "Claude Code" : isAgent ? AgentPlanner.program(who) : "Codex" }
    var isAgent: Bool { ModelChoice.agents.contains(who) }
    static var groups: [(String, String, [Door])] { [
        (L("With a subscription"), L("No key needed, it uses the plan you already have"), [.chatgptPlan, .claudePlan, .grokPlan, .copilotPlan, .googlePlan]),
        (L("With an API key"), L("You pay the service for what you use"), [.openai, .claudeKey, .gemini, .deepseek, .openrouter]),
        (L("On this Mac"), L("Free, and the screen text stays on the Mac"), [.ollama, .lmstudio]),
        (L("Other"), "", [.custom]),
    ] }
    var page: URL? {
        switch self {
        case .openai: URL(string: "https://platform.openai.com/api-keys"); case .claudeKey: URL(string: "https://platform.claude.com/settings/keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey"); case .deepseek: URL(string: "https://platform.deepseek.com/api_keys")
        case .openrouter: URL(string: "https://openrouter.ai/settings/keys"); case .ollama: URL(string: "https://ollama.com/download"); case .lmstudio: URL(string: "https://lmstudio.ai/download")
        case .grokPlan: URL(string: "https://docs.grok.com/build/overview"); case .googlePlan: URL(string: "https://antigravity.google/docs/install/?tab=cli")
        case .copilotPlan: URL(string: "https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/install-copilot-cli")
        default: nil
        }
    }
    var isPlan: Bool { self == .chatgptPlan || self == .claudePlan || isAgent }
    var isLocal: Bool { self == .ollama || self == .lmstudio }
}

struct AIBadge: View {
    var who: ModelChoice
    var size: CGFloat = 28
    private var look: (String, Color) {
        switch who {
        case .chatgpt: ("bubble.left.fill", Color(red: 0.07, green: 0.55, blue: 0.45)); case .claude: ("asterisk", Color(red: 0.80, green: 0.42, blue: 0.28))
        case .grok: ("bolt.fill", Color(white: 0.16)); case .copilot: ("chevron.left.forwardslash.chevron.right", Color(red: 0.42, green: 0.30, blue: 0.74)); case .google: ("diamond.fill", Color(red: 0.16, green: 0.56, blue: 0.42))
        case .openai: ("circle.hexagongrid.fill", Color(white: 0.32)); case .gemini: ("sparkle", Color(red: 0.24, green: 0.46, blue: 0.90))
        case .openrouter: ("arrow.triangle.branch", Color(red: 0.42, green: 0.36, blue: 0.80)); case .deepseek: ("water.waves", Color(red: 0.18, green: 0.38, blue: 0.78))
        case .ollama: ("desktopcomputer", Color(white: 0.42)); case .lmstudio: ("laptopcomputer", Color(red: 0.36, green: 0.36, blue: 0.66)); case .custom: ("network", Color(red: 0.36, green: 0.46, blue: 0.52))
        }
    }
    var body: some View {
        Image(systemName: look.0).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(look.1.gradient, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)).accessibilityHidden(true)
    }
}

/// Connect an AI and choose what each of them does.
struct AISections: View {
    @ObservedObject var model: AppModel
    @State private var adding = false

    var body: some View {
        Section {
            if model.ais.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").font(.title2).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("No AI connected yet"))
                        Text(L("Simple commands work without it, but harder jobs need at least one")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(model.ais, id: \.self) { row($0) }
            Button { adding = true } label: { Label(L("Add AI"), systemImage: "plus") }.sheet(isPresented: $adding) { AddAI(model: model) }
        } header: { Text(L("Your AIs")) } footer: {
            if model.ais.count > 1 { Text(L("When the chosen AI reaches its limit or doesn't answer, only the ones you allowed carry on. They then get your request and the screen text, and paid ones may cost money.")) }
        }

        if !model.ais.isEmpty { Section {
            HStack(alignment: .top, spacing: 10) {
                card("A", "circle.fill", L("One model"), L("The same strong model does everything. More accurate, but slower and costs more."))
                card("B", "circle.lefthalf.filled", L("Two models"), L("A fast one does simple jobs and a strong one helps when it gets hard. Faster and cheaper."))
            }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 2)
            if model.variant == "B" {
                PickRow(title: L("Fast"), models: model.models, ais: model.ais, pick: $model.pickFast)
                PickRow(title: L("Strong"), models: model.models, ais: model.ais, pick: $model.pickStrong)
            } else {
                PickRow(title: L("Model"), models: model.models, ais: model.ais, pick: $model.pickOne)
            }
            Toggle(isOn: $model.autoEffort) {
                Text(L("Adjusts effort by itself"))
                Text(model.autoEffort ? L("Depending on the task, but only within these limits. Then it returns to your setting") : L("Always thinks at the effort you set"))
            }
            if model.autoEffort {
                Picker(L("Lowest"), selection: Binding(get: { model.effortRange.least }, set: { model.effortRange = model.effortRange.with(least: $0) })) { levels }
                Picker(L("Highest"), selection: Binding(get: { model.effortRange.most }, set: { model.effortRange = model.effortRange.with(most: $0) })) { levels }
            }
            if model.fastPick.isForesighted {
                Toggle(isOn: $model.stepsAhead) {
                    Text(L("Several steps at once"))
                    Text(L("When the way is clear, Claude names several steps in one answer, and Kinetika checks the screen before each of them. This is faster. When off, it thinks after every step"))
                }
            }
        } header: { Text(L("How it thinks")) } footer: { Text(L("Higher effort is smarter, but slower and uses more tokens.")) } }
    }

    private var levels: some View { ForEach(EffortRange.levels, id: \.self) { Text(ModelInfo.effortName($0)).tag($0) } }

    // MARK: A connected AI

    private func how(_ who: ModelChoice) -> String {
        switch who {
        case .chatgpt: Door.chatgptPlan.title + " · Codex"
        case .claude: model.hasClaudeKey ? L("Your API key") : Door.claudePlan.title + " · Claude Code"
        case .grok, .copilot, .google: L("Your plan") + " · " + AgentPlanner.program(who)
        case .ollama, .lmstudio: L("Models on this Mac")
        case .custom: URL(string: model.customAddress)?.host() ?? ""
        default: L("Your API key")
        }
    }
    private func trouble(_ who: ModelChoice) -> String? {
        switch who {
        case .claude: model.claudeIn || model.checkingLogins ? nil : model.planHint(.claude)
        case .chatgpt: model.chatgptIn || model.checkingLogins ? nil : model.planHint(.chatgpt)
        default: model.aiTrouble[who]
        }
    }

    @ViewBuilder private func row(_ who: ModelChoice) -> some View {
        let bad = trouble(who)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                AIBadge(who: who)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(who.title)
                        if model.inUse(who) { Text(L("In use")).font(.caption2.weight(.semibold)).foregroundStyle(AISections.green).padding(.horizontal, 6).padding(.vertical, 1.5).background(AISections.green.opacity(0.14), in: Capsule()) }
                    }
                    if who == .google { Label(Door.googlePlan.about, systemImage: "exclamationmark.triangle.fill").font(.caption.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                    Text(bad ?? how(who)).font(.caption).foregroundStyle(bad == nil ? Color.secondary : .orange).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if bad != nil { Button(L("Refresh")) { Task { await model.recheck(who) } }.disabled(model.checkingLogins) }
                Menu {
                    Button(L("Refresh")) { Task { await model.recheck(who) } }
                    Button(L("Remove"), role: .destructive) { model.disconnect(who) }
                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(who.title)
            }
            if model.ais.count > 1 {
                HStack {
                    Text(L("May take over")).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Toggle(L("May take over"), isOn: Binding(get: { model.mayTakeOver(who) }, set: { model.letTakeOver(who, $0) })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                }.padding(.leading, 38)
            }
        }.padding(.vertical, 2)
    }

    // MARK: Modes

    static let green = Color(nsColor: Palette.ink)

    private func card(_ tag: String, _ icon: String, _ title: String, _ text: String) -> some View {
        let on = (model.variant == "B" ? "B" : "A") == tag, shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { model.variant = tag } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: icon).font(.system(size: 11)).foregroundStyle(on ? Self.green : .secondary)
                    Text(title).fontWeight(.semibold)
                    Spacer(minLength: 0)
                    if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Self.green) }
                }
                Text(text).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(on ? Self.green.opacity(0.10) : Color.primary.opacity(0.04), in: shape)
            .overlay(shape.strokeBorder(on ? Self.green : Color.primary.opacity(0.12), lineWidth: on ? 1.5 : 1))
            .contentShape(shape)
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// "+ Add an AI": first choose which one, then connect it.
struct AddAI: View {
    @ObservedObject var model: AppModel
    @State var door: Door?
    @State private var key = ""
    @State private var address = ""
    @State private var name = ""
    @State private var note = ""
    /// For the Google plan: the user has read what they risk.
    @State private var accepted = false
    @State private var asking = false
    @State private var work: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let door { page(door) } else { list }
        }
        .padding(20).frame(width: 460)
        .environment(\.layoutDirection, Lang.now.rightToLeft ? .rightToLeft : .leftToRight)
        .onDisappear { work?.cancel(); key = "" }
    }

    private var list: some View {
        Group {
            Text(L("Add AI")).font(.title2.weight(.semibold))
            ForEach(Door.groups, id: \.0) { g in
                VStack(alignment: .leading, spacing: 7) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(g.0).font(.headline)
                        if !g.1.isEmpty { Text(g.1).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    }
                    let odd = g.2.count % 2 == 1 ? g.2.last : nil, even = g.2.filter { $0 != odd }
                    ForEach(Array(stride(from: 0, to: even.count, by: 2)), id: \.self) { i in
                        HStack(spacing: 8) { tile(even[i]); tile(even[i + 1]) }.fixedSize(horizontal: false, vertical: true)
                    }
                    if let odd { tile(odd) }
                }
            }
            HStack { Spacer(); Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction) }
        }
    }

    private func tile(_ d: Door) -> some View {
        let have = model.isAdded(d.who), risky = d == .googlePlan && !have, shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button { door = d; note = ""; key = ""; accepted = false } label: {
            HStack(spacing: 9) {
                AIBadge(who: d.who, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(d.title).fontWeight(.medium)
                    Text(have ? L("Already connected") : d.about).font(.caption.weight(risky ? .semibold : .regular)).foregroundStyle(risky ? Color.orange : .secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if risky { Image(systemName: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(.orange) }
                if have { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(AISections.green) }
            }
            .padding(9).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(risky ? Color.orange.opacity(0.10) : Color.primary.opacity(0.05), in: shape).overlay(shape.strokeBorder(risky ? Color.orange.opacity(0.7) : Color.primary.opacity(0.1), lineWidth: risky ? 1.5 : 1))
            .contentShape(shape)
        }.buttonStyle(.plain).disabled(have).opacity(have ? 0.55 : 1)
    }

    private func explain(_ d: Door) -> String {
        switch d {
        case .chatgptPlan: L("Uses your ChatGPT plan through the Codex installed on this Mac") + "."
        case .claudePlan: L("Uses the Claude Code installed on this Mac and its own sign-in. Check for yourself that your plan allows this; an API key is the clear way") + "."
        case .grokPlan: L("Uses your \("SuperGrok / X Premium+") plan through the \(d.helper) installed on this Mac.") + " " + L("xAI itself announces such use in some apps, but we found no clear permission for every app.") + " " + kept
        case .copilotPlan: L("Uses your \(d.who.title) plan through the \(d.helper) installed on this Mac.") + " " + L("Requests count towards your plan's limit.") + " " + kept
        case .googlePlan: L("Uses your \(d.who.title) plan through the \(d.helper) installed on this Mac.") + " " + kept
        case .openai: L("This is not the ChatGPT subscription: the API has its own account and is paid for separately.")
        case .gemini: L("On the free tier, Google may use the screen text and pictures it receives to improve its services.")
            + (model.hasKey ? " " + L("The Google key you already saved will do.") : "")
        case .ollama: L("Start Ollama, download a model and raise “Context length” in its settings to at least 32k.") + " " + slow
        case .lmstudio: L("Load a model with a “Context length” of at least 32k and turn on the local server in LM Studio.") + " " + slow
        case .custom: L("Works with Groq, vLLM and other services that speak the OpenAI API. You'll find the address in their docs.")
        case .openrouter, .deepseek, .claudeKey: d.about + "."
        }
    }
    private var kept: String { L("That program may keep the conversations, including the screen text, in its own history.") }
    private var warning: String { L("Google's rules do not allow using Antigravity as a model for other apps such as Kinetika. Google may limit or suspend your Antigravity access, and its forum also warns about the whole account.") }
    private var safer: String { L("The safer way is Gemini with an API key.") }
    private var risk: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L("This may cause problems"), systemImage: "exclamationmark.triangle.fill").font(.title3.weight(.bold)).foregroundStyle(.orange)
            Text(warning).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
            Text(safer).fixedSize(horizontal: false, vertical: true)
            Toggle(L("I understand the risk and still want to connect"), isOn: $accepted)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange, lineWidth: 2))
    }
    private var slow: String { L("Local models are usually slower and make more mistakes.") }

    @ViewBuilder private func page(_ d: Door) -> some View {
        let keyless = d.isPlan || d.isLocal || d == .gemini && model.hasKey
        HStack(spacing: 11) {
            AIBadge(who: d.who, size: 36)
            VStack(alignment: .leading, spacing: 1) { Text(d.title).font(.title2.weight(.semibold)); if d.isPlan || d.isLocal { Text(d.about).font(.callout).foregroundStyle(d == .googlePlan ? Color.orange : .secondary) } }
        }
        // The warning comes first, before any other text.
        if d == .googlePlan { risk }
        Text(explain(d)).fixedSize(horizontal: false, vertical: true)
        if d.isAgent { Text(L("First install \(d.helper), type “\(AgentPlanner.signIn(d.who))” in Terminal and sign in. Kinetika never sees your password.")).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        if d == .custom {
            TextField(L("Address"), text: $address, prompt: Text(verbatim: "https://api.groq.com/openai/v1")).textFieldStyle(.roundedBorder)
            TextField(L("Model name (optional)"), text: $name).textFieldStyle(.roundedBorder)
        }
        if !keyless {
            HStack {
                SecureField(d == .custom ? L("Key (if needed)") : L("Key"), text: $key, prompt: Text(d == .custom ? L("Key (if needed)") : L("Paste the key here"))).textFieldStyle(.roundedBorder).labelsHidden()
                Button(L("Paste")) { key = (NSPasteboard.general.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        }
        if let u = d.page, !(d == .gemini && model.hasKey) { Link(destination: u) { Label(d.isLocal || d.isAgent ? L("Download \(d.isAgent ? d.helper : d.title)") : L("Get a key"), systemImage: "arrow.up.right") } }
        if !d.isLocal { Label(L("While this AI is in use, it gets your request, the text of the front window and sometimes a picture of the screen."), systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        if !note.isEmpty { Text(note).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        HStack {
            Button(L("Back")) { work?.cancel(); work = nil; key = ""; note = ""; door = nil }
            Spacer()
            if work != nil { ProgressView().controlSize(.small) }
            Button(d.isPlan && !note.isEmpty ? L("Refresh") : L("Connect")) { if d == .googlePlan { asking = true } else { go(d) } }.keyboardShortcut(d == .googlePlan ? nil : .defaultAction)
                .disabled(work != nil || !keyless && d != .custom && key.isEmpty || d == .custom && address.isEmpty || d == .googlePlan && !accepted)
        }
        // Asked once more in a separate window, where Enter means Cancel.
        .alert(L("This may cause problems"), isPresented: $asking) {
            Button(L("Cancel"), role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button(L("Connect"), role: .destructive) { go(d) }
        } message: { Text(warning + "\n\n" + safer) }
    }

    private func go(_ d: Door) {
        note = ""
        work = Task {
            let bad: String? = switch d {
            case .chatgptPlan, .claudePlan, .grokPlan, .copilotPlan, .googlePlan: await model.connectPlan(d.who)
            case .claudeKey: await model.connectClaude(key)
            case .gemini: await model.connectGemini(key)
            default: await model.connect(d.who, key: key, address: address, model: name)
            }
            guard !Task.isCancelled else { return }
            work = nil
            if let bad { note = bad } else { key = ""; dismiss() }
        }
    }
}

/// Version and thinking effort in one row.
struct PickRow: View {
    var title: String
    var models: [ModelInfo]
    var ais: [ModelChoice]
    @Binding var pick: ModelPick

    private var ready: Bool { ais.contains(pick.from) && !pick.model.isEmpty }
    private var current: ModelInfo { (models + ModelInfo.gemini + ModelInfo.fallback).first { $0.from == pick.from && $0.model == pick.model } ?? ModelInfo(from: pick.from, model: pick.model, name: pick.model, efforts: ModelPick.known(pick.from)) }

    /// In OpenRouter names the maker comes first: "Anthropic: Claude Opus".
    private func short(_ m: ModelInfo) -> String { m.from == .openrouter ? m.name.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? m.name : m.name }
    private func label(_ m: ModelInfo) -> String { m.blind == true ? short(m) + " · " + L("text only") : short(m) }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                Menu {
                    if ais.count == 1 { choices(ais[0]) } else { ForEach(ais, id: \.self) { who in Menu(who.title) { choices(who) } } }
                } label: { Text(ready ? short(current) + (ais.count > 1 ? " · " + pick.from.title : "") : L("Choose a model")) }.fixedSize()
                if ready, !current.efforts.isEmpty {
                    Menu(ModelInfo.effortName(pick.effort)) {
                        ForEach(current.efforts, id: \.self) { e in
                            Toggle(ModelInfo.effortName(e), isOn: Binding(get: { e == pick.effort }, set: { _ in pick.effort = e }))
                        }
                    }.fixedSize().help(L("Thinking effort"))
                }
            }
        }
    }

    @ViewBuilder private func choices(_ who: ModelChoice) -> some View {
        let all = models.filter { $0.from == who }
        if who == .openrouter {
            let makers = all.reduce(into: [String]()) { l, m in let k = maker(m); if !l.contains(k) { l.append(k) } }
            ForEach(makers, id: \.self) { k in Menu(k) { ForEach(all.filter { maker($0) == k }) { item($0) } } }
        } else { ForEach(all) { item($0) } }
    }
    private func maker(_ m: ModelInfo) -> String { m.name.contains(": ") ? String(m.name.split(separator: ":")[0]) : String(m.model.split(separator: "/").first ?? "") }
    private func item(_ m: ModelInfo) -> some View { Toggle(label(m), isOn: Binding(get: { m.from == pick.from && m.model == pick.model }, set: { _ in choose(m) })) }

    private func choose(_ m: ModelInfo) {
        pick = ModelPick(m.from, m.model, m.efforts.contains(pick.effort) ? pick.effort : m.efforts.contains("low") ? "low" : m.efforts.first ?? "")
    }
}
extension ModelPick {
    /// Until the list arrives: subscription models can change their effort, about the others nothing is known.
    static func known(_ who: ModelChoice) -> [String] { [.claude, .chatgpt].contains(who) ? ModelInfo.known : [] }
}
