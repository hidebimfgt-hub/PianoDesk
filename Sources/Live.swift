import Foundation
enum Live {
    static var folder:URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/Audio Music Apps/Plug-In Settings/Scripter/PianoDesk",isDirectory:true) }
    static func script(_ p:Plan)throws->String {
        guard let url=Bundle.main.url(forResource:"PianoDesk",withExtension:"js"), Plan.table.count==1392 else {throw Issue("演奏モデルが見つかりません。")}
        var fx=p
        fx.length=100;fx.thin=0
        let json=JSONEncoder()
        json.outputFormatting=[.sortedKeys]
        return try String(contentsOf:url,encoding:.utf8)
            .replacingOccurrences(of:"__PLAN__",with:String(decoding:json.encode(fx),as:UTF8.self))
            .replacingOccurrences(of:"__TABLE__",with:String(decoding:json.encode(Plan.table),as:UTF8.self))
    }
    static func preset(_ p:Plan)throws->Data {
        let code=try script(p)
        let payload=try PropertyListSerialization.data(fromPropertyList:code,format:.binary,options:0)
        var data=Data(count:4104)
        func number(_ n:Int)->Data {withUnsafeBytes(of:UInt32(n).littleEndian){Data($0)}}
        data.replaceSubrange(4..<24,with:number(1)+number(1020)+Data("GAMETSPP".utf8)+number(302))
        for tag in ["TSCS","TSDE"] {
            data+=Data(tag.utf8);data+=number(8+payload.count);data+=payload
        }
        data+=Data("WDNW".utf8);data+=number(12);data+=number(1)
        data.replaceSubrange(0..<4,with:number(data.count))
        return data
    }
    static func install(_ p:Plan,_ name:String)throws->URL {
        if let error=p.invalid {throw Issue(error)}
        let target=folder.appendingPathComponent(name+".pst")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try preset(p).write(to:target,options:.withoutOverwriting)
        return target
    }
}
