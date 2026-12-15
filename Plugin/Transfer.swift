import AppKit

struct Transfer: Codable {
    let first:Int
    let bars:Int
    let midi:Data
    var last:Int { first+bars-1 }
    var label:String { "PianoDesk \(first)-\(last)" }
    static let input=NSPasteboard.PasteboardType("local.pianodesk2.score")
    static let reply=NSPasteboard.PasteboardType("local.pianodesk2.result")
    static func board(_ token:String)->NSPasteboard {
        NSPasteboard(name:.init("local.pianodesk2."+token))
    }
    // AUHostingService can launch the agent without forwarding OpenConfiguration.arguments.
    struct Ticket:Codable {
        let token:UUID
        let created:Date
    }
    static let ticketType=NSPasteboard.PasteboardType("local.pianodesk2.ticket")
    static var queue:NSPasteboard {board("pending.v1")}
    static func pending()->Ticket? {
        guard let data=queue.data(forType:ticketType),let t=try? JSONDecoder().decode(Ticket.self,from:data),
              abs(t.created.timeIntervalSinceNow)<10 else{return nil}
        return t
    }
    static let appName="PianoDesk Link 2"
    static var helper:URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/\(appName).app")
    }
}

#if !LINK
extension Transfer {
    // A unique named pasteboard keeps the score off the command line and the user's clipboard.
    @MainActor static func submit(_ packet:Data) async throws -> Bool {
        guard pending()==nil else{throw Issue("ほかの伴奏を転送中です。")}
        let ticket=Ticket(token:UUID(),created:Date())
        let channel=board(ticket.token.uuidString)
        channel.clearContents()
        defer{channel.releaseGlobally()}
        guard channel.setData(packet,forType:input) else{throw Issue("伴奏を受け渡せません。")}
        let config=NSWorkspace.OpenConfiguration()
        queue.clearContents()
        guard queue.setData(try JSONEncoder().encode(ticket),forType:ticketType) else{throw Issue("転送を開始できません。")}
        defer{if pending()?.token==ticket.token {queue.clearContents()}}
        config.activates=false
        config.createsNewApplicationInstance=true
        let app=try await NSWorkspace.shared.openApplication(at:helper,configuration:config)
        for _ in 0..<650 {
            try await Task.sleep(nanoseconds:100000000)
            if let response=channel.string(forType:reply){
                guard response=="OK" || response=="GM" else{throw Issue(response)}
                return response=="GM"
            }
            if app.isTerminated {break}
        }
        throw Issue("PianoDesk Link 2の応答がありません。配置先を確認してください。")
    }
}
#endif
