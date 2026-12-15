import Foundation

enum ColorMode:Int,CaseIterable {
    case standard,borrowed,secondary,tritone,rich
    var name:String {["基本","借用和音","セカンダリードミナント","裏コード","ミックス"][rawValue]}
}
struct Direction:Equatable {
    var mode:ColorMode?
    var first:Int?
    var last:Int?
    var target:Int?
    var shift:Int?
    var motion:Bool?
    var redo=false
}

extension Harmony {
    // Append a fixed extension after the original palette. Older AU presets keep their IDs.
    mutating func expand() {
        if options.count>20 {return}
        for k in 0..<24 {
            for chord in Self.palette(k) where !options.contains(where:{$0.root==chord.root && $0.suffix==chord.suffix}) {
                options.append(chord)
            }
        }
        for (suffix,intervals) in Self.colors {
            for root in 0..<12 {options.append(.init(root:root,suffix:suffix,intervals:intervals))}
        }
    }
    func tonic(_ i:Int)->Int { cells[i].localKey<0 ? key:cells[i].localKey }
    func chordName(_ id:Int,_ k:Int)->String {
        guard options.indices.contains(id) else{return "休み"}
        let c=options[id], degree=(c.root+12-k%12)%12
        let notes = [1,3,8,10].contains(degree) && k%12==0 ? Self.flats:Self.spelling(k)
        return notes[c.root]+c.suffix
    }
    struct Candidate {
        let id:Int, kind:ColorMode
        let resolve:Int?
        let bias:Double
    }
    func pool(_ k:Int,_ mode:ColorMode)->[Candidate] {
        let native=Self.palette(k)
        var result=[Candidate]()
        func add(_ root:Int,_ suffix:String,_ kind:ColorMode,_ bias:Double,_ goal:Int?=nil){
            guard let id=options.firstIndex(where:{$0.root==root && $0.suffix==suffix}) else{return}
            if result.contains(where:{$0.id==id && $0.resolve==goal}) {return}
            result.append(Candidate(id:id,kind:kind,resolve:goal,bias:bias))
        }
        for (i,c) in native.enumerated(){
            // The natural minor subtonic has a minor seventh, not a major seventh.
            if k>=12 && c.root==(k+10)%12 && c.suffix=="maj7" {continue}
            let triad = i==0 ? 0.52 : (i==3 || i==4 ? 0.26:0.02)
            add(c.root,c.suffix,.standard,c.suffix=="dim" ? -1.25:(i<7 ? triad:(i==7 ? 0.1:-0.36)))
        }
        if mode == .borrowed || mode == .rich {
            let parallel=Self.palette((k+12)%24)
            for i in (k<12 ? [3,5,6,2,0]:[3,0,4,1,5]) {
                let c=parallel[i]
                add(c.root,c.suffix,.borrowed,i==3 ? 0.02:-0.36)
            }
        }
        for (i,c) in native.prefix(7).enumerated() where c.suffix != "dim" {
            if (mode == .secondary || mode == .rich) && i != 0 {
                add((c.root+7)%12,"7",.secondary,-0.5,c.root)
            }
            if mode == .tritone || mode == .rich {
                add((c.root+1)%12,"7",.tritone,-0.82,c.root)
            }
        }
        return result
    }
    func menuIDs(_ i:Int)->[Int] {
        var ids=[Int]()
        for c in pool(tonic(i),.rich) where !ids.contains(c.id) {ids.append(c.id)}
        return ids
    }

    private func melodicFit(_ id:Int,_ weights:[Double],_ total:Double)->Double {
        let c=options[id],tones=c.tones
        var score=0.0
        for n in weights.indices where weights[n]>0 {
            let degree=(n+12-c.root)%12
            let fit:Double
            if tones.contains(n) {fit=degree==0 ? 3.7:(degree==7 ? 3.0:3.45)}
            else if tones.contains((n+11)%12) {fit = -2.2}
            else if [2,9,10,11].contains(degree) {fit=0.2}
            else {fit = -0.8}
            score+=fit*weights[n]/total
        }
        return score
    }
    private func transition(_ from:Candidate,_ to:Candidate,_ k:Int)->Double? {
        let a=options[from.id],b=options[to.id]
        if let goal=from.resolve {
            guard b.root==goal, b.suffix != "dim",b.suffix != "sus4" else{return nil}
            return 0.95
        }
        let jump=(b.root+12-a.root)%12
        if a.suffix=="7" && jump==5 {return 1.06}
        if b.root==k%12 && a.root==(k+7)%12 {return 1.15}
        if from.kind == .borrowed && b.root==k%12 {return 0.87}
        switch jump {
        case 5:return 0.78
        case 2,10:return 0.47
        case 3,8,9:return 0.3
        case 7:return 0.2
        case 0:return from.id==to.id ? -0.18:-0.46
        default:return 0
        }
    }
    private struct Step {
        let candidate:Candidate
        let score:Double
        let previous:Int
        let flags:Int
    }

