import Foundation

enum Genre:String,CaseIterable,Codable {
    case ballad="バラード", jazz="ジャズ", pop="J-POP", soul="ネオソウル・R&B"
    case city="シティポップ", film="シネマティック", bossa="ボサノバ"
    var detail:String {
        switch self {
        case .ballad:return "低音からほどける分散和音と長いペダル"
        case .jazz:return "歩くベースとスウィングする裏拍の和音"
        case .pop:return "オクターブベースと前へ進む8分の刻み"
        case .soul:return "少し遅れた和音と短い装飾音"
        case .city:return "16分の食い込みと軽いカッティング"
        case .film:return "広い音域を行き来するアルペジオと強弱の波"
        case .bossa:return "ルートと5度の交替、2小節で返すシンコペーション"
        }
    }
}
enum Change:String,CaseIterable {case keep="コード維持",color="テンション",reharm="リハーモナイズ"}
struct BarPlan:Codable {
    let bar:Int
    var gain=0, density=0, delay=0
    var genre:Genre?
    var chords:[String]?
}
struct Arrangement {
    let range:ClosedRange<Int>,genre:Genre,change:Change
    var reference:StyleProfile?
    var personal:PhraseLibrary?
    var feel:Feel = .auto
    var blend=80
    var plans=[Int:BarPlan]()
    var variation=0
    var performance=false

    private func color(_ h:inout Harmony,_ i:Int,_ style:Genre){
        let cell=h.cells[i],c=h.options[cell.choice]
        var suffix=c.suffix
        switch c.suffix {
        case "": suffix=[.pop,.film,.ballad].contains(style) ? "add9":(style == .bossa ? "maj7":"maj9")
        case "m","m7":suffix=style == .pop ? "m7":(style == .soul ? "m11":"m9")
        case "maj7":suffix="maj9"
        case "7":suffix=[.soul,.jazz].contains(style) ? "13":"9"
        default:break
        }
        if let idx=h.options.firstIndex(where:{$0.root==c.root && $0.suffix==suffix}) {
            h.cells[i].choice=idx
        }
    }

    func revise(_ input:Harmony,origin:Int)throws->Harmony {
        var h=input
        guard origin>=1,range.lowerBound>=origin,range.upperBound-origin<h.request.last else{throw Issue("アレンジ範囲を取得済みの小節内にしてください。")}
        guard change != .keep else{return h}
        for i in h.cells.indices {
            let cell=h.cells[i],bar=cell.bar+origin-1
            guard range.contains(bar),!cell.locked,cell.choice>=0 else{continue}
            let style=plans[bar]?.genre ?? genre
            if change == .reharm {
                if let names=plans[bar]?.chords,names.indices.contains(cell.part),!names[cell.part].isEmpty {
                    let (id,bass)=try h.parseSymbol(names[cell.part])
                    h.cells[i].choice=id;h.cells[i].bass=bass
                    continue
                }
                let c=h.options[cell.choice]
                // Approach the next root by a secondary dominant or tritone substitute.
                if i+1<h.cells.count,h.cells[i+1].choice>=0,range.contains(h.cells[i+1].bar+origin-1),
                   (i%4==2 || i+2==h.cells.count || c.suffix=="7") {
                    let goal=h.options[h.cells[i+1].choice].root
                    let root=(goal+([.jazz,.soul].contains(style) ? 1:7))%12
                    if let k=h.options.firstIndex(where:{$0.root==root && $0.suffix=="7"}) {
                        let clash=cell.weights[(root+3)%12]+cell.weights[(root+11)%12]
                        if performance || clash<cell.weights.reduce(0,+)*0.25 {
                            h.cells[i].choice=k;h.cells[i].bass=nil
                        }
                    }
                }else if i%2==1,c.intervals.count>1 {h.cells[i].bass=c.tones[1]}
            }
            color(&h,i,style)
        }
        return h
    }

    private struct Stroke {var t:Int, end:Int, pitch:Int, v:Int}
    private func nearest(_ pc:Int,_ target:Int)->Int {target+((pc-target%12+18)%12)-6}

