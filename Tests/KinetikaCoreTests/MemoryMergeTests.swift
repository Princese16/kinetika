import Foundation
import Testing
@testable import KinetikaCore

@Suite(.serialized) struct MemoryMergeTests {
    init() { Lang.now = .en }
    private func memory(_ f: [String]) -> Memory { var m = Memory(); for t in f { m.add(t) }; return m }
    /// Whether two facts may become this one.
    private func joins(_ a: String, _ b: String, _ t: String) -> Bool { var m = memory([a, b]); return m.apply([.init(ids: [1, 2], text: t)], asked: m.facts) == 1 }

    @Test func joinsWhatSaysTheSame() {
        var m = memory(["Tom is my brother", "Mail: “Gmail”", "My brother Tom lives in Oslo"])
        let asked = m.facts, all = Memory.merges(#"Here: {"merge":[{"ids":[1,"m3"],"text":"Tom is my brother, lives in Oslo"}]}"#)!
        #expect(m.apply(all, asked: asked) == 1)
        #expect(m.facts.map(\.id) == [2, 3] && m.facts.last?.text == "Tom is my brother, lives in Oslo")
        #expect(joins("Prefers short answers", "Answers should be short", "Prefers short answers"))
    }

    @Test func badRepliesChangeNothing() {
        #expect(Memory.merges("no idea") == nil && Memory.merges(#"{"merge":"x"}"#) == nil && Memory.merges(#"{"merge":[]}"#) == [])
        let m = memory(["Anna's number +1 202 555 0134", "Anna: +12025550134", "Tom is a brother", "Tom, brother"])
        for (ids, text) in [([1], "Anna's number +12025550134"), ([1, 1], "Anna's number +12025550134"), ([1, 9], "Anna's number +12025550134"), ([1, 2], ""), ([1, 2], "Anna's number +1 202 555 0135"), ([1, 2], "Anna's number"),
                            ([3, 4], "Tom is a brother and a director"), ([3, 4], "Tom is not a brother"), ([3, 4], "A brother"), ([3, 4], String(repeating: "Tom ", count: 60)), ([3, 4], "Tom is a brother, password")] {
            var c = m
            #expect(c.apply([.init(ids: ids, text: text)], asked: m.facts) == 0 && c == m, "\(ids) \(text)")
        }
        var c = m
        #expect(c.apply([.init(ids: [1, 2], text: "Anna's number +1 202 555 0134"), .init(ids: [2, 3], text: "Tom")], asked: m.facts) == 1 && c.facts.count == 3)
        // A fact changed between the question and the answer is left alone.
        var e = m; e.facts[3].text = "Tom, cousin"
        let before = e
        #expect(e.apply([.init(ids: [3, 4], text: "Tom is a brother")], asked: m.facts) == 0 && e == before)
    }

    @Test func detailsAreNotLost() {
        for (a, b, t) in [("Work starts at 8 am", "Work starts at 8 pm", "Work starts at 8 am"), ("Work starts at 8am", "Work starts at 8pm", "Work starts at 8pm"), ("Work from 8", "Work from 9", "Work from 9"),
                          ("Tom is my brother", "My brother lives in Oslo", "My brother lives in Oslo"), ("Anna is a nurse", "Anne is a nurse", "Anna is a nurse"), ("Lives with Anna", "Lives with John", "Lives with John"),
                          ("Mail: alex@example.com", "Mail in the browser", "Mail in the browser"), ("The project is called “blue sky”", "The project is big", "The project is big"), ("Coffee without sugar", "Coffee with sugar", "Coffee with sugar")] {
            #expect(!joins(a, b, t), "\(a) / \(b)")
        }
    }

    /// Where there is a number, any lost word may be the one that matters: the time of the day, the side, the month.
    @Test func wordsNextToNumbersStay() {
        for (l, a, b) in [(Lang.en, "Work starts at 8 in the morning", "Work starts at 8 in the evening"), (.en, "Flat 5 on the left", "Flat 5 on the right"), (.en, "In the morning the train is at 7", "In the evening the train is at 7"),
                          (.de, "Arbeit ab 8 Uhr morgens", "Arbeit ab 8 Uhr abends"), (.fr, "Anniversaire le 4 juin", "Anniversaire le 4 juillet"), (.sk, "Narodeniny 4. jún", "Narodeniny 4. júl"), (.lt, "Darbas nuo 8 val. ryto", "Darbas nuo 8 val. vakaro"), (.pl, "Praca od 8 rano", "Praca od 8 wieczorem"),
                          (.ru, "Работа с 8 утра", "Работа с 8 вечера"), (.ar, "العمل من الساعة 8 صباحا", "العمل من الساعة 8 مساء"), (.ja, "仕事は朝8時から", "仕事は夜8時から"), (.zh, "早上8点上班", "晚上8点上班"), (.ko, "아침 8시에 출근", "저녁 8시에 출근")] {
            for now in [l, .en] {
                Lang.now = now
                for t in [a, b] { #expect(!joins(a, b, t), "\(now) \(a) / \(b) → \(t)") }
            }
        }
        Lang.now = .en
        // The longer one says everything the shorter one does, but not the other way round.
        #expect(!joins("Work starts at 8 o'clock at night", "Work starts at 8 o'clock", "Work starts at 8 o'clock") && joins("Work starts at 8 o'clock at night", "Work starts at 8 o'clock", "Work starts at 8 o'clock at night"))
        #expect(joins("Work starts at 8 in the morning", "Work: 8 in the morning", "Work starts at 8 in the morning") && joins("Anna's birthday is March 4", "Birthday of Anna: 4 March", "Anna's birthday is March 4"))
    }

    /// Two facts that say the same with the one that joins them, and two that contradict each other, in every language.
    static let said: [(Lang, [String], [String])] = [
        (.en, ["Tom is my brother", "My brother Tom lives in Oslo", "Tom is my brother, lives in Oslo"], ["Drinks coffee", "Does not drink coffee"]),
        (.de, ["Tom ist mein Bruder", "Mein Bruder Tom wohnt in Oslo", "Tom ist mein Bruder, wohnt in Oslo"], ["Trinkt Kaffee", "Trinkt keinen Kaffee"]),
        (.fr, ["Tom est mon frère", "Mon frère Tom habite à Oslo", "Tom est mon frère, habite à Oslo"], ["Boit du café", "Ne boit pas de café"]),
        (.es, ["Tom es mi hermano", "Mi hermano Tom vive en Oslo", "Tom es mi hermano, vive en Oslo"], ["Bebe café", "No bebe café"]),
        (.it, ["Tom è mio fratello", "Mio fratello Tom vive a Oslo", "Tom è mio fratello, vive a Oslo"], ["Beve caffè", "Non beve caffè"]),
        (.pt, ["O Tom é meu irmão", "O meu irmão Tom vive em Oslo", "O Tom é meu irmão, vive em Oslo"], ["Bebe café", "Não bebe café"]),
        (.nl, ["Tom is mijn broer", "Mijn broer Tom woont in Oslo", "Tom is mijn broer, woont in Oslo"], ["Drinkt koffie", "Drinkt geen koffie"]),
        (.sv, ["Tom är min bror", "Min bror Tom bor i Oslo", "Tom är min bror, bor i Oslo"], ["Dricker kaffe", "Dricker inte kaffe"]),
        (.da, ["Tom er min bror", "Min bror Tom bor i Oslo", "Tom er min bror, bor i Oslo"], ["Drikker kaffe", "Drikker ikke kaffe"]),
        (.nb, ["Tom er broren min", "Broren min Tom bor i Oslo", "Tom er broren min, bor i Oslo"], ["Drikker kaffe", "Drikker ikke kaffe"]),
        (.fi, ["Tom on veljeni", "Veljeni Tom asuu Oslossa", "Tom on veljeni, asuu Oslossa"], ["Juon kahvia", "En juo kahvia"]),
        (.et, ["Tom on minu vend", "Minu vend Tom elab Oslos", "Tom on minu vend, elab Oslos"], ["Joob kohvi", "Ei joo kohvi"]),
        (.lv, ["Toms ir mans brālis", "Mans brālis Toms dzīvo Oslo", "Toms ir mans brālis, dzīvo Oslo"], ["Dzer kafiju", "Nedzer kafiju"]),
        (.lt, ["Tomas yra mano brolis", "Mano brolis Tomas gyvena Osle", "Tomas yra mano brolis, gyvena Osle"], ["Geria kavą", "Nebegeria kavos"]),
        (.pl, ["Tom to mój brat", "Mój brat Tom mieszka w Oslo", "Tom to mój brat, mieszka w Oslo"], ["Pije kawę", "Nie pije kawy"]),
        (.cs, ["Tom je můj bratr", "Můj bratr Tom bydlí v Oslu", "Tom je můj bratr, bydlí v Oslu"], ["Pije kávu", "Nepije kávu"]),
        (.sk, ["Tom je môj brat", "Môj brat Tom býva v Osle", "Tom je môj brat, býva v Osle"], ["Pije kávu", "Nepije kávu"]),
        (.hr, ["Tom je moj brat", "Moj brat Tom živi u Oslu", "Tom je moj brat, živi u Oslu"], ["Pije kavu", "Ne pije kavu"]),
        (.ro, ["Tom este fratele meu", "Fratele meu Tom locuiește în Oslo", "Tom este fratele meu, locuiește în Oslo"], ["Bea cafea", "Nu bea cafea"]),
        (.hu, ["Tom a testvérem", "A testvérem Tom Oslóban lakik", "Tom a testvérem, Oslóban lakik"], ["Kávét iszik", "Nem iszik kávét"]),
        (.tr, ["Tom benim kardeşim", "Kardeşim Tom Oslo'da yaşıyor", "Tom benim kardeşim, Oslo'da yaşıyor"], ["Kahve içiyor", "Kahve içmiyor"]),
        (.el, ["Ο Τομ είναι αδερφός μου", "Ο αδερφός μου Τομ μένει στο Όσλο", "Ο Τομ είναι αδερφός μου, μένει στο Όσλο"], ["Πίνει καφέ", "Δεν πίνει καφέ"]),
        (.bg, ["Том е моят брат", "Моят брат Том живее в Осло", "Том е моят брат, живее в Осло"], ["Пие кафе", "Не пие кафе"]),
        (.ru, ["Том — мой брат", "Мой брат Том живёт в Осло", "Том — мой брат, живёт в Осло"], ["Пьёт кофе", "Не пьёт кофе"]),
        (.uk, ["Том — мій брат", "Мій брат Том живе в Осло", "Том — мій брат, живе в Осло"], ["П'є каву", "Не п'є каву"]),
        (.ar, ["توم هو أخي", "أخي توم يعيش في أوسلو", "توم هو أخي، يعيش في أوسلو"], ["يشرب القهوة", "لا يشرب القهوة"]),
        (.ja, ["トムは私の兄です", "私の兄トムはオスロに住んでいます", "トムは私の兄です、オスロに住んでいます"], ["コーヒーを飲みます", "コーヒーを飲みません"]),
        (.ko, ["톰은 형이다", "형 톰은 오슬로에 산다", "톰은 형이다, 오슬로에 산다"], ["커피를 마신다", "커피를 안 마신다"]),
        (.zh, ["汤姆是我的哥哥", "我的哥哥汤姆住在奥斯陆", "汤姆是我的哥哥，住在奥斯陆"], ["喝咖啡", "不喝咖啡"]),
    ]
    @Test func everyLanguage() {
        #expect(Self.said.count == Lang.allCases.count)
        for (l, same, other) in Self.said {
            // The facts may also be in another language than the one that is chosen now.
            for now in [l, .en] {
                Lang.now = now
                #expect(joins(same[0], same[1], same[2]), "\(l) \(same[2])")
                for t in other { #expect(!joins(other[0], other[1], t) && !joins(other[1], other[0], t), "\(l) \(t)") }
                // A lost name, a lost place and a joined sentence that turns the meaning round.
                #expect(!joins(same[0], same[1], same[0]), "\(l) \(same[0])")
            }
        }
        Lang.now = .en
    }

    /// "Not" hides in different places, also in the middle of a long word.
    @Test func hiddenNo() {
        for (l, a, b) in [(Lang.tr, "Araba kullanıyor", "Araba kullanmıyor"), (.tr, "Et yer, çok çalışır", "Et yer, çok çalışmaz"), (.tr, "Köpeği var", "Köpeği yok"), (.ja, "肉を食べる", "肉を食べない"), (.ja, "車がある", "車がない"), (.ko, "고기를 먹는다", "고기를 먹지 않는다"), (.ko, "차가 있다", "차가 없다"),
                          (.zh, "有车", "没有车"), (.ar, "يأكل اللحم", "لم يعد يأكل اللحم"), (.ru, "Есть машина", "Нет машины"), (.ru, "Курит", "Некурящий, не курит"), (.cs, "Má auto", "Nemá auto"), (.hu, "Van autója", "Nincs autója"), (.lt, "Kava su cukrumi", "Kava be cukraus"), (.de, "Kaffee mit Zucker", "Kaffee ohne Zucker"), (.en, "Drinks milk", "Doesn't drink milk"), (.en, "Drinks milk", "Doesn’t drink milk")] {
            Lang.now = l
            for t in [a, b] { #expect(!joins(a, b, t), "\(a) / \(b)") }
        }
        Lang.now = .en
    }

    /// In German every noun has a capital letter; without spaces and capitals names must not get lost; other scripts cannot be judged.
    @Test func otherScripts() {
        #expect(joins("Mag kurze Antworten", "Die Antworten sollen kurz sein", "Mag kurze Antworten"))
        #expect(!joins("Der Hund heißt Rex", "Rex ist ein Labrador", "Der Hund heißt Rex"))
        #expect(joins("使用Chrome浏览器", "浏览器是Chrome", "使用Chrome浏览器") && !joins("使用Chrome浏览器", "使用Safari浏览器", "使用Chrome浏览器"))
        #expect(!joins("汤姆是老师", "汤姆是医生", "汤姆是医生") && !joins("早上八点上班", "早上九点上班", "早上九点上班"))
        #expect(!joins("يعمل من الساعة ٨", "يعمل من الساعة ٩", "يعمل من الساعة ٩") && !joins("توم طبيب", "طبيب في أوسلو", "طبيب في أوسلو"))
        #expect(!joins("ทอมเป็นพี่ชาย", "ทอมเป็นพี่ชายของฉัน", "ทอมเป็นพี่ชายของฉัน"))
    }

    @Test func temporaryKeepsTheLaterDay() {
        var m = Memory(); m.add("Anna is visiting", days: 1); m.add("Anna is visiting me", days: 5); m.add("Anna is a sister")
        let asked = m.facts, late = m.facts[1].until
        #expect(m.apply([.init(ids: [2, 3], text: "Anna is a sister, visiting me")], asked: asked) == 0)
        #expect(m.apply([.init(ids: [1, 2], text: "Anna is visiting me")], asked: asked) == 1 && m.facts.first?.until == late && m.facts.first?.id == 2)
    }

    @Test func oldFactsWaitForTheTidying() {
        var m = Memory(); for i in 0..<44 { m.add("Fact \(i)") }
        #expect(m.facts.count == 44 && !m.isFull)
        m.add("Fact 44")
        #expect(m.isFull && m.facts.first?.text == "Fact 0")
        for i in 45..<60 { m.add("Fact \(i)") }
        #expect(m.facts.count == Memory.most + Memory.spare)
        m.trim()
        #expect(m.facts.count == Memory.most && m.facts.last?.text == "Fact 59" && !m.isFull)
    }
}
