import Foundation

extension Roll {
    // All plug-in ticks are 960 PPQ. Merge the tracks of a piano export, keeping channels.
    static func importing(_ data:Data, at first:Int) throws -> Roll {
        let song=try Song(data)
        var num=4,den=4,bpm=120000
        var events=[(Int,Int)]()
        var end=0
        for tr in song.tracks {
            for e in tr.events {
                let b=e.bytes
                if b.starts(with:[255,88,4]),b.count==7 {
                    let n=Int(b[3]),d=1<<Int(b[4])
                    guard n<=32, e.t==0 || (n==num && d==den) else{throw Issue("一定拍子のピアノMIDIを選んでください。")}
                    num=n;den=d
                }
                if e.t==0,b.starts(with:[255,81,3]),b.count==6 {
                    let us=b.suffix(3).reduce(0){$0*256+Int($1)}
                    bpm=min(999000,max(4000,60000000000/max(1,us)))
                }
                let cc=b[0]&240==176 && b[1]==64
                guard e.on || e.off || cc else{continue}
                let tick=(e.t*960+song.ppq/2)/song.ppq
                let value=Int(b[0]&15)<<16 | Int(b[1])<<8 | (e.off ? 0:Int(b[2]))
                events.append((tick,value | (cc ? pedal:0)))
                end=max(end,tick+(e.on ? 1:0))
                guard events.count<=65536 else{throw Issue("65,536イベント以内に分けてください。")}
            }
        }
        let span=3840*num/den, bars=(end+span-1)/span
        guard (1...256).contains(bars),first>=1,first<=10000-bars else{throw Issue("最大256小節、終了は9999小節までです。")}
        var roll=Roll(words:Array(repeating:0,count:size))
        roll.words.replaceSubrange(0..<8,with:[first,first+bars-1,span,bpm,num,den,events.count,1].map(Int32.init))
        for (i,x) in events.sorted(by:{$0.0<$1.0}).enumerated(){
            roll.words[8+i*2]=Int32(x.0);roll.words[9+i*2]=Int32(x.1)
        }
        return roll
    }

    func analysis(key:Int,division:Int,performance:Bool)throws->Harmony {
        let bars=last-first+1
        var h=try Harmony(Song(midi()),ChordRequest(first:1,last:bars,divisions:division,key:key),availableBars:bars)
        h.expand()
        if performance {h.recognize()}
        return h
    }
}

extension Harmony {
    // Fit sustained pitch classes, then prefer simple spellings and the actual low voice.
    mutating func recognize(){
        var bass=[Int](repeating:128,count:cells.count)
        for note in melody {
            var j=note.start*cells.count/length
            while j<cells.count && cells[j].start<note.end {
                if min(cells[j].end,note.end)-max(cells[j].start,note.start)>min(50,(cells[j].end-cells[j].start)/8) {
                    bass[j]=min(bass[j],note.pitch)
                }
                j+=1
            }
        }
        let tones=options.map(\.tones)
        for i in cells.indices {
            let w=cells[i].weights,total=w.reduce(0,+)
            guard total>0 else{cells[i].choice = -1; continue}
            let low=bass[i]%12
            var best = -Double.infinity
            for k in options.indices {
                let c=options[k], pcs=tones[k]
                let covered=pcs.reduce(0.0){$0+w[$1]}/total
                let missing=pcs.filter{w[$0]<total*0.018}.count
                let root=c.root==low ? 0.22:(pcs.contains(low) ? 0.05:0)
                let fit=covered*4+root-Double(missing)*0.42-Double(pcs.count)*0.045
                if fit>best {best=fit;cells[i].choice=k}
            }
            let chord=options[cells[i].choice]
            if bass[i]<128,low != chord.root,chord.tones.contains(low){cells[i].bass=low}
        }
    }
}

