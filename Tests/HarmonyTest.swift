import Foundation
func verifyChords(_ song:Song)throws{
 let id=song.likelyMelody
 precondition(song.melodySources.first(where:{$0.id==id})!.tracks.count==7)
 let req=ChordRequest(source:id,first:33,last:40)
 let h=try Harmony(song,req)
 let clip=try h.data(),parsed=try Song(clip)
 let mix=try Song(h.data(withMelody:true))
 let tr=parsed.tracks[0]
 precondition(h.cells.count==8 && h.key==4 && h.length==32*song.ppq)
 precondition(!tr.faulty && tr.events.last!.t==h.length && parsed.tracks.count==1)
 precondition(tr.onsets.allSatisfy{tr.events[$0].key<128})
 precondition(mix.tracks[0].onsets.count==tr.onsets.count+h.melody.count)
 for cell in h.cells {
  let on=tr.onsets.filter{tr.events[$0].t==cell.start}
  precondition(Set(on.map{tr.events[$0].key%12})==Set(h.options[cell.choice].tones))
  precondition(on.allSatisfy{tr.events[tr.pairs[$0]!].t==cell.end})
 }
 let semis=try Harmony(song,ChordRequest(source:id,first:33,last:40,divisions:2,key:16))
 precondition(semis.cells.count==16 && semis.key==16)
 for r in [ChordRequest(source:id,first:30,last:29),ChordRequest(source:id,first:1,last:1),ChordRequest(source:id,first:102),ChordRequest(source:id,first:4,last:9999)]{
  precondition((try? Harmony(song,r))==nil)
 }
 let last=try Harmony(song,ChordRequest(source:id,first:74))
 precondition(last.cells.last!.bar==song.lastMusicBar)
 // A held note crosses into a 3/4 bar. Tempo then changes inside the excerpt.
 var payload=[UInt8]()
 func emit(_ dt:Int,_ b:[UInt8]) throws {payload+=try vlq(dt);payload+=b}
 try emit(0,[255,81,3,7,161,32]);try emit(0,[144,60,96])
 try emit(1920,[255,88,4,3,2,24,8]);try emit(480,[128,60,0])
 try emit(480,[255,81,3,6,0,0]);try emit(480,[144,64,80])
 try emit(1440,[128,64,0]);try emit(0,[255,47,0])
 let source=try Song(Data(Array("MThd".utf8)+[0,0,0,6,0,0,0,1,1,224]+Array("MTrk".utf8)+[0,0,0,UInt8(payload.count)]+payload))
 var w=try Harmony(source,ChordRequest(source:0,first:2,last:3,divisions:2,key:0))
 precondition(w.melody[0].start==0 && w.melody[0].end==480 && w.cells[1].choice == -1)
 w.cells[0].choice=3
 let three=try Song(w.data())
 precondition(three.meters[0].span==1440 && three.tracks[0].events.last!.t==2880)
 precondition(three.tracks[0].events.contains{$0.t==960 && $0.bytes==[255,81,3,6,0,0]})
 precondition(Set(three.tracks[0].events.filter{$0.on && $0.t==0}.map{$0.key%12})==[5,9,0])
 let single=try Harmony(source,ChordRequest(source:0,first:2,last:2))
 precondition(single.length==1440)
 print("Chords OK",h.melody.count,h.cells.map{h.label($0.choice)},tr.onsets.count,h.length)
}
