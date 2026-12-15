import Foundation

@main struct PhraseTest {
    static func bar(_ number:Int,_ span:Int=3840) -> PhraseLibrary.Bar {
        let notes=[36,55,64,72,84,76,72].enumerated().map { i,p in
            StyleProfile.Touch(tick:[0,0,0,480,720,960,1200][i],length:460,pitch:p,
                velocity:70+i*5,degree:p%12,left:p<55,bass:p==36)
        }
        return PhraseLibrary.Bar(song:0,bar:number,bpm:81,span:span,activity:3,initial:0,shape:String(number),
            measure:.init(notes:notes,pedal:[.init(tick:24,value:127)]),
            top:84,leap:12,high:4,width:28,attacks:5,velocity:85,duration:460,offbeat:3)
    }
    static func main() throws {
        let library=PhraseLibrary(version:1,bars:[bar(1),bar(3),bar(4),bar(5,2880),bar(6,2880)])
        let input=ArrangementTest.example()
        var h=try input.analysis(key:0,division:2,performance:true)
        let d=try h.parseSymbol("D/F#")
        for i in h.cells.indices {h.cells[i].choice=d.0;h.cells[i].bass=d.1}
        var job=Arrangement(range:34...35,genre:.ballad,change:.keep,personal:library,blend:100)
        let pair=try library.select(job,input,h)
        precondition(pair.map(\.bar)==[3,4])
        var motion=bar(1),space=bar(3)
        motion.feel = .flight;space.feel = .space
        let classified=PhraseLibrary(version:1,bars:[motion,bar(2),space,bar(4)])
        for feel in [Feel.flight,.space] {
            var explicit=job
            explicit.feel=feel
            for take in 0...3 {
                explicit.variation=take
                let chosen=try classified.select(explicit,input,h)
                precondition(chosen.first?.feel==feel && chosen.count==2)
            }
        }
        let result=try job.render(input,h)
        let tr=try Song(result.midi()).tracks[0]
        let on=tr.events.filter{$0.on}
        precondition(!tr.faulty && tr.events.last?.t==7680 && result.first==34 && result.last==35)
        precondition(on.filter{$0.t==0}.map{$0.bytes[1]}.min()==42)
        precondition(on.filter{$0.t==720}.first?.bytes[1]==86)
        precondition(on.allSatisfy{[2,6,9].contains(Int($0.bytes[1])%12)})
        precondition(tr.events.last{$0.bytes[0]==176}?.bytes[2]==0)
        h.cells[3].choice = -1
        let muted=try Song(job.render(input,h).midi()).tracks[0]
        precondition(!muted.events.contains{$0.on && (1920..<3840).contains($0.t)})
        precondition(muted.events.contains{$0.t==1920 && $0.bytes==[176,64,0]})
        job.blend=0
        let silent=try job.render(input,h).midi()
        job.personal=nil
        let baseline=try job.render(input,h).midi()
        precondition(silent==baseline)
        var waltz=input
        waltz.words[2]=2880;waltz.words[4]=3
        job.personal=library;job.blend=100
        let mixed=PhraseLibrary(version:1,bars:classified.bars+[bar(5,2880),bar(6,2880)])
        job.feel = .flight
        let triple=try mixed.select(job,waltz,h)
        precondition(Feel.auto.preferred(for:.pop,crest:true,intensity:0.9) == .drive)
        precondition(Feel.auto.preferred(for:.jazz,crest:true,intensity:0.9) == .flight)
        precondition(Feel.auto.preferred(for:.ballad,crest:true,intensity:0.9) == nil)
        precondition(triple.map(\.bar)==[5,6])
        let duple=PhraseLibrary(version:1,bars:[bar(1)])
        precondition((try? duple.select(job,waltz,h))==nil)
        print("PASS phrase continuity, register, slash bass, range, pedal, rest, zero blend and meter isolation")
    }
}
