import Foundation

/// The few words each language needs before any model is asked: stopping, answering a confirmation card,
/// and recognising buttons that send, delete, pay or confirm. Meaning is still worked out by the model; these are the safety net.
/// Items are separated by commas. "send*" matches every word that begins with "send"; without the star only the exact word.
/// "*送信*" matches the part anywhere inside a word: Chinese and Japanese put no spaces between words.
/// Upper case and accents do not matter.
public struct Words: Sendable {
    /// "Ja", "oui": an answer to a harmless question that agrees, in the chosen language.
    public static func agreed(_ answer: String) -> Bool { Text.words(answer).first.map { now?.yes.contains($0) == true } ?? false }

    /// Matches single words and, when an item has several words, whole phrases.
    struct List: Sendable {
        let exact: Set<String>, stems: [String], phrases: Set<String>, inner: [String]
        /// Everything without spaces, the longest first: for languages where words are glued together.
        let parts: [String]
        init(_ s: String) {
            var e: Set<String> = [], st: [String] = [], p: Set<String> = [], n: [String] = []
            // Turkish capitals: "SATIN AL" becomes "satin al", while the word is written with a dotless ı.
            for x in s.split(separator: ",").flatMap({ $0.contains("ı") ? [String($0), $0.replacingOccurrences(of: "ı", with: "i")] : [String($0)] }) {
                let w = Text.words(x)
                if w.count > 1 { p.insert(w.joined(separator: " ")) } else if let f = w.first { if x.trimmingCharacters(in: .whitespaces).hasPrefix("*") { n.append(f) } else if x.hasSuffix("*") { st.append(f) } else { e.insert(f) } }
            }
            exact = e; stems = st; phrases = p; inner = n
            parts = (e + st + p + n).map { $0.replacingOccurrences(of: " ", with: "") }.sorted { ($0.count, $0) > ($1.count, $1) }
        }
        func contains(_ w: String) -> Bool { exact.contains(w) || phrases.contains(w) || stems.contains { w.hasPrefix($0) } || Words.inside(w, inner) }
    }

    /// Labels of things already done or lists of them: "Sent", "Order history", "Alipay". The rest of the label still counts.
    private static let settled = ["送信済み", "送信済", "削除済み", "削除済", "最近削除した項目", "購入済み", "購入済", "購入履歴", "注文履歴", "注文番号", "支払い履歴", "已发送", "已發送", "已傳送", "已删除", "已刪除", "最近删除", "已购买", "已購買", "购买记录", "支付宝", "支付寶", "주문내역", "구매내역", "결제내역", "삭제된"].map(Text.fold)
    static func inside(_ w: String, _ parts: [String]) -> Bool {
        guard !parts.isEmpty, Text.isGlued(w), parts.contains(where: w.contains) else { return false }
        let rest = settled.reduce(w) { $0.replacingOccurrences(of: $1, with: " ") }
        return parts.contains(where: rest.contains)
    }

    /// What to say aloud to confirm: yes, send, delete, buy, post, confirm.
    let say: [String]
    let yes, no, but: List
    // Words on buttons, and the same words said as a request.
    let send, delete, buy, post, confirm: List
    /// Signing in, subscribing, installing, sharing access: asked about only when every action is confirmed.
    let risky: List
    /// OK, continue, next, done, save, replace.
    let more: List
    let search: List
    let secret: [String]
    let stop, wait, go, thanks, off, open, small, speak, english: List

    init(say: String, yes: String, no: String, but: String, send: String, delete: String, buy: String, post: String, confirm: String, risky: String, more: String, search: String, secret: String,
         stop: String, wait: String, go: String, thanks: String, off: String, open: String, small: String, speak: String, english: String) {
        self.say = say.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        self.yes = List(yes); self.no = List(no); self.but = List(but)
        self.send = List(send); self.delete = List(delete); self.buy = List(buy); self.post = List(post); self.confirm = List(confirm); self.risky = List(risky); self.more = List(more)
        func parts(_ s: String) -> [String] { s.split(separator: ",").map { Text.fold($0.trimmingCharacters(in: .whitespaces)) } }
        self.search = List(search); self.secret = parts(secret)
        self.stop = List(stop); self.wait = List(wait); self.go = List(go); self.thanks = List(thanks); self.off = List(off); self.open = List(open); self.small = List(small); self.speak = List(speak); self.english = List(english)
    }

    /// Words of the chosen language. The English ones are written where they are used.
    static var now: Words? { all[Lang.now] }

    /// The same lists of all languages in one: on the screen any language can appear, and a page has thousands of words.
    struct Union: Sendable {
        private let exact: Set<String>, stems: [Character: [String]], phrases: Set<String>, inner: [String]
        init(_ lists: [List]) {
            exact = Set(lists.flatMap(\.exact)); phrases = Set(lists.flatMap(\.phrases)); inner = lists.flatMap(\.inner)
            stems = Dictionary(grouping: lists.flatMap(\.stems)) { $0.first! }
        }
        func word(_ w: String) -> Bool { exact.contains(w) || w.first.flatMap { stems[$0] }?.contains { w.hasPrefix($0) } == true || Words.inside(w, inner) }
        /// The first word or phrase that matches.
        func hit(_ w: [String]) -> String? {
            if let f = w.first(where: word) { return f }
            guard w.count > 1 else { return nil }
            for n in 2...min(4, w.count) { for i in 0...(w.count - n) { let p = w[i..<(i + n)].joined(separator: " "); if phrases.contains(p) { return p } } }
            return nil
        }
    }
    static let vital = Union(all.values.flatMap { [$0.send, $0.delete, $0.buy, $0.post, $0.confirm] })
    static let risky = Union(all.values.flatMap { [$0.send, $0.delete, $0.buy, $0.post, $0.confirm, $0.risky] })
    static let buys = Union(all.values.map(\.buy))
    static let deletes = Union(all.values.map(\.delete))
    static let confirms = Union(all.values.map(\.confirm))
    static let searches = Union(all.values.map(\.search))
    /// Buttons that agree to what the window asks.
    static let agrees = Union(all.values.flatMap { [$0.more, $0.yes] })
    static let trash = List("papierkorb, corbeille, papelera, cestino, lixo, lixeira, reciclagem, prullenbak, kosz, kosza, koš, koše, kôš, koša, coș, kuka, kukába, lomtár, papperskorg*, papirkurv*, roskakori*, prügikast*, atkritn*, šiukšl*, smeće, çöp, κάδο*, кошче, корзина, корзину, кошик, кошика, المهملات, *ゴミ箱*, *ごみ箱*, *휴지통*, *废纸篓*, *廢紙簍*, *垃圾桶*, *回收站*")

    /// "Parola" is a password in Romanian and Turkish but a plain word in Italian, so such names count only in their own language.
    private static let secrets: [String] = all.filter { !shared.contains($0.key) }.values.flatMap(\.secret)
    private static let shared: Set<Lang> = [.lv, .ro, .tr]
    static func secret(_ folded: String) -> Bool {
        secrets.contains { folded.contains($0) } || (shared.contains(Lang.now) && now?.secret.contains { folded.contains($0) } == true)
            || ["sifre", "numar card", "kart numarasi", "kartes numur"].contains { folded.contains($0) }
    }

    /// Removes every part of the list from a sentence without spaces. nil – there was nothing to remove.
    static func without(_ l: List, _ s: String) -> String? {
        let rest = l.parts.reduce(s) { $0.replacingOccurrences(of: $1, with: "") }
        return rest == s ? nil : rest
    }

