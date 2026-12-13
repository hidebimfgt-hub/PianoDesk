import Foundation

@main struct TheoryTest {
    static func fixture(_ notes:[Int],first:Int=33)->Roll {
        var r=Roll(words:[Int32](repeating:0,count:Roll.size))
        r.words.replaceSubrange(0..<8,with:[first,first+notes.count-1,3840,120000,4,4,notes.count*2,1].map{Int32($0)})
        for (i,pitch) in notes.enumerated(){
            let a=i*3840,b=a+3840,k=pitch*256
            r.words.replaceSubrange((8+4*i)..<(12+4*i),with:[a,k+80,b,k].map{Int32($0)})
        }
        return r
    }
    static func main() throws {
        let r=fixture([72,69,71,72,76,74,71,72])
        let basic=try Harmony(Song(r.midi()),ChordRequest(source:0,first:1,last:8,key:0))
        let orig=basic.cells.map{$0.choice}
        var legacy=try r.arrange(basic,false)
        legacy.words[8+2*legacy.count+4+8]=0
        let legacyRead=try r.restore(legacy).0
        precondition(legacyRead.cells.map{$0.choice}==orig)
        for mode in ColorMode.allCases {
            var h=basic
            h.cells[0].locked=true
            try h.revise(Direction(mode:mode,redo:true),origin:r.first,style:.standard)
            precondition(h.cells[0].choice==orig[0] && h.cells.map{$0.choice} != orig)
            if mode == .secondary || mode == .tritone || mode == .borrowed {
                precondition(h.cells.contains{$0.technique==mode.rawValue})
            }
            for (i,c) in h.cells.enumerated() where c.technique==2 || c.technique==3 {
                let a=h.options[c.choice], b=h.options[h.cells[i+1].choice]
                precondition(a.suffix=="7" && (a.root+12-b.root)%12==(c.technique==2 ? 7:1))
            }
            print(mode.name,h.cells.indices.map{h.chordName(h.cells[$0].choice,h.tonic($0))})
            for arp in [true,false] {
                let score=try r.arrange(h,arp)
                let song=try Song(score.midi(forPlacement:true,destination:9))
                precondition(!song.tracks[0].faulty && song.tracks[0].title=="PianoDesk 9-16")
                let restored=try r.restore(score)
                precondition(restored.0.cells.map{$0.choice}==h.cells.map{$0.choice} && restored.1==arp && restored.0.cells[0].locked)
            }
        }
        var m=basic
        try m.revise(Direction.parse("35〜38小節だけDメジャーに転調"),origin:33,style:.standard)
        precondition(m.cells.indices.map{m.tonic($0)}==[0,0,2,2,2,2,0,0])
        for i in [0,1,6,7] {precondition(m.cells[i].choice==orig[i])}
        let newM=try r.restore(r.arrange(m,true)).0
        precondition(newM.cells.map{$0.localKey}==m.cells.map{$0.localKey})
        precondition((try? m.revise(Direction(first:1),origin:33,style:.rich))==nil)
        precondition((try? m.revise(Direction(mode:.tritone,first:40),origin:33,style:.standard))==nil)
        var f=basic
        for i in f.cells.indices{f.cells[i].locked=true}
        precondition((try? f.revise(Direction(redo:true),origin:33,style:.rich))==nil)
        var mini=basic
        try mini.revise(Direction.parse("37小節目から半音上に転調"),origin:33,style:.standard)
        precondition(mini.tonic(4)==1 && mini.tonic(3)==0)
        let long=fixture(Array(repeating:72,count:256))
        var big=try Harmony(Song(long.midi()),ChordRequest(source:0,first:1,last:256,divisions:2,key:0))
        let then=Date()
        try big.revise(Direction(mode:.rich,redo:true),origin:33,style:.rich)
        print("512 cells seconds",Date().timeIntervalSince(then))
        let score=try long.arrange(big,true)
        let restored=try long.restore(score).0
        precondition(restored.cells.map{$0.choice}==big.cells.map{$0.choice})
        print("PASS legacy, MIDI, alternatives, locks, modulation, rests and resolutions")
    }
}