    // Transpose the voicing together, then fit changed chord qualities from the bottom up.
    // Keep the original attack times even for slightly rolled chords.
    private func voice(_ touches:[StyleProfile.Touch],over chord:Harmony.Chord,bass:Int)->[Int] {
        var result=Array(repeating:0,count:touches.count)
        var floor=21
        for j in touches.indices.sorted(by:{touches[$0].pitch<touches[$1].pitch}) {
            let n=touches[j]
            let isBass=n.bass ?? (n.left && n.degree==0)
            let pc=isBass ? bass:(chord.root+n.degree)%12
            let target=nearest(pc,n.pitch)
            let tones=isBass ? [bass]:chord.tones
            let candidates=tones.flatMap { tone -> [Int] in
                let p=nearest(tone,target)
                return [p-12,p,p+12]
            }.filter{(21...108).contains($0)}
            func cost(_ p:Int)->Int {
                let crossing=max(0,floor-p)
                return abs(target-p)*2 + abs(n.pitch-p) + (p%12==pc ? 0:3) + crossing*15
            }
            let p=candidates.min{cost($0)<cost($1)} ?? target
            result[j]=p
            floor=p+1
        }
        return result
    }

    func render(_ source:Roll,_ h:Harmony)throws->Roll {
        let span=source.span,length=range.count*span,div=h.request.divisions
        guard range.lowerBound>=source.first,range.upperBound<=source.last,h.length==(source.last-source.first+1)*span else{throw Issue("取得範囲を確認してください。")}
        var notes=[Stroke](),pedals=[(Int,Int)](),previous=[54,58,62]
        let amount=reference == nil && personal == nil ? 0:max(0,min(100,blend))
        let phrases=amount>0 ? try personal?.select(self,source,h):nil
        var voicing=PhraseVoicing()
        var refPedal=0
        for (index,bar) in range.enumerated(){
            let plan=plans[bar] ?? BarPlan(bar:bar),style=plan.genre ?? genre
            let phrase=(index+variation)%4,base=index*span
            let learned=phrases?[index]
            // Keep the crest intact. Blend complete phrases, rather than chopping a run.
            let pairs=(min(8,range.count-index/8*8)+1)/2
            let rank = [[0],[1,0],[1,0,2],[1,3,0,2]][pairs-1][index/2%4]
            let chosen=learned != nil && (2*rank+1)*50<=amount*pairs
            let ref=chosen ? learned?.measure:reference.map{$0.bars[index % $0.bars.count]}
            let scale=reference?.span ?? span
            let takePedal=chosen || (learned==nil && amount>=50)
            if learned != nil && index%2==0 {
                voicing=PhraseVoicing()
                if refPedal>0 {pedals.append((base,0));refPedal=0}
            }
            // Replace complete beats, keeping the hand relationships of each reference gesture.
            func useRef(_ tick:Int)->Bool {
                if learned != nil {return chosen}
                if amount==0{return false}
                let beat=min(3,max(0,tick*4/span))
                return ((index*13+beat*29+9)%100)<amount
            }
            for part in 0..<div {
                let i=(bar-source.first)*div+part,cell=h.cells[i]
                if takePedal,let ref {
                    if !h.options.indices.contains(cell.choice) {
                        if refPedal>0 {pedals.append((base+part*span/div,0));refPedal=0}
                        continue
                    }
                    if chosen {
                        let t=base+part*span/div
                        let changed=i>0 && (h.cells[i-1].choice != cell.choice || h.cells[i-1].bass != cell.bass)
                        if changed && refPedal>=64 {
                            pedals.append((t,0));refPedal=0
                        }
                        let state=ref.pedal.last{$0.tick<part*span/div}?.value ?? learned!.initial
                        if state>=64 && refPedal<64 && !ref.pedal.contains(where:{$0.tick>=part*span/div && $0.tick<part*span/div+90}) {
                            pedals.append((t+48,state));refPedal=state
                        }
                    }
                    for foot in ref.pedal {
                        let offset=foot.tick*span/scale
                        guard min(div-1,offset*div/span)==part else{continue}
                        refPedal=foot.value;pedals.append((base+offset,refPedal))
                    }
                }
                guard h.options.indices.contains(cell.choice) else{continue}
                let c=h.options[cell.choice],root=c.root,low=cell.bass ?? root
                let start=base+part*span/div,stop=base+(part+1)*span/div,d=stop-start
                let bass=nearest(low,style == .film ? 35:40)
                let fifth=nearest(c.tones.contains((root+7)%12) ? (root+7)%12:c.tones.last!,bass+6)
                var pcs=c.tones
                if pcs.count>=4 && [.jazz,.soul,.city,.bossa].contains(style){pcs.removeFirst()}
                if pcs.count>4 {pcs.removeAll{$0==(root+7)%12}}
                let center=(style == .film ? 65:59)+(phrase==2 ? 3:0)
                let keys=(47...78).filter{pcs.contains($0%12)}
                var hand=[Int](),cost=Int.max
                let width=min(4,pcs.count)
                for k in 0...(keys.count-width){
                    let trial=Array(keys[k..<(k+width)])
                    let move=trial.reduce(0){s,p in s+(previous.map{abs($0-p)}.min() ?? 0)}
                    let score=move+abs(trial.reduce(0,+)/width-center)*2+max(0,bass+9-trial[0])*4
                    if score<cost {cost=score;hand=trial}
                }
                previous=hand
                let top=hand.last!,mid=hand[hand.count/2]
                let swing=style == .soul ? 37:0
                let rise=style == .film ? 6*phrase:(style == .pop ? 3*phrase:0)
                let sourceGain=performance ? (h.melody.first{$0.start>=cell.start && $0.start<cell.end}.map{($0.velocity-70)/3} ?? 0):0
                func add(_ pos:Int,_ pitch:Int,_ vel:Int,_ dur:Int,_ drift:Int=0){
                    // Subdivide one groove over the bar even when the chord changes halfway.
                    if div==2 && pos>=24 {return}
                    let tick=start+span*pos/48
                    guard !useRef(tick-base) else{return}
                    if plan.density<0 && pos>0 && pos%12 != 0 && (plan.density == -2 || pos%6 != 0){return}
                    let human=(pos*7+pitch*3+index*11+variation*5)%19-9
                    let shift=(pos==0 && pitch==bass ? 0:human+drift+swing+plan.delay)
                    let t=max(start,min(stop-1,tick+shift))
                    let v=vel+rise+sourceGain+plan.gain+human/3
                    notes.append(.init(t:t,end:min(stop,t+max(1,span*dur/48)),pitch:pitch,v:v))
                }
                func hit(_ pos:Int,_ vel:Int,_ dur:Int){
                    for (j,p) in hand.enumerated(){add(pos,p,vel+(p==top ? 5:-3),dur,3*j)}
                }
                func sustain(_ down:Int,_ up:Int){
                    guard !takePedal else{return}
                    pedals.append((start+d*down/48,110));pedals.append((start+d*up/48,0))
                }
                switch style {
                case .ballad:
                    add(0,bass,65,31);add(6,fifth,48,15);add(12,hand[0],54,17)
                    add(18,mid,56,11);add(24,top,66,21);add(24,bass+12,50,18)
                    add(30,mid,49,10);add(36,phrase%2==0 ? hand[0]:top,53,11)
                    if phrase==2 {add(42,mid,46,5)}
                    sustain(1,47)
                case .jazz:
                    add(0,bass,72,11);add(12,nearest(c.tones[1],bass+3),61,11);add(24,fifth,67,11)
                    let next=i+1<h.cells.count ? h.cells[i+1].choice:-1
                    let goal=next>=0 ? nearest(h.options[next].root,bass+3):bass
                    add(36,change == .keep || cell.locked ? bass+12:goal-1,58,10)
                    for p in phrase%2==0 ? [8,20,36]:[0,16,32,44]{hit(p,58+(p==20 ? 7:0),p==36 ? 9:5)}
                case .pop:
                    for p in [0,12,24,33,42]{add(p,p%24==0 ? bass:bass+12,p==0 ? 81:70,6)}
                    for p in stride(from:0,to:48,by:6){hit(p,p%12==0 ? 71:55,5)}
                    if phrase==3 {add(45,top+12,59,2)}
                case .soul:
                    add(0,bass,75,19);add(21,fifth,52,3);add(27,bass+12,60,11);add(42,bass,51,4)
                    hit(3,58,15);hit(21,48,4);hit(30,63,12)
                    add(28,top-1,38,2);add(45,mid,44,2)
                    sustain(4,19)
                case .city:
                    for p in [0,9,18,24,33,42]{add(p,p==18 || p==42 ? fifth:(p==9 ? bass+12:bass),p==0 ? 75:60,5)}
                    for p in phrase%2==0 ? [0,9,15,27,36,42]:[3,12,21,30,39]{hit(p,p%12==0 ? 70:57,4)}
                case .film:
                    add(0,bass,53,45);add(0,bass+12,46,19);add(24,fifth,54,20)
                    let arch=[hand[0]-12,hand[0],mid,top,mid+12,top+12,mid+12,top,mid,hand[0],mid,top]
                    for (j,p) in arch.enumerated(){add(j*4,p,42+min(j,12-j)*4,11)}
                    sustain(1,47)
                case .bossa:
                    add(0,bass,62,16);add(18,bass,49,5);add(24,fifth,59,16);add(42,fifth,47,5)
                    for p in phrase%2==0 ? [0,18,30]:[6,18,36]{hit(p,54,8)}
                }
                if plan.density>0 {add(div==1 ? 42:21,mid,52,4);if plan.density==2 {add(15,top,56,5);add(33,hand[0],58,6)}}
                guard let ref,amount>0 else{continue}
                var limit=stop
                var next=i+1
                while limit<length && next<h.cells.count && h.cells[next].choice==cell.choice && h.cells[next].bass==cell.bass {
                    limit=base+h.cells[next].end-(bar-source.first)*span
                    next+=1
                }
                if chosen {limit=min(limit,base+span*(2-index%2))}
                var selected=ref.notes.filter { n in
                    let offset=n.tick*span/scale
                    guard (start..<stop).contains(base+offset),useRef(offset) else{return false}
                    if chosen && limit-base-offset<45 {return false}
                    return plan.density>=0 || n.left || offset%max(1,span/4)<=span/8
                }.sorted{$0.tick<$1.tick}
                // At a new harmony, keep an explicit bass even if the original
                // pianist played a treble-only answer over a held left hand.
                let newHarmony=index%2==0 && part==0 || i==0 || h.cells[i-1].choice != cell.choice || h.cells[i-1].bass != cell.bass
                if chosen && newHarmony && !selected.contains(where:{$0.pitch<55 && base+$0.tick-start<360}) {
                    let touch=StyleProfile.Touch(tick:start-base,length:span/3,pitch:bass,
                        velocity:max(1,(learned?.velocity ?? 76)-20),degree:0,left:true,bass:true)
                    selected.insert(touch,at:0)
                }
                if chosen && newHarmony && feel != .space {
                    let upper=selected.filter{$0.pitch>=53}
                    if Set(upper.map{$0.pitch%12}).count<2 {
                        // Supply a missing guide tone when a sparse answer spans a new chord.
                        let guide=low==c.tones[1] ? root:c.tones[1]
                        let touch=StyleProfile.Touch(tick:start-base,length:span/4,pitch:nearest(guide,60),
                            velocity:max(1,(learned?.velocity ?? 76)-16),degree:(guide-root+12)%12,left:false,bass:false)
                        selected.insert(touch,at:0)
                    }
                }
                var index=0
                while index<selected.count {
                    let group=Array(selected[index...].prefix{$0.tick-selected[index].tick<(chosen ? 41:30)})
                    let pitches:[Int?]
                    if chosen {
                        pitches=voicing.fit(group,chord:c,low:low,time:base+group[0].tick,
                                            anchor:newHarmony && base+group[0].tick-start<360)
                    } else {pitches=voice(group,over:c,bass:low).map{Optional($0)}}
                    for (n,key) in zip(group,pitches) {
                        guard let pitch=key else{continue}
                        let t=max(start,min(stop-1,base+n.tick*span/scale+plan.delay))
                        let end=min(limit,t+max(chosen ? 45:1,n.length*span/scale))
                        var v=n.velocity+plan.gain
                        if chosen,let learned {
                            // Transfer local accents while matching the dynamics of the input.
                            let level=[Genre.ballad,.film].contains(style) ? 72:83
                            v += (level-learned.velocity)*2/3+sourceGain
                        }
                        notes.append(.init(t:t,end:end,pitch:pitch,v:v))
                    }
                    index+=group.count
                }
            }
        }
        if refPedal>0 {pedals.append((length,0))}
        guard !notes.isEmpty else{throw Issue("選択範囲に演奏できる音がありません。")}
        // Truncate re-strikes before serializing. Preview and export must have identical note pairs.
        var events=pedals.map{($0.0,Roll.pedal | (64<<8) | $0.1)}
        var next=[Int:Int]()
        for n in notes.sorted(by:{$0.t>$1.t}) {
            let pitch=max(21,min(108,n.pitch))
            let end=min(n.end,next[pitch] ?? length)
            guard end>n.t else{continue}
            if phrases != nil && end-n.t<40 && next[pitch]==end {continue}
            next[pitch]=n.t
            let key=pitch<<8
            events.append((n.t,key | max(1,min(127,n.v))));events.append((end,key))
        }
        guard events.count<=65536 else{throw Issue("演奏が細かいため、範囲を短くしてください。")}
        events.sort{$0.0==$1.0 ? ($0.1&127)<($1.1&127):$0.0<$1.0}
        var roll=Roll(words:Array(repeating:0,count:Roll.size))
        roll.words.replaceSubrange(0..<8,with:[range.lowerBound,range.upperBound,span,Int(source.words[3]),Int(source.words[4]),Int(source.words[5]),events.count,div].map(Int32.init))
        for (i,x) in events.enumerated(){roll.words[8+i*2]=Int32(x.0);roll.words[9+i*2]=Int32(x.1)}
        try roll.saveChords(h,false)
        return roll
    }
}