    /// "英語に切り替えて", "切换到英语", "영어로 바꿔 줘": only these words and nothing else.
    func switchesToEnglish(_ s: String) -> Bool {
        guard let a = Self.without(english, s), let b = Self.without(speak, a) else { return false }
        return (Self.without(small, b) ?? b).isEmpty
    }

    /// The program or site in "Safariを開いて", "사파리 열어 줘", "打开Safari". nil – the sentence is about something else.
    func opened(_ s: String) -> String? {
        let verbs = open.parts
        func cut(_ t: String, _ list: [String]) -> String? {
            for v in list {
                if t.hasSuffix(v) { return String(t.dropLast(v.count)) }
                if t.hasPrefix(v) { return String(t.dropFirst(v.count)) }
            }
            return nil
        }
        var t = s
        // The verb first: a polite ending may look like the end of the verb itself.
        while cut(t, verbs) == nil, let c = cut(t, small.parts), !c.isEmpty { t = c }
        guard var name = cut(t, verbs) else { return nil }
        while let c = cut(name, small.parts), !c.isEmpty { name = c }
        return name.isEmpty ? nil : name
    }

    static let all: [Lang: Words] = [
        .de: Words(say: "ja, senden, löschen, kaufen, veröffentlichen, bestätigen", yes: "ja, jawohl, klar, okay, genau", no: "nein, nicht, kein, keine, nö, abbrechen, lass", but: "aber, ändere, stattdessen, lieber",
                   send: "senden, sende, send, gesendet, absenden, abschicken, schick, schicke, schicken, verschick*, versenden, antworten, weiterleiten*", delete: "lösch*, entfern*, leeren, verwerfen", buy: "kaufen, kauf, kaufe, bezahl*, zahlen, zahlung*, bestell*, zahlungspflichtig*, überweis*, buchen, reservier*, spenden",
                   post: "veröffentlich*, posten, poste, kommentieren", confirm: "bestätig*, einreichen, unterschreib*, unterzeichn*", risky: "anmeld*, abmeld*, einloggen, registrier*, abonnier*, kündig*, installier*, akzeptier*, zustimm*, erlaub*, zulassen, freigeb*, teilen, einladen, zurücksetzen",
                   more: "weiter, fortfahren, fertig, speichern, ersetzen", search: "such*", secret: "passwort, kennwort, kreditkarte, kartennummer, sicherheitscode, einmalcode",
                   stop: "stopp, halt, hör auf, aufhören, abbrechen, genug, das reicht", wait: "warte, warte mal, warte kurz, moment, einen moment, pause", go: "weiter, mach weiter, weitermachen, fahr fort", thanks: "danke, danke schön, vielen dank", off: "hör nicht mehr zu, mikrofon aus, schalte das mikrofon aus",
                   open: "öffne, öffnen, starte, start", small: "die, den, das, der, mir, bitte, mal, app, programm, seite", speak: "wechsle, wechsel, sprich", english: "englisch, englische"),
        .fr: Words(say: "oui, envoie, supprime, achète, publie, confirme", yes: "oui, ouais, daccord, ok", no: "non, pas, ne, n, annule, jamais", but: "mais, change, plutôt",
                   send: "envoyer, envoie, envoyez, envoi, renvoyer, transférer, répondre", delete: "supprim*, effac*, vider, retirer", buy: "achet*, acheter, payer, paye, paie, paiement*, commander, commandez, passer commande, virement, réserver, réservez, faire un don",
                   post: "publier, publie, publiez, poster, tweeter, commenter", confirm: "confirm*, valider, validez, valide, soumettre, signer", risky: "connexion, connecter, déconnecter, déconnexion, inscri*, abonner, désabonner, installer, désinstaller, accepter, autoriser, partager, inviter, réinitialiser",
                   more: "continuer, suivant, terminé, terminer, enregistrer, remplacer", search: "recherch*, chercher", secret: "mot de passe, carte bancaire, carte de credit, numero de carte, code de securite, code de verification",
                   stop: "arrête, arrete toi, stoppe, annule, ça suffit, assez", wait: "attends, attends un peu, un instant, une seconde, pause", go: "continue, reprends, vas y", thanks: "merci, merci beaucoup", off: "arrête d'écouter, coupe le micro, éteins le micro",
                   open: "ouvre, ouvrir, lance, démarre", small: "le, la, les, l, moi, app, application, site, page", speak: "passe, parle, change", english: "anglais, anglaise"),
        .es: Words(say: "sí, envía, elimina, compra, publica, confirma", yes: "si, sí, vale, claro, dale", no: "no, cancela, nunca", but: "pero, cambia, mejor",
                   send: "enviar, envía, envia, enviado, envíalo, enviarlo, manda, mandar, mándalo, reenviar, responder", delete: "elimin*, borra, borrar, bórralo, suprimir, vaciar, descartar", buy: "comprar, compra, cómpralo, compre, pagar, paga, pague, págalo, pago, pedir, realizar pedido, transferir, transferencia, reservar, reserva, donar",
                   post: "publicar, publica, publícalo, publique, postear, tuitear, comentar", confirm: "confirm*, firmar", risky: "iniciar sesión, cerrar sesión, sesión, registr*, suscri*, instalar, desinstalar, aceptar, autorizar, permitir, compartir, invitar, restablecer",
                   more: "continuar, siguiente, hecho, listo, guardar, reemplazar, sustituir, aceptar", search: "busc*, búsqueda", secret: "contrasena, clave de acceso, tarjeta de cr, numero de tarjeta, numero de la tarjeta, codigo de seguridad, codigo de verificacion",
                   stop: "para, detente, basta, cancela, ya basta, párate", wait: "espera, espera un momento, un momento, un segundo, pausa", go: "continúa, sigue, continuar", thanks: "gracias, muchas gracias", off: "deja de escuchar, apaga el micrófono, apaga el micro",
                   open: "abre, abrir, inicia, lanza", small: "el, la, los, las, me, por, favor, app, aplicación, página", speak: "cambia, habla, pasa", english: "inglés, inglesa"),
        .it: Words(say: "sì, invia, elimina, compra, pubblica, conferma", yes: "sì, si, certo, ok, va bene", no: "no, non, annulla, mai", but: "ma, però, cambia, invece, piuttosto",
                   send: "invia, inviare, inviato, invialo, manda, mandare, mandalo, spedisci, inoltra, rispondi", delete: "elimin*, cancella, cancellare, cancellalo, rimuovi, rimuovere, svuota, scarta", buy: "compra, comprare, compralo, acquist*, paga, pagare, pagalo, pagamento, ordina, ordinare, bonifico, trasferisci, prenota, prenotare, dona",
                   post: "pubblic*, twitta, commenta", confirm: "conferm*, firma, firmare", risky: "accedi, accesso, esci, registrati, registr*, iscri*, abbonati, installa, disinstalla, accetta, accetto, autorizza, consenti, condividi, invita, reimposta",
                   more: "continua, avanti, successivo, fatto, fine, salva, sostituisci", search: "cerca, cercare, ricerca", secret: "carta di credito, numero carta, numero della carta, codice di sicurezza, codice di verifica, parola d'ordine",
                   stop: "fermati, ferma, basta, annulla, smetti, smettila", wait: "aspetta, aspetta un attimo, un attimo, un momento, un secondo, pausa", go: "continua, prosegui, vai avanti, riprendi", thanks: "grazie, grazie mille", off: "smetti di ascoltare, spegni il microfono, disattiva il microfono",
                   open: "apri, aprire, avvia, lancia", small: "il, lo, la, l, i, gli, le, mi, per, favore, app, pagina", speak: "passa, parla, cambia", english: "inglese"),
        .pt: Words(say: "sim, envia, apaga, compra, publica, confirma", yes: "sim, claro, ok, pode", no: "não, nao, cancela, nunca", but: "mas, muda, melhor, antes",
                   send: "enviar, envia, envie, enviado, manda, mandar, mande, reenviar, encaminhar, responder", delete: "elimin*, apagar, apaga, apague, excluir, exclui, exclua, remover, remova, esvaziar, descartar", buy: "comprar, compra, compre, pagar, paga, pague, pagamento, encomendar, encomenda, fazer pedido, finalizar pedido, transferir, transferência, reservar, reserva, doar",
                   post: "publicar, publica, publique, postar, poste, tuitar, comentar", confirm: "confirm*, assinar, submeter", risky: "iniciar sessão, terminar sessão, entrar, sair, registar, cadastr*, subscrever, inscrever*, instalar, desinstalar, aceitar, autorizar, permitir, partilhar, compartilhar, convidar, redefinir",
                   more: "continuar, seguinte, próximo, avançar, concluído, concluir, guardar, salvar, substituir, aceitar", search: "pesquis*, procurar, buscar", secret: "senha, palavra-passe, palavra passe, cartao de cr, numero do cartao, codigo de seguranca, codigo de verificacao",
                   stop: "para, pare, chega, basta, cancela, cancele", wait: "espera, espere, espera um pouco, um momento, um segundo, pausa", go: "continua, continue, segue", thanks: "obrigado, obrigada, muito obrigado", off: "para de ouvir, pare de ouvir, desliga o microfone, desligue o microfone",
                   open: "abre, abra, abrir, inicia, inicie", small: "o, a, os, as, me, por, favor, app, aplicação, aplicativo, página", speak: "muda, mude, fala, fale", english: "inglês, inglesa"),
        .nl: Words(say: "ja, verstuur, verwijder, koop, plaats, bevestig", yes: "ja, jazeker, oké, prima, graag", no: "nee, niet, geen, annuleer, nooit", but: "maar, verander, liever",
                   send: "verstuur*, versturen, verzend*, verzenden, stuur, sturen, zend, beantwoorden, doorsturen", delete: "verwijder*, wissen, wis, leegmaken, weggooien", buy: "koop, kopen, betaal*, betalen, betaling, bestel*, afrekenen, overmaken, overboeken, boek nu, reserveer*, reserveren, doneer*, doneren",
                   post: "plaats, plaatsen, publice*, reageren", confirm: "bevestig*, indienen, ondertekenen", risky: "inloggen, uitloggen, aanmelden, afmelden, registreren, registreer, abonneren, abonneer, installeren, installeer, accepteren, accepteer, akkoord, toestaan, delen, uitnodigen, herstellen",
                   more: "doorgaan, verder, volgende, klaar, gereed, bewaar, opslaan, vervang, vervangen", search: "zoek*", secret: "wachtwoord, kaartnummer, creditcard, beveiligingscode, verificatiecode",
                   stop: "stoppen, hou op, houd op, genoeg, annuleer, ophouden", wait: "wacht, wacht even, even wachten, momentje, een moment, pauze", go: "ga door, doorgaan, verder, ga verder", thanks: "bedankt, dank je, dank je wel", off: "stop met luisteren, zet de microfoon uit, microfoon uit",
                   open: "open, openen, start", small: "de, het, een, mij, me, alsjeblieft, app, pagina, even", speak: "schakel, praat, spreek", english: "engels, engelse"),
        .pl: Words(say: "tak, wyślij, usuń, kup, opublikuj, potwierdź", yes: "tak, jasne, dobrze, ok, pewnie", no: "nie, anuluj, nigdy", but: "ale, zmień, raczej, zamiast",
                   send: "wyślij, wysłać, wysyłaj, wyślijcie, prześlij, przekaż, odpowiedz", delete: "usuń, usunąć, usuwa*, skasuj, kasuj, opróżnij, odrzuć", buy: "kup, kupić, kupuj*, kupuję, zapłać, zapłacić, zapłat*, płać, płatność, płacę, zamów, zamówić, zamawiam, przelej, przelew, zarezerwuj, rezerwuj, wpłać",
                   post: "opublikuj, publikuj, opublikować, skomentuj", confirm: "potwierdź, potwierdzić, potwierdzam, zatwierdź, zatwierdzić, podpisz", risky: "zaloguj, wyloguj, zarejestruj, zapisz się, subskrybuj, zainstaluj, instaluj, odinstaluj, akceptuj, zaakceptuj, akceptuję, zgadzam, zezwól, udostępnij, zaproś, zresetuj",
                   more: "kontynuuj, dalej, następny, gotowe, zapisz, zastąp, zamień", search: "szuka*, wyszuk*", secret: "hasło, hasła, haslo, numer karty, karta kredytowa, kod bezpieczenstwa, kod weryfikacyjny",
                   stop: "przestań, zatrzymaj, zatrzymaj się, dość, wystarczy, anuluj", wait: "poczekaj, czekaj, zaczekaj, chwila, chwileczkę, pauza", go: "kontynuuj, dalej, rób dalej", thanks: "dziękuję, dzięki, dziękuję bardzo", off: "przestań słuchać, wyłącz mikrofon, nie słuchaj",
                   open: "otwórz, otworzyć, uruchom, włącz", small: "mi, proszę, aplikację, program, stronę", speak: "przełącz, mów, przejdź", english: "angielski, angielsku, angielskiego"),
        .cs: Words(say: "ano, odešli, smaž, kup, zveřejni, potvrď", yes: "ano, jo, jasně, dobře, ok", no: "ne, zruš, nikdy", but: "ale, změň, raději, radši, místo",
                   send: "odešli, odeslat, odesílat, pošli, poslat, pošlete, přeposlat, odpovědět", delete: "smaž*, smazat, smazání, vymaž, vymazat, odstran*, vysypat, zahodit", buy: "kup, koupit, zakoupit, nakoupit, zaplať, zaplatit, platba, platbu, objednej, objednat, objednávk*, převést, rezervovat, rezervuj, darovat",
                   post: "zveřejni, zveřejnit, publikovat, publikuj, komentovat", confirm: "potvrď, potvrdit, potvrzuji, podepsat, odevzdat", risky: "přihlásit, odhlásit, přihlášení, registrovat, zaregistrovat, odebírat, předplatit, instalovat, nainstalovat, odinstalovat, přijmout, souhlasím, povolit, sdílet, pozvat, obnovit",
                   more: "pokračovat, další, hotovo, uložit, nahradit", search: "hled*, vyhled*", secret: "heslo, hesla, cislo karty, platebni karta, bezpecnostni kod, overovaci kod",
                   stop: "zastav, přestaň, dost, stačí, zruš to, zastav to", wait: "počkej, počkej chvíli, moment, chvilku, pauza", go: "pokračuj, dál, jeď dál", thanks: "děkuji, díky, děkuju", off: "přestaň poslouchat, vypni mikrofon, neposlouchej",
                   open: "otevři, otevřít, spusť, zapni", small: "mi, prosím, aplikaci, program, stránku", speak: "přepni, mluv, přejdi", english: "angličtiny, angličtinu, anglicky"),
        .sk: Words(say: "áno, odošli, zmaž, kúp, zverejni, potvrď", yes: "áno, hej, jasné, dobre, ok", no: "nie, zruš, nikdy", but: "ale, zmeň, radšej, namiesto",
                   send: "odošli, odoslať, pošli, poslať, pošlite, preposlať, odpovedať", delete: "zmaž*, zmazať, vymaž, vymazať, odstrán*, odstraniť, vysypať, zahodiť", buy: "kúp, kúpiť, zakúpiť, nakúpiť, zaplať, zaplatiť, platba, platbu, objednaj, objednať, objednávk*, previesť, rezervovať, rezervuj, darovať",
                   post: "zverejni, zverejniť, publikovať, publikuj, komentovať", confirm: "potvrď, potvrdiť, potvrdzujem, podpísať, odovzdať", risky: "prihlásiť, odhlásiť, prihlásenie, registrovať, zaregistrovať, odoberať, predplatiť, inštalovať, nainštalovať, odinštalovať, prijať, súhlasím, povoliť, zdieľať, pozvať, obnoviť",
                   more: "pokračovať, ďalej, ďalší, hotovo, uložiť, nahradiť", search: "hľad*, vyhľad*", secret: "heslo, hesla, cislo karty, platobna karta, bezpecnostny kod, overovaci kod",
                   stop: "zastav, prestaň, dosť, stačí, zruš to, zastav to", wait: "počkaj, počkaj chvíľu, moment, chvíľu, pauza", go: "pokračuj, ďalej, choď ďalej", thanks: "ďakujem, vďaka, ďakujem pekne", off: "prestaň počúvať, vypni mikrofón, nepočúvaj",
                   open: "otvor, otvoriť, spusti, zapni", small: "mi, prosím, aplikáciu, program, stránku", speak: "prepni, hovor, prejdi", english: "angličtiny, angličtinu, anglicky"),
        .ro: Words(say: "da, trimite, șterge, cumpără, publică, confirmă", yes: "da, sigur, bine, ok", no: "nu, anulează, niciodată", but: "dar, schimbă, mai bine",
                   send: "trimite, trimiteți, trimitere, trimis, retrimite, redirecționează, răspunde", delete: "șterge, ștergeți, ștergere, elimină, eliminare, elimina, golește, renunță", buy: "cumpără, cumpărați, cumpăr, plătește, plătiți, plată, plata, comandă, comandați, comanda, transferă, rezervă, rezervați, donează",
                   post: "publică, publicați, publicare, postează, comentează", confirm: "confirm*, semnează, semnați", risky: "conectare, conectează, autentificare, deconectare, înregistr*, abonează, abonare, instalează, instalare, dezinstalează, acceptă, accept, permite, partajează, distribuie, invită, resetează",
                   more: "continuă, continuați, următorul, înainte, gata, terminat, salvează, salvare, înlocuiește", search: "căuta*, caută", secret: "parola, numarul cardului, card de credit, cod de securitate, cod de verificare",
                   stop: "oprește, oprește te, destul, ajunge, gata, anulează", wait: "așteaptă, așteaptă puțin, stai, stai puțin, un moment, o secundă, pauză", go: "continuă, mergi mai departe, mai departe", thanks: "mulțumesc, mersi, mulțumesc mult", off: "nu mai asculta, oprește microfonul, închide microfonul",
                   open: "deschide, deschideți, pornește, lansează", small: "mi, te, rog, aplicația, programul, pagina", speak: "treci, vorbește, schimbă", english: "engleză, engleza"),
        .hu: Words(say: "igen, küldd el, töröld, vedd meg, tedd közzé, erősítsd meg", yes: "igen, persze, jó, rendben, ok", no: "nem, ne, mégse, soha", but: "de, inkább, változtasd, helyette",
                   send: "küld*, elküld*, továbbít*, válasz", delete: "töröl*, törlés*, töröld, eltávolít*, ürítés, elvetés", buy: "vásárl*, vásárol*, vedd, megveszem, megvesz, vétel, fizet*, kifizet*, megrendel*, rendelés, rendeld, átutal*, utalás, foglal*, adományoz*",
                   post: "közzé*, közzététel, tedd, publikál*, posztol*", confirm: "erősít*, megerősít*, jóváhagy*, beküld*, aláír*", risky: "bejelentkez*, kijelentkez*, belépés, regisztr*, feliratkoz*, leiratkoz*, telepít*, elfogad*, engedélyez*, megoszt*, meghív*, visszaállít*",
                   more: "tovább, folytatás, következő, kész, mentés, csere", search: "keres*", secret: "jelszo, kartyaszam, bankkartya, biztonsagi kod, ellenorzo kod",
                   stop: "állj, állj le, hagyd abba, elég, mégse", wait: "várj, várj egy kicsit, egy pillanat, szünet", go: "folytasd, tovább, mehet tovább", thanks: "köszönöm, köszi, köszönöm szépen", off: "ne figyelj, kapcsold ki a mikrofont, ne hallgass",
                   open: "nyisd, nyisd meg, indítsd, indítsd el", small: "a, az, meg, el, kérlek, nekem, alkalmazást, oldalt", speak: "válts, beszélj, kapcsolj", english: "angol, angolra, angolul"),
        .sv: Words(say: "ja, skicka, radera, köp, publicera, bekräfta", yes: "ja, jo, japp, visst, okej", no: "nej, inte, ingen, avbryt, aldrig", but: "men, ändra, hellre, istället",
                   send: "skicka, skicka in, skickat, sänd, sända, vidarebefordra, svara", delete: "radera, raderas, ta bort, släng, töm, kasta, avinstallera", buy: "köp, köpa, betala, betalning, beställ, beställa, beställning, överför, överföring, boka, reservera, skänk, donera",
                   post: "publicera, publicerar, posta, kommentera", confirm: "bekräfta, bekräftar, godkänn, signera, underteckna", risky: "logga, inloggning, registrera, prenumerera, installera, acceptera, tillåt, dela, bjud, återställ",
                   more: "fortsätt, nästa, klar, klart, färdig, spara, ersätt", search: "sök, sökning, sökfält, sökord", secret: "losenord, kortnummer, kreditkort, sakerhetskod, verifieringskod",
                   stop: "stoppa, sluta, avbryt, räcker, det räcker, nog", wait: "vänta, vänta lite, ett ögonblick, paus", go: "fortsätt, kör vidare, gå vidare", thanks: "tack, tack så mycket", off: "sluta lyssna, stäng av mikrofonen",
                   open: "öppna, starta", small: "mig, åt, tack, appen, programmet, sidan, upp", speak: "byt, prata, tala, växla", english: "engelska"),
        .da: Words(say: "ja, send, slet, køb, udgiv, bekræft", yes: "ja, jo, jep, selvfølgelig, okay", no: "nej, ikke, ingen, annuller, aldrig", but: "men, ændr, hellere, i stedet",
                   send: "send, sende, sendt, videresend, besvar, svar", delete: "slet, slette, slettes, fjern, fjerne, tøm, kassér, afinstaller", buy: "køb, købe, betal, betale, betaling, bestil, bestille, bestilling, overfør, overførsel, book, reserver, doner",
                   post: "udgiv, udgive, offentliggør, slå op, opslå, kommenter", confirm: "bekræft, bekræfte, godkend, indsend, underskriv", risky: "log ind, log ud, logge, tilmeld, afmeld, registrer, abonner, installer, accepter, tillad, del, inviter, nulstil",
                   more: "fortsæt, næste, færdig, udført, gem, erstat", search: "søg, søgning, søgefelt, søgeord", secret: "adgangskode, kodeord, kortnummer, kreditkort, sikkerhedskode, bekræftelseskode",
                   stop: "stop, hold op, nok, det er nok, annuller", wait: "vent, vent lidt, et øjeblik, pause", go: "fortsæt, gå videre, kør videre", thanks: "tak, mange tak, tusind tak", off: "hold op med at lytte, sluk mikrofonen, sluk for mikrofonen",
                   open: "åbn, åbne, start", small: "mig, for, tak, appen, programmet, siden", speak: "skift, tal, snak", english: "engelsk"),
        .nb: Words(say: "ja, send, slett, kjøp, publiser, bekreft", yes: "ja, jo, jepp, selvfølgelig, okei", no: "nei, ikke, ingen, avbryt, aldri", but: "men, endre, heller, i stedet",
                   send: "send, sende, sendt, videresend, svar", delete: "slett, slette, slettes, fjern, fjerne, tøm, forkast, avinstaller", buy: "kjøp, kjøpe, betal, betale, betaling, bestill, bestille, bestilling, overfør, overføring, reserver, doner",
                   post: "publiser, publisere, legg ut, kommenter", confirm: "bekreft, bekrefte, godkjenn, signer", risky: "logg inn, logg ut, logge, registrer, abonner, installer, godta, aksepter, tillat, del, inviter, tilbakestill",
                   more: "fortsett, neste, ferdig, lagre, erstatt", search: "søk*", secret: "passord, kortnummer, kredittkort, sikkerhetskode, bekreftelseskode",
                   stop: "stopp, slutt, hold opp, nok, det holder, avbryt", wait: "vent, vent litt, et øyeblikk, pause", go: "fortsett, gå videre, kjør videre", thanks: "takk, tusen takk, mange takk", off: "slutt å lytte, slå av mikrofonen, skru av mikrofonen",
                   open: "åpne, start", small: "meg, for, takk, appen, programmet, siden, opp", speak: "bytt, snakk", english: "engelsk"),
        .fi: Words(say: "kyllä, lähetä, poista, osta, julkaise, vahvista", yes: "kyllä, joo, juu, selvä, ok", no: "ei, älä, peruuta, peru, koskaan", but: "mutta, vaihda, mieluummin, muuta",
                   send: "lähetä, lähetetään, lähetys, välitä, vastaa", delete: "poista, poistetaan, poistaminen, hävitä, tyhjennä, hylkää", buy: "osta, ostaa, maksa, maksaa, maksu, tilaa, tilaus, siirrä rahaa, tilisiirto, varaa, lahjoita",
                   post: "julkaise, julkaista, kommentoi", confirm: "vahvista, vahvistaa, hyväksy, allekirjoita", risky: "kirjaudu, kirjautuminen, rekisteröidy, asenna, salli, jaa, kutsu, palauta, liity",
                   more: "jatka, seuraava, valmis, tallenna, korvaa", search: "haku, etsi, hae, hakusana", secret: "salasana, kortin numero, luottokort, turvakoodi, vahvistuskoodi",
                   stop: "seis, lopeta, pysähdy, riittää, peruuta", wait: "odota, odota hetki, hetkinen, tauko", go: "jatka, jatka vain, jatka eteenpäin", thanks: "kiitos, kiitti, kiitos paljon", off: "lopeta kuuntelu, sammuta mikrofoni, älä kuuntele",
                   open: "avaa, käynnistä", small: "minulle, kiitos, sovellus, sivu, ohjelma", speak: "vaihda, puhu", english: "englanti, englantiin, englantia, englanniksi"),
        .et: Words(say: "jah, saada, kustuta, osta, postita, kinnita", yes: "jah, jaa, muidugi, hea, ok", no: "ei, ära, tühista, mitte", but: "aga, muuda, pigem, hoopis",
                   send: "saada, saatma, saadetud, edasta, vasta", delete: "kustuta, kustutada, eemalda, tühjenda, loobu", buy: "osta, ostma, maksa, maksma, makse, telli, tellimus, kanna üle, broneeri, anneta",
                   post: "postita, avalda, kommenteeri", confirm: "kinnita, kinnitan, allkirjasta, esita", risky: "logi, registreeru, registreeri, installi, desinstalli, nõustu, nõustun, luba, jaga, kutsu, lähtesta",
                   more: "jätka, järgmine, edasi, valmis, salvesta, asenda", search: "otsi*", secret: "parool, kaardi number, krediitkaar, turvakood, kinnituskood",
                   stop: "peatu, lõpeta, aitab, seis, tühista", wait: "oota, oota natuke, üks hetk, paus", go: "jätka, edasi, mine edasi", thanks: "aitäh, tänan, suur tänu", off: "ära kuula, lülita mikrofon välja, lõpeta kuulamine",
                   open: "ava, avada, käivita", small: "mulle, palun, rakendus, leht, programm", speak: "lülitu, räägi, vaheta", english: "inglise"),
        .lv: Words(say: "jā, nosūti, izdzēs, pērc, publicē, apstiprini", yes: "jā, protams, labi, ok", no: "nē, nevajag, atcel, nekad", but: "bet, nomaini, labāk",
                   send: "nosūti, nosūtīt, sūti, sūtīt, pārsūti, pārsūtīt, atbildēt", delete: "dzēs*, izdzēs*, noņemt, noņem, iztukšot, atmest", buy: "pērc, pirkt, nopirkt, maksā, maksāt, samaksāt, apmaksāt, maksājums, pasūti, pasūtīt, pasūtījums, pārskaitīt, rezervēt, ziedot",
                   post: "publicē, publicēt, komentēt", confirm: "apstiprini, apstiprināt, apstiprinu, iesniegt, parakstīt", risky: "pieteikties, pierakstīties, izrakstīties, ielogoties, reģistrēties, abonēt, instalēt, atinstalēt, piekrītu, piekrist, pieņemt, atļaut, kopīgot, dalīties, uzaicināt, atiestatīt",
                   more: "turpināt, tālāk, nākamais, gatavs, gatavs, saglabāt, aizstāt", search: "meklē*", secret: "parole, kartes numurs, drosibas kods",
                   stop: "apstājies, beidz, pietiek, atcel", wait: "pagaidi, pagaidi mazliet, vienu mirkli, pauze", go: "turpini, tālāk, dari tālāk", thanks: "paldies, liels paldies", off: "beidz klausīties, izslēdz mikrofonu, neklausies",
                   open: "atver, atvērt, palaid", small: "man, lūdzu, lietotni, lapu, programmu", speak: "pārslēdzies, pārslēdz, runā", english: "angļu, angliski"),
        .lt: Words(say: "taip, siųsk, ištrink, pirk, paskelbk, patvirtink", yes: "taip, gerai, jo, žinoma, tvirtinu, patvirtinu, ok", no: "ne, nene, nereikia, nebereikia, nenoriu, atšauk, palauk, nedaryk, nesiųsk, neišsiųsk, neištrink, netrink, nepirk, nemokėk, neskelbk, nespausk, nepatvirtink, niekada", but: "bet, pakeisk, pataisyk, geriau, vietoj",
                   send: "siųst*, siųsk*, siunt*, siunč*, išsių*, išsiunt*, nusių*, nusiunt*, persių*, persiunt*, pasių*, pasiunt*, atsakyti", delete: "ištrin*, trinti, trink, trina, pašalin*, šalinti, naikin*, panaikin*, ištuštin*, išmest*, išmesk", buy: "pirkt*, pirki*, pirk, nupirk*, mokėt*, mokėj*, mokėk, sumokė*, apmokė*, įsigy*, užsaky*, užsisaky*, rezervuo*, pervest*, pervesk, pervedim*, pavedim*, aukoti, paaukoti, paremti",
                   post: "skelbt*, skelbk, paskelb*, publikuo*, viešint*, paviešin*, komentuo*", confirm: "patvirtin*, tvirtin*, pateikti, pasirašy*", risky: "atsisiųst*, sutinku, sutikti, leisti, leidžiu, prisijung*, atsijung*, registruo*, prenumeruo*, atsisaky*, diegti, įdiegti, išdiegti, bendrinti, dalintis, dalytis, pasidalin*, pakviesti, kviesti, atstatyti, blokuoti, formatuoti",
                   more: "tęsti, tęsk, toliau, atlikta, išsaugoti, neišsaugoti, pakeisti, gerai", search: "iešk*, paiešk*, surasti, adresas", secret: "slaptažod, kortelės numer, kreditinė kortel, asmens kod, vienkartin, patvirtinimo kod",
                   stop: "stok, sustok, stabdyk, sustabdyk, nustok, baik, užteks, užtenka, gana, nutrauk, viską stabdyk", wait: "palauk, palauk truputį, palauk minutę, palauk sekundę, luktelk, pristabdyk, pauzė, daryk pauzę", go: "tęsk, tęsk toliau, tęsk darbą, gali tęsti, dirbk toliau, daryk toliau, toliau", thanks: "ačiū, dėkui, dėkoju, labai ačiū, ačiū labai, gerai ačiū, supratau ačiū", off: "nustok klausyti, nustok klausytis, nebeklausyk, nesiklausyk, išjunk mikrofoną",
                   open: "atidaryk, atidaryti, atverk, paleisk, įjunk", small: "man, prašau, dabar, programą, programėlę, puslapį, svetainę", speak: "perjunk, persijunk, kalbėk", english: "anglų, angliškai, anglišką"),
        .hr: Words(say: "da, pošalji, izbriši, kupi, objavi, potvrdi", yes: "da, naravno, dobro, može, ok", no: "ne, nemoj, odustani, nikad", but: "ali, promijeni, radije, umjesto",
                   send: "pošalji, poslati, šalji, slanje, proslijedi, odgovori", delete: "izbriši, izbrisati, briši, obriši, ukloni, ukloniti, isprazni, odbaci", buy: "kupi, kupiti, plati, platiti, plaćanje, naruči, naručiti, narudžb*, prenesi, rezerviraj, doniraj",
                   post: "objavi, objaviti, komentiraj", confirm: "potvrdi, potvrditi, potvrđujem, predaj, potpiši", risky: "prijavi, prijava, odjavi, odjava, registriraj, registracija, pretplati, instaliraj, deinstaliraj, prihvati, prihvaćam, slažem, dopusti, dozvoli, podijeli, pozovi, resetiraj",
                   more: "nastavi, dalje, sljedeće, gotovo, spremi, zamijeni", search: "traži, tražilica, pretraž*, pretrag*", secret: "lozink, zaporka, broj kartice, kreditna kartica, sigurnosni kod",
                   stop: "stani, prestani, dosta, dovoljno, zaustavi, odustani", wait: "čekaj, pričekaj, samo malo, trenutak, pauza", go: "nastavi, dalje, idi dalje", thanks: "hvala, hvala ti, hvala lijepa", off: "prestani slušati, isključi mikrofon, ne slušaj",
                   open: "otvori, otvoriti, pokreni", small: "mi, molim, te, aplikaciju, stranicu, program", speak: "prebaci, pričaj, govori", english: "engleski, engleskom"),
        .tr: Words(say: "evet, gönder, sil, satın al, paylaş, onayla", yes: "evet, tamam, olur, tabii", no: "hayır, yok, değil, vazgeç, iptal, gönderme, silme, alma, paylaşma, yayınlama, onaylama, istemiyorum", but: "ama, değiştir, onun yerine",
                   send: "gönder, gönderin, gönderiliyor, göndermek, yolla, ilet, yanıtla", delete: "sil, silin, silmek, silinsin, silinecek, kaldır, kaldırın, temizle", buy: "satın, satın al, öde, ödeme, ödemeyi, ödeyin, sipariş, havale, rezervasyon, bağış",
                   post: "yayınla, yayımla, paylaş, paylaşın", confirm: "onayla, onaylıyorum, onaylayın, doğrula, imzala", risky: "giriş, oturum, kaydol, üye, abone, yükle, kur, kabul, izin, davet, sıfırla",
                   more: "devam, devam et, ileri, sonraki, bitti, kaydet, değiştir", search: "ara, arama, arayın", secret: "sifre, parola, kart numarasi, guvenlik kodu, dogrulama kodu",
                   stop: "dur, durdur, yeter, iptal, bırak, vazgeç", wait: "bekle, biraz bekle, bir dakika, bir saniye, duraklat", go: "devam, devam et, sürdür", thanks: "teşekkürler, sağ ol, teşekkür ederim", off: "dinlemeyi bırak, mikrofonu kapat, dinleme",
                   open: "aç, başlat", small: "bana, lütfen, uygulamasını, sayfasını", speak: "geç, konuş", english: "ingilizceye, ingilizce"),
        .el: Words(say: "ναι, στείλε, διάγραψε, αγόρασε, δημοσίευσε, επιβεβαίωσε", yes: "ναι, βέβαια, εντάξει, οκ", no: "όχι, μη, μην, δεν, άκυρο, ακύρωσε, ποτέ", but: "αλλά, άλλαξε, καλύτερα",
                   send: "στείλ*, αποστολ*, προώθηση, απάντηση", delete: "διαγρ*, διάγρ*, σβήσ*, κατάργηση, αφαίρεση, άδειασμα, απόρριψη", buy: "αγορ*, αγόρ*, πληρω*, πλήρω*, παραγγ*, παράγγ*, μεταφορά χρημάτων, κράτηση, δωρεά",
                   post: "δημοσίευ*, δημοσιεύ*, σχολίασε", confirm: "επιβεβαί*, υποβολή, υπογραφή", risky: "σύνδεση, αποσύνδεση, εγγραφή, συνδρομή, εγκατάσταση, απεγκατάσταση, αποδοχή, αποδέχομαι, συμφωνώ, κοινή, κοινοποίηση, πρόσκληση, επαναφορά",
                   more: "συνέχεια, επόμενο, τέλος, έτοιμο, αποθήκευση, αντικατάσταση", search: "αναζητ*, αναζήτ*", secret: "κωδικ, κωδικό, αριθμος καρτας, αριθμός κάρτας, πιστωτικ",
                   stop: "σταμάτα, σταμάτησε, φτάνει, αρκεί, άκυρο", wait: "περίμενε, περίμενε λίγο, μια στιγμή, παύση", go: "συνέχισε, συνέχεια, προχώρα", thanks: "ευχαριστώ, ευχαριστώ πολύ", off: "σταμάτα να ακούς, κλείσε το μικρόφωνο, μην ακούς",
                   open: "άνοιξε, ξεκίνα, εκκίνησε", small: "το, τη, την, τον, μου, παρακαλώ, εφαρμογή, σελίδα", speak: "άλλαξε, μίλα, γύρνα", english: "αγγλικά, αγγλικη"),
        .bg: Words(say: "да, изпрати, изтрий, купи, публикувай, потвърди", yes: "да, добре, разбира, ок", no: "не, недей, отказ, откажи, никога", but: "но, промени, по-добре, вместо",
                   send: "изпра*, прати, препрати, препращане, отговори", delete: "изтри*, премахни, премахване, изпразни, отхвърли", buy: "купи, купете, купува*, закупи, плати, платете, плащан*, поръча*, поръчк*, преведи пари, превод на пари, резервира*, дари",
                   post: "публикув*, коментирай", confirm: "потвърд*, подпиши, подай", risky: "вход, влез, влезте, изход, излез, регистр*, абонир*, инсталир*, деинсталир*, приеми, приемам, съгласен, съгласявам, разреши, сподели, споделяне, покани, нулирай",
                   more: "продължи, напред, следващ, готово, запази, замени", search: "търс*", secret: "парол, номер на карта, номер на картата, кредитна карта, код за сигурност",
                   stop: "спри, стига, достатъчно, отказ, престани", wait: "чакай, изчакай, почакай, един момент, момент, пауза", go: "продължи, продължавай, давай нататък", thanks: "благодаря, мерси, много благодаря", off: "спри да слушаш, изключи микрофона, не слушай",
                   open: "отвори, отворете, стартирай, пусни", small: "ми, моля, приложението, страницата, програмата", speak: "превключи, говори, премини", english: "английски"),
        .ru: Words(say: "да, отправь, удали, купи, опубликуй, подтверди", yes: "да, ага, конечно, хорошо, ок", no: "нет, не, отмена, отмени, никогда", but: "но, измени, лучше, вместо",
                   send: "отправ*, отошли, пошли, послать, переслать, перешли, ответить", delete: "удал*, сотри, стереть, очистить, отклонить", buy: "купи, купить, покупк*, оплат*, заплат*, платить, плати, платеж*, заказ*, перевести деньги, перевод денег, заброниров*, бронировать, пожертв*",
                   post: "опубликов*, опублику*, публиков*, запостить, комментировать", confirm: "подтверд*, подтвержд*, подписать", risky: "войти, вход, выйти, выход, регистр*, зарегистр*, подписаться, отписаться, установить, принять, принимаю, согласен, согласиться, разрешить, поделиться, пригласить, сбросить",
                   more: "продолжить, далее, дальше, следующий, готово, сохранить, заменить", search: "поиск*, искать, найти", secret: "парол, номер карт, кредитная карта, код безопасности, код подтверждения",
                   stop: "стоп, остановись, останови, хватит, прекрати, отмена, достаточно", wait: "подожди, погоди, подожди минуту, минутку, секунду, пауза", go: "продолжай, продолжи, дальше, давай дальше", thanks: "спасибо, большое спасибо, благодарю", off: "не слушай, перестань слушать, выключи микрофон",
                   open: "открой, открыть, запусти, включи", small: "мне, пожалуйста, приложение, страницу, программу, сайт", speak: "переключись, переключи, говори, перейди", english: "английский, английском"),
        .uk: Words(say: "так, надішли, видали, купи, опублікуй, підтвердь", yes: "так, ага, звісно, добре, ок", no: "ні, не, скасуй, скасувати, ніколи", but: "але, зміни, краще, замість",
                   send: "надішл*, надісл*, надсила*, відправ*, відішли, пошли, переслати, відповісти", delete: "видал*, вилуч*, зітри, стерти, очистити, відхилити", buy: "купи, купити, придба*, сплат*, оплат*, заплат*, платіж, замов*, переказ, переказати, заброню*, бронювати, пожертв*",
                   post: "опубліку*, публіку*, коментувати", confirm: "підтверд*, підписати, подати", risky: "увійти, вхід, вийти, вихід, реєстр*, зареєстр*, підписатися, відписатися, встановити, інсталювати, прийняти, приймаю, погоджуюсь, погоджуюся, згоден, дозволити, поділитися, запросити, скинути",
                   more: "продовжити, далі, наступний, готово, зберегти, замінити", search: "пошук*, шукати, знайти", secret: "парол, номер карт, кредитна картка, код безпеки, код підтвердження",
                   stop: "стоп, зупинись, зупини, досить, припини, скасуй", wait: "почекай, зачекай, чекай, хвилинку, секунду, пауза", go: "продовжуй, далі, давай далі", thanks: "дякую, спасибі, дуже дякую", off: "не слухай, перестань слухати, вимкни мікрофон",
                   open: "відкрий, відкрити, запусти, увімкни", small: "мені, будь, ласка, програму, сторінку, сайт", speak: "перемкнись, перемкни, говори, перейди", english: "англійську, англійською, англійська"),
        .ar: Words(say: "نعم, أرسل, احذف, اشتر, انشر, أكد", yes: "نعم, أيوه, ايوا, أجل, حسنا, تمام", no: "لا, لأ, ألغ, الغاء, أبدا, ليس, مش", but: "لكن, بس, غير, بدلا",
                   send: "أرسل*, إرسال, ارسال, ابعت, ابعث, رد, إعادة توجيه", delete: "احذف*, حذف, امسح*, مسح, إزالة, ازالة, إفراغ, تجاهل", buy: "اشتر*, شراء, ادفع*, دفع, الدفع, اطلب, طلب الآن, إتمام الطلب, تحويل الأموال, احجز, حجز, تبرع",
                   post: "انشر*, نشر, علق", confirm: "أكد, تأكيد, أؤكد, التأكيد, تقديم, توقيع", risky: "تسجيل, الدخول, الخروج, اشترك, اشتراك, تثبيت, موافق, أوافق, قبول, السماح, سماح, مشاركة, دعوة, إعادة تعيين",
                   more: "متابعة, التالي, تم, حفظ, استبدال, استمرار", search: "بحث, ابحث", secret: "كلمة المرور, كلمة السر, كلمه المرور, رقم البطاقة, رمز الأمان, رمز التحقق",
                   stop: "توقف, قف, كفى, خلاص, يكفي, ألغ", wait: "انتظر, استنى, لحظة, ثانية, مهلا", go: "تابع, استمر, كمل, أكمل", thanks: "شكرا, شكرا لك, شكرا جزيلا", off: "توقف عن الاستماع, أغلق الميكروفون, لا تستمع",
                   open: "افتح, شغل, ابدأ", small: "لي, من, فضلك, تطبيق, صفحة, موقع, برنامج", speak: "انتقل, تكلم, تحدث, حول", english: "الإنجليزية, الانجليزية, انجليزي"),
        .ja: Words(say: "はい, 送信, 削除, 購入, 投稿, 確定", yes: "はい*, ええ, うん, いいよ, いいですよ, オーケー, 了解, お願い", no: "いいえ, いや, だめ, ダメ, やめて, やめ, キャンセル, 取り消し, 取消, しないで, ないで, しない, いらない, 不要, 待って, まだ", but: "でも, けど, 代わりに, かわりに, 変更, 変えて, 直して, 修正, じゃなくて, ではなく",
                   send: "*送信*, 送る, 送って, 返信, 返信する, *転送*", delete: "*削除*, *消去*, 消す, 消して, 取り除く, 破棄, 破棄する, 空にする, *を空にする*, *アンインストール*", buy: "*購入*, *注文*, *支払*, *決済*, 買う, 買って, 予約, 予約する, *予約を確定*, *振込*, *振り込*, *送金*, 寄付, 寄付する, *レジに進む*, *課金*",
                   post: "投稿, 投稿する, 投稿して, 公開, *公開する*, ツイート, ツイートする, ポスト, ポストする, *コメントする*", confirm: "確定, *確定する*, *確定して*, 確認, *承認*, *提出*, *署名*, *申し込*, *申込*", risky: "ログイン*, ログアウト*, サインイン*, サインアウト*, *登録*, *インストール*, *同意*, *許可*, *共有*, *招待*, *リセット*, *解約*",
                   more: "続ける, 続行, 次へ, 次, 完了, 保存, 保存する, 置き換える, はい", search: "*検索*, *探す*", secret: "パスワード, 暗証番号, カード番号, セキュリティコード, 認証コード, 確認コード",
                   stop: "ストップ, 止めて, 止まって, 止まれ, やめて, やめ, 中止, 中止して, 停止, もういい, もういいよ, キャンセル", wait: "待って, ちょっと待って, 待ってください, 少し待って, 一時停止", go: "続けて, 続けてください, 続き, 続行, 再開, 再開して, 進めて", thanks: "ありがとう, ありがとうございます, どうも", off: "聞くのをやめて, マイクを切って, マイクをオフにして, マイクオフ",
                   open: "開いて, 開く, ひらいて, 起動して, 起動, 立ち上げて, 開けて", small: "ください, してください, して, お願いします, お願い, アプリ, サイト, ページ, って, する, します, を, の, に, へ, て, ね, よ", speak: "切り替えて, 切り替え, 話して, 変えて, 変更して", english: "英語"),
        .ko: Words(say: "네, 보내, 삭제, 구매, 게시, 진행", yes: "네*, 예, 응, 그래, 좋아, 좋아요, 오케이, 맞아, 어", no: "아니, 아니요, 아뇨, 안돼, 하지마, 지마, 지말, 말고, 말아, 안보내, 취소, 싫어, 됐어, 기다려, 잠깐, 아직", but: "근데, 하지만, 대신, 바꿔, 변경, 고쳐, 수정, 전에",
                   send: "보내기*, 보내, 보내줘, 보내세요, 보내주세요, 보내 줘, 전송*, 답장*, 회신, 회신하기, 전달, 전달하기, *재전송*", delete: "*삭제*, 지우기, 지워*, 제거*, 비우기, 폐기, 폐기하기", buy: "*구매하기*, 구매, 구매해*, 구매확정, 구입*, *결제하기*, 결제, 결제해*, *주문하기*, 주문, 주문해*, 사 줘, 사줘, 송금*, 이체*, 예약하기, 예약, 예약해*, 기부하기, 기부, *바로구매*, *바로결제*",
                   post: "게시, 게시하기, 게시해*, 발행, 발행하기, 올리기, 올려줘, 트윗하기, 댓글 달기", confirm: "진행, 진행해*, 진행하기, 확정, 확정하기, 제출*, 승인*, 서명, 서명하기, 확인해*, 신청하기", risky: "로그인*, 로그아웃*, 가입*, 회원가입*, 구독*, 설치*, 동의*, 허용*, 공유*, 초대*, 재설정*, 해지*",
                   more: "확인, 계속, 계속하기, 다음, 완료, 저장, 저장하기, 대치, 대체", search: "*검색*, *찾기*", secret: "비밀번호, 암호, 카드 번호, 카드번호, 보안 코드, 보안코드, 인증번호, 인증 코드",
                   stop: "멈춰, 멈춰줘, 멈춰 줘, 멈춰요, 그만, 그만해, 그만해 줘, 스톱, 스탑, 정지, 중지, 중지해, 취소, 됐어", wait: "기다려, 기다려 줘, 기다려줘, 잠깐, 잠깐만, 잠시만, 잠깐 기다려, 일시정지, 일시 정지", go: "계속, 계속해, 계속해 줘, 계속해줘, 계속하세요, 이어서 해, 다시 시작", thanks: "고마워, 고마워요, 감사합니다, 감사해요", off: "그만 들어, 듣지 마, 마이크 꺼, 마이크 꺼 줘, 마이크 꺼줘",
                   open: "열어, 열어봐, 켜, 실행, 실행해, 열기", small: "주세요, 해줘, 하세요, 할게요, 합니다, 해요, 줘, 줄래, 해, 요, 앱, 사이트, 페이지, 을, 를, 로, 좀", speak: "바꿔, 전환, 말해, 전환해, 변경해", english: "영어"),
        .zh: Words(say: "是的, 发送, 删除, 购买, 发布, 确认", yes: "是的*, 是, 好, 好的*, 好吧, 对, 对的, 行, 可以, 嗯, 没问题, 同意", no: "不, 別, 别, 否, 取消, 算了, 等等, 等一下, 先等, 没有, 停", but: "但是, 但, 不过, 改成, 改一下, 换成, 修改, 之前, 而是, 先",
                   send: "*发送*, *發送*, *傳送*, 发出, 寄出, 寄送, 发, 发吧, 回复, 回覆, *转发*, *轉寄*, *轉發*", delete: "*删除*, *刪除*, 删掉, 刪掉, 清空*, *清除*, *移除*, 丢弃, *抹掉*, *卸载*, *解除安裝*, *倾倒*", buy: "*购买*, *購買*, *付款*, *支付*, *结算*, *結帳*, *结账*, *下单*, *下單*, 买, 买下, 买单, *提交订单*, *转账*, *轉帳*, 预订, *立即预订*, 預訂, 捐款, 捐赠, 打赏, *充值*",
                   post: "*发布*, *發布*, *發佈*, *发表*, *發表*, 发帖, 發文, 发推", confirm: "*确认*, *確認*, *提交*, *签署*, *簽署*, *送出*", risky: "登录*, 登入*, 登出*, 退出登录, 注册*, 註冊*, *订阅*, *訂閱*, *安装*, *安裝*, *同意*, 允许*, 允許*, *分享*, *共享*, *邀请*, *重置*, 接受",
                   more: "确定, 確定, 好, 继续, 繼續, 下一步, 完成, 存储, 保存, 儲存, 替换, 取代", search: "*搜索*, *搜尋*, *查找*, *搜寻*", secret: "密码, 密碼, 卡号, 卡號, 信用卡, 验证码, 驗證碼, 安全码, 安全碼",
                   stop: "停, 停止, 停下, 停下来, 停一下, 别做了, 够了, 不用了, 算了, 取消, 住手", wait: "等等, 等一下, 等一等, 稍等, 等会儿, 暂停, 先等等, 先暂停, 暂停一下", go: "继续, 继续吧, 接着来, 接着做, 继续做, 请继续", thanks: "谢谢, 谢谢你, 多谢, 谢了, 感谢", off: "别听了, 停止收听, 关闭麦克风, 关掉麦克风, 不要听了",
                   open: "打开, 开启, 启动, 运行", small: "请, 帮我, 吧, 一下, 了, 它, 应用, 程序, 网站, 网页, 软件, 到, 为, 用", speak: "切换, 切换成, 换成, 说, 讲, 改用, 改成", english: "英语, 英文"),
    ]
}
