import Foundation

// These are performance tendencies, not genre labels for the source recordings.
enum Feel: String, Decodable, CaseIterable {
    case auto, gentle, answer, space, pulse, broad, drive, flight

    var label:String {
        switch self {
        case .auto:return "自動"
        case .gentle:return "しっとり"
        case .answer:return "単音の応答"
        case .space:return "余白と高音"
        case .pulse:return "軽い刻み"
        case .broad:return "厚い和音"
        case .drive:return "サビの推進力"
        case .flight:return "跳躍と裏拍"
        }
    }
    var detail:String {
        switch self {
        case .auto:return "奏法・強弱・コードの動きに合わせて選択"
        case .gentle:return "中音を中心に、ペダルでつなぐ"
        case .answer:return "単音をずらして歌の合間に応える"
        case .space:return "間を空け、高い和音を長く残す"
        case .pulse:return "8分のリズムで軽く動く"
        case .broad:return "低音を支えに、和音を長く響かせる"
        case .drive:return "低音と厚い和音を交互に刻む"
        case .flight:return "細かな裏拍から高音に跳ぶ"
        }
    }
    func preferred(for style:Genre,crest:Bool,intensity:Double) -> Feel? {
        if self != .auto {return self}
        switch style {
        case .ballad:return nil // full palette
        case .jazz:return crest ? .flight:.answer
        case .pop:return intensity<0.4 ? .pulse:.drive
        case .soul:return crest ? .answer:(intensity<0.4 ? .space:.broad)
        case .city:return crest ? .drive:.pulse
        case .film:return crest ? .flight:(intensity<0.4 ? .broad:.gentle)
        case .bossa:return crest ? .pulse:.answer
        }
    }
}

// The private index lives outside the plug-in. It contains no file paths or guide notes.
struct PhraseLibrary: Decodable {
    struct Bar: Decodable {
        let song, bar, bpm, span, activity, initial: Int
        let shape: String
        var feel: Feel? = nil
        let measure: StyleProfile.Measure
        let top, leap, high, width, attacks, velocity, duration, offbeat: Int

        var valid: Bool {
            let notes = measure.notes
            return (0...10000).contains(song) && (1...100000).contains(bar)
                && [2880,3840].contains(span) && (1...999).contains(bpm)
                && (0...127).contains(initial) && (0...8).contains(activity)
                && (1...256).contains(notes.count) && measure.pedal.count <= 1024
                && [top,leap,high,width,attacks,velocity,duration,offbeat].allSatisfy{ (0...31500000).contains($0) }
                && notes.allSatisfy { (0..<span).contains($0.tick) && (1...31500000).contains($0.length)
                    && (21...108).contains($0.pitch) && (1...127).contains($0.velocity) && (0...11).contains($0.degree) }
                && measure.pedal.allSatisfy{ (0..<span).contains($0.tick) && (0...127).contains($0.value) }
        }
    }
    let version: Int
    let bars: [Bar]
    static let id = UUID(uuidString:"3B15F32A-7693-482C-A34F-FD8E00FD92BA")!
    static var file: URL {StyleProfile.folder.deletingLastPathComponent().appendingPathComponent("Phrases-v1.json")}
    static func load(_ url: URL = file) -> Self? {
        guard let data = try? Data(contentsOf:url,options:.mappedIfSafe), data.count <= 32_000_000,
              let lib = try? JSONDecoder().decode(Self.self,from:data), lib.version == 1,
              (1...5000).contains(lib.bars.count),lib.bars.allSatisfy(\.valid) else {return nil}
        return lib
    }
    var hasFeels:Bool {bars.contains{$0.feel != nil}}
    var title: String { "手癖ミックス（\(Set(bars.map(\.song)).count)曲）" }

