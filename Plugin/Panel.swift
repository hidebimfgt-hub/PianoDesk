import SwiftUI
import AppKit
import AudioToolbox
import UniformTypeIdentifiers

// The native property transport uses an eight-word header and fixed capacity note pairs.
struct Roll {
    static let pedal=1<<20
    static let size=8+2*65536
    var words:[Int32]
    var first:Int{Int(words[0])}
    var last:Int{Int(words[1])}
    var span:Int{Int(words[2])}
    var count:Int{Int(words[6])}
    func midi(forPlacement:Bool=false,destination:Int?=nil)throws->Data {
        guard count>0,count<=65536 else{throw Issue("メロディーがありません。取得を開始し、Logicで再生してください。")}
        let length=(last-first+1)*span
        var events=[Event](),held=Set<Int>()
        for i in 0..<count {
            let tick=Int(words[8+2*i]),bits=Int(words[9+2*i])
            if bits & Self.pedal != 0 {
                events.append(.init(t:tick,bytes:[UInt8(176+((bits>>16)&15)),64,UInt8(bits&127)]))
                continue
            }
            let key=(bits>>8)&4095,vel=bits&127
            func add(_ v:Int){events.append(Event(t:tick,bytes:[UInt8((v>0 ? 144:128)+(key>>8)),UInt8(key&127),UInt8(v)]))}
            if held.remove(key) != nil {add(0)}
            if vel>0 {held.insert(key);add(vel)}
        }
        for key in held {events.append(.init(t:length,bytes:[UInt8(128+(key>>8)),UInt8(key&127),0]))}
        let micro=min(16777215,60000000000/max(4000,Int(words[3])))
        var payload:[UInt8]=[0,255,88,4,UInt8(words[4]),UInt8(words[5].trailingZeroBitCount),24,8,0,255,81,3,UInt8(micro>>16),UInt8((micro>>8)&255),UInt8(micro&255)]
        if forPlacement {
            let bar=destination ?? first
            let name=Array("PianoDesk \(bar)-\(bar+last-first)".utf8)
            payload=[0,255,3,UInt8(name.count)]+name
        }
        var lastTime=0
        for e in events.sorted(by:{$0.t<$1.t}){
            payload+=try vlq(e.t-lastTime);payload+=e.bytes;lastTime=e.t
        }
        payload+=try vlq(length-lastTime);payload += [255,47,0]
        var header=Array("MThd".utf8)+[0,0,0,6,0,0,0,1,3,192]
        header+=Array("MTrk".utf8)
        header+=withUnsafeBytes(of:UInt32(payload.count).bigEndian){Array($0)}
        return Data(header+payload)
    }
    func arrange(_ h:Harmony,_ motion:Bool)throws->Roll{
        let chordTrack=try Song(h.data()).tracks[0]
        var notes=[(Int,Int)]()
        func note(_ start:Int,_ end:Int,_ n:Int,_ v:Int){
            if start<end {notes.append((start,n*256+v));notes.append((end,n*256))}
        }
        let groups=Dictionary(grouping:chordTrack.events.filter{$0.on},by:{$0.t})
        for c in h.cells {
            guard let raw=groups[c.start] else{continue}
            let keys=raw.map{Int($0.bytes[1])}.sorted(),a=c.start,b=c.end,d=b-a
            if !motion {
                for e in raw{note(a,b,Int(e.bytes[1]),Int(e.bytes[2]))}
            }else{
                // Keep the bass under the melody; answer with a quiet broken upper chord.
                let top=keys.count-1
                note(a,b,keys[0],62)
                note(a,a+d*3/4,keys[1],51)
                note(a,a+d/2,keys[top],57)
                if top==4 {note(a,a+d/2,keys[2],48)}
                note(a+d/4,a+d*3/4,keys[top-1],47)
                note(a+d/2,b,keys[top],55)
                note(a+d*3/4,b,keys[1],45)
            }
        }
        guard notes.count<=65536 else{throw Issue("音数が多いため範囲を短くしてください。")}
        notes.sort{$0.0==$1.0 ? ($0.1&127)<($1.1&127):$0.0<$1.0}
        var result=Roll(words:Array(repeating:0,count:Self.size))
        result.words.replaceSubrange(0..<6,with:words[0..<6])
        result.words[6]=Int32(notes.count);result.words[7]=Int32(h.request.divisions)
        for (i,x) in notes.enumerated(){result.words[8+2*i]=Int32(x.0);result.words[9+2*i]=Int32(x.1)}
        try result.saveChords(h,motion)
        return result
    }
    mutating func saveChords(_ h:Harmony,_ motion:Bool)throws{
        // Editor state sits after the event pairs and is saved in the AU state.
        let base=8+count*2
        guard base+5+h.cells.count*2<=Self.size else{throw Issue("範囲を短くしてください。")}
        words[base]=0x50444658
        words[base+1]=Int32(h.request.key)
        words[base+2]=motion ? 1:0
        words[base+3]=Int32(h.cells.count)
        for i in h.cells.indices{words[base+4+i]=Int32(h.cells[i].choice)}
        let ext=base+4+h.cells.count
        words[ext]=0x50444832
        for (i,c) in h.cells.enumerated() {
            words[ext+1+i]=Int32((c.localKey+1) | (c.locked ? 32:0) | (c.technique<<6) | (((c.bass ?? -1)+1)<<12))
        }
    }
    func restore(_ score:Roll)throws->(Harmony,Bool){
        let bars=last-first+1,div=Int(score.words[7])
        let base=8+score.count*2
        guard bars>0,bars<=256,(1...2).contains(div),base>=8,base+4+bars*div<=Self.size else{throw Issue("保存された範囲を確認してください。")}
        let saved=score.words[base]==0x50444658 && score.words[base+3]==Int32(bars*div)
        let req=ChordRequest(source:0,first:1,last:bars,divisions:div,key:saved ? Int(score.words[base+1]):-1)
        var h=try Harmony(Song(midi()),req,availableBars:bars)
        h.expand()
        if saved {
            let ext=base+4+h.cells.count
            let extended=ext+1+h.cells.count<=Self.size && score.words[ext]==0x50444832
            for i in h.cells.indices{
                if extended {
                    let code=Int(score.words[ext+1+i])
                    let local=(code & 31)-1
                    if (-1...23).contains(local) {h.cells[i].localKey=local}
                    h.cells[i].locked=(code & 32) != 0
                    h.cells[i].technique=ColorMode(rawValue:(code>>6)&63)?.rawValue ?? 0
                    let bass=(code>>12)-1
                    if (0..<12).contains(bass){h.cells[i].bass=bass}
                }
                let choice=Int(score.words[base+4+i])
                if choice == -1 || h.options.indices.contains(choice){h.cells[i].choice=choice}
            }
            return (h,score.words[base+2]==1)
        }
        let notes=try Song(score.midi()).tracks[0].events.filter{$0.on}
        var broken=false
        for i in h.cells.indices {
            let c=h.cells[i],group=notes.filter{$0.t>=c.start && $0.t<c.end}
            let pcs=Set(group.map{$0.key%12})
            h.cells[i].choice=h.options.firstIndex{Set($0.tones)==pcs} ?? -1
            if group.contains(where:{$0.t>c.start}) {broken=true}
        }
        return(h,broken)
    }
}

