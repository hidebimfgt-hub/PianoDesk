import SwiftUI
import UniformTypeIdentifiers

extension Insert {
    func openMIDI(_ reference:Bool){
        let panel=NSOpenPanel()
        panel.allowedContentTypes=[.midi]
        panel.allowsMultipleSelection=reference
        if panel.runModal() == .OK {importFiles(panel.urls,reference:reference)}
    }
    func drop(_ providers:[NSItemProvider],reference:Bool)->Bool {
        guard !armed,!thinking,let item=providers.first else{return false}
        item.loadDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier){[weak self] data,_ in
            guard let data,let url=URL(dataRepresentation:data,relativeTo:nil) else{return}
            Task { @MainActor in self?.importFiles([url],reference:reference) }
        }
        return true
    }
    func importFiles(_ urls:[URL],reference:Bool){
        guard !armed,!thinking else{return}
        let origin=reference ? 1:first
        thinking=true;message="MIDIを解析中…"
        aiTask=Task { @MainActor [weak self] in
            guard let self else{return}
            defer{thinking=false}
            do {
                for url in urls {
                    let result=try await Task.detached(priority:.userInitiated){ () throws -> (Roll,StyleProfile?) in
                        let access=url.startAccessingSecurityScopedResource()
                        defer{if access{url.stopAccessingSecurityScopedResource()}}
                        let roll=try Roll.importing(Data(contentsOf:url,options:.mappedIfSafe),at:origin)
                        return (roll,reference ? try StyleProfile(roll,name:url.deletingPathExtension().lastPathComponent):nil)
                    }.value
                    guard !Task.isCancelled else{return}
                    if let profile=result.1 {
                        try profile.save();profiles.append(profile);referenceID=profile.id
                        message="「\(profile.name)」を登録しました。アレンジで選択できます。"
                    }else{
                        let roll=result.0
                        try send(66001,roll.words)
                        poll(true);fromBar=first;toBar=last;history=[];scope=Direction();harmony=nil
                        performance=true;tab=1;change = .keep
                        message="\(first)〜\(last)小節に読み込みました。メロディーの場合は「コード提案」へ。"
                    }
                }
            }catch{message=error.localizedDescription}
        }
    }
    func drag()->NSItemProvider {
        do{
            let roll=Roll(words:try read(66003,Roll.size))
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent("PianoDesk2-"+UUID().uuidString)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let url=folder.appendingPathComponent("PianoDesk \(roll.first)-\(roll.last).mid")
            try roll.midi(forPlacement:true).write(to:url,options:.atomic)
            guard let item=NSItemProvider(contentsOf:url) else{throw Issue("MIDIを保存して配置してください。")}
            item.suggestedName=url.lastPathComponent
            item.registerObject(url as NSURL,visibility:.all)
            DispatchQueue.main.asyncAfter(deadline:.now()+600){try? FileManager.default.removeItem(at:folder)}
            return item
        }catch{message=error.localizedDescription;return NSItemProvider()}
    }
    func arrange(cloud:Bool,planner:((String) async throws -> [Int:BarPlan])?=nil){
        guard !thinking,!armed else{return}
        do {
            let source=Roll(words:try read(66001,Roll.size))
            guard source.first==first,source.last==last,fromBar>=first,toBar>=fromBar,toBar<=last else{throw Issue("取得した \(source.first)〜\(source.last) 小節の中で対象を選んでください。")}
            guard !cloud || (model==service.model && apiKey.isEmpty) else{throw Issue("API設定の変更を保存してください。")}
            guard performance || sameAnalysis else{throw Issue("「コード提案」で先に進行を決めてください。")}
            let saved=harmony
            var job=Arrangement(range:fromBar...toBar,genre:genre,change:change,reference:reference,personal:personal,feel:source.span==3840 ? feel:.auto,blend:Int(blend),variation:variation,performance:performance)
            let key=self.key,division=self.division,api=service,text=direction
            let reuse = !performance
            thinking=true;message=cloud ? "\(api.rawValue)でアレンジ中…":"演奏を組み立てています…"
            aiTask=Task { @MainActor [weak self] in
                do{
                    let h=try await Task.detached(priority:.userInitiated){ () throws -> Harmony in
                        if let saved,reuse {return saved}
                        var h=try source.analysis(key:key,division:division,performance:true)
                        if let saved,saved.request.divisions==division {
                            for i in h.cells.indices where saved.cells[i].locked {
                                let old=saved.cells[i]
                                h.cells[i].choice=old.choice<0 ? -1:try h.parseSymbol(saved.symbol(i)).0
                                h.cells[i].bass=old.bass;h.cells[i].locked=true
                            }
                        }
                        return h
                    }.value
                    try Task.checkCancellation()
                    var label="Mac内"
                    if cloud {
                        let prompt=try job.prompt(text,source:source,h:h)
                        do {
                            if let planner {job.plans=try await planner(prompt)}
                            else {job.plans=try await api.propose(prompt,range:job.range,div:division)}
                            _=try job.revise(h,origin:source.first)
                            label=api.rawValue
                        }catch{
                            job.plans.removeAll()
                            let reason=(error as? Issue)?.localizedDescription ?? "通信できません。"
                            label=reason+" Mac内で代替（AI指示は未適用）"
                        }
                    }
                    try Task.checkCancellation()
                    let request=job
                    let (revised,roll)=try await Task.detached(priority:.userInitiated){
                        let revised=try request.revise(h,origin:source.first)
                        return (revised,try request.render(source,revised))
                    }.value
                    guard let self,!Task.isCancelled else{return}
                    guard try self.read(66001,Roll.size)==source.words else{throw Issue("入力が変わったため反映を中止しました。")}
                    try self.remember()
                    try self.send(66002,roll.words)
                    self.scoreStart=roll.first;self.scoreEnd=roll.last
                    self.harmony=revised;self.motion=false
                    try self.choose(request.performance ? 2:1)
                    self.variation=(self.variation+1)%4
                    if request.personal != nil && request.blend>0 && source.span==2880 {
                        label += "（3拍子の実演から自動選択）"
                    }
                    self.message="\(label) · \(roll.first)〜\(roll.last)小節 · \(request.genre.rawValue) · \(roll.count)イベント。Logicで再生してください。"
                    self.thinking=false
                }catch{
                    if !Task.isCancelled {self?.message=error.localizedDescription;self?.thinking=false}
                }
            }
        }catch{message=error.localizedDescription}
    }
}

