import SwiftUI
import AudioToolbox

@main struct StudioTest {
    @MainActor static func main() async throws {
        _=NSApplication.shared
        var d=AudioComponentDescription(componentType:0x61756d69,componentSubType:0x50645632,componentManufacturer:0x506e446b,componentFlags:0,componentFlagsMask:0)
        guard let c=AudioComponentFindNext(nil,&d) else{fatalError("Install PianoDesk AI 2 first")}
        var instance:AudioUnit?
        precondition(AudioComponentInstanceNew(c,&instance)==0)
        let au=instance!
        precondition(AudioUnitInitialize(au)==0)
        let m=Insert(au)
        let file=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mid")
        defer{try? FileManager.default.removeItem(at:file)}
        try ArrangementTest.example().midi().write(to:file)
        m.first=33
        m.importFiles([file],reference:false)
        await m.aiTask?.value
        precondition(m.first==33 && m.last==36 && m.count>0,m.message)
        m.fromBar=34;m.toBar=35;m.genre = .soul
        m.arrange(cloud:false);await m.aiTask?.value
        precondition(m.ready && m.mode==2 && m.scoreStart==34 && m.scoreEnd==35,m.message)
        let old=try m.read(66002,Roll.size)
        m.genre = .jazz;m.arrange(cloud:false);await m.aiTask?.value
        let new=try m.read(66002,Roll.size)
        precondition(old != new)
        m.undo()
        let undo=try m.read(66002,Roll.size)
        precondition(old==undo,m.message)
        let reopen=Insert(au)
        precondition(reopen.harmony != nil && reopen.fromBar==34 && reopen.toBar==35)
        let drag=m.drag()
        precondition(!drag.registeredTypeIdentifiers.isEmpty)
        print("Drag types",drag.registeredTypeIdentifiers)
        m.arrange(cloud:true){_ in throw Issue("Test offline")}
        await m.aiTask?.value
        precondition(m.message.contains("Mac内で代替") && m.mode==2,m.message)
        m.undo()
        m.profiles=[try StyleProfile(ArrangementTest.example(true),name:"Studio Piano")]
        m.referenceID=m.profiles[0].id;m.genre = .soul
        for tab in 0...3 {
            m.tab=tab
            let panel=NSHostingView(rootView:Panel(m:m))
            let window=NSWindow(contentRect:NSRect(x:0,y:0,width:620,height:730),styleMask:.borderless,backing:.buffered,defer:false)
            window.contentView=panel
            window.display()
            try await Task.sleep(nanoseconds:180_000_000)
            panel.layoutSubtreeIfNeeded()
            let rep=panel.bitmapImageRepForCachingDisplay(in:panel.bounds)!
            panel.cacheDisplay(in:panel.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/tab\(tab).png"))
            window.contentView=nil
        }
        m.timer?.invalidate()
        print("PASS installed unit, MIDI import, selected range, arrangement, exact undo, reopen and drag")
    }
}