struct StyleProfile:Codable,Identifiable {
    struct Touch:Codable {
        let tick:Int, length:Int, pitch:Int, velocity:Int, degree:Int
        let left:Bool
        // Absent in profiles saved before 2.0.1.
        var bass:Bool?
    }
    struct Foot:Codable {let tick:Int,value:Int}
    struct Measure:Codable {
        var notes=[Touch](), pedal=[Foot]()
    }
    let id:UUID,name:String,span:Int
    var bars:[Measure]
    var noteCount:Int {bars.reduce(0){$0+$1.notes.count}}
    var summary:String {
        let notes=bars.flatMap(\.notes)
        let low=notes.filter(\.left).count
        let v=notes.map(\.velocity)
        return "\(bars.count)小節 · \(notes.count)音（低音 \(low)）· 強弱 \(v.min() ?? 0)〜\(v.max() ?? 0) · ペダル \(bars.flatMap(\.pedal).count)回"
    }
    // Optional chord chart positions are relative to the first measure, in 960 PPQ.
    struct Anchor {let tick:Int,root:Int,bass:Int}
    init(_ roll:Roll,name:String,chart:[Anchor]=[])throws{
        id=UUID();self.name=name;span=roll.span
        let h=try roll.analysis(key:-1,division:2,performance:true)
        var measures=Array(repeating:Measure(),count:roll.last-roll.first+1)
        let anchors=chart.sorted{$0.tick<$1.tick}
        let grouped=Dictionary(grouping:h.melody,by:{$0.start/roll.span})
        for (bar,notes) in grouped {
            let sorted=notes.map(\.pitch).sorted()
            let split=min(57,max(45,(sorted.first!+sorted[sorted.count/2])/2+1))
            for n in notes {
                let cell=h.cells[min(h.cells.count-1,n.start*2/roll.span)]
                let anchor=anchors.last{$0.tick<=n.start}
                let root=anchor?.root ?? (cell.choice<0 ? n.pitch%12:h.options[cell.choice].root)
                let bass=anchor?.bass ?? cell.bass ?? root
                let touch=Touch(tick:n.start%roll.span,length:n.end-n.start,pitch:n.pitch,
                                velocity:n.velocity,degree:(n.pitch-root+12)%12,left:n.pitch<split,
                                bass:n.pitch<split && n.pitch%12==bass)
                measures[bar].notes.append(touch)
            }
        }
        for j in 0..<roll.count where Int(roll.words[9+2*j]) & Roll.pedal != 0 {
            let tick=Int(roll.words[8+2*j]),bar=min(tick/roll.span,measures.count-1)
            measures[bar].pedal.append(.init(tick:tick-bar*roll.span,value:Int(roll.words[9+2*j])&127))
        }
        guard let a=measures.firstIndex(where:{!$0.notes.isEmpty}),let b=measures.lastIndex(where:{!$0.notes.isEmpty}) else{throw Issue("参考にできる音がありません。")}
        bars=Array(measures[a...b])
    }

    static var folder:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("PianoDesk/Styles-v2",isDirectory:true)
    }
    func file(in folder:URL)->URL {folder.appendingPathComponent(id.uuidString+".json")}
    func save(in folder:URL=Self.folder)throws{
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try JSONEncoder().encode(self).write(to:file(in:folder),options:.atomic)
    }
    static func load(in folder:URL=Self.folder)->[Self] {
        let files=(try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? []
        return files.filter{$0.pathExtension=="json"}.compactMap { url -> Self? in
            guard let data=try? Data(contentsOf:url),let p=try? JSONDecoder().decode(Self.self,from:data),
                  url.lastPathComponent==p.id.uuidString+".json",(30...122880).contains(p.span),
                  (1...256).contains(p.bars.count),p.bars.allSatisfy({ bar in
                      bar.notes.allSatisfy{(0..<p.span).contains($0.tick) && (1...31500000).contains($0.length) && (0...127).contains($0.pitch) && (1...127).contains($0.velocity) && (0...11).contains($0.degree)} &&
                      bar.pedal.allSatisfy{(0...p.span).contains($0.tick) && (0...127).contains($0.value)}
                  }) else{return nil}
            return p
        }.sorted{$0.name<$1.name}
    }
}