    // Use whole pairs of adjacent bars. Count repeated choruses only once when
    // estimating the register, attack density and dynamics of a typical phrase.
    func select(_ job: Arrangement, _ source: Roll, _ h: Harmony) throws -> [Bar] {
        let span = source.span
        guard source.words[5]==4, bars.contains(where:{$0.span==span}) else {
            throw Issue("この拍子の手癖データがありません。参考を「なし」か個別の演奏に変更してください。")
        }
        var seen = Set<String>()
        let members = Set(bars.indices.filter{bars[$0].span==span && bars[$0].feel==job.feel})
        let useFamily = job.feel != .auto && !members.isEmpty
        let distinct = bars.indices.compactMap { i -> Bar? in
            let b = bars[i]
            guard b.span==span, !useFamily || members.contains(i) || members.contains(i-1),
                  seen.insert(b.shape).inserted else{return nil}
            return b
        }
        let targetDuration = quantile(distinct.map(\.duration).sorted(),0.5)
        let targetAttacks = quantile(distinct.map(\.attacks).sorted(),0.5)
        let count = job.range.count
        let melody = Dictionary(grouping:h.melody,by:{$0.start/span+source.first})
        let tempo = Double(source.words[3])/1000
        var selected = [Bar]()
        var recent = [String]()
        let tops = distinct.map(\.top).sorted()
        let leaps = distinct.map(\.leap).sorted()
        let density = distinct.map{ $0.measure.notes.count }.sorted()
        let widths = distinct.map(\.width).sorted()
        let velocities = distinct.map(\.velocity).sorted()
        func quantile(_ values:[Int],_ q:Double) -> Double {
            Double(values[Int(Double(values.count-1)*min(1,max(0,q)))])
        }
        let pairStarts = bars.indices.filter { i in
            i+1<bars.count && bars[i].span==span && bars[i+1].span==span &&
            bars[i].song==bars[i+1].song && bars[i].bar+1==bars[i+1].bar
        }
        for offset in stride(from:0,to:count,by:2) {
            let pair = offset+1<count && !pairStarts.isEmpty
            let indices = pair ? pairStarts : bars.indices.filter{bars[$0].span==span}
            let target = job.range.lowerBound+offset
            let inputs = (0..<(pair ? 2:1)).flatMap{melody[target+$0] ?? []}
            let velocity = inputs.reduce(0){$0+$1.velocity}/max(inputs.count,1)
            let occupied = Set(inputs.flatMap { n in
                (n.start/480)...(max(n.start,n.end-1)/480)
            }).count
            let beats = Double((pair ? 2:1)*span/480)
            let singing = job.performance ? 0.5 : min(1,Double(occupied)/beats)
            let style = job.plans[target]?.genre ?? job.genre
            let motion = Double(job.plans[target]?.density ?? 0)*0.1
            let cycleLength = min(8,count-offset/8*8)
            let phase = Double(offset%8+1)/Double(cycleLength)
            let div = h.request.divisions
            let busy = (0..<(pair ? 2:1)).map { n -> Bool in
                let i = (target+n-source.first)*div
                return div>1 && (h.cells[i].choice != h.cells[i+1].choice || h.cells[i].bass != h.cells[i+1].bass)
            }
            let crest = (phase>0.5 && phase<0.8) || count<=2
            let arc = count<=2 ? 0.64 : (phase<0.25 ? 0.25 : (phase<=0.5 ? 0.55 : (crest ? 0.86:0.52)))
            let dynamics = Double(velocity-70)/150
            let intensity = min(1,max(0,arc+motion+dynamics))
            let room = job.performance ? 0 : (0.5-singing)*0.28
            let top = quantile(tops,intensity+room+(crest ? 0.06:0))
            let peak = quantile(tops,crest ? min(0.98,intensity+0.11)+room*0.4:intensity+room)
            let leap = quantile(leaps,intensity+room)
            let size = quantile(density,intensity*0.72+room+(style == .pop ? 0.2:0))
            let width = quantile(widths,intensity+(style == .film ? 0.18:0))
            let strength = quantile(velocities,intensity*0.75)
            let preferred=job.feel.preferred(for:style,crest:crest,intensity:intensity)
            var ranked = [(index:Int,cost:Double)]()
            var shapes = Set<String>()
            for i in indices {
                let a = bars[i], b = pair ? bars[i+1] : a
                guard shapes.insert(a.shape+b.shape).inserted else {continue}
                func avg(_ x:Int,_ y:Int)->Double {Double(x+y)/2}
                let n = avg(a.measure.notes.count,b.measure.notes.count)
                let v = avg(a.velocity,b.velocity)
                let register = avg(a.top,b.top)
                var cost = abs(register-top)*0.62 + abs(Double(max(a.leap,b.leap))-leap)*0.29
                cost += abs(n-size)*0.40 + abs(v-strength)*0.10 + abs(avg(a.width,b.width)-width)*0.12
                cost += abs(Double(a.activity+b.activity)/Double(span/240)-singing)*3
                let rate = Double(a.bpm)/tempo
                cost += min(abs(log2(rate)),0.45+abs(log2(rate)-1))*3
                let sync = Double(a.offbeat+b.offbeat)/Double(max(1,a.attacks+b.attacks))
                let lively = [Genre.soul,.city,.bossa,.jazz].contains(style)
                cost += abs(sync-(lively ? 0.76:0.48))*5
                if style == .ballad || style == .film {cost += max(0,300-avg(a.duration,b.duration))/90}
                if useFamily {
                    cost += abs(log2((1+avg(a.duration,b.duration))/(1+targetDuration)))*3
                    cost += abs(Double(max(a.top,b.top))-peak)*0.42
                    cost += abs(avg(a.attacks,b.attacks)-targetAttacks)*0.7
                }
                if crest && (!useFamily || job.feel == .flight || job.feel == .drive) {
                    cost -= min(3,Double(a.high+b.high)*0.22)
                    cost += abs(Double(max(a.top,b.top))-peak)*0.46
                }
                // Avoid leaving a fast chord change without any upper harmony.
                for (bar,changes) in zip([a,b],busy) {
                    for half in 0..<(changes ? 2:1) {
                        let start = half*span/2
                        let end = changes ? start+span/2 : span
                        let upper = bar.measure.notes.filter{$0.pitch>=53 && $0.tick>=start && $0.tick<end}
                        let keepGaps = job.feel == .space || job.feel == .broad
                        if upper.isEmpty {cost += keepGaps ? 1:10}
                        else if changes && Set(upper.map{$0.pitch%12}).count<2 {cost += keepGaps ? 1:5}
                    }
                }
                if a.measure.notes.count<4 || b.measure.notes.count<4 {cost += 10}
                if recent.contains(a.shape) || recent.contains(b.shape) {cost += 16}
                if let last = selected.last {
                    cost += min(4,Double(abs(last.top-a.top))*0.19)
                    if a.song==last.song && a.bar==last.bar+1 {cost -= 2}
                    if last.song==a.song && crest {cost += 1.5}
                }
                if let preferred, job.feel == .auto && a.feel != preferred {
                    // Explicit selections stay in their family. Auto can borrow a
                    // neighbouring feel when register or chord rhythm fits better.
                    cost += 12
                }
                ranked.append((i,cost))
            }
            ranked.sort{$0.cost<$1.cost}
            if job.feel != .auto {
                let matches=ranked.filter{bars[$0.index].feel==job.feel}
                if !matches.isEmpty {ranked=matches}
            }
            let choice=ranked[(job.variation+offset/8) % min(4,ranked.count)].index
            let phrase = Array(bars[choice...(choice+(pair ? 1:0))])
            selected += phrase
            recent = Array((recent+phrase.map(\.shape)).suffix(12))
            if !pair && offset+1<count {selected += phrase}
        }
        return selected
    }
}

