import AppKit


typealias AX = AXUIElement
extension AX {
    func attr(_ key:String)->CFTypeRef? {
        var result:CFTypeRef?
        guard AXUIElementCopyAttributeValue(self,key as CFString,&result) == .success else{return nil}
        return result
    }
    func element(_ key:String)->AX? {
        guard let x=attr(key), CFGetTypeID(x)==AXUIElementGetTypeID() else{return nil}
        return (x as! AX)
    }
    func str(_ key:String)->String {attr(key) as? String ?? ""}
    var title:String { str("AXTitle") }
    var desc:String { str("AXDescription") }
    var role:String { str("AXRole") }
    var ident:String { str("AXIdentifier") }
    var kids:[AX] { attr("AXChildren") as? [AX] ?? [] }
    var value:String { str("AXValue") }
    var isSelected:Bool {attr("AXSelected") as? Bool == true}
    func find(depth:Int = 10, _ test:(AX)->Bool)->AX? {
        if test(self){return self}
        if depth>0 {
            for c in kids {
                if let result=c.find(depth:depth-1,test){return result}
            }
        }
        return nil
    }
}

private struct Failure: LocalizedError {
    let errorDescription:String?
    init(_ s:String){errorDescription=s}
}

private final class Logic {
    let host:NSRunningApplication
    let app:AX
    let main:AX
    let document:String
    let toolbar:AX
    let content:AX
    var windows:[AX] {app.attr("AXWindows") as? [AX] ?? []}
    var focused:AX? {app.element("AXFocusedWindow")}
    var tracks:[AX] {content.kids.filter{!$0.desc.isEmpty}}
    var stage="準備"
    var submitted=false
    var external=false

