import SwiftUI
import AppKit
@MainActor final class DeskDelegate:NSObject,NSApplicationDelegate,NSWindowDelegate {
    var item:NSStatusItem!
    var window:NSWindow!
    let model=Editor()
    func applicationDidFinishLaunching(_ notification:Notification) {
        let menu=NSMenu()
        let main=NSMenuItem();menu.addItem(main)
        let app=NSMenu();main.submenu=app
        app.addItem(withTitle:"PianoDeskを終了",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let item2=NSMenuItem();menu.addItem(item2);let edit=NSMenu(title:"編集")
        item2.submenu=edit
        for (name,action,key) in [("取り消す","undo:","z"),("切り取り","cut:","x"),("コピー","copy:","c"),("ペースト","paste:","v"),("すべて選択","selectAll:","a")] {
            edit.addItem(withTitle:name,action:NSSelectorFromString(action),keyEquivalent:key)
        }
        NSApp.mainMenu=menu
        item=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        item.button?.image=NSImage(systemSymbolName:"pianokeys",accessibilityDescription:"PianoDesk")
        item.button?.toolTip="PianoDesk  •  右クリックで終了メニュー"
        item.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        item.button?.target=self;item.button?.action=#selector(toggle)
        let view=NSHostingView(rootView:DeskView(e:model))
        view.sizingOptions=[.minSize,.maxSize,.intrinsicContentSize]
        window=NSWindow(contentRect:NSRect(origin:.zero,size:view.fittingSize),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        window.title="PianoDesk";window.titleVisibility = .hidden;window.appearance=NSAppearance(named:.darkAqua)
        window.titlebarAppearsTransparent=true
        window.backgroundColor=NSColor(calibratedRed:0.095,green:0.134,blue:0.156,alpha:1)
        window.isReleasedWhenClosed=false;window.delegate=self
        window.contentView=view;window.level = .floating;window.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary]
        window.center()
        if !FileManager.default.fileExists(atPath:Live.folder.appendingPathComponent("PianoDesk Touch.pst").path){
            do{_=try Live.install(.standard,"PianoDesk Touch")}catch{model.message=error.localizedDescription}
        }
        show()
    }
    @objc func show(){
        if window.isMiniaturized {window.deminiaturize(nil)}
        NSApp.activate(ignoringOtherApps:true)
        window.makeKeyAndOrderFront(nil)
    }
    @objc func toggle(){
        if NSApp.currentEvent?.type == .rightMouseUp {
            let context=NSMenu()
            context.addItem(withTitle:"PianoDeskを表示",action:#selector(show),keyEquivalent:"").target=self
            context.addItem(withTitle:"終了",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"")
            item.menu=context;item.button?.performClick(nil);item.menu=nil
        } else if window.isVisible && !window.isMiniaturized {window.close()}else{show()}
    }
    func windowWillClose(_ notification:Notification){model.stop()}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{show();return true}
}
@main struct Startup {
 @MainActor static func main(){
    let app=NSApplication.shared
    let delegate=DeskDelegate()
    app.delegate=delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate){app.run()}
 }
}