// Choose chord voicings as a group. Keep the contour of a run, its octaves,
// and the distance between hands without assigning a doubled key to two voices.
struct PhraseVoicing {
    private var previous: (time:Int, source:Int, output:Int)?
    private struct Shape {
        var keys:[Int] = []
        var cost = 0
        func playable() -> Bool {
            // A rolled chord is treated as simultaneous within the grouping tolerance.
            for split in max(0,keys.count-5)...min(5,keys.count) {
                let left=keys.prefix(split), right=keys.dropFirst(split)
                if (left.last ?? 0)-(left.first ?? 0)<=12 &&
                   (right.last ?? 0)-(right.first ?? 0)<=12 {return true}
            }
            return false
        }
    }

    mutating func fit(_ notes:[StyleProfile.Touch], chord:Harmony.Chord, low:Int,
                      time:Int, anchor:Bool) -> [Int?] {
        let order=notes.indices.sorted{notes[$0].pitch<notes[$1].pitch}
        let upper=order.last
        var beam=[Shape](), kept=[Int]()
        beam.append(Shape())
        for j in order {
            let n=notes[j]
            let bass = n.bass==true || (anchor && j==order.first && n.pitch<55)
            let degree=(chord.root+n.degree)%12
            let pitches=bass ? [low]:chord.tones
            let comfortable=bass ? min(50,n.pitch):n.pitch
            var shapes=[Shape]()
            for pitch in max(21,comfortable-11)...min(108,comfortable+11) where pitches.contains(pitch%12) {
                let gap=abs(pitch-comfortable)
                var cost=gap*3+(pitch%12==degree ? 0:5)
                if j==upper,n.pitch>=55,let last=previous,time-last.time<=960 {
                    let motion=n.pitch-last.source,actual=pitch-last.output
                    cost += min(22,abs(motion-actual)*2)
                    if motion*actual<0 || (motion != 0 && actual==0) {cost += 12}
                    if time-last.time<240 && motion != 0 && actual==0 {cost += 24}
                }
                for shape in beam {
                    guard shape.keys.count<10 else{continue}
                    var next=shape
                    if let p=shape.keys.last,let k=kept.last {
                        let delta=pitch-p,original=n.pitch-notes[k].pitch
                        guard delta>0 else{continue}
                        if delta<(p<43 ? 5:(p<53 ? 3:2)) {next.cost += 19}
                        next.cost += abs(delta-original)*2
                        if original==12 && delta != 12 {next.cost += 9}
                    }
                    next.keys.append(pitch)
                    if next.playable() {next.cost += cost;shapes.append(next)}
                }
            }
            if !shapes.isEmpty {
                kept.append(j)
                beam=Array(shapes.sorted{$0.cost<$1.cost}.prefix(14))
            }
        }
        var result=[Int?](repeating:nil,count:notes.count)
        for (j,p) in zip(kept,beam[0].keys) {
            result[j]=p
            if j==upper,notes[j].pitch>=55 {previous=(time,notes[j].pitch,p)}
        }
        return result
    }
}
