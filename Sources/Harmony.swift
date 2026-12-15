import Foundation

struct MelodySource {
    let id:Int, title:String, tracks:[Int]
}
struct ChordRequest:Equatable {
    var source=0, first=1, last=0, divisions=1, key = -1
}
extension Song {
    var melodySources:[MelodySource] {
        let groups=Dictionary(grouping:choices){tracks[$0].title}
        var sources=[MelodySource]()
        for i in choices {
            let name=tracks[i].title
            if let group=groups[name],group.count>1,group.first==i {
                sources.append(.init(id: -i-1,title:"\(name)　同名の\(group.count)本",tracks:group))
            }
            sources.append(.init(id:i,title:"\(i+1)　\(name)　\(tracks[i].onsets.count)音",tracks:[i]))
        }
        return sources
    }
    var likelyMelody:Int {
        let list=melodySources
        let words=["melody","メロ","歌声","vocal","lead","vibraphone"]
        return list.first{item in words.contains{item.title.lowercased().contains($0)}}?.id ?? choices[0]
    }
    func tickAt(_ bar:Int)->Int {
        let meter=meters.last{$0.bar<=bar}!
        return meter.t+(bar-meter.bar)*meter.span
    }
    var lastMusicBar:Int {
        let end=tracks.compactMap{$0.events.last(where:{$0.off || $0.on})?.t}.max() ?? 0
        return Int(position(max(0,end-1)))
    }
}

struct Harmony {
    struct Note {let start:Int,end:Int,pitch:Int,velocity:Int}
    struct Cell {
        let bar:Int, part:Int, start:Int, end:Int
        var weights=Array(repeating:0.0,count:12)
        var choice = -1
        var localKey = -1
        var locked = false
        var technique = 0
        var bass:Int?
    }
    struct Chord {
        let root:Int, suffix:String, intervals:[Int]
        var tones:[Int]{intervals.map{(root+$0)%12}}
    }
    static let sharps=["C","C♯","D","D♯","E","F","F♯","G","G♯","A","A♯","B"]
    static let flats=["C","D♭","D","E♭","E","F","G♭","G","A♭","A","B♭","B"]
    static func spelling(_ key:Int)->[String] {
        [1,3,5,8,10].contains((key+(key>=12 ? 3:0))%12) ? flats:sharps
    }
    static func keyLabel(_ key:Int)->String {
        spelling(key)[key%12]+(key>=12 ? " minor":" major")
    }
    let key:Int, ppq:Int, length:Int
    var options:[Chord]
    let melody:[Note], timing:[Event], request:ChordRequest
    var cells:[Cell]
    func label(_ id:Int)->String {
        guard options.indices.contains(id) else{return "休み"}
        return Self.spelling(key)[options[id].root]+options[id].suffix
    }
    static func infer(_ cells:[Cell])->Int {
        let major=[6.35,2.23,3.48,2.33,4.38,4.09,2.52,5.19,2.39,3.66,2.29,2.88]
        let minor=[6.33,2.68,3.52,5.38,2.60,3.53,2.54,4.75,3.98,2.69,3.34,3.17]
        var hist=Array(repeating:0.0,count:12)
        for c in cells {for i in 0..<12 {hist[i]+=c.weights[i]}}
        // Temper the influence of a single long note, especially on short selections.
        hist=hist.map{sqrt($0)}
        var best=0,top = -Double.infinity
        for k in 0..<24 {
            let profile=k<12 ? major:minor
            let scale=k<12 ? [0,2,4,5,7,9,11]:[0,2,3,5,7,8,10]
            var score=0.0
            for i in 0..<12 {
                let degree=(12+i-k%12)%12
                let fit=scale.contains(degree) ? 0.0 : (k>=12 && degree==11 ? -0.9:-3.0)
                score+=hist[i]*(profile[degree]-(k<12 ? 3.48:3.71)+fit)
            }
            if let end=cells.last(where:{$0.weights.contains(where:{$0>0})}) {
                score+=sqrt(end.weights[k%12])*1.2
            }
            if score>top {top=score;best=k}
        }
        return best
    }
    static func palette(_ key:Int)->[Chord] {
        let roots=key<12 ? [0,2,4,5,7,9,11] : [0,2,3,5,7,8,10]
        let forms=key<12 ? ["","m","m","","","m","dim"] : ["m","dim","","m","m","",""]
        let types:[String:[Int]]=["":[0,4,7],"m":[0,3,7],"dim":[0,3,6],"7":[0,4,7,10],"maj7":[0,4,7,11],"m7":[0,3,7,10],"sus4":[0,5,7]]
        var chords=[Chord]()
        for i in roots.indices {
            chords.append(.init(root:(key+roots[i])%12,suffix:forms[i],intervals:types[forms[i]]!))
        }
        chords.append(.init(root:(key+7)%12,suffix:"7",intervals:types["7"]!))
        for i in roots.indices where forms[i] != "dim" && !(key<12 && i==4) {
            let type=forms[i]=="m" ? "m7":"maj7"
            chords.append(.init(root:(key+roots[i])%12,suffix:type,intervals:types[type]!))
        }
        chords.append(.init(root:(key+7)%12,suffix:"sus4",intervals:types["sus4"]!))
        return chords
    }
    // Compare the melody with each chord and trace the best path through the phrase.
    static func assign(_ cells:inout [Cell],_ options:[Chord],_ key:Int) {
        let count=options.count
        let prior=key<12 ? [0.64,0.14,0.02,0.43,0.42,0.40,-1.4,0.18]:[0.64,-1.4,0.35,0.36,0.17,0.42,0.32,0.29]
        let tones=options.map{$0.tones}
        var previous=[Double](), path=[[Int]](), sequence=[Int]()
        for i in cells.indices {
            let notes=cells[i].weights,total=notes.reduce(0,+)
            if total==0 {continue}
            var current=[Double](),back=[Int]()
            for j in 0..<count {
                let chord=options[j],root=chord.root
                var score=j<8 ? prior[j] : -0.32
                for pc in 0..<12 where notes[pc]>0 {
                    let interval=(pc+12-root)%12
                    let fit:Double
                    if tones[j].contains(pc) {fit=interval==0 ? 3.7:(interval==7 ? 3.0:3.45)}
                    else if [2,9,10,11].contains(interval) {fit=0.15}
                    else if tones[j].contains((pc+11)%12) {fit = -2.15}
                    else {fit = -0.80}
                    score+=fit*notes[pc]/total
                }
                var pred=0
                if previous.isEmpty {
                    if j==0 {score+=0.60}
                } else {
                    var high = -Double.infinity
                    for k in previous.indices {
                        let from=options[k].root, distance=(root+12-from)%12
                        var move:Double
                        switch distance {
                        case 5: move=0.81
                        case 2,10: move=0.49
                        case 3,8,9: move=0.34
                        case 7: move=0.22
                        case 0: move=k==j ? -0.12:-0.42
                        default: move=0
                        }
                        if j==0 && from==(key+7)%12 {move+=0.48}
                        if k==7 && j != 0 {move-=0.60}
                        if cells[i].part==1 && distance==0 {move+=0.25}
                        if previous[k]+move>high {high=previous[k]+move;pred=k}
                    }
                    score+=high
                }
                back.append(pred);current.append(score)
            }
            sequence.append(i);path.append(back);previous=current
        }
        guard !previous.isEmpty else{return}
        previous[0]+=0.58
        var k=previous.indices.max{previous[$0]<previous[$1]}!
        for n in sequence.indices.reversed(){cells[sequence[n]].choice=k;k=path[n][k]}
    }

