import Foundation

// Deterministic fallback: unknown wording leaves fields nil for the language model.
extension Direction {
    static func parse(_ text: String) throws -> Direction {
        // NFKC turns full-width digits and letters into ASCII.
        let s = text.precomposedStringWithCompatibilityMapping
        if contains(s, "[〇一二三四五六七八九十百]+小節目") { throw Issue("小節番号は数字で指定してください。") }
        let hits = findHits(in: s)
        var result = Direction()
        try parseBars(hits, into: &result)

        let active = hits.filter { !$0.negated }
        func has(_ kind: Kind) -> Bool { active.contains { $0.kind == kind } }

        // Named techniques outrank mood words. Conflicts stay undecided.
        var modes = Set(active.compactMap { hit -> ColorMode? in
            if case .mode(let mode) = hit.kind { return mode }
            return nil
        })
        if !modes.isDisjoint(with: [.borrowed, .secondary, .tritone]) { modes.subtract([.standard, .rich]) }
        if modes.count == 1 { result.mode = modes.first }

        if has(.arpeggio) != has(.block) { result.motion = has(.arpeggio) }
        result.redo = has(.redo)
        try parseModulation(s, hits, into: &result)
        return result
    }
}

private enum Kind: Equatable {
    case mode(ColorMode), arpeggio, block, redo, modulation, shift, key, bar
}

private struct Hit {
    let kind: Kind
    let range: NSRange
    let groups: [String] // groups[0] is the whole match
    var negated = false
    var following = "" // text up to the next hit
}

private let number = #"(-?[0-9]+(?:\.[0-9]+)?)"#

private let patterns: [(Kind, String)] = [
    (.mode(.borrowed), "借用(?:和音|コード)|モーダル・?インターチェンジ|サブドミナント・?マイナー"),
    (.mode(.secondary), "セカンダリー?[・ ]?ドミナント"),
    (.mode(.tritone), "裏コード|トライトーン(?:・?サブ(?:スティテューション)?|代理)?"),
    (.mode(.rich), "おしゃれ|オシャレ|お洒落|ジャズ(?:風|っぽ[いく]?)?|切な[いくげ]"),
    (.mode(.standard), "シンプル|ダイアトニック"),
    (.arpeggio, "分散(?:和音|伴奏)?|アルペジオ"),
    (.block, "(?<!借用|分散)和音(?=伴奏|弾き|で|にし|$)|(?<=伴奏は)和音|ブロックコード|白玉"),
    (.redo, "別案|別の案|他の案|もう一案|別のパターン|提案し直し?|再提案|別の進行|もう一度提案|作り直し?|やり直し?"),
    (.modulation, "転調|移調"),
    (.shift, "(半音|全音|(?:[0-9]+|一|二|三|四|五|六)半音|(?:[0-9]+|一|二)音半?)(?:分|ぶん)?(?:だけ)?(?:キーを)?(上げ?|下げ?|アップ|ダウン|高く?|低く?)"),
    (.key, #"(?<![A-Za-z#♯♭])([A-Ga-g])([#♯♭b]?) ?((?i:major|minor|maj|min)|メジャー|マイナー|長調|短調|m|M)?(?![A-Za-z#♯♭0-9])"#),
    (.key, "(嬰|変)?([ハニホヘトイロ])(長調|短調)"),
    // Groups: 1-2 = range; 3 = single bar, 4 = 目, 5 = suffix.
    (.bar, "第?\(number)(?: ?小節目?)? ?(?:〜|~|-|–|—|−|ー|から) ?第?\(number) ?小節目?(?:まで)?"
        + "|第?\(number) ?小節(目)?(から|以降|まで|以前|だけ|のみ)?"),
]

// Anchored right after a keyword, so words such as 切ない are not read as negation.
private let negation: String = "^(?:コード|和音|進行|系|風|感じ|っぽい(?:の|感じ)?|的な(?:の|響き)?)?(?:に?は|を|も|に|で)?"
    + "(?:あまり|絶対に?|一切|全く|なるべく|できるだけ)?"
    + "(?:使わな[いく]|使わず|使いたくな|使うの(?:は|を)?やめ|使用(?:しない|せず|禁止)|入れない|入れず|含めない|含めず"
    + "|(?:使っ|入れ|し)て(?:ほし|欲し)くな|しない|したくな|せず|(?:じゃ|では|で)な[いく]|ない|なし|無し|なく(?:て|し)"
    + "|変えない|変えず|変更しない|やめ|禁止|避け|控え|以外|抜き|不要|いらな|要らな|嫌|苦手|NG)"

private func matches(_ pattern: String, _ s: String) -> [(range: NSRange, groups: [String])] {
    let ns = s as NSString
    guard let regex = try? NSRegularExpression(pattern: pattern) else{return []}
    return regex.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
        (m.range, (0..<m.numberOfRanges).map {
            m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0))
        })
    }
}

private func contains(_ s: String, _ pattern: String) -> Bool { !matches(pattern, s).isEmpty }

