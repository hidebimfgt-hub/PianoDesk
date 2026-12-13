import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers
private let mint=Color(red:0.35,green:0.86,blue:0.72)
private let soft=Color.white.opacity(0.065)
private struct Card:ViewModifier {
    func body(content:Content)->some View {
        content.padding(15).background(RoundedRectangle(cornerRadius:15).fill(soft))
    }
}
private struct MintAction: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View {
        configuration.label.font(.system(size:13,weight:.semibold))
            .foregroundStyle(Color.black).padding(.horizontal,14).padding(.vertical,8)
            .background(mint,in:Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.72:1):0.5)
    }
}
@MainActor final class Editor:ObservableObject {
    @Published var prompt=""
    @Published var hover=false
    @Published var help=false
    @Published var plan=Plan.standard
    @Published var song:Song?
    @Published var selected=0
    @Published var source:URL?
    @Published var message="準備完了。指示を入力するか、つまみを調整してください。"
    @Published var edit:Rendered?
    @Published var working=false
    @Published var playing=""
    @Published var result:URL?
    @Published var mode=0
    @Published var request=ChordRequest()
    @Published var harmony:Harmony?
    var ready:Harmony? {harmony?.request==request ? harmony:nil}
    private var original=Data()
    private var player:AVMIDIPlayer?
    private var playbackID=UUID()
    private var requestID=UUID()
    func stop(){playbackID=UUID();player?.stop();player=nil;playing=""}
    func open(_ url:URL) {
        stop()
        do {
            let bytes=try Data(contentsOf:url,options:.mappedIfSafe)
            let file=try Song(bytes)
            source=url;original=bytes;song=file
            selected=file.choices.first(where:{file.tracks[$0].title.lowercased().contains("piano")}) ?? file.choices[0]
            harmony=nil
            request=ChordRequest(source:file.likelyMelody)
            if mode != 2 {mode=1}
            update()
        } catch {message=error.localizedDescription}
    }
    func update(){
        stop();edit=nil;result=nil
        if mode==2 {
            if let h=ready {message="Logicでは元MIDIの第\(h.request.first)小節の頭に配置します。"}
            else {message=song==nil ? "歌メロの入ったMIDIファイルを開いてください。":"旋律と範囲を選び、「コードを提案」を押してください。"}
            return
        }
        if let s=plan.invalid {message=s;return}
        if mode==0 {message=plan.fileOnly ? "長さ・和音の整理は「MIDIファイル」で使えます。":"Scripterで新しいプリセットを選ぶと反映されます。";return}
        guard let song else {message="編集する .mid ファイルを開いてください。";return}
        do{
            let r=try song.render(selected,plan)
            edit=r
            message="変更 \(r.affected) 音　間引き \(r.removed) 音　\(r.warnings)"
        }catch{message=error.localizedDescription}
    }
    func ask(_ text:String) {
        let prompt=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !prompt.isEmpty,!working else{return}
        let generation=UUID();requestID=generation
        working=true;message="このMacで指示を解釈しています…"
        let initial=plan
        Task {
            defer {if generation==requestID {working=false}}
            do {
                let p=try await LocalAI.interpret(prompt,current:initial)
                guard generation==requestID else{return}
                plan=p
                if p.fileOnly {mode=1}
                update()
            }catch{message="AIの解釈を確認できません。手動でも調整できます。"}
        }
    }
    func propose() {
        guard let song else{return}
        stop();result=nil
        do {
            let h=try Harmony(song,request)
            harmony=h
            message="Logicでは元MIDIの第\(request.first)小節の頭に配置します。"
        }catch{harmony=nil;message=error.localizedDescription}
    }
    func replaceChord(_ index:Int,_ choice:Int){
        guard var h=ready,h.cells.indices.contains(index) else{return}
        stop();result=nil
        h.cells[index].choice=choice
        harmony=h
        message="コードを変更しました。試聴してから保存できます。"
    }
    func play(_ bytes:Data,_ name:String,_ start:Double=0)throws{
        let bank=URL(fileURLWithPath:"/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
        let player=try AVMIDIPlayer(data:bytes,soundBankURL:bank)
        player.prepareToPlay()
        player.currentPosition=start
        self.player=player;playing=name
        let id=playbackID
        player.play { [weak self] in Task { @MainActor [weak self] in if self?.playbackID==id {self?.stop()} }}
    }
    func listenChords(_ name:String){
        guard let h=ready else{return}
        if playing==name {stop();return}
        stop()
        do {try play(h.data(withMelody:name=="メロディーと一緒に"),name)}
        catch {message=error.localizedDescription}
    }
    func listen(_ changed:Bool) {
        guard let song,let edit else{return}
        let name=changed ? "編集後":"元の演奏"
        if playing==name {stop();return}
        let time=player?.currentPosition
        stop()
        do {
            let start=try time ?? song.previewStart(selected,plan)
            try play(changed ? edit.data:original,name,start)
        }catch let issue as Issue {message=issue.localizedDescription}
        catch{message="このMIDIは試聴できません。書き出したファイルをLogicでご確認ください。"}
    }
    func browse(){
        let panel=NSOpenPanel()
        panel.allowedContentTypes=[UTType(filenameExtension:"mid") ?? .data];panel.allowsMultipleSelection=false
        if panel.runModal() == .OK,let url=panel.url{open(url)}
    }
    func saveFile(){
        guard let source else{return}
        let data:Data,suffix:String,success:String
        if mode==2,let h=ready {
            do {data=try h.data()}catch{message=error.localizedDescription;return}
            suffix=" - Chords \(h.request.first)-\(h.cells.last!.bar).mid"
            success="コードのみ保存しました。元MIDIの第\(h.request.first)小節頭に配置します。"
        } else if mode==1,let edit {
            data=edit.data;suffix=" - PianoDesk.mid"
            success="別ファイルに保存しました。元と同じ位置に配置してください。"
        } else {return}
        stop()
        let p=NSSavePanel()
        p.nameFieldStringValue=source.deletingPathExtension().lastPathComponent+suffix
        p.allowedContentTypes=[UTType(filenameExtension:"mid") ?? .data]
        if p.runModal() == .OK,let url=p.url {
            do {
                guard url.standardizedFileURL != source.standardizedFileURL else {throw Issue("元ファイルは上書きできません。別名を指定してください。")}
                try data.write(to:url,options:.withoutOverwriting)
                result=url;message=success
            }catch{message="保存できません。未使用のファイル名を指定してください。"}
        }
    }
    func install(){
        do{
            let fmt=DateFormatter();fmt.dateFormat="MMdd-HHmmss"
            let url=try Live.install(plan,"PD "+fmt.string(from:Date()))
            result=url;message="作成済み　"+url.deletingPathExtension().lastPathComponent+"　｜　Scripterで選択"
        }catch{message=error.localizedDescription}
    }
}
struct DeskView:View {
    @ObservedObject var e:Editor
    func f(_ title:String,_ binding:Binding<Int>,_ limits:ClosedRange<Int>,_ suffix:String="")->some View {
        HStack(spacing:8){
            Text(title).foregroundStyle(.secondary).frame(width:60,alignment:.leading)
            Slider(value:Binding(get:{Double(binding.wrappedValue)},set:{binding.wrappedValue=Int($0.rounded())}),in:Double(limits.lowerBound)...Double(limits.upperBound),step:1)
            Text("\(binding.wrappedValue)"+suffix).monospacedDigit().foregroundStyle(mint).frame(width:41,alignment:.trailing)
        }
    }
    func bar(_ name:String,_ value:Binding<Int>,min:Int=0)->some View {
        HStack(spacing:5){
            Text(name).foregroundStyle(.secondary)
            TextField("0",value:value,format:.number.grouping(.never)).frame(width:45).multilineTextAlignment(.center)
                .onChange(of:value.wrappedValue){_,v in value.wrappedValue=Swift.min(9999,max(min,v))}
            Stepper("",value:value,in:min...9999).labelsHidden()
        }
    }
    var title:some View {
        HStack {
            Image(systemName:"pianokeys").font(.system(size:26)).foregroundStyle(mint)
            Text("PianoDesk").font(.system(size:23,weight:.semibold,design:.rounded))
            Spacer()
            Circle().fill(LocalAI.available ? mint:Color.orange).frame(width:7,height:7)
            Text(LocalAI.available ? "このMacのAI":"手動モード").font(.caption).foregroundStyle(.secondary)
            Button {e.help.toggle()} label:{Image(systemName:"questionmark.circle").font(.title3)}.buttonStyle(.plain)
            .popover(isPresented:$e.help){
                VStack(alignment:.leading,spacing:10){
                    Text("Logic Pro で使う").font(.headline)
                    Text("①  ソフトウェア音源の MIDI FX で Scripter を開きます。")
                    Text("②  プリセットを作成し、Scripter の設定メニューから PianoDesk 内の同名の設定を選びます。表示されない場合は「読み込む」で .pst を開きます。")
                    Text("③  Compare を Original にすると元の強弱を確認できます。新しい指示ごとにプリセットを作って選び直します。")
                    Divider()
                    Text("ノートの長さや和音を変えたいとき").font(.headline)
                    Text("MIDIファイルを開き、対象を選んで別名保存します。小節はファイルの先頭を1と数えます。試聴は指定範囲の最初の対象音から、Macの標準音源で全トラックを再生します。")
                    Divider()
                    Text("メロディーからコードを作る").font(.headline)
                    Text("「コード」で歌メロのトラックと小節範囲を選びます。提案されたコードは個別に変更できます。保存されるのは範囲内の和音だけです。")
                    Button("プリセットの場所を開く"){NSWorkspace.shared.open(Live.folder)}
                }.padding(20).frame(width:360).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
    var ask:some View {
        VStack(alignment:.leading,spacing:11){
            HStack{
                TextField("例　低音を少し抑えて、高音を前に",text:$e.prompt)
                    .textFieldStyle(.plain).font(.system(size:15)).onSubmit{e.ask(e.prompt)}
                if e.working {ProgressView().controlSize(.small)}
                else {Button("AIで設定"){e.ask(e.prompt)}.buttonStyle(MintAction()).disabled(e.prompt.isEmpty || !LocalAI.available)}
            }
            HStack(spacing:6){
                ForEach(["自分らしいタッチで","低音を少し抑えて","和音をシンプルに"],id:\.self){s in
                    Button(s){e.prompt=s}.controlSize(.small)
                }
                Spacer()
                Button("初期化"){e.prompt="";e.plan = .zero;e.update()}.buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }.modifier(Card())
    }
    var controls:some View {
        VStack(spacing:10){
            HStack{
                Text("演奏のタッチ").fontWeight(.semibold)
                Spacer()
                Picker("",selection:$e.plan.style){
                    ForEach(0..<3,id:\.self){i in Text(Plan.palette[i]).tag(i)}
                }.labelsHidden().pickerStyle(.segmented).frame(width:268)
            }
            f("学習の量",$e.plan.mix,0...100,"%")
            Divider()
            HStack(spacing:20){f("強さ",$e.plan.gain,-24...24);f("裏拍",$e.plan.off,-24...24)}
            HStack(spacing:20){f("低音",$e.plan.bass,-24...24);f("高音",$e.plan.high,-24...24)}
            HStack(spacing:20){f("終点の差",$e.plan.ramp,-24...24);Text("＋ 徐々に強く　− 徐々に弱く").font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity)}
            Divider()
            HStack{bar("開始",$e.plan.first,min:1);Spacer();bar("終了",$e.plan.last);Spacer();bar("保護",$e.plan.keep)}
            Text("小節単位　｜　終了 0 は曲末まで　・　保護 0 は指定なし").font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
        }.modifier(Card())
    }
    var files:some View {
        VStack(spacing:8){
            HStack{
                Button("MIDIを開く…"){e.browse()}
                if let song=e.song {
                    Picker("",selection:$e.selected){
                        ForEach(song.choices,id:\.self){i in Text("\(i+1)  \(song.tracks[i].title) · \(song.tracks[i].onsets.count)音").tag(i)}
                    }.labelsHidden().frame(maxWidth:.infinity)
                }else{Text("または .mid をここへドロップ").foregroundStyle(.secondary);Spacer()}
            }
            HStack(spacing:14){
                f("長さ",$e.plan.length,40...150,"%")
                Picker("和音",selection:$e.plan.thin){Text("維持").tag(0);Text("内声を1音減らす").tag(1);Text("上下の音を残す").tag(2)}.frame(width:212)
            }
            if let rendered=e.edit{
                Canvas {ctx,size in
                    let pts=rendered.points, end=max(1,pts.last?.0 ?? 1)
                    for (pos,n,v) in pts.prefix(20000) {
                        let rect=CGRect(x:(pos-1)/end*size.width,y:Double(111-n)/92*size.height,width:2.5,height:1.8)
                        ctx.fill(Path(rect),with:.color(mint.opacity(Double(v)/110)))
                    }
                }.frame(height:42).background(Color.black.opacity(0.3),in:RoundedRectangle(cornerRadius:5))
                HStack{
                    ForEach(["元の演奏","編集後"],id:\.self){label in
                        Button {e.listen(label=="編集後")} label:{Label(e.playing==label ? "停止":label,systemImage:e.playing==label ? "stop.fill":"play.fill")}.controlSize(.small)
                    }
                    Spacer()
                    Text(e.source?.lastPathComponent ?? "").font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                }
            }
        }.modifier(Card())
    }
    var chords:some View {
        VStack(spacing:12){
            VStack(alignment:.leading,spacing:12){
                HStack {
                    Button("MIDIを開く…"){e.browse()}
                    Text(e.source?.lastPathComponent ?? "歌メロを含む .mid をドロップ")
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                }
                if let song=e.song {
                    Picker("旋律",selection:$e.request.source) {
                        ForEach(song.melodySources,id:\.id){item in Text(item.title).tag(item.id)}
                    }
                } else {
                    Text("メロディーの長さや拍の位置から、前後につながる和音を提案します。").foregroundStyle(.secondary).font(.callout)
                }
                Divider()
                HStack {
                    bar("開始",$e.request.first,min:1)
                    Spacer()
                    bar("終了",$e.request.last)
                    Spacer()
                    Text("終了 0 ＝ 曲末").foregroundStyle(.secondary).font(.caption)
                }
                HStack(spacing:16){
                    Picker("キー",selection:$e.request.key) {
                        Text("自動推定").tag(-1)
                        ForEach(0..<24,id:\.self){k in Text(Harmony.keyLabel(k)).tag(k)}
                    }.frame(width:179)
                    Picker("1小節に",selection:$e.request.divisions){
                        Text("1コード").tag(1)
                        Text("2コード").tag(2)
                    }.pickerStyle(.segmented)
                }
                HStack{
                    Text(e.song.map{"MIDIの先頭が1小節目　｜　演奏は\($0.lastMusicBar)小節まで"} ?? "MIDIの先頭を1小節目と数えます。").foregroundStyle(.secondary).font(.caption)
                    Spacer()
                    Button("コードを提案"){e.propose()}.buttonStyle(MintAction()).disabled(e.song==nil)
                }
            }.modifier(Card())
            VStack(alignment:.leading,spacing:10){
                if let h=e.ready {
                    HStack{
                        Text(Harmony.keyLabel(h.key)).font(.headline).foregroundStyle(mint)
                        Text(h.request.key<0 ? "推定":"指定").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text("コードをクリックして変更").font(.caption).foregroundStyle(.secondary)
                    }
                    ScrollView{
                        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:4),spacing:8){
                            ForEach(h.cells.indices,id:\.self){i in
                                let c=h.cells[i]
                                VStack(alignment:.leading,spacing:3){
                                    Text("\(c.bar)"+(h.request.divisions==1 ? " 小節":(c.part==0 ? " 前半":" 後半")))
                                        .font(.caption).foregroundStyle(.secondary)
                                    Menu{
                                        ForEach(h.options.indices,id:\.self){j in
                                            Button(h.label(j)){e.replaceChord(i,j)}
                                        }
                                        Divider()
                                        Button("休み"){e.replaceChord(i,-1)}
                                    }label:{Text(h.label(c.choice)).fontWeight(.medium)}
                                    .frame(maxWidth:.infinity,alignment:.leading)
                                }.padding(7).background(soft,in:RoundedRectangle(cornerRadius:8))
                            }
                        }
                    }.frame(height:151).id(h.request.first)
                    HStack{
                        ForEach(["メロディーと一緒に","コードのみ"],id:\.self){name in
                            Button {e.listenChords(name)} label:{
                                Label(e.playing==name ? "停止":name,systemImage:e.playing==name ? "stop.fill":"play.fill")
                            }
                        }
                        Spacer()
                        Text("保存はコードのみ").foregroundStyle(.secondary).font(.caption)
                    }
                }else{
                    VStack(spacing:10){
                        Image(systemName:"music.quarternote.3").font(.system(size:29)).foregroundStyle(mint)
                        Text("コード進行").font(.headline)
                        Text("提案を聴きながら、和音をひとつずつ変更できます。").foregroundStyle(.secondary)
                        Text("保存するMIDIの先頭が、指定した開始小節になります。").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity).frame(height:215)
                }
            }.modifier(Card())
        }
    }
    var body:some View {
        VStack(spacing:12){
            title
            Picker("",selection:$e.mode){
                Text("Logic  ·  MIDI FX").tag(0)
                Text("MIDIファイル").tag(1)
                Text("コード").tag(2)
            }.labelsHidden().pickerStyle(.segmented)
            if e.mode==2 {chords} else {
            ask
            controls
            if e.mode==1 {files}
            else {
                HStack(spacing:12){
                    Image(systemName:"slider.horizontal.3").foregroundStyle(mint).font(.title2)
                    VStack(alignment:.leading,spacing:4){
                        Text("Scripter で再生中の強弱を調整").fontWeight(.medium)
                        Text("元のノートは変わりません。小節指定は一定拍子用です。").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("場所を開く"){NSWorkspace.shared.open(Live.folder)}.controlSize(.small)
                }.modifier(Card())
            }
            }
            HStack{
                Text(e.message).font(.system(size:12)).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
                if let url=e.result {
                    Button {NSWorkspace.shared.activateFileViewerSelecting([url])} label:{Image(systemName:"folder")}.help("Finderで表示")
                }
                Button(e.mode==0 ? "プリセットを作成":(e.mode==2 ? "コードMIDIを保存…":"別名で保存…")){
                    if e.mode==0 {e.install()}else{e.saveFile()}
                }.controlSize(.large).keyboardShortcut("s",modifiers:.command).buttonStyle(MintAction())
                .disabled(e.mode==2 ? e.ready==nil : (e.plan.invalid != nil || (e.mode==0 ? (!e.plan.live || e.plan.fileOnly):e.edit==nil)))
            }
        }.disabled(e.working).padding(18).frame(width:550)
        .background(LinearGradient(colors:[Color(red:0.095,green:0.134,blue:0.156),Color(red:0.065,green:0.077,blue:0.112)],startPoint:.topLeading,endPoint:.bottomTrailing))
        .overlay(RoundedRectangle(cornerRadius:18).stroke(e.hover ? mint:.clear,lineWidth:2))
        .tint(mint).environment(\.colorScheme,.dark)
        .onChange(of:e.request){_,_ in if e.mode==2 {e.update()}}
        .onChange(of:e.plan){_,_ in e.update()}.onChange(of:e.selected){_,_ in e.update()}.onChange(of:e.mode){_,_ in e.update()}
        .dropDestination(for:URL.self){urls,_ in guard let url=urls.first else{return false};e.open(url);return true} isTargeted:{e.hover=$0}
    }
}