    // Keep separate paths for "technique used" and "different from current".
    // A dominant without its resolution can never win, even at a range boundary.
    mutating func revise(_ d:Direction,origin:Int,style:ColorMode,history:[[Int]]=[])throws {
        guard !cells.isEmpty else{throw Issue("メロディーを取得してください。")}
        let first=d.first ?? origin,last=d.last ?? (origin+cells.last!.bar-1)
        guard first>=origin,first<=last,last<origin+cells.last!.bar else{throw Issue("指定した小節が取得範囲外です。上の開始・終了を確認してください。")}
        let mode=d.mode ?? style
        var target=d.target
        let keyAtStart=tonic((first-origin)*request.divisions)
        if let offset=d.shift {target=(keyAtStart%12+offset+12)%12+(keyAtStart>=12 ? 12:0)}
        if let k=target,!(0..<24).contains(k) {throw Issue("転調先を確認してください。")}
        expand()
        var keys=cells.indices.map{tonic($0)}
        var edit=Set<Int>()
        for i in cells.indices where (first...last).contains(origin+cells[i].bar-1) {
            if let target {keys[i]=target}
            if !cells[i].locked && cells[i].weights.contains(where:{$0>0}) {edit.insert(i)}
        }
        guard !edit.isEmpty else{throw Issue("対象が休みか固定済みです。コード名から固定を解除できます。")}
        let requested=mode != .standard && mode != .rich
        var pools=[Int:[Candidate]](), layers=[[Step]](), indices=[Int]()
        let lastEdit=edit.max()!
        for i in cells.indices {
            let cell=cells[i],k=keys[i],editable=edit.contains(i)
            let candidates:[Candidate]
            if editable {
                if pools[k]==nil {pools[k]=pool(k,mode)}
                candidates=pools[k]!
            }else{
                guard options.indices.contains(cell.choice) else{continue}
                candidates=[Candidate(id:cell.choice,kind:ColorMode(rawValue:cell.technique) ?? .standard,resolve:nil,bias:0)]
            }
            let prior=layers.last ?? [], total=cell.weights.reduce(0,+)
            var layer=[Step]()
            for c in candidates {
                var score=0.0, flags=0
                if editable {
                    let fit=melodicFit(c.id,cell.weights,total)
                    if c.kind != .standard && fit < -0.45 {continue}
                    score=fit+c.bias
                    if c.kind != .standard {flags |= 1}
                    if c.id != cell.choice {flags |= 2}
                    if i==lastEdit && options[c.id].root==k%12 {score+=0.64}
                    if i>0 && keys[i-1] != k && options[c.id].root==k%12 {score+=0.65}
                    if d.redo {
                        if c.id==cell.choice {score-=0.86}
                        for (n,h) in history.reversed().prefix(4).enumerated() where h.indices.contains(i) && h[i]==c.id {
                            score-=0.60/Double(n+1)
                        }
                    }
                }
                if prior.isEmpty {layer.append(Step(candidate:c,score:score,previous:-1,flags:flags));continue}
                var best=[Step?](repeating:nil,count:4)
                for (index,prev) in prior.enumerated() {
                    if prev.candidate.resolve != nil && indices.last != i-1 {continue}
                    guard let move=transition(prev.candidate,c,k) else{continue}
                    let f=prev.flags|flags, s=score+prev.score+move
                    if s>(best[f]?.score ?? -.infinity){best[f]=Step(candidate:c,score:s,previous:index,flags:f)}
                }
                layer+=best.compactMap{$0}
            }
            guard !layer.isEmpty else{throw Issue("候補がありません。対象範囲を広げてください。")}
            layers.append(layer);indices.append(i)
        }
        let final=layers.last!
        let viable=final.indices.filter{final[$0].candidate.resolve==nil && (!requested || final[$0].flags&1 != 0)}
        guard !viable.isEmpty else{throw Issue("この範囲では指定の和音を自然に解決できません。次の小節も含めてください。")}
        let changed=viable.filter{final[$0].flags&2 != 0}
        if d.redo && changed.isEmpty {throw Issue("固定条件のまま別案を作れません。範囲か手法を変えてください。")}
        var cursor=(d.redo ? changed:viable).max{final[$0].score<final[$1].score}!
        for l in layers.indices.reversed() {
            let i=indices[l],step=layers[l][cursor]
            if edit.contains(i) {
                if cells[i].choice != step.candidate.id {cells[i].bass=nil}
                cells[i].choice=step.candidate.id
                cells[i].technique=step.candidate.kind.rawValue
            }
            cursor=step.previous
        }
        for i in cells.indices {cells[i].localKey=keys[i]==key ? -1:keys[i]}
    }
}