    init() throws {
        guard let h=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.logic10").first, h.isActive else{throw Failure("Logic Proを最前面にしてください。")}
        host=h
        app=AXUIElementCreateApplication(h.processIdentifier)
        AXUIElementSetMessagingTimeout(app,1.5)
        guard let w=app.element("AXMainWindow"),w.title.hasSuffix(" - トラック"),
              let bar=w.kids.first(where:{$0.role=="AXToolbar"}),
              let group=w.kids.first(where:{$0.desc=="トラック"}),
              let area=group.find(depth:6,{$0.desc=="トラックコンテンツ"}) else{
            throw Failure("Logicのトラック画面とコントロールバーを表示してください。")
        }
        main=w; document=w.str("AXDocument");toolbar=bar;content=area
    }
    func check(_ panel:AX?=nil)throws {
        guard host.isActive,app.element("AXMainWindow")==((panel ?? main)),windows.contains(main),main.str("AXDocument")==document else{throw Failure("対象画面が変わったため中断しました。")}
        for id in ["playButton","recordButton"]{
            guard let b=toolbar.find(depth:3,{$0.ident=="controlBar/"+id}),
                  (b.attr("AXValue") as? NSNumber)?.intValue == 0 else{throw Failure("再生・録音を停止してから反映してください。")}
        }
    }
    func wait(_ seconds:Double=3,_ condition:()->Bool) throws {
        let limit=ProcessInfo.processInfo.systemUptime+seconds
        repeat {
            guard host.isActive else{throw Failure("Logicが最前面でなくなったため中断しました。")}
            if condition(){return}
            Thread.sleep(forTimeInterval:0.05)
        }while ProcessInfo.processInfo.systemUptime<limit
        throw Failure("Logicの応答を確認できませんでした。")
    }
    func press(_ item:AX)throws {
        guard host.isActive,AXUIElementPerformAction(item,kAXPressAction as CFString) == .success else{throw Failure("Logicの操作を確認できませんでした。")}
    }
    func menu(_ path:[String]) throws {
        guard let root=app.element("AXMenuBar"),focused==main else{throw Failure("メニューバーが見つかりません。")}
        var current=root
        for (index,title) in path.enumerated() {
            guard let next=current.kids.first(where:{$0.title==title}) else{throw Failure(title+" メニューが見つかりません。")}
            if index==0 || index==path.count-1 {
                try press(next)
            }
            if index<path.count-1 {
                guard let submenu=next.kids.first(where:{$0.role=="AXMenu"}) else{throw Failure("サブメニューが見つかりません。")}
                current=submenu
            }
        }
    }
    func locate(_ first:Int)throws {
        try check()
        guard let w=focused, w==main || (w.str("AXSubrole")=="AXDialog" && w.find(depth:6,{$0.value.contains("PianoDesk AI") || $0.title.contains("PianoDesk AI")}) != nil)
        else{throw Failure("ほかのダイアログを閉じてください。")}
        AXUIElementPerformAction(main,kAXRaiseAction as CFString)
        try wait {self.focused==self.main}
        stage="位置入力"
        guard let position=toolbar.find(depth:4,{$0.desc=="再生ヘッドの位置"}),position.kids.count>=2 else{throw Failure("小節表示を選択してください。")}
        guard let home=toolbar.find(depth:3,{$0.ident=="controlBar/stopButton"}) else{throw Failure("先頭に移動できません。")}
        // Always reset sub-beat offsets, even if the LCD only shows 1 1.
        try press(home)
        try wait {self.at(1)}
        let slider=position.kids[0]
        let limit=ProcessInfo.processInfo.systemUptime+12
        for i in 1..<first {
            guard focused==main,host.isActive,ProcessInfo.processInfo.systemUptime<limit else{throw Failure("位置移動を中断しました。")}
            if i%20==0 {try check()}
            let r=AXUIElementSetAttributeValue(slider,kAXValueAttribute as CFString,NSNumber(value:first))
            if r != .success {throw Failure("入力失敗 "+String(r.rawValue))}
            if (slider.attr("AXValue") as? NSNumber)?.intValue==first {break}
        }
        try wait {self.at(first)}
        try check()
    }
    func at(_ first:Int)->Bool {
        guard let position=toolbar.find(depth:4,{$0.desc=="再生ヘッドの位置"}) else{return false}
        let values=position.kids.map{($0.attr("AXValue") as? NSNumber)?.stringValue ?? $0.str("AXValueDescription")}
        return values.count>=2 && Int(values[0])==first && Int(values[1])==1
    }
    func select(_ row:AX)throws {
        guard host.isActive,let list=row.element("AXParent"),AXUIElementSetAttributeValue(list,kAXSelectedRowsAttribute as CFString,[row] as CFArray) == .success else{throw Failure("項目を選択できません。")}
    }
    func openFile(_ url:URL, first:Int)throws {
        try menu(["ファイル","読み込む","MIDIファイル…"])
        try wait(6){self.focused?.ident=="open-panel" && self.focused?.title.contains("読み込") == true}
        guard let panel=focused else{throw Failure("読み込み画面がありません。")}
        defer{
            if !submitted,focused==panel,let cancel=panel.find(depth:4,{$0.ident=="CancelButton"}){try? press(cancel)}
        }
        stage="ファイル選択"
        let home=FileManager.default.homeDirectoryForCurrentUser.lastPathComponent
        try wait {panel.find(depth:4,{$0.desc=="サイドバー"}) != nil}
        guard let sidebar=panel.find(depth:4,{$0.desc=="サイドバー"}),
              let cell=sidebar.find(depth:4,{$0.role=="AXStaticText" && $0.value==home})?.element("AXParent"),
              cell.kids.contains(where:{$0.desc=="ホーム"}), let row=cell.element("AXParent") else{throw Failure("サイドバーにホームを表示してください。")}
        try select(row)
        stage="一時ファイル照合"
        var fileRow:AX?
        try wait(6){
            guard let list=panel.find(depth:7,{$0.ident=="ListView"}) else{self.stage="読み込み画面をリスト表示にしてください";return false}
            let rows=list.attr("AXRows") as? [AX] ?? list.kids
            for r in rows where r.role=="AXRow" {
                if r.find(depth:3,{x in
                    x.role=="AXTextField" && x.value==url.lastPathComponent && (x.attr("AXURL") as? NSURL)?.filePathURL?.path==url.path
                }) != nil {
                    fileRow=r
                    return true
                }
            }
            return false
        }
        guard let entry=fileRow else{throw Failure("対象のMIDIを確認できません。")}
        stage="ファイル選択"
        try select(entry)
        try wait {
            entry.isSelected && panel.find(depth:4,{$0.ident=="OKButton"})?.attr("AXEnabled") as? Bool == true
        }
        guard let button=panel.find(depth:4,{$0.ident=="OKButton"}),button.title.contains("読み込"),at(first),focused==panel else{throw Failure("読み込み対象が変わりました。")}
        try check(panel)
        guard let selected=entry.element("AXParent")?.attr("AXSelectedRows") as? [AX], selected==[entry],
              entry.find(depth:3,{($0.attr("AXURL") as? NSURL)?.filePathURL?.path==url.path}) != nil else{
            throw Failure("選択ファイルが変わったため中断しました。")
        }
        stage="読み込み確認"
        submitted=true
        try press(button)
    }
    func commit(_ transfer:Transfer,_ url:URL)throws {
        try check()
        let before=tracks.count
        guard before>0 else{throw Failure("トラック一覧を開いてください。")}
        stage="位置指定"
        try locate(transfer.first)
        let existing=tracks.map{$0.desc}
        stage="読み込み"
        try openFile(url,first:transfer.first)
        var answered=false
        try wait(15){
            if !answered,let w=self.focused,w != self.main, w.kids.contains(where:{$0.value.contains("テンポ情報も読み込みますか")}),
               let no=w.kids.first(where:{$0.role=="AXButton" && $0.title=="いいえ"}) {
                answered=true
                try? self.press(no)
                return false
            }
            return self.tracks.count>before && self.app.element("AXMainWindow")==self.main
        }
        try check()
        stage="配置確認"
        let start="開始位置は\(transfer.first) "
        let end="終了位置は\(transfer.last+1) "
        func matches(_ r:AX)->Bool {
            let help=r.str("AXHelp")
            return r.desc==transfer.label && help.contains(start) && help.contains(end)
        }
        func selectedRegions()->[AX] {tracks.flatMap{$0.kids.filter{$0.isSelected}}}
        try wait(3){selectedRegions().count==1 && selectedRegions().allSatisfy(matches)}
        guard tracks.count==before+1,Array(tracks.prefix(before)).map({$0.desc})==existing,
              let imported=tracks.last,imported.kids.count==1,imported.kids.allSatisfy(matches) else{
            throw Failure("新しい伴奏トラックを確認できません。")
        }
        try check()
        if imported.desc.contains("GMデバイス") {
            try? wait(2.5){self.tracks.last?.desc.contains("GMデバイス")==false}
            external=tracks.last?.desc.contains("GMデバイス")==true
        }
    }
}

