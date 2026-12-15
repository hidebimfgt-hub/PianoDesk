import Foundation

@main struct ArrangementTest {
    static func example(_ ref:Bool=false)->Roll{
        var roll=Roll(words:Array(repeating:0,count:Roll.size))
        let pitches=[[36,52,55,60],[33,48,52,57],[38,53,57,62],[43,53,59,62]]
        var events=[(Int,Int)]()
        for (bar,keys) in pitches.enumerated(){
            let t=bar*3840
            for (j,key) in keys.enumerated(){
                let a=t+(ref ? [12,721,1492,2479][j]:0)
                events += [(a,key<<8 | (ref ? 47+8*j:73)),(ref ? a+440:t+3820,key<<8)]
            }
            if ref {events += [(t+96,Roll.pedal | (64<<8) | 93),(t+3150,Roll.pedal | (64<<8))]}
        }
        roll.words.replaceSubrange(0..<8,with:[33,36,3840,100000,4,4,Int32(events.count),1])
        for (i,e) in events.sorted(by:{$0.0<$1.0}).enumerated(){
            roll.words[8+i*2]=Int32(e.0);roll.words[9+i*2]=Int32(e.1)
        }
        return roll
    }

    static func main()throws{
        let input=try Roll.importing(example().midi(),at:33)
        var h=try input.analysis(key:0,division:1,performance:true)
        let labels=h.cells.indices.map{h.symbol($0)}
        precondition(labels==["C","Am","Dm","G7"],"\(labels)")
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let profile=try StyleProfile(example(true),name:"never-send-name")
        try profile.save(in:folder)
        let loaded=StyleProfile.load(in:folder)
        precondition(loaded.count==1 && loaded[0].id==profile.id && loaded[0].bars.count==4)
        h.cells[1].locked=true
        var rhythms=Set<[Int]>()
        for genre in Genre.allCases {
            for change in Change.allCases {
                let job=Arrangement(range:34...35,genre:genre,change:change,performance:true)
                let revised=try job.revise(h,origin:33)
                precondition(revised.symbol(0)=="C" && revised.symbol(1)=="Am" && revised.symbol(3)=="G7")
                if change == .keep {precondition(revised.symbol(2)=="Dm")}
                let roll=try job.render(input,revised)
                let tr=try Song(roll.midi(forPlacement:true)).tracks[0]
                precondition(roll.first==34 && roll.last==35 && !tr.faulty && tr.events.last!.t==7680)
                precondition(tr.title=="PianoDesk 34-35" && !tr.onsets.isEmpty)
                let (restored,_)=try input.restore(roll)
                precondition(restored.symbol(2)==revised.symbol(2) && restored.cells[1].locked)
                if change == .color {
                    rhythms.insert(tr.onsets.map{tr.events[$0].t/90})
                    print(genre.rawValue,tr.onsets.count,"notes")
                }
                if let last=tr.events.last(where:{$0.bytes[0]==176}) {precondition(last.bytes==[176,64,0])}
            }
        }
        precondition(rhythms.count==7)
        let job=Arrangement(range:33...33,genre:.pop,change:.keep,reference:loaded[0],blend:100)
        let result=try Song(job.render(input,h).midi()).tracks[0]
        precondition(result.onsets.map{result.events[$0].t}==[12,721,1492,2479])
        precondition(result.onsets.map{result.events[$0].bytes[2]}==[47,55,63,71])
        precondition(result.events.filter{$0.bytes[0]==176}.map{$0.t}==[96,3150])
        // C/E played with a low E and an upper root: only the low voice follows D/F#.
        var slash=example()
        slash.words[9]=40<<8 | 73
        slash.words[17]=40<<8
        var shape=try StyleProfile(slash,name:"slash",chart:[.init(tick:0,root:0,bass:4)])
        shape.bars[0].pedal=[.init(tick:100,value:100),.init(tick:3500,value:0)]
        var target=try input.analysis(key:0,division:2,performance:true)
        let d=try target.parseSymbol("D/F#")
        for i in 0...1 {target.cells[i].choice=d.0;target.cells[i].bass=d.1}
        let transfer=Arrangement(range:33...33,genre:.ballad,change:.keep,reference:shape,blend:100)
        let voiced=try Song(transfer.render(input,target).midi()).tracks[0].events
        precondition(voiced.filter{$0.on}.map{Int($0.bytes[1])}.sorted()==[42,54,57,62])
        precondition(voiced.filter{$0.off}.allSatisfy{$0.t==3820})
        target.cells[1].choice = -1
        let rest=try Song(transfer.render(input,target).midi()).tracks[0].events
        precondition(rest.filter{$0.off}.count==4 && rest.filter{$0.off}.allSatisfy{$0.t==1920})
        precondition(rest.filter{$0.bytes[0]==176}.map{$0.t}==[100,1920])
        let prompt=try job.prompt("静かに",source:input,h:h)
        precondition(!prompt.contains(profile.name) && prompt.contains("静かに"))
        for api in Service.allCases {
            let request=try api.request(prompt:prompt,model:"test",key:"dummy-key")
            precondition(request.url!.scheme=="https" && !request.url!.absoluteString.contains("dummy-key"))
            precondition(!String(decoding:request.httpBody!,as:UTF8.self).contains("dummy-key"))
            let chunk=["type":"text","text":#"{"bars":[{"bar":33,"gain":-3,"density":1,"delay":-4,"genre":"ジャズ","chords":["G/B"]}]}"#]
            let reply:[String:Any]
            switch api {
            case .openAI:reply=["output":[["type":"message","content":[chunk]]]]
            case .claude:reply=["content":[chunk]]
            case .gemini:reply=["candidates":[["content":["parts":[chunk]]]]]
            }
            let data=try JSONSerialization.data(withJSONObject:reply)
            let plan=try api.parse(data,range:33...33,div:1)
            precondition(plan[33]?.genre == .jazz && plan[33]?.gain == -3)
            precondition((try? api.parse(data,range:34...34,div:1))==nil)
            precondition((try? api.parse(Data(),range:33...33,div:1))==nil)
            let a=Arrangement(range:33...33,genre:.jazz,change:.reharm,plans:plan)
            let r=try a.revise(h,origin:33)
            precondition(r.symbol(0)=="G/B")
        }
        for div in [1,2] {
            let h=try input.analysis(key:-1,division:div,performance:false)
            for genre in Genre.allCases {
                let a=Arrangement(range:33...36,genre:genre,change:.color)
                let revised=try a.revise(h,origin:33)
                let song=try Song(a.render(input,revised).midi())
                precondition(!song.tracks[0].faulty)
            }
        }
        print("PASS analysis, 7 arrangements, locks, references, range, restore, provider fixtures")
    }
}
