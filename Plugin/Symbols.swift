import Foundation

// The legacy menu's IDs are part of the AU state. Only append new colors.
extension Harmony {
    static let colors:[(String,[Int])] = [
        ("add9",[0,4,7,14]),("m9",[0,3,7,10,14]),("9",[0,4,7,10,14]),
        ("7sus4",[0,5,7,10]),("dim7",[0,3,6,9]),("6",[0,4,7,9]),
        ("m6",[0,3,7,9]),("maj9",[0,4,7,11,14]),("m7b5",[0,3,6,10]),
        ("sus2",[0,2,7]),("13",[0,4,7,10,14,21]),("m11",[0,3,7,10,14,17])]
    func symbol(_ i:Int)->String {
        let c=cells[i],name=chordName(c.choice,tonic(i))
        if let bass=c.bass, c.choice>=0, bass != options[c.choice].root {
            return name+"/"+Self.spelling(tonic(i))[bass]
        }
        return name
    }
    func parseSymbol(_ input:String)throws->(Int,Int?){
        let bad=Issue("「\(input)」を確認してください。例　Cmaj7、Dm9、G/B")
        let parts=input.replacingOccurrences(of:"♭",with:"b").replacingOccurrences(of:"♯",with:"#").components(separatedBy:"/")
        func pitch(_ s:String)throws->(Int,String){
            var t=s
            guard !t.isEmpty,let n=["C":0,"D":2,"E":4,"F":5,"G":7,"A":9,"B":11][String(t.removeFirst()).uppercased()] else{throw bad}
            var off=0
            if t.first=="b" || t.first=="#"{off=t.removeFirst()=="b" ? -1:1}
            return ((n+off+12)%12,t)
        }
        let (root,suffix)=try pitch(parts[0])
        let name=["M7":"maj7","M9":"maj9","min":"m","min7":"m7","maj":"","ø":"m7b5"][suffix] ?? suffix
        guard parts.count<=2,let id=options.firstIndex(where:{$0.root==root && $0.suffix==name}) else{throw bad}
        if parts.count==1 {return (id,nil)}
        let (bass,s)=try pitch(parts[1]);guard s.isEmpty else{throw bad}
        return (id,bass)
    }

}