extension Panel {
    var arranger:some View {
        VStack(spacing:10){
            HStack {
                Picker("素材",selection:$m.performance){
                    Text("取得した演奏").tag(true);Text("提案コード").tag(false)
                }.pickerStyle(.segmented).frame(width:247)
                Spacer()
                bar("対象",$m.fromBar);bar("〜",$m.toBar)
                Button("全体"){m.fromBar=m.first;m.toBar=m.last}
            }
            HStack {
                Picker("奏法",selection:$m.genre){ForEach(Genre.allCases,id:\.self){Text($0.rawValue).tag($0)}}.frame(width:218)
                Picker("",selection:$m.change){ForEach(Change.allCases,id:\.self){Text($0.rawValue).tag($0)}}.labelsHidden().pickerStyle(.segmented)
            }
            if m.personal != nil && m.sourceMeter==3 {
                Text("3拍子の実演から自動選択します").font(.callout).foregroundStyle(accent).frame(maxWidth:.infinity,alignment:.leading)
            } else if m.personal?.hasFeels == true && m.sourceMeter==4 {
                HStack {
                    Picker("曲調",selection:$m.feel) {
                        ForEach(Feel.allCases,id:\.self){Text($0.label).tag($0)}
                    }.frame(width:218)
                    Text(m.feel.detail).font(.callout).foregroundStyle(accent).lineLimit(1).minimumScaleFactor(0.88)
                    Spacer()
                }
            } else {
                Text(m.genre.detail).font(.callout).foregroundStyle(accent).frame(maxWidth:.infinity,alignment:.leading)
            }
            HStack {
                Picker("参考",selection:$m.referenceID) {
                    Text("なし").tag(nil as UUID?)
                    if let lib=m.library {Text(lib.title).tag(Optional(PhraseLibrary.id)).disabled(![3,4].contains(m.sourceMeter))}
                    ForEach(m.profiles){Text($0.name).tag(Optional($0.id))}
                }.frame(width:240)
                Button("追加…"){m.openMIDI(true)}
                Slider(value:$m.blend,in:0...100,step:5).disabled(m.referenceID==nil)
                Text("\(Int(m.referenceID == nil ? 0:m.blend))%").monospacedDigit().frame(width:43)
            }
            if !m.performance && !m.sameAnalysis {
                Text("「コード提案」で進行を決めてから、ここで弾き方を選びます。").foregroundStyle(.secondary)
            } else if let h=m.harmony {
                ScrollView(.horizontal){
                    HStack(spacing:12){
                        ForEach(h.cells.indices,id:\.self){i in
                            let n=h.cells[i].bar+m.capturedFirst-1
                            Text("\(n)  \(h.symbol(i))").foregroundStyle(n>=m.fromBar && n<=m.toBar ? accent:Color.secondary)
                        }
                    }
                }.frame(height:24)
            }
            TextField("外部AIへの指示　例　最後の2小節で音数を減らして余韻を残す",text:$m.direction).textFieldStyle(.roundedBorder)
            HStack{
                Button("前の案"){m.undo()}.disabled(m.history.isEmpty)
                Spacer()
                Button("Mac内で作る"){m.arrange(cloud:false)}
                Button("\(m.service.rawValue)に送って作る"){m.arrange(cloud:true)}
                    .buttonStyle(PrimaryButton())
            }.controlSize(.large).disabled(m.armed || m.count==0)
            Text("外部AIには指示・コード・演奏の集計値を送信します。API利用料が発生する場合があります。")
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
        }.modifier(BarCard())
    }
    var library:some View {
        VStack(alignment:.leading,spacing:13){
            HStack{
                Label("参考演奏",systemImage:"music.note.list").font(.headline)
                Spacer()
                Button("MIDIを追加…"){m.openMIDI(true)}.controlSize(.large)
            }
            Text("ピアノだけのMIDIをここにドロップ。強弱・打鍵位置・音域・ペダルをこのMacに保存します。")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing:8){
                    if let lib=m.library {
                        HStack {
                            VStack(alignment:.leading,spacing:4) {
                                Text(lib.title).fontWeight(.semibold)
                                Text("登録済みの全曲分析 · \(lib.bars.count)小節 · 後から追加したMIDIは個別に選択").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(m.personal != nil ? "選択中":"使う"){m.referenceID=PhraseLibrary.id;m.tab=1}.disabled(![3,4].contains(m.sourceMeter))
                        }.modifier(BarCard())
                    }
                    if m.profiles.isEmpty && m.library==nil {
                        Image(systemName:"pianokeys").font(.system(size:38)).foregroundStyle(accent).padding(.top,75)
                        Text("まだ参考演奏がありません")
                        Text("Logicから書き出した .mid ファイルを選んでください。").foregroundStyle(.secondary)
                    }
                    ForEach(m.profiles){profile in
                        HStack {
                            VStack(alignment:.leading,spacing:4){
                                Text(profile.name).fontWeight(.semibold)
                                Text(profile.summary).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(m.referenceID==profile.id ? "選択中":"使う"){m.referenceID=profile.id;m.tab=1}
                            Button("削除",role:.destructive){
                                do {
                                    try FileManager.default.removeItem(at:profile.file(in:StyleProfile.folder))
                                    m.profiles.removeAll{$0.id==profile.id}
                                    if m.referenceID==profile.id {m.referenceID=nil}
                                    m.message="登録を削除しました。元のMIDIは残っています。"
                                }catch{m.message=error.localizedDescription}
                            }
                        }.modifier(BarCard())
                    }
                }
            }.frame(height:325)
        }.modifier(BarCard()).onDrop(of:[UTType.fileURL],isTargeted:nil){m.drop($0,reference:true)}
    }
    var settings:some View {
        VStack(alignment:.leading,spacing:16){
            Label("外部AI",systemImage:"key").font(.headline)
            Picker("接続先",selection:Binding(get:{m.service},set:{m.service=$0;m.model=$0.model;m.apiKey=""})){
                ForEach(Service.allCases,id:\.self){Text($0.rawValue).tag($0)}
            }.pickerStyle(.segmented)
            LabeledContent("モデル"){TextField("モデル名",text:$m.model)}
            LabeledContent("APIキー"){SecureField("空欄なら保存済みのキーを維持",text:$m.apiKey)}
            HStack {
                Button("保存済みキーを削除",role:.destructive){
                    do{try m.service.removeKey();m.apiKey="";m.message="キーを削除しました。"}catch{m.message=error.localizedDescription}
                }
                Spacer()
                Button("設定を保存"){
                    do{
                        try m.service.save(model:m.model,key:m.apiKey)
                        m.apiKey="";m.message="\(m.service.rawValue)の設定を保存しました。接続時にキーを確認します。"
                    }catch{m.message=error.localizedDescription}
                }.buttonStyle(PrimaryButton())
            }.controlSize(.large)
            Divider()
            Text("キーはMacのキーチェーンに保存します。モデルを変えたら設定を保存してください。")
            Text("「送って作る」を押したときだけ、指示・拍子・コード・音域などの集計値を選んだ会社に送ります。元のMIDIファイルとファイル名は送信しません。エラー時はMac内で作成します。")
            Text("Pro特典を使う場合は連携済みの組織のキーを使用してください。無料分と購入分の残高はここでは判別できません。").foregroundStyle(.secondary)
            Link("OpenAIの残高と自動購入設定を確認",destination:URL(string:"https://platform.openai.com/settings/organization/billing/overview")!)
        }.textFieldStyle(.roundedBorder).modifier(BarCard())
    }
}