    init(_ song:Song,_ req:ChordRequest,availableBars:Int?=nil)throws {
        guard let src=song.melodySources.first(where:{$0.id==req.source}) else{throw Issue("歌メロのトラックを選んでください。")}
        guard req.first>=1,req.first<=9999,req.last>=0,req.last<=9999,
              req.last==0 || req.last>=req.first, (1...2).contains(req.divisions),(-1...23).contains(req.key)
        else{throw Issue("開始と終了の小節番号を確認してください。")}
        let final=req.last==0 ? song.lastMusicBar:req.last
        guard final>=req.first,final<=9999,final<=(availableBars ?? song.lastMusicBar) else{throw Issue("演奏は\(song.lastMusicBar)小節目までです。範囲を確認してください。")}
        let from=song.tickAt(req.first),to=song.tickAt(final+1)
        var slices=[Cell](),notes=[Note]()
        for b in req.first...final {
            let a=song.tickAt(b),span=song.tickAt(b+1)-a
            guard span>=req.divisions else{throw Issue("分割するには小節が短すぎます。")}
            for part in 0..<req.divisions {
                slices.append(.init(bar:b,part:part,start:a+span*part/req.divisions-from,end:a+span*(part+1)/req.divisions-from))
            }
        }
        for id in src.tracks {
            let tr=song.tracks[id]
            for idx in tr.onsets {
                let on=tr.events[idx]
                if on.t>=to {break}
                guard let off=tr.pairs[idx],tr.events[off].t>from else{continue}
                let a=max(from,on.t),b=min(to,tr.events[off].t)
                if b<=a {continue}
                let pitch=Int(on.bytes[1]),vel=Int(on.bytes[2])
                notes.append(.init(start:a-from,end:b-from,pitch:pitch,velocity:vel))
                var i=(Int(song.position(a))-req.first)*req.divisions
                while i<slices.count && slices[i].start<b-from {
                    let slice=slices[i]
                    let overlap=min(b-from,slice.end)-max(a-from,slice.start)
                    if overlap>0 {
                        let accent=on.t<=from+slice.start+song.ppq/12 ? 1.45:1.0
                        slices[i].weights[pitch%12]+=Double(overlap)*accent*(0.8+Double(vel)/320.0)
                    }
                    i+=1
                }
            }
        }
        guard !notes.isEmpty else{throw Issue("選んだ範囲に旋律がありません。トラックか小節を変更してください。")}
        let tonic=req.key<0 ? Self.infer(slices):req.key
        let chords=Self.palette(tonic)
        Self.assign(&slices,chords,tonic)
        var changes=[Int:[Int:Event]]()
        for track in song.tracks {
            for event in track.events where event.t<to && event.bytes[0]==255 {
                let type=Int(event.bytes[1])
                if (type==81 && event.bytes.count==6) || (type==88 && event.bytes.count==7) {
                    changes[type,default:[:]][event.t]=event
                }
            }
        }
        var meta=[Event]()
        for type in [88,81] {
            let data=changes[type] ?? [:]
            let fallback:[UInt8]=type==88 ? [255,88,4,4,2,24,8]:[255,81,3,7,161,32]
            let active=data.keys.filter{$0<=from}.max().flatMap{data[$0]?.bytes} ?? fallback
            meta.append(.init(t:0,bytes:active))
            for t in data.keys.sorted() where t>from {meta.append(.init(t:t-from,bytes:data[t]!.bytes))}
        }
        key=tonic;options=chords;ppq=song.ppq;length=to-from
        request=req;cells=slices;melody=notes;timing=meta
    }

