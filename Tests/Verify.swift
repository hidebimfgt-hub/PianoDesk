import Foundation
@main struct Test {
 static func main()throws{
  let url=URL(fileURLWithPath:"../work/roundtrip_sora07.mid")
  let raw=try Data(contentsOf:url),song=try Song(raw),target=song.choices.last!
  try verifyChords(song)
  let untouched=try song.render(target,.zero)
  precondition(untouched.data==raw && Plan.table.count==1392)
  let p=Plan(style:1,mix:44,bass:-5,ramp:12,length:80,thin:1,first:33,last:40,keep:37)
  let start=try song.previewStart(target,p)
  print("preview seconds",start)
  precondition(start>0 && (try? song.previewStart(target,Plan(first:9999)))==nil)
  let out=try song.render(target,p)
  precondition(out.affected>0 && out.removed>0)
  let output=try Song(out.data)
  for i in song.tracks.indices where i != target {precondition(output.tracks[i].raw==song.tracks[i].raw)}
  func preserved(_ song:Song)->[String]{
   song.tracks[target].events.filter{!p.applies(Int(song.position($0.t))) || !($0.on || $0.off)}.map{"\($0.t) \($0.bytes)"}
  }
  precondition(!output.tracks[target].faulty && preserved(output)==preserved(song))
  let original=song.tracks[target]
  let recovered=output.tracks[target]
  print("roundtrip",original.onsets.count,recovered.onsets.count,"edited",out.affected,"removed",out.removed)
  for data in [Data(),Data(raw.dropLast()),Data(raw.prefix(8))] {precondition((try? Song(data))==nil)}
  let bytes=try Live.preset(p)
  try bytes.write(to:URL(fileURLWithPath:"build/test.pst"))
  try Live.script(p).write(toFile:"build/test.js",atomically:true,encoding:.utf8)
  try out.data.write(to:URL(fileURLWithPath:"build/test.mid"))
  print("PASS")
 }
}