private func findHits(in s: String) -> [Hit] {
    let ns = s as NSString
    var hits = patterns.flatMap { kind, pattern in
        matches(pattern, s).map { Hit(kind: kind, range: $0.range, groups: $0.groups) }
    }.sorted { $0.range.location < $1.range.location }

    // Walk backwards so that "AやBは使わない" negates both A and B.
    for i in hits.indices.reversed() {
        let start = NSMaxRange(hits[i].range)
        let next = i + 1 < hits.count ? hits[i + 1] : nil
        let end = max(start, next?.range.location ?? ns.length)
        let gap = ns.substring(with: NSRange(location: start, length: end - start))
        hits[i].following = gap
        var negated = contains(gap, negation)
        if let next, next.negated {
            negated = negated || contains(gap, "^(?:や|と|も|か|・|/|および|及び)、?$")
                || (hits[i].kind == .key && next.kind == .modulation && contains(gap, "^(?:に|へ)は?$"))
        }
        hits[i].negated = negated
    }
    return hits
}

private func parseBars(_ hits: [Hit], into result: inout Direction) throws {
    func bar(_ s: String) throws -> Int {
        guard let n = Int(s), (1...9999).contains(n) else {
            throw Issue("小節番号は1〜9999の整数で指定してください。")
        }
        return n
    }

    var closed: [(Int, Int)] = []
    var from = Set<Int>(), to = Set<Int>()
    for hit in hits where hit.kind == .bar {
        let g = hit.groups
        // A bare "8小節" is usually a length, not a position.
        if g[1].isEmpty && g[4].isEmpty && g[5].isEmpty && !g[0].hasPrefix("第") { continue }
        if hit.negated { throw Issue("小節の除外指定には対応していません。対象の小節を指定してください。") }
        if !g[1].isEmpty {
            closed.append((try bar(g[1]), try bar(g[2])))
        } else {
            let n = try bar(g[3])
            switch g[5] {
            case "から", "以降": from.insert(n)
            case "まで", "以前": to.insert(n)
            default: closed.append((n, n))
            }
        }
    }

    if let range = closed.first {
        guard from.isEmpty, to.isEmpty, closed.allSatisfy({ $0 == range }) else {
            throw Issue("小節の範囲は一つだけ指定してください。")
        }
        (result.first, result.last) = (range.0, range.1)
    } else {
        guard from.count <= 1, to.count <= 1 else { throw Issue("小節の範囲は一つだけ指定してください。") }
        (result.first, result.last) = (from.first, to.first)
    }
    if let first = result.first, let last = result.last, first > last {
        throw Issue("開始小節は終了小節以前にしてください。")
    }
}

private func parseModulation(_ s: String, _ hits: [Hit], into result: inout Direction) throws {
    let words = hits.filter { $0.kind == .modulation }
    let modulating = words.contains { !$0.negated }
    if !words.isEmpty && !modulating { return }
    let keyContext = modulating || s.contains("キー")

    var targets = Set<Int>(), shifts = Set<Int>()
    for hit in hits where !hit.negated {
        let g = hit.groups
        if hit.kind == .key {
            // "Cから" names the source key, not the destination.
            if contains(hit.following, "^(?:から|より)") { continue }
            let japanese = "ハニホヘトイロ".contains(g[2].first ?? " ")
            let quality = g[3]
            // Without 転調 or キー, only "D majorに" style wording counts; "Cm" may be a chord.
            if !keyContext {
                let spelled = quality.count > 1
                if !spelled || !contains(hit.following, "^(?:$|に|へ)") { continue }
            }
            let letter = japanese ? g[2] : g[1].uppercased()
            let pitches = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11,
                           "ハ": 0, "ニ": 2, "ホ": 4, "ヘ": 5, "ト": 7, "イ": 9, "ロ": 11]
            let accidental = japanese ? g[1] : g[2]
            let offset = ["#": 1, "♯": 1, "嬰": 1, "b": -1, "♭": -1, "変": -1][accidental] ?? 0
            let minor = quality == "m" || ["min", "minor", "マイナー", "短調"].contains(quality.lowercased())
            guard let pitch=pitches[letter] else{throw Issue("転調先の音名を確認してください。")}
            targets.insert((pitch + offset + 12) % 12 + (minor ? 12 : 0))
        } else if hit.kind == .shift && keyContext {
            let amount = g[1]
            let digits = ["一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6]
            let count = String(amount.prefix { !"半全音".contains($0) })
            let n = count.isEmpty ? 1 : Int(count) ?? digits[count] ?? 0
            guard (1...11).contains(n) else{throw Issue("転調の幅は1〜11半音で指定してください。")}
            let semitones = amount.hasSuffix("音半") && !amount.hasSuffix("半音") ? n * 2 + 1
                : amount.hasSuffix("半音") ? n : n * 2
            guard (1...11).contains(semitones) else { throw Issue("転調の幅は1〜11半音で指定してください。") }
            let down = ["下", "ダ", "低"].contains { g[2].hasPrefix($0) }
            shifts.insert(down ? -semitones : semitones)
        }
    }

    if modulating && contains(s, "(?i)ドリアン|フリジアン|リディアン|ロクリアン|ミクソ|dorian|phrygian|lydian|locrian") {
        throw Issue("転調先は長調か短調で指定してください。")
    }
    if targets.count > 1 || shifts.count > 1 || (!targets.isEmpty && !shifts.isEmpty) {
        throw Issue("転調先が複数あり特定できません。一つだけ指定してください。")
    }
    if modulating && targets.isEmpty && shifts.isEmpty {
        throw Issue("転調先を特定できません。「Dメジャーに転調」「半音上げて転調」のように指定してください。")
    }
    result.target = targets.first
    result.shift = shifts.first
}