@MainActor final class Insert:ObservableObject {
    let au:AudioUnit
    @Published var first=1;@Published var last=8;@Published var division=1;@Published var key = -1;@Published var mode=0;@Published var style=0
    @Published var mix=0.0;@Published var gain=0.0
    @Published var status="待機中";@Published var message="開始・終了を入力し、取得開始後にLogicを再生します。"
    @Published var armed=false;@Published var count=0;@Published var ready=false
    @Published var harmony:Harmony?
    @Published var motion=false
    @Published var tab=0
    @Published var genre=Genre.ballad
    @Published var change=Change.color
    @Published var performance=true
    @Published var fromBar=1;@Published var toBar=8
    @Published var profiles=StyleProfile.load()
    let library=PhraseLibrary.load()
    @Published var sourceMeter=4
    @Published var feel:Feel = .auto {didSet {variation=0}}
    @Published var referenceID:UUID? {
        didSet {
            if referenceID==PhraseLibrary.id {blend=100;variation=0}
            else if oldValue==PhraseLibrary.id {blend=80}
        }
    }
    var personal:PhraseLibrary? {referenceID==PhraseLibrary.id ? library:nil}
    @Published var blend=80.0
    @Published var direction=""
    @Published var service=Service.current
    @Published var model=Service.current.model
    @Published var apiKey=""
    @Published var scoreStart=1;@Published var scoreEnd=8
    var variation=0
    var reference:StyleProfile? {profiles.first{$0.id==referenceID}}
    func remember()throws {
        guard let current=harmony,ready else{return}
        let old=Roll(words:try read(66002,Roll.size))
        history.append(Snapshot(harmony:current,motion:motion,color:colorMode,mode:mode,performance:performance,scope:scope,roll:old))
        if history.count>12 {history.removeFirst()}
    }
    @Published var placing=false
    @Published var thinking=false
    @Published var prompt=""
    @Published var colorMode=ColorMode.standard
    struct Snapshot {
        let harmony:Harmony, motion:Bool, color:ColorMode, mode:Int, performance:Bool
        let scope:Direction,roll:Roll
    }
    @Published var history=[Snapshot]()
    var scope=Direction()
    var aiTask:Task<Void,Never>?
    func stopAI(){aiTask?.cancel();aiTask=nil;thinking=false}
    @Published var destination=1
    @Published var followsSource=true
    var capturedFirst=1
    var timer:Timer?
    init(_ unit:AudioUnit){
        au=unit
        if library != nil {referenceID=PhraseLibrary.id;blend=100}
        poll(true);fromBar=first;toBar=last
        if ready,let cap=try? read(66001,Roll.size),let score=try? read(66002,Roll.size),
           let (h,arp)=try? Roll(words:cap).restore(Roll(words:score)){
            scoreStart=Int(score[0]);scoreEnd=Int(score[1]);fromBar=scoreStart;toBar=scoreEnd
            performance=mode==2
            harmony=h;key=h.request.key;division=h.request.divisions;motion=arp
        }
    }
    func read(_ property:UInt32,_ size:Int)throws->[Int32]{
        var a=[Int32](repeating:0,count:size),len=UInt32(4*size)
        let err=a.withUnsafeMutableBytes{AudioUnitGetProperty(au,property,0,0,$0.baseAddress!,&len)}
        if err != 0 || Int(len) != 4*size {throw Issue("MIDI FXと通信できません（\(err)）。")}
        return a
    }
    func send(_ prop:UInt32,_ words:[Int32])throws{
        let err=words.withUnsafeBytes{AudioUnitSetProperty(au,prop,0,0,$0.baseAddress!,UInt32($0.count))}
        if err != 0 {throw Issue("設定を送信できません（\(err)）。")}
    }
    func command(_ id:Int,_ a:Int=0,_ b:Int=0)throws{
        try send(66000,[Int32(id),Int32(a),Int32(b)]+[Int32](repeating:0,count:9))
    }
    func watch(){
        timer?.invalidate()
        timer=Timer.scheduledTimer(withTimeInterval:0.25,repeats:true){[weak self] t in
            MainActor.assumeIsolated{guard let self else{t.invalidate();return};self.poll(false)}
        }
    }
    func poll(_ initial:Bool){
        guard let s=try? read(66000,12) else{status="接続待ち";return}
        capturedFirst=Int(s[0])
        if initial {first=Int(s[0]);last=Int(s[1]);destination=first}
        if armed && s[3]==0 {message="取得終了。メロディーならコード提案、ピアノ伴奏ならアレンジに進みます。"}
        if (initial || armed) && s[3]==0 && s[4]>0,let data=try? read(66001,Roll.size) {
            sourceMeter=data[5]==4 ? Int(data[4]):0
            if personal != nil && sourceMeter != 4 && sourceMeter != 3 {
                referenceID=nil
                message="この拍子は手癖ミックスの対象外です。参考を「なし」にしました。"
            }
        }
        armed=s[3]==1;count=Int(s[4]);ready=s[5]>0;mode=Int(s[2])
        if s[9] != 0 {message="取得上限です。短い範囲で取り直してください。"}
        if s[10] != 0 {message="拍子が変わりました。一定拍子の区間を指定してください。"}
        let bar=1+Int(floor(Double(s[8])*9.6/Double(max(1,s[11]))+0.001))
        status=(armed ? "取得中  ":"")+(s[6]>0 && s[7]>0 ? "第\(bar)小節":"待機中")
        var v:Float=0
        if AudioUnitGetParameter(au,0,0,0,&v)==0{gain=Double(v)}
        if AudioUnitGetParameter(au,1,0,0,&v)==0{mix=Double(v)}
        if AudioUnitGetParameter(au,2,0,0,&v)==0{style=Int(v)}
        if initial && ready {message="保存済みの伴奏を読み込みました。Logicで再生できます。"}
    }
    func setParam(_ id:UInt32,_ v:Double){
        AudioUnitSetParameter(au,id,0,0,Float(v),0)
        if id==0 {gain=v}else if id==1 {mix=v}else{style=Int(v)}
    }
    func capture(){
        do {
            if armed {try command(2)}
            else{
                guard first>=1,last>=first,last<=9999,last-first<256 else{throw Issue("1〜9999小節のうち、連続する256小節以内で指定してください。")}
                try command(1,first,last)
                if followsSource {destination=first}
                harmony=nil;history=[];scope=Direction();fromBar=first;toBar=last;performance=true
                message="Logicで第\(first)小節の少し前から第\(last)小節の終わりまで再生してください。"
            }
            poll(false)
        }catch{message=error.localizedDescription}
    }
    var sameAnalysis:Bool {
        guard let h=harmony else{return false}
        return h.request.key==key && h.request.divisions==division
    }
    func generate(){
        if sameAnalysis {
            var d=scope
            d.mode=colorMode;d.redo=true
            propose(d)
        } else {propose(Direction(mode:colorMode))}
    }
    func propose(_ d:Direction,source:String=""){
        do {
            let roll=Roll(words:try read(66001,Roll.size))
            guard roll.first==first,roll.last==last else{throw Issue("範囲が変わりました。取得時の開始・終了に戻すか、取得し直してください。")}
            let bars=last-first+1
            let a=d.first ?? first,b=d.last ?? last
            guard first<=a,a<=b,b<=last else{throw Issue("対象の小節を取得範囲内で指定してください。")}
            let reuse=sameAnalysis
            var h:Harmony
            if let old=harmony,reuse {h=old}
            else {
                guard !(harmony?.cells.contains(where:{$0.locked}) ?? false) else{
                    throw Issue("キーや分割数を変える前に、コードの固定を解除してください。")
                }
                h=try Harmony(Song(roll.midi()),ChordRequest(source:0,first:1,last:bars,divisions:division,key:key),availableBars:bars)
                h.expand()
            }
            let style=d.mode ?? (d.target != nil || d.shift != nil ? .standard:colorMode)
            let onlyMotion=d.motion != nil && d.mode==nil && !d.redo && d.target==nil && d.shift==nil
            if !onlyMotion && (reuse || style != .standard || d.target != nil || d.shift != nil) {
                let past=history.suffix(4).map{$0.harmony.cells.map{$0.choice}}
                try h.revise(d,origin:first,style:style,history:past)
            }
            try apply(h,arp:d.motion ?? motion)
            colorMode=style
            if !onlyMotion {scope=Direction(first:d.first,last:d.last)}
            let k=h.tonic((a-first)*division)
            let info=(source.isEmpty ? "":source+" · ")+String(a)+"〜"+String(b)+"小節 · "+Harmony.keyLabel(k)
            message=info+" · "+style.name+(d.redo ? "の別案":"")+"。試聴後に反映できます。"
        }catch{message=error.localizedDescription}
    }
    func instruct(){
        guard !thinking else{return}
        let text=prompt
        thinking=true;message="指示を読み取っています…"
        aiTask=Task { @MainActor [weak self] in
            do{
                let (d,source)=try await HarmonyAI.interpret(text)
                guard let self,!Task.isCancelled else{return}
                self.thinking=false;self.propose(d,source:source)
            }catch{
                guard !Task.isCancelled else{return}
                self?.thinking=false;self?.message=error.localizedDescription
            }
        }
    }
    func apply(_ h:Harmony,arp:Bool,remember:Bool=true,output:Int?=nil)throws{
        let r=Roll(words:try read(66001,Roll.size))
        guard h.length==(r.last-r.first+1)*r.span else{throw Issue("取得した範囲と一致しません。")}
        let a=try r.arrange(h,arp)
        guard a.count>0 else{throw Issue("すべて休みです。")}
        if remember {try self.remember()}
        try send(66002,a.words)
        scoreStart=a.first;scoreEnd=a.last;performance=false
        harmony=h;motion=arp
        try choose(output ?? (mode==0 ? 1:mode))
        message="第\(r.first)小節から試聴できます。"
    }
    func undo(){
        guard let previous=history.last else{return}
        do {
            try send(66002,previous.roll.words)
            try choose(previous.mode)
            harmony=previous.harmony;motion=previous.motion;performance=previous.performance
            scoreStart=previous.roll.first;scoreEnd=previous.roll.last;fromBar=scoreStart;toBar=scoreEnd
            key=previous.harmony.request.key;division=previous.harmony.request.divisions
            colorMode=previous.color;scope=previous.scope;history.removeLast()
            message="前の案に戻しました。"
        } catch {message=error.localizedDescription}
    }
    func choose(_ value:Int)throws{try command(3,value);poll(false)}
    func replace(_ i:Int,_ choice:Int?){
        guard var h=harmony,h.cells.indices.contains(i) else{return}
        if let choice {h.cells[i].choice=choice;h.cells[i].bass=nil;h.cells[i].locked=true;h.cells[i].technique=0}
        else {h.cells[i].locked.toggle()}
        do{try apply(h,arp:motion,output:mode);message=h.cells[i].locked ? "再提案でもこのコードを残します。":"固定を解除しました。"}catch{message=error.localizedDescription}
    }
    func place(){
        guard !placing else{return}
        do{
            let info=try read(66000,12)
            guard info[3]==0,info[5]>0 else{throw Issue("先に伴奏を作成してください。")}
            let score=Roll(words:try read(66003,Roll.size))
            let target=followsSource ? score.first:destination
            let bars=score.last-score.first+1
            guard target>=1,target<=9999,bars>0,target+bars-1<=9999 else{throw Issue("配置範囲を1〜9999小節に収めてください。")}
            let request=Transfer(first:target,bars:bars,midi:try score.midi(forPlacement:true,destination:target))
            let packet=try JSONEncoder().encode(request)
            placing=true
            message="新しいトラックに配置中… Logicを操作せずにお待ちください。"
            Task { @MainActor [self] in
                defer{placing=false}
                do {
                    // A panel in AUHostingService can be frontmost while Logic is inactive.
                    guard let host=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.logic10").first else{throw Issue("Logic Proを開いてください。")}
                    if !host.isActive {
                        _=host.activate(options:[])
                        for _ in 0..<12 where !host.isActive {try await Task.sleep(nanoseconds:50_000_000)}
                    }
                    guard host.isActive else{throw Issue("Logic Proを前面にしてから反映してください。")}
                    let gm=try await Transfer.submit(packet)
                    try choose(0)
                    message=gm ? "配置済みです。出力が外部MIDIのため、ピアノ音源トラックへ移してください。":"\(target)〜\(request.last)小節に配置しました。元の演奏に戻しました。"
                }catch{message=error.localizedDescription}
            }
        }catch{message=error.localizedDescription}
    }
    func save(){
        do {
            let roll=Roll(words:try read(66003,Roll.size))
            let data=try roll.midi()
            let panel=NSSavePanel()
            panel.allowedContentTypes=[UTType(filenameExtension:"mid") ?? .data]
            panel.nameFieldStringValue="PianoDesk \(roll.first)-\(roll.last).mid"
            guard panel.runModal() == .OK,let url=panel.url else{return}
            try data.write(to:url,options:.withoutOverwriting)
            message="伴奏を保存しました。Logicの第\(roll.first)小節の先頭に配置してください。"
        }catch{message=error.localizedDescription}
    }
}
let accent=Color(red:0.37,green:0.88,blue:0.77)
struct PrimaryButton:ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View {
        configuration.label.fontWeight(.semibold).foregroundStyle(Color.black)
            .padding(.horizontal,13).padding(.vertical,7)
            .background(accent.opacity(configuration.isPressed ? 0.7:1),in:Capsule())
            .opacity(enabled ? 1:0.44)
    }
}
struct BarCard:ViewModifier {
    func body(content:Content)->some View{
        content.padding(11).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:13))
    }
}
struct Panel:View {
    @ObservedObject var m:Insert
    func bar(_ title:String,_ field:Binding<Int>)->some View {
        HStack(spacing:4){
            Text(title).foregroundStyle(.secondary).fixedSize()
            TextField("",value:field,format:.number.grouping(.never)).multilineTextAlignment(.center).frame(width:53)
            Stepper("",value:field,in:1...9999).labelsHidden()
        }
    }
    var capture:some View{
        VStack(spacing:8){
            HStack{
                Label("演奏を取得",systemImage:"waveform").fontWeight(.semibold)
                Spacer()
                Button("MIDIを開く…"){m.openMIDI(false)}.disabled(m.armed)
                Text("受信 \(m.count) イベント").foregroundStyle(.secondary).monospacedDigit()
            }
            HStack{
                bar("開始",$m.first).disabled(m.armed)
                Spacer()
                bar("終了",$m.last).disabled(m.armed)
                Spacer()
                Button(m.armed ? "取得終了":"取得開始"){m.capture()}.controlSize(.large)
            }
            HStack{
                Picker("キー",selection:$m.key){
                    Text("自動").tag(-1)
                    ForEach(0..<24,id:\.self){i in Text(Harmony.keyLabel(i)).tag(i)}
                }.frame(width:148)
                Picker("",selection:$m.division){
                    Text("1 / 小節").tag(1)
                    Text("2 / 小節").tag(2)
                }.labelsHidden().pickerStyle(.segmented)
                if m.tab==0 {
                    Button(m.sameAnalysis ? "再提案":"コードを提案"){m.generate()}.controlSize(.large).disabled(m.armed || m.count==0)
                }
            }
        }.modifier(BarCard())
    }
    var chords:some View{
        VStack(spacing:9){
            HStack{
                Text(m.harmony.map{Harmony.keyLabel($0.key)} ?? "コード進行").foregroundStyle(accent).fontWeight(.semibold)
                Spacer()
                Button("前の案"){m.undo()}.disabled(m.history.isEmpty)
                Picker("",selection:Binding(get:{m.motion},set:{v in
                    if let h=m.harmony{do{try m.apply(h,arp:v)}catch{m.message=error.localizedDescription}}else{m.motion=v}
                })){
                    Text("和音").tag(false);Text("分散伴奏").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:190)
            }
            if let h=m.harmony {
                ScrollView{
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:4),spacing:6){
                        ForEach(h.cells.indices,id:\.self){i in
                            let cell=h.cells[i]
                            VStack(alignment:.leading,spacing:2){
                                HStack(spacing:3){
                                    Text("\(m.capturedFirst+cell.bar-1)"+(h.request.divisions==1 ? "小節":(cell.part==0 ? "前":"後")))
                                    if cell.localKey>=0 {Text(Harmony.keyLabel(cell.localKey).replacingOccurrences(of:" major",with:"").replacingOccurrences(of:" minor",with:"m")).foregroundStyle(accent)}
                                    Spacer(minLength:0)
                                    if cell.locked {Image(systemName:"lock.fill")}
                                    else if cell.technique>0 {Text(["","借","V","裏","彩"][cell.technique]).foregroundStyle(accent)}
                                }.font(.caption).foregroundStyle(.secondary)
                                Menu{
                                    Button(cell.locked ? "固定を解除":"コードを固定"){m.replace(i,nil)}
                                    Menu("ここから転調"){
                                        ForEach(0..<24,id:\.self){k in
                                            Button(Harmony.keyLabel(k)){m.propose(Direction(first:m.capturedFirst+cell.bar-1,target:k))}
                                        }
                                    }
                                    Divider()
                                    ForEach(h.menuIDs(i),id:\.self){j in Button(h.chordName(j,h.tonic(i))){m.replace(i,j)}}
                                    Divider()
                                    Button("休み"){m.replace(i,-1)}
                                } label:{Text(h.symbol(i))}
                                .frame(maxWidth:.infinity,alignment:.leading)
                            }.padding(5).background(.white.opacity(0.055),in:RoundedRectangle(cornerRadius:7))
                        }
                    }
                }.frame(height:116)
            }else{
                VStack(spacing:8){
                    Image(systemName:"pianokeys").font(.system(size:28)).foregroundStyle(accent)
                    Text(m.ready ? "伴奏を復元しました":"取得した旋律からコードを提案します").fontWeight(.medium)
                    Text(m.ready ? "再分析するには「コードを提案」を押してください。":"一定拍子の曲に対応。1回につき最大256小節。").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity).frame(height:116)
            }
        }.modifier(BarCard())
    }
    var guidance:some View {
        VStack(spacing:8){
            HStack{
                Label("コードの方向",systemImage:"music.note.list").fontWeight(.semibold)
                Spacer()
                Picker("",selection:$m.colorMode){
                    ForEach(ColorMode.allCases,id:\.self){v in Text(v.name).tag(v)}
                }.labelsHidden().frame(width:218)
                Button("全範囲"){m.scope=Direction();m.message="次の再提案は取得範囲全体が対象です。"}.controlSize(.small)
            }
            HStack{
                TextField("例　3小節目からDに転調、裏コードを使って",text:$m.prompt).textFieldStyle(.roundedBorder)
                    .onSubmit{if !m.armed && m.count>0 && !m.thinking {m.instruct()}}
                Button(m.thinking ? "解析中…":"AIに指示"){m.instruct()}.disabled(m.armed || m.count==0 || m.prompt.isEmpty)
            }
        }.modifier(BarCard())
    }
    var body:some View{
        VStack(spacing:8){
            HStack{
                Image(systemName:"pianokeys").font(.title).foregroundStyle(accent)
                Text("PianoDesk AI 2").font(.system(size:22,weight:.semibold,design:.rounded))
                Spacer()
                if m.ready {Text("出力  \(m.scoreStart)–\(m.scoreEnd) 小節").foregroundStyle(accent).monospacedDigit()}
                Circle().fill(m.armed ? Color.orange:accent).frame(width:7,height:7)
                Text(m.status).monospacedDigit().font(.caption)
            }
            Picker("",selection:$m.tab){
                Text("コード提案").tag(0);Text("アレンジ").tag(1)
                Text("参考演奏").tag(2);Text("API設定").tag(3)
            }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
            if m.tab<2 {
                capture.onDrop(of:[UTType.fileURL],isTargeted:nil){m.drop($0,reference:false)}
                if m.tab==0 {guidance;chords} else {arranger}
                Spacer(minLength:0)
                Picker("再生",selection:Binding(get:{m.mode},set:{v in do{try m.choose(v)}catch{m.message=error.localizedDescription}})){
                    Text("元の演奏").tag(0);Text("重ねる").tag(1);Text("伴奏のみ").tag(2)
                }.pickerStyle(.segmented).disabled(!m.ready)
            } else if m.tab==2 {library;Spacer()} else {settings;Spacer()}
            VStack(spacing:10){
                HStack{
                    Text("ピアノタッチ").fontWeight(.medium);Spacer()
                    Picker("",selection:Binding(get:{m.style},set:{m.setParam(2,Double($0))})){
                        ForEach(0..<3,id:\.self){n in Text(Plan.palette[n]).tag(n)}
                    }.labelsHidden().pickerStyle(.segmented).frame(width:242)
                }
                HStack{
                    Text("強弱補正").foregroundStyle(.secondary)
                    Slider(value:Binding(get:{m.mix},set:{m.setParam(1,$0)}),in:0...100,step:1)
                    Text("\(Int(m.mix))%").frame(width:40).monospacedDigit().foregroundStyle(accent)
                    Text("強さ").foregroundStyle(.secondary)
                    Slider(value:Binding(get:{m.gain},set:{m.setParam(0,$0)}),in:-32...32,step:1)
                    Text("\(Int(m.gain))").frame(width:28).monospacedDigit().foregroundStyle(accent)
                }
            }.modifier(BarCard())
            HStack(spacing:7){
                bar("配置先",Binding(get:{m.followsSource ? m.scoreStart:m.destination},set:{m.followsSource=false;m.destination=$0}))
                Button("元位置"){m.followsSource=true}.controlSize(.small).fixedSize()
                Spacer(minLength:0)
                Label("MIDI",systemImage:"hand.draw").foregroundStyle(accent).padding(6)
                    .background(accent.opacity(0.12),in:RoundedRectangle(cornerRadius:6))
                    .onDrag{m.drag()}.help("このMIDIをLogicのトラックへドラッグ")
                Button("保存…"){m.save()}.controlSize(.small)
                Button{m.place()}label:{
                    Label(m.placing ? "配置中…":"別トラックに反映",systemImage:"plus.rectangle.on.rectangle")
                        .fontWeight(.semibold).foregroundStyle(.black)
                }.buttonStyle(PrimaryButton())
            }.disabled(!m.ready || m.armed)
            Text(m.message).font(.system(size:12)).foregroundStyle(.secondary)
                .frame(maxWidth:.infinity,alignment:.leading).lineLimit(3).frame(height:44)
        }.disabled(m.placing || m.thinking).padding(15).frame(width:620,height:730)
        .tint(accent).environment(\.colorScheme,.dark)
        .background(LinearGradient(colors:[Color(red:0.10,green:0.145,blue:0.17),Color(red:0.065,green:0.077,blue:0.112)],startPoint:.topLeading,endPoint:.bottomTrailing))
        .overlay(alignment:.topTrailing){
            if m.thinking {Button("中止"){m.stopAI();m.message="中止しました。送信済みのAPI利用は取り消せません。"}
                .buttonStyle(.bordered).background(.black,in:Capsule()).padding(12)}
        }
        .onAppear{m.watch()}.onDisappear{m.timer?.invalidate();m.stopAI();m.apiKey=""}
    }
}
@MainActor @_cdecl("PDView")
public func PDView(_ unit:AudioUnit)->UnsafeMutableRawPointer{
    let view=NSHostingView(rootView:Panel(m:Insert(unit)))
    view.frame=NSRect(x:0,y:0,width:620,height:730)
    return Unmanaged.passRetained(view).toOpaque()
}
