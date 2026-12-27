import Foundation
import Testing
@testable import KinetikaCore

/// Speed: the end of a sentence, and the wait after a click.
@Suite(.serialized) struct PaceTests {
    init() { Lang.now = .en }

    @Test func knowsWhenSentenceIsWhole() {
        for s in ["Search for flights to Rome", "Open the letter from Emma", "Send this letter", "Delete this file", "Circle the red car", "Click on settings", "Where is the sound?", "Find the cheapest laptop",
                  "Open the mail and delete the letter from Alex", "Turn on the light", "Turn the volume up"] { #expect(Flow.finished(s), "\(s)") }
        for s in ["", "Find", "Find me", "Find flights and", "Open the letter about", "Explain to my", "When the page opens", "If it is cheaper", "Find a good", "Open the latest", "Open the mail and write", "Write to Tom hello",
                  "Send Emma a message hello", "Send her this and say that I'll be late", "Find flights,", "Send Tom hello there", "Press 5", "I want to buy", "Try to open", "I want to watch", "Turn the light", "Find me three",
                  "I want you to open the browser now and find a few good options for a trip"] { #expect(!Flow.finished(s), "\(s)") }
        // A simple command that Kinetika understands by itself.
        #expect(Flow.finished("Open Safari", clear: true) && Flow.finished("Scroll", clear: true))
        #expect(!Flow.finished("Open Safari and", clear: true) && !Flow.finished("Send Emma that I'll be late", clear: true))
    }

    /// Whole sentences in every language that has its list, and sentences that stop in the middle.
    static let spoken: [Lang: (whole: [String], cut: [String])] = [
        .de: (["Suche Flüge nach Rom", "Öffne die Nachricht von Emma", "Lösche diese Datei", "Mach das Licht aus"], ["Suche Flüge und", "Öffne die Nachricht von", "Mach das Licht", "Wenn die Seite fertig ist", "Suche eine günstige", "Schreib Emma hallo", "Schick Emma die Datei", "Kannst du die Datei", "Öffne meine"]),
        .nl: (["Zoek vluchten naar Rome", "Open het bericht van Emma", "Verwijder dit bestand", "Doe het licht uit"], ["Zoek vluchten en", "Open het bericht van", "Doe het licht", "Als de pagina klaar is", "Zoek een goedkope", "Schrijf Emma hallo", "Stuur Emma het bestand", "Open mijn"]),
        .sv: (["Sök flyg till Rom", "Öppna mejlet från Emma", "Stäng fönstret"], ["Sök flyg och", "Öppna mejlet från", "När sidan är klar", "Sök en billig", "Skriv till Emma hej", "Skicka Emma filen", "Jag vill köpa", "Öppna min"]),
        .da: (["Søg fly til Rom", "Åbn beskeden fra Emma", "Luk vinduet"], ["Søg fly og", "Åbn beskeden fra", "Når siden er klar", "Søg en billig", "Skriv til Emma hej", "Send Emma filen", "Jeg vil købe", "Åbn min"]),
        .fr: (["Cherche des vols pour Rome", "Ouvre le message de Emma", "Ouvre ce dossier", "Ferme la fenêtre"], ["Cherche des vols et", "Ouvre le message de", "Quand la page est prête", "Cherche un bon", "Écris à Emma bonjour", "Envoie à Emma le fichier", "Je veux acheter", "Essaie de trouver", "Ouvre mon"]),
        .es: (["Busca vuelos a Roma", "Abre el mensaje de Emma", "Cierra la ventana"], ["Busca vuelos y", "Abre el mensaje de", "Cuando la página esté lista", "Busca un buen", "Escribe a Emma hola", "Envía a Emma el archivo", "Quiero comprar", "Abre mi"]),
        .it: (["Cerca voli per Roma", "Apri il messaggio di Emma", "Chiudi la finestra"], ["Cerca voli e", "Apri il messaggio di", "Quando la pagina è pronta", "Cerca un buon", "Scrivi a Emma ciao", "Invia a Emma il file", "Voglio comprare", "Prova a trovare", "Apri la mia"]),
        .pt: (["Procura voos para Roma", "Abre a mensagem da Emma", "Fecha a janela"], ["Procura voos e", "Abre a mensagem da", "Quando a página abrir", "Procura um bom", "Escreve à Emma olá", "Envia à Emma o ficheiro", "Quero comprar", "Abre o meu"]),
        .ro: (["Caută zboruri spre Roma", "Deschide mesajul Emmei", "Închide fereastra"], ["Caută zboruri și", "Deschide mesajul de la", "Când pagina este gata", "Caută un bun", "Scrie Emmei salut", "Trimite Emmei fișierul", "Vreau să cumpăr", "Deschide cel"]),
        .pl: (["Znajdź loty do Rzymu", "Otwórz wiadomość od Emmy", "Zamknij okno"], ["Znajdź loty i", "Otwórz wiadomość od", "Kiedy strona się otworzy", "Znajdź tani", "Napisz do Emmy cześć", "Wyślij Emmie plik", "Spróbuj włączyć", "Otwórz moją"]),
        .cs: (["Najdi letenky do Říma", "Otevři zprávu od Emmy", "Zavři okno"], ["Najdi letenky a", "Otevři zprávu od", "Když se stránka otevře", "Najdi levný", "Napiš Emmě ahoj", "Pošli Emmě soubor", "Chci koupit", "Otevři moji"]),
        .sk: (["Nájdi letenky do Ríma", "Otvor správu od Emmy", "Zavri okno"], ["Nájdi letenky a", "Otvor správu od", "Keď sa stránka otvorí", "Nájdi lacný", "Napíš Emme ahoj", "Pošli Emme súbor", "Chcem kúpiť", "Otvor moju"]),
        .hr: (["Pronađi letove za Rim", "Otvori poruku od Emme", "Zatvori prozor"], ["Pronađi letove i", "Otvori poruku od", "Kad se stranica otvori", "Pronađi jeftin", "Napiši Emmi bok", "Pošalji Emmi datoteku", "Želim kupiti", "Otvori moju"]),
        .bg: (["Намери полети до Рим", "Отвори писмото от Ема", "Затвори прозореца"], ["Намери полети и", "Отвори писмото от", "Когато страницата се отвори", "Намери евтин", "Напиши на Ема здравей", "Изпрати на Ема файла", "Искам да купя", "Отвори моята"]),
        .ru: (["Найди билеты до Рима", "Открой письмо от Эммы", "Закрой окно"], ["Найди билеты и", "Открой письмо от", "Когда страница откроется", "Найди дешёвый", "Напиши Эмме привет", "Отправь Эмме файл", "Хочу купить", "Попробуй открыть", "Открой мою"]),
        .uk: (["Знайди квитки до Рима", "Відкрий лист від Емми", "Закрий вікно"], ["Знайди квитки і", "Відкрий лист від", "Коли сторінка відкриється", "Знайди дешевий", "Напиши Еммі привіт", "Надішли Еммі файл", "Хочу купити", "Відкрий мою"]),
        .el: (["Βρες πτήσεις για Ρώμη", "Άνοιξε το μήνυμα της Έμμας", "Κλείσε το παράθυρο"], ["Βρες πτήσεις και", "Άνοιξε το μήνυμα από", "Όταν ανοίξει η σελίδα", "Βρες ένα φθηνό", "Γράψε στην Έμμα γεια", "Στείλε στην Έμμα το αρχείο", "Θέλω να αγοράσω", "Άνοιξε το"]),
        .hu: (["Keress repülőjegyet Rómába", "Nyisd meg Emma levelét", "Zárd be az ablakot"], ["Keress repülőjegyet és", "Nyisd meg a", "Ha megnyílik az oldal", "Keress egy olcsó", "Írj Emmának üdvözletet", "Küldd el Emmának a fájlt", "Szeretnék venni", "Nyisd meg"]),
        .fi: (["Etsi lentoja Roomaan", "Avaa Emman viesti", "Sulje ikkuna"], ["Etsi lentoja ja", "Avaa minun", "Kun sivu avautuu", "Etsi halpa", "Kirjoita Emmalle hei", "Lähetä Emmalle tiedosto", "Haluan ostaa"]),
        .et: (["Otsi lende Rooma", "Ava Emma kiri", "Sulge aken"], ["Otsi lende ja", "Ava minu", "Kui leht avaneb", "Otsi odav", "Kirjuta Emmale tere", "Saada Emmale fail", "Tahan osta"]),
        .lv: (["Atrodi lidojumus uz Romu", "Atver Emmas vēstuli", "Aizver logu"], ["Atrodi lidojumus un", "Atver vēstuli no", "Kad lapa atvērsies", "Atrodi lētu", "Uzraksti Emmai sveiki", "Nosūti Emmai failu", "Pamēģini atvērt", "Atver manu"]),
        .lt: (["Surask skrydžius į Romą", "Atidaryk naujausią laišką", "Uždaryk langą"], ["Surask skrydžius ir", "Atidaryk laišką apie", "Kai atsidarys puslapis", "Surask pigų", "Parašyk Emai labas", "Nusiųsk Emai failą", "Pabandyk įjungti", "Atidaryk savo"]),
    ]
    @Test func everyLanguageHasItsOwnEndings() {
        #expect(Set(Self.spoken.keys) == Set(Endings.all.keys))
        // Exactly the languages that this Mac hears by itself.
        #expect(Set(Endings.all.keys).union([.en]) == Set(Lang.allCases.filter(\.onMac)))
        for (l, s) in Self.spoken {
            Lang.now = l
            for x in s.whole { #expect(Flow.finished(x), "\(l) \(x)") }
            for x in s.cut { #expect(!Flow.finished(x), "\(l) \(x)") }
        }
        // Elsewhere nothing is hurried.
        for l in [Lang.ja, .zh, .ko, .ar, .tr, .nb] { Lang.now = l; #expect(!Flow.finished("Open the letter from Emma") && !Flow.finished("Open Safari", clear: true)) }
        Lang.now = .en
    }

    @Test func hurriesOnlyWhenBothAgree() {
        // Both hear the same: a quarter of a second is enough.
        #expect(Flow.ends("Delete this file", live: "Delete this file.", quiet: 1))
        // Google is still late or not there: wait for the second quarter.
        #expect(!Flow.ends("Delete this file", live: "Delete", quiet: 1) && Flow.ends("Delete this file", live: "Delete", quiet: 2))
        #expect(!Flow.ends("Delete this file", live: "", quiet: 1) && Flow.ends("Delete this file", live: "", quiet: 2))
        // Google hears that the thought goes on.
        #expect(!Flow.ends("Find flights to Rome", live: "Find flights to Rome and", quiet: 2))
        #expect(!Flow.ends("Open Gmail", live: "Open Gmail", quiet: 1) && !Flow.ends("Try to open", live: "", quiet: 2))
        #expect(!Flow.ends("Delete this file", live: "Delete this file", quiet: 0))
    }

    @Test func cutsOnlyInSilence() {
        var g = Segmenter()
        let x = [Float](repeating: 0.1, count: Segmenter.chunk)
        #expect(g.cut() == nil)
        for _ in 0..<4 { _ = g.feed(x, probability: 0.99) }
        #expect(g.cut() == nil)
        _ = g.feed(x, probability: 0)
        let out = g.cut()
        #expect(out != nil && !g.speaking && g.lastVoiced >= 2)
        #expect(g.cut() == nil)
    }

    /// The quick ways without a model also remember how the window looked before the click: without that the wait would be longer.
    @Test func remembersTheWindowBeforeEveryClick() async throws {
        final class Noting: Screen, @unchecked Sendable {
            var log: [String] = []
            func snapshot() async throws -> ScreenState { mail }
            func mark() async { log.append("mark") }
            func perform(_ a: Action, on: ScreenState) async -> ActionResult { log.append("do"); return .done }
            func settle(after: Action) async { log.append("settle") }
        }
        func run(_ ask: String, _ habit: Habit? = nil) async throws -> [String] {
            let s = Noting()
            var e = Engine(screen: s, decider: nil, planner: nil, apps: [], approve: { _ in true }, report: { _ in })
            if let habit { e.recall = { _ in habit } }
            _ = try await e.run(ask)
            return s.log
        }
        #expect(try await run("click new letter") == ["mark", "do", "settle"])
        let two = try await run("get it ready", Habit(key: "get it ready", steps: [.click(kind: "button", name: "New letter"), .click(kind: "button", name: "New letter")], place: Habit.place(mail), asks: false))
        #expect(two.prefix(3) == ["mark", "do", "settle"] && two.filter { $0 == "mark" }.count == two.filter { $0 == "do" }.count, "\(two)")
    }

    @Test func waitsUntilThingsCalmDown() {
        func j(_ t: Double, _ c: Change, _ still: Double, _ n: Calm.News = .init()) -> Calm { Calm.judge(passed: t, change: c, still: still, news: n, patience: 0.6) }
        // Nothing is reported: the wait is what it used to be.
        #expect(j(0.2, .small([0, 0, 9, 9]), 0.2) == .wait && j(0.4, .small([0, 0, 9, 9]), 0.2) == .go)
        #expect(j(0.2, .big, 0.1) == .wait && j(0.2, .big, 0.16) == .go)
        #expect(j(0.5, .none, 0.5) == .wait && j(0.61, .none, 0.6) == .giveUp)
        // Reported, and then quiet.
        #expect(j(0.12, .small([0, 0, 9, 9]), 0.08, .init(solid: true, ago: 0.08)) == .go)
        // Still reporting, still moving, or nothing to see: wait.
        #expect(j(0.12, .big, 0.08, .init(solid: true, ago: 0.01)) == .wait && j(0.12, .big, 0.02, .init(solid: true, ago: 0.1)) == .wait)
        #expect(j(0.3, .none, 0.3, .init(solid: true, ago: 0.2)) == .wait)
        // Focus alone is not a change yet.
        #expect(j(0.12, .small([0, 0, 9, 9]), 0.1, .init(solid: false, ago: 0.1)) == .wait)
    }
}
