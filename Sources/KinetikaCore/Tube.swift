import Foundation

/// The names of the buttons on the YouTube page. They depend on the language of the page, so they were read from the page itself in each language. In a few languages no ad came, so the names shown during an ad are not confirmed there.
public enum Tube {
    private static func set(_ s: String) -> Set<String> { Set(s.split(separator: "|").map { fold(String($0)) }) }
    /// Without accents, dots and a "..." at the beginning.
    static func fold(_ s: String) -> String { Text.fold(Text.collapse(s)).trimmingCharacters(in: CharacterSet(charactersIn: " .…")) }

    static let play = set("Play|Afspil|Wiedergeben|Esita|Botón de reproducción|Reproducir|Lire|Lecture|Pokreni|Riproduci|Atskaņot|Leisti|Paleisti|Lejátszás|Afspelen|Spill av|Odtwórz|Reproduzir|Redă|Prehrávanie|Prehrať|Toista|Spela upp|Oynat|Přehrát|Αναπαραγωγή|Пускане|Смотреть|Воспроизвести|Відтворити|تشغيل|再生|재생|播放")
    static let pause = set("Pause|Pausieren|Peata|Pausa|Pausar|Pauziraj|Pauze|Pristabdyti|Szüneteltetés|Szünet|Pauzeren|Stopp midlertidig|Wstrzymaj|Întrerupe|Pozastaviť|Keskeytä|Paus|Duraklat|Pozastavit|Παύση|Пауза|Приостановить|Призупинити|إيقاف مؤقت|一時停止|일시중지|暂停|暫停")
    static let skip = set("Spring over|Atla|التخطّي|تخطي|Jäta vahele|スキップ|広告をスキップ|Skip|Skip ad|Skip ads|Überspringen|Saltar|Ignorer|Preskoči|Salta|Izlaist|Praleisti|Kihagyás|Overslaan|Hopp over|Pomiń|Ignorar|Pular|Omite|Preskočiť|Ohita|Hoppa över|Přeskočit|Παράβλεψη|Пропускане|Пропустить|Пропустити|건너뛰기|跳过|略過")
    static let sponsored = set("Sponsoreret|Sponsorlu|إعلان|Sponsitud|Remiama|スポンサー|Sponsored|Gesponsert|Patrocinado|Sponsorisé|Sponzorirano|Sponsorizzato|Sponsorēta|Szponzorált|Gesponsord|Sponset|Sponsorowane|Sponsorizat|Sponzorované|Sponsoroitu|Sponsrad|Sponzorováno|Χορηγούμενο|Спонсорирано|Реклама|스폰서|赞助商广告|贊助商廣告")
    static let center = set("Mit annoncecenter|Reklam Merkezim|مركز إدارة الإعلانات|Minu reklaamikeskus|Mano skelbimų centras|マイ アド センター|My Ad Center|Mein Anzeigen-Center|Mi centro de anuncios|Mes préférences publicitaires|Moj centar za oglase|Il mio centro per gli annunci|Mans reklāmu centrs|Hirdetésközpont|Mijn advertentiecentrum|Mitt annonsesenter|Moje centrum reklam|O meu centro de anúncios|Minha Central de Anúncios|Centrul meu de anunțuri|Moje centrum reklám|Mitt annonscenter|Κέντρο διαφημίσεών μου|Моят център за реклами|Центр управления рекламой|Мій центр реклами|내 광고 센터|我的广告中心|我的廣告中心")
    static let more = set("more|show more|mere|mehr|rohkem|más|afficher plus|plus|više|altro|vairāk|daugiau|rodyti daugiau|továbbiak|meer|mer|więcej|mais|mai multe|viac|lisää|daha fazla|více|περισσότερα|още|ещё|більше|المزيد|もっと見る|더보기|更多|更多內容")
    static let less = set("Show less|Vis mindre|Weniger anzeigen|Kuva vähem|Mostrar menos|Moins|Prikaži manje|Mostra meno|Rādīt mazāk|Rodyti mažiau|Kevesebb|Minder tonen|Pokaż mniej|Afișează mai puțin|Zobraziť menej|Näytä vähemmän|Visa mindre|Daha az göster|Zobrazit méně|Εμφάνιση λιγότερων|Показване на по-малко|Свернуть|Показати менше|عرض محتوى أقل|一部を表示|간략히|收起|只顯示部分資訊")
    static let close = set("Close|Luk|Schließen|Sulge|Cerrar|Fermer|Zatvori|Chiudi|Aizvērt|Uždaryti|Bezárás|Sluiten|Lukk|Zamknij|Fechar|Închide|Zavrieť|Sulje|Stäng|Kapat|Zavřít|Κλείσιμο|Затваряне|Закрыть|Закрити|إغلاق|閉じる|닫기|关闭|關閉")
    /// "Show transcript"; the tab of the panel has a name of its own.
    static let show = set("Show transcript|Vis transskription|Transkript anzeigen|Kuva transkriptsioon|Mostrar transcripción|Afficher la transcription|Prikaz prijepisa|Mostra trascrizione|Rādīt transkripciju|Rodyti transkribuotą tekstą|Átirat megjelenítése|Transcript tonen|Vis transkripsjonen|Wyświetl transkrypcję|Mostrar transcrição|Afișează transcrierea|Zobraziť prepis|Näytä transkriptio|Visa transkription|Transkripti göster|Zobrazit přepis|Εμφάνιση μεταγραφής|Показване на преписа|Показать текст видео|Показати текстову версію|إظهار النص|文字起こしを表示|스크립트 표시|内容转文字|顯示轉錄稿")

    /// The player tells its key too: "Play (k)", "Play keyboard shortcut k", "再生（k）".
    private static func key(_ label: String, _ names: Set<String>) -> Bool {
        let t = fold(label)
        if names.contains(t) { return true }
        guard Text.words(label).last == "k", t.count < 60 else { return false }
        return names.contains { t.hasPrefix($0) && t.dropFirst($0.count).first.map { !$0.isLetter } == true }
    }
    public static func isPlay(_ label: String) -> Bool { key(label, play) }
    /// The button that is shown only while something is playing.
    public static func isPause(_ label: String) -> Bool { key(label, pause) }
    public static func isSkip(_ label: String) -> Bool { label.count < 40 && skip.contains(fold(label)) }
    /// A label that stands on the player only during an ad.
    public static func isAd(_ label: String) -> Bool {
        guard label.count < 40 else { return false }
        let t = fold(label)
        return sponsored.contains(t) || center.contains(t) || sponsored.contains { t.hasPrefix($0 + " ") }
    }
    public static func isMore(_ label: String) -> Bool { label.count < 40 && more.contains(fold(label)) }
    public static func isLess(_ label: String) -> Bool { label.count < 40 && less.contains(fold(label)) }
    public static func isClose(_ label: String) -> Bool { let t = fold(label); return t.count < 40 && (close.contains(t) || t.hasPrefix("close ") || t.hasPrefix("hide ")) }
    public static func isTranscript(_ label: String) -> Bool { label.count < 60 && (show.contains(fold(label)) || fold(label).contains("transcript")) }
}
