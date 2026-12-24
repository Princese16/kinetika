import Foundation

/// The language of the app: its labels, the language it listens to and the language it answers in.
public enum Lang: String, CaseIterable, Sendable {
    case en, da, de, et, es, fr, hr, it, lv, lt, hu, nl, nb, pl, pt, ro, sk, fi, sv, tr, cs, el, bg, ru, uk, ar, ja, ko, zh

    /// The current language. Only the app itself changes it when the user chooses one.
    nonisolated(unsafe) public static var now = Lang(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? standard
    /// Until the user has chosen another.
    public static let standard = Lang.en

    /// The name in the language itself (so that those who know no other understand it), in English, the code for Google's hearing and the locale for dates and numbers.
    private var about: (title: String, english: String, code: String, place: String) {
        switch self {
        case .en: ("English", "English", "en-US", "en_GB")
        case .da: ("Dansk", "Danish", "da-DK", "da_DK")
        case .de: ("Deutsch", "German", "de-DE", "de_DE")
        case .et: ("Eesti", "Estonian", "et-EE", "et_EE")
        case .es: ("Español", "Spanish", "es-ES", "es_ES")
        case .fr: ("Français", "French", "fr-FR", "fr_FR")
        case .hr: ("Hrvatski", "Croatian", "hr-HR", "hr_HR")
        case .it: ("Italiano", "Italian", "it-IT", "it_IT")
        case .lv: ("Latviešu", "Latvian", "lv-LV", "lv_LV")
        case .lt: ("Lietuvių", "Lithuanian", "lt-LT", "lt_LT")
        case .hu: ("Magyar", "Hungarian", "hu-HU", "hu_HU")
        case .nl: ("Nederlands", "Dutch", "nl-NL", "nl_NL")
        case .nb: ("Norsk", "Norwegian", "nb-NO", "nb_NO")
        case .pl: ("Polski", "Polish", "pl-PL", "pl_PL")
        case .pt: ("Português", "Portuguese", "pt-PT", "pt_PT")
        case .ro: ("Română", "Romanian", "ro-RO", "ro_RO")
        case .sk: ("Slovenčina", "Slovak", "sk-SK", "sk_SK")
        case .fi: ("Suomi", "Finnish", "fi-FI", "fi_FI")
        case .sv: ("Svenska", "Swedish", "sv-SE", "sv_SE")
        case .tr: ("Türkçe", "Turkish", "tr-TR", "tr_TR")
        case .cs: ("Čeština", "Czech", "cs-CZ", "cs_CZ")
        case .el: ("Ελληνικά", "Greek", "el-GR", "el_GR")
        case .bg: ("Български", "Bulgarian", "bg-BG", "bg_BG")
        case .ru: ("Русский", "Russian", "ru-RU", "ru_RU")
        case .uk: ("Українська", "Ukrainian", "uk-UA", "uk_UA")
        case .ar: ("العربية", "Arabic", "ar-EG", "ar_EG@numbers=latn")
        case .ja: ("日本語", "Japanese", "ja-JP", "ja_JP")
        case .ko: ("한국어", "Korean", "ko-KR", "ko_KR")
        case .zh: ("简体中文", "Chinese", "cmn-Hans-CN", "zh_Hans_CN")
        }
    }
    public var title: String { about.title }
    public var english: String { about.english }
    /// For Google's hearing. In Brazil and Latin America the same language sounds different.
    public var code: String { heard(in: Locale.current.region?.identifier ?? "") }
    func heard(in region: String) -> String {
        if self == .pt, region == "BR" { return "pt-BR" }
        if self == .es, ["MX", "AR", "CO", "CL", "PE", "VE", "EC", "GT", "CU", "BO", "DO", "HN", "PY", "SV", "NI", "CR", "PA", "UY", "PR", "US"].contains(region) { return "es-419" }
        return about.code
    }
    public var locale: Locale { Locale(identifier: about.place) }
    /// A sentence with a question mark as it is written in this language.
    func asking(_ s: String) -> String { switch self { case .fr: s + "\u{A0}?"; case .el: s + ";"; case .ar: s + "؟"; case .es: "¿" + s + "?"; case .ja, .zh: s + "？"; default: s + "?" } }
    /// Written from right to left.
    public var rightToLeft: Bool { self == .ar }
    /// Whether the voice models on the Mac understand this language. Only Google hears the others, so they need a key and the internet.
    public var onMac: Bool { ![.nb, .tr, .ar, .ja, .ko, .zh].contains(self) }
    /// Words are not separated by spaces, or endings are attached to the word: parts of words are looked for, not whole words.
    var glued: Bool { [.ja, .ko, .zh].contains(self) }
    /// The commas and spaces between "yes" and the action.
    var comma: String { switch self { case .ar: "، "; case .ja: "、"; case .zh: "，"; default: ", " } }
    /// The beginning of the address of Wikipedia.
    var wiki: String { self == .nb ? "no" : rawValue }

    /// "Switch to English", "speak Spanish", "switch to German", "wechsle zu Englisch". Requests to translate and the keyboard language do not belong here.
    static func spoken(_ w: [String]) -> Lang? {
        var w = w
        while let l = w.last, ["please", "now"].contains(l) { w.removeLast() }
        let own = Words.now
        if now.glued, let own { return own.switchesToEnglish(w.joined()) ? .en : named(w) }
        return named(w)
    }

    private static func named(_ w: [String]) -> Lang? {
        guard (2...6).contains(w.count), let v = w.first else { return nil }
        let own = Words.now
        func named(_ x: String) -> Lang? {
            x == "english" || own?.english.contains(x) == true ? .en : others[x]
        }
        let to = w.compactMap(named)
        guard to.count == 1 else { return nil }
        let rest = w.dropFirst().filter { named($0) == nil }
        // In Turkish and Hungarian the verb is often at the end: "İngilizceye geç".
        if let own, own.speak.contains(v) || own.speak.contains(w[w.count - 1]), w.count <= 4 { return to[0] }
        let little: Set<String> = ["to", "in", "the", "your", "language", "with", "me", "only"]
        guard rest.allSatisfy(little.contains) else { return nil }
        if ["speak", "talk", "switch"].contains(v) { return to[0] }
        // "Change it to English" may also mean a text, so the word "language" or a clear "switch" is needed.
        if ["change", "set"].contains(v), rest.contains("language") { return to[0] }
        return nil
    }

    /// The names of the other languages in English and in the languages themselves.
    private static let others: [String: Lang] = {
        var out: [String: Lang] = ["mandarin": .zh]
        for l in allCases where l != .en { for n in Text.words(l.english + " " + l.title) { out[n] = l } }
        return out
    }()
}

/// A label in the current language: English is right here, the other languages come from the `Phrasebook`.
public func L(_ en: Phrase) -> String { en.text(in: Lang.now) }
