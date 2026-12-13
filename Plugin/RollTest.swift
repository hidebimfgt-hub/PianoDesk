import Foundation
@main struct CheckRoll {
 static func main() throws{
    var x=Roll(words:[Int32](repeating:0,count:Roll.size))
    x.words.replaceSubrange(0..<10,with:[33,33,3840,120000,4,4,1,1,0,72*256+80] as [Int32])
    let song=try Song(x.midi())
    precondition(!song.tracks[0].faulty && song.tracks[0].events.last!.t==3840)
    let h=try Harmony(song,ChordRequest(source:0,first:1,last:1,key:0))
    for motion in [false,true]{
        let y=try x.arrange(h,motion)
        let (rh,rm)=try x.restore(y)
        precondition(rm==motion && rh.cells[0].choice==h.cells[0].choice)
        var edited=rh
        edited.cells[0].choice=3
        let (fresh,_)=try x.restore(x.arrange(edited,motion))
        precondition(fresh.cells[0].choice==3)
        let export=try Song(y.midi())
        precondition(export.tracks[0].onsets.count==(motion ? 6:4) && !export.tracks[0].faulty && export.tracks[0].events.last!.t==3840)
    }
    print("PASS held note, chord and broken chord files")
 }
}