@main enum LogicLink {
    static func main() {
        guard let token=Transfer.pending()?.token else{return}
        let board=Transfer.board(token.uuidString)
        Transfer.queue.clearContents()
        var result="転送データを確認できません。"
        defer {
            board.clearContents()
            board.setString(result,forType:Transfer.reply)
        }
        guard let data=board.data(forType:Transfer.input),data.count<750000,
              let t=try? JSONDecoder().decode(Transfer.self,from:data),
              (1...9999).contains(t.first),(1...256).contains(t.bars),t.last<=9999,
              let song=try? Song(t.midi),song.ppq==960,song.tracks.count==1,
              song.tracks[0].title==t.label,!song.tracks[0].faulty,song.tracks[0].events.allSatisfy({$0.on || $0.off || ($0.bytes[0]&240==176 && $0.bytes[1]==64) || $0.bytes.starts(with:[255,47,0]) || $0.bytes.starts(with:[255,3])}) else{return}
        let options=[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options) else{result="システム設定 → プライバシーとセキュリティ → アクセシビリティで PianoDesk Link 2 を許可してください。";return}
        var step="準備"
        var logic:Logic?
        do {
            let l=try Logic()
            logic=l
            let fm=FileManager.default
            let fd=open(fm.temporaryDirectory.appendingPathComponent("PianoDesk-Link.lock").path,O_CREAT|O_RDWR|O_NOFOLLOW,0o600)
            guard fd>=0 else{throw Failure("処理を開始できません。")}
            defer{close(fd)}
            guard flock(fd,LOCK_EX|LOCK_NB)==0 else{throw Failure("別の伴奏を配置中です。")}
            let dir=fm.homeDirectoryForCurrentUser
            let file=dir.appendingPathComponent(t.label+" "+UUID().uuidString+".mid")
            let output=open(file.path,O_CREAT|O_WRONLY|O_EXCL,0o600)
            guard output>=0 else{throw Failure("一時MIDIを作成できません。")}
            defer {
                if fm.fileExists(atPath:file.path),unlink(file.path) != 0 {result+=" 一時MIDIの削除に失敗しました。"}
            }
            let handle=FileHandle(fileDescriptor:output,closeOnDealloc:true)
            try handle.write(contentsOf:t.midi)
            try handle.close()
            step="反映"
            try l.commit(t,file)
            result=l.external ? "GM":"OK"
        }catch{
            let prefix=logic?.submitted==true ? "読み込み済みの可能性があります。トラックを確認してください。":""
            result=prefix+(logic?.stage ?? step)+" · "+error.localizedDescription
        }
    }
}