    // Root in the left hand, closest inversion to the previous right-hand notes.
    func data(withMelody:Bool=false)throws->Data {
        let name=Array("PianoDesk Chords \(request.first)-\(cells.last!.bar)".utf8)
        var events=[Event(t:0,bytes:[255,3,UInt8(name.count)]+name)]+timing
        var prev=[52,56,60]
        func add(_ pitch:Int,_ velocity:Int,_ channel:Int,_ a:Int,_ b:Int) {
            events.append(.init(t:a,bytes:[UInt8(144+channel),UInt8(pitch),UInt8(velocity)]))
            events.append(.init(t:b,bytes:[UInt8(128+channel),UInt8(pitch),0]))
        }
        guard cells.contains(where:{$0.choice>=0}) else{throw Issue("コードがすべて休みです。")}
        for c in cells where c.choice>=0 {
            let chord=options[c.choice],root=c.bass ?? chord.root,bass=root>=9 ? 24+root:36+root
            let pitches=(47...67).filter{chord.tones.contains($0%12)}
            let count=chord.intervals.count
            var best=Int.max,hand=[Int]()
            for i in 0...(pitches.count-count) {
                let trial=Array(pitches[i..<(i+count)])
                let motion=trial.reduce(0){total,n in total+(prev.map{abs($0-n)}.min() ?? 0)}
                let score=motion*2+abs(trial.reduce(0,+)/count-56)+max(0,bass+9-trial[0])*3
                if score<best {best=score;hand=trial}
            }
            let v=c.part==0 ? 58:51
            add(bass,v+4,0,c.start,c.end)
            for n in hand {add(n,n==hand.last ? v:v-7,0,c.start,c.end)}
            prev=hand
        }
        if withMelody {
            for n in melody {add(n.pitch,min(116,max(78,n.velocity)),1,n.start,n.end)}
        }
        func order(_ e:Event)->Int {e.off ? 0:(e.on ? 2:1)}
        events.sort{$0.t==$1.t ? order($0)<order($1):$0.t<$1.t}
        var payload=[UInt8](),last=0
        for e in events {payload+=try vlq(e.t-last);payload+=e.bytes;last=e.t}
        payload+=try vlq(length-last);payload += [255,47,0]
        var buf=Array("MThd".utf8)+[0,0,0,6,0,0,0,1,UInt8(ppq>>8),UInt8(ppq&255)]
        buf+=Array("MTrk".utf8)
        buf+=withUnsafeBytes(of:UInt32(payload.count).bigEndian){Array($0)}
        return Data(buf+payload)
    }
}
