import Foundation
private struct Reader {
    var bytes:[UInt8]
    var i=0
    var invalid:Issue {Issue("MIDIの形式が不正か、未対応のイベントがあります。")}
    mutating func take(_ n:Int)throws->[UInt8]{
        guard n>=0, n<=bytes.count-i else {throw invalid}
        defer {i+=n}
        return Array(bytes[i..<(i+n)])
    }
    mutating func read(_ n:Int)throws->Int {try take(n).reduce(0){($0<<8)|Int($1)}}
    mutating func vlq()throws->Int {
        var v=0
        for _ in 0..<4 {
            let b=try read(1)
            v=v*128+(b&127)
            if b<128{return v}
        }
        throw invalid
    }
}
func vlq(_ n:Int)throws->[UInt8]{
    guard (0...0x0fffffff).contains(n) else {throw Issue("イベントの間隔が大きすぎます。")}
    var x=n,b=[UInt8(x&127)]
    while x>=128 {x >>= 7;b.insert(UInt8(x&127)|128,at:0)}
    return b
}
struct Event {
    var t:Int, bytes:[UInt8]
    var key:Int {Int(bytes[0]&15)*128+Int(bytes[1])}
    var on:Bool {bytes[0]&240==144 && bytes[2]>0}
    var off:Bool {bytes[0]&240==128 || (bytes[0]&240==144 && bytes[2]==0)}
}
struct Track {
    var title:String, raw:[UInt8], events=[Event](), pairs=[Int:Int](), onsets=[Int]()
    var faulty=false
    init(_ data:[UInt8],_ number:Int)throws {
        raw=data;title="Track \(number)"
        var r=Reader(bytes:data),t=0,status=0,active=[Int:[Int]]()
        while r.i<data.count {
            t+=try r.vlq()
            guard r.i<data.count else {throw r.invalid}
            let b=Int(data[r.i])
            if b>=128 {status=b;r.i+=1}
            var payload=[UInt8(status)]
            if status==255 || status==240 || status==247 {
                if status==255 {payload+=try r.take(1)}
                let count=try r.vlq(), content=try r.take(count)
                if status==255 && payload[1]==3,let name=String(bytes:content,encoding:.utf8),!name.isEmpty {title=name}
                payload+=try vlq(count);payload+=content;status=0
            } else {
                guard (128...239).contains(status) else {throw r.invalid}
                let d=try r.take((192...223).contains(status) ? 1:2)
                guard d.allSatisfy({$0<128}) else {throw r.invalid}
                payload+=d
            }
            let e=Event(t:t,bytes:payload),i=events.count
            if e.on {
                if !(active[e.key]?.isEmpty ?? true){faulty=true}
                active[e.key,default:[]].append(i);onsets.append(i)
            } else if e.off {
                if let start=active[e.key]?.first {
                    active[e.key]?.removeFirst()
                    pairs[start]=i
                    if events[start].t==t {faulty=true}
                } else {faulty=true}
            }
            events.append(e)
            if events.count>500000 {throw Issue("イベントが多すぎます。対象のリージョンを分けてください。")}
        }
        if pairs.count != onsets.count {faulty=true}
    }
}
struct Rendered {
    var data:Data, affected:Int, removed:Int, points:[(Double,Int,Int)], warnings:String
}
struct Song {
    let header:[UInt8],ppq:Int
    var tracks=[Track](),meters=[(t:Int,bar:Int,span:Int)]()
    var choices:[Int] {tracks.indices.filter{!tracks[$0].onsets.isEmpty}}
    init(_ data:Data)throws {
        guard data.count<=16_000_000 else {throw Issue("16 MB以内のMIDIを指定してください。")}
        var r=Reader(bytes:Array(data))
        guard try r.take(4)==Array("MThd".utf8),try r.read(4)==6,try r.read(2)<2 else {throw Issue("標準MIDIファイル（形式0・1）を指定してください。")}
        let count=try r.read(2)
        ppq=try r.read(2)
        guard ppq>0,ppq<32768,count>0,count<=2048 else {throw r.invalid}
        header=Array(data.prefix(14))
        var sig=[0:4*ppq]
        for i in 0..<count {
            guard try r.take(4)==Array("MTrk".utf8) else {throw r.invalid}
            let length=try r.read(4)
            let track=try Track(r.take(length),i+1)
            for e in track.events where e.bytes.starts(with:[255,88,4]) && e.bytes.count==7 {
                guard e.bytes[4]<8,e.bytes[3]>0 else {throw r.invalid}
                sig[e.t]=max(1,ppq*4*Int(e.bytes[3])/(1<<Int(e.bytes[4])))
            }
            tracks.append(track)
        }
        guard r.i==data.count,!choices.isEmpty else {throw Issue("編集できるノートが見つかりません。")}
        for t in sig.keys.sorted() {
            let bar=meters.last.map{$0.bar+(t-$0.t+$0.span-1)/$0.span} ?? 1
            meters.append((t,bar,sig[t]!))
        }
    }
    func position(_ t:Int)->Double {
        let m=meters.last{$0.t<=t}!
        return Double(m.bar)+Double(t-m.t)/Double(m.span)
    }
    func previewStart(_ index:Int,_ plan:Plan)throws->Double {
        let track=tracks[index]
        guard let note=track.onsets.first(where:{plan.applies(Int(position(track.events[$0].t)))}) else {
            throw Issue("範囲内に編集対象の音がありません。開始・終了・保護を確認してください。")
        }
        let start=track.events[note].t
        var tick=0, micros=500000, seconds=0.0
        let tempos=tracks.flatMap{$0.events.filter{$0.t<start && $0.bytes.count==6 && $0.bytes.starts(with:[255,81,3])}}.sorted{$0.t<$1.t}
        for e in tempos {
            seconds+=Double(e.t-tick)*Double(micros)/(1e6*Double(ppq))
            tick=e.t
            micros=max(1,e.bytes.suffix(3).reduce(0){$0*256+Int($1)})
        }
        seconds+=Double(start-tick)*Double(micros)/(1e6*Double(ppq))
        return max(0,seconds-0.18)
    }
    func render(_ index:Int,_ plan:Plan)throws->Rendered {
        if let error=plan.invalid {throw Issue(error)}
        guard choices.contains(index) else {throw Issue("編集するトラックを選んでください。")}
        let tr=tracks[index]
        if tr.faulty && (plan.length != 100 || plan.thin != 0) {
            throw Issue("同音の重複、長さゼロ、またはノート終端の欠落があります。強弱のみ編集できます。")
        }
        func inside(_ start:Int,_ end:Int)->Bool {
            let a=Int(position(start)),b=Int(position(end))
            return plan.applies(a) && plan.applies(b) && !(a<plan.keep && plan.keep<b)
        }
        var es=tr.events, removed=Set<Int>(),changed=0,points=[(Double,Int,Int)]()
        if plan.thin>0 {
            var group=[Int]()
            func prune(){
                for ch in Dictionary(grouping:group,by:{es[$0].key/128}).values where ch.count>=4 {
                    let inner=ch.sorted{es[$0].bytes[1]<es[$1].bytes[1]}.dropFirst().dropLast()
                    let ordered=inner.filter{inside(es[$0].t,es[tr.pairs[$0]!].t)}.sorted{es[$0].bytes[2]<es[$1].bytes[2]}
                    for i in ordered.prefix(plan.thin==1 ? 1:ordered.count) {
                        removed.insert(i); removed.insert(tr.pairs[i]!)
                    }
                }
            }
            for i in tr.onsets {
                if let first=group.first,es[i].t-es[first].t>max(1,ppq/24) || Int(position(es[i].t)) != Int(position(es[first].t)) {prune();group=[]}
                if plan.applies(Int(position(es[i].t))) {group.append(i)}
            }
            prune()
        }
        var next=[Int:Int]()
        for i in tr.onsets.reversed() where !removed.contains(i){
            let e=es[i],t=e.t,pos=position(t),n=Int(e.bytes[1]),v=Int(e.bytes[2])
            if plan.applies(Int(pos)) {
                let vel=plan.velocity(v,n,Double(t)/Double(ppq),pos)
                es[i].bytes[2]=UInt8(vel)
                var diff=vel != v
                if plan.length != 100,let j=tr.pairs[i] {
                    let old=es[j].t
                    var end=t+max(1,(old-t)*plan.length/100)
                    end=min(end,next[e.key].map{max(t+1,$0-1)} ?? Int.max,es.last!.t)
                    if end != old && inside(t,max(old,end)) {
                        es[j].t=end;diff=true
                    }
                }
                if diff {changed+=1}
            }
            next[e.key]=t
            points.append((pos,n,Int(es[i].bytes[2])))
        }
        var bytes=header
        for (id,track) in tracks.enumerated() {
            var chunk=[UInt8]()
            if id != index || (removed.isEmpty && changed==0){chunk=track.raw}
            else {
                var last=0
                let order=es.indices.filter{!removed.contains($0)}.sorted{es[$0].t==es[$1].t ? $0<$1:es[$0].t<es[$1].t}
                for k in order {
                    chunk+=try vlq(es[k].t-last);chunk+=es[k].bytes;last=es[k].t
                }
            }
            bytes+=Array("MTrk".utf8)
            bytes+=withUnsafeBytes(of:UInt32(chunk.count).bigEndian){Array($0)}
            bytes+=chunk
        }
        return Rendered(data:Data(bytes),affected:changed,removed:removed.count/2,points:points.reversed(),warnings:tr.faulty ? "同音の重なりや長さについて要確認":"")
    }
}
