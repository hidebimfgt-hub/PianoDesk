import Foundation

@main struct ParserTest {
    static func main() {
        var failures = 0
        func check(_ text: String, _ expected: Direction) {
            do {
                let actual = try Direction.parse(text)
                if actual != expected { failures += 1; print("FAIL \(text): \(actual)") }
            } catch {
                failures += 1; print("FAIL \(text): \(error.localizedDescription)")
            }
        }
        func rejects(_ text: String) {
            if let value = try? Direction.parse(text) { failures += 1; print("FAIL (no error) \(text): \(value)") }
        }

        // Bars
        check("33〜40小節", Direction(first: 33, last: 40))
        check("33小節目から40小節目まで", Direction(first: 33, last: 40))
        check("33小節目から", Direction(first: 33))
        check("40小節目まで", Direction(last: 40))
        check("3小節目だけ", Direction(first: 3, last: 3))
        check("４小節目を", Direction(first: 4, last: 4))
        check("4小節ごとに変化", Direction())

        // Chord preferences
        for text in ["借用和音を使って", "サブドミナントマイナー"] { check(text, Direction(mode: .borrowed)) }
        check("セカンダリードミナント", Direction(mode: .secondary))
        for text in ["裏コード", "トライトーンサブ"] { check(text, Direction(mode: .tritone)) }
        for text in ["おしゃれに", "ジャズ風", "切ない感じ"] { check(text, Direction(mode: .rich)) }
        for text in ["シンプルに", "ダイアトニックで"] { check(text, Direction(mode: .standard)) }
        check("おしゃれに裏コードで", Direction(mode: .tritone))
        check("借用和音と裏コード", Direction())

        // Negation
        check("裏コードは使わない", Direction())
        check("裏コードやセカンダリードミナントはなしで", Direction())
        check("裏コードではなくセカンダリードミナント", Direction(mode: .secondary))
        check("切なくない感じ", Direction())
        check("シンプルにしなさい", Direction(mode: .standard))

        // Modulation
        check("Bbに転調", Direction(target: 10))
        check("D majorに転調", Direction(target: 2))
        check("D majorに", Direction(target: 2))
        check("F#mに転調", Direction(target: 18))
        check("Aマイナーに転調", Direction(target: 21))
        check("変ロ長調に転調", Direction(target: 10))
        check("CからDに転調", Direction(target: 2))
        check("DではなくEに転調", Direction(target: 4))
        check("半音上げて転調", Direction(shift: 1))
        check("全音下に転調", Direction(shift: -2))
        check("転調しないで", Direction())
        check("Cmのコードを入れて", Direction())

        // Accompaniment, redo, unknown wording
        check("和音で", Direction(motion: false))
        check("分散伴奏にして", Direction(motion: true))
        check("分散伴奏ではなく和音で", Direction(motion: false))
        check("別案", Direction(redo: true))
        check("提案し直して", Direction(redo: true))
        check("もっと夜っぽく", Direction())
        check("", Direction())

        // Errors
        for text in ["0小節目", "-1小節目", "2.5小節目", "10000小節目", "三小節目", "40〜33小節",
                     "3小節目と5小節目", "3小節目以外", "転調して", "Hに転調", "CかDに転調",
                     "Dドリアンに転調", "下属調に転調"] {
            rejects(text)
        }

        guard failures == 0 else { print("\(failures) failure(s)"); exit(1) }
        print("All parser tests passed")
    }
}
