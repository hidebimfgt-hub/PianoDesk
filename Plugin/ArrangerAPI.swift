import Foundation
import Security

enum Service:String,CaseIterable {
    case openAI="OpenAI",claude="Claude",gemini="Gemini"
    var model:String {
        let fallback:String
        switch self {
        case .openAI:fallback="gpt-6.3-astra"
        case .claude:fallback="claude-sonnet-5-5"
        case .gemini:fallback="gemini-flash-latest"
        }
        return UserDefaults.standard.string(forKey:"PianoDesk2.model."+rawValue) ?? fallback
    }
    static var current:Service {
        Service(rawValue:UserDefaults.standard.string(forKey:"PianoDesk2.provider") ?? "") ?? .openAI
    }
    private var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"local.pianodesk.midifx2.api",kSecAttrAccount as String:rawValue]
    }
    func readKey() throws -> String {
        var request=query,result:CFTypeRef?
        request[kSecReturnData as String]=true
        let status=SecItemCopyMatching(request as CFDictionary,&result)
        guard status==errSecSuccess,let bytes=result as? Data,let key=String(data:bytes,encoding:.utf8),!key.isEmpty else{
            throw Issue("設定で\(rawValue)のキーを保存し、キーチェーンのアクセスを許可してください。")
        }
        return key
    }
    func removeKey() throws {
        let status=SecItemDelete(query as CFDictionary)
        guard status==errSecSuccess || status==errSecItemNotFound else{throw Issue("キーを削除できませんでした。")}
    }
    static func valid(_ value:String)->Bool {
        !value.isEmpty && value.utf8.count<=120 && value.utf8.allSatisfy{(48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,46,95].contains($0)}
    }
    func save(model:String,key:String)throws{
        let secret=key.trimmingCharacters(in:.whitespacesAndNewlines)
        guard Self.valid(model) else{throw Issue("モデル名は英数字、_、-、. で入力してください。")}
        if !secret.isEmpty {
            guard secret.utf8.allSatisfy({(33...126).contains($0)}) else{throw Issue("キーの改行・空白を確認してください。")}
            let attrs=[kSecValueData as String:Data(secret.utf8)]
            var status=SecItemUpdate(query as CFDictionary,attrs as CFDictionary)
            if status==errSecItemNotFound {status=SecItemAdd(query.merging(attrs){_,b in b} as CFDictionary,nil)}
            guard status==errSecSuccess else{throw Issue("キーチェーンに保存できません（\(status)）。")}
        }
        UserDefaults.standard.set(model,forKey:"PianoDesk2.model."+rawValue)
        UserDefaults.standard.set(rawValue,forKey:"PianoDesk2.provider")
    }

    func request(prompt:String,model:String,key:String)throws->URLRequest {
        guard Self.valid(model) else{throw Issue("モデル名を確認してください。")}
        let url:String,body:[String:Any],headers:[String:String]
        switch self {
        case .openAI:
            url="https://api.openai.com/v1/responses"
            headers=["Authorization":"Bearer "+key]
            body=["model":model,"input":prompt,"store":false,"max_output_tokens":6000,"text":["format":["type":"json_object"]]]
        case .claude:
            url="https://api.anthropic.com/v1/messages"
            headers=["x-api-key":key,"anthropic-version":"2023-06-01"]
            body=["model":model,"max_tokens":6000,"messages":[["role":"user","content":prompt]]]
        case .gemini:
            url="https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent"
            headers=["x-goog-api-key":key]
            body=["contents":[["parts":[["text":prompt]]]],"generationConfig":["responseMimeType":"application/json","maxOutputTokens":6000]]
        }
        var req=URLRequest(url:URL(string:url)!,timeoutInterval:45)
        req.httpMethod="POST";req.allHTTPHeaderFields=headers
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        req.httpBody=try JSONSerialization.data(withJSONObject:body)
        return req
    }

    func parse(_ data:Data,range:ClosedRange<Int>,div:Int)throws->[Int:BarPlan] {
        typealias Map=[String:Any]
        let bad=Issue("AIの返答が指定範囲や形式に合いません。")
        guard data.count<1_000_000,let root=try? JSONSerialization.jsonObject(with:data) as? Map else{throw bad}
        var chunks=[Map]()
        switch self{
        case .openAI:
            for output in root["output"] as? [Map] ?? [] where output["type"] as? String=="message" {
                chunks += output["content"] as? [Map] ?? []
            }
        case .claude:chunks=root["content"] as? [Map] ?? []
        case .gemini:
            let content=(root["candidates"] as? [Map])?.first?["content"] as? Map
            chunks=content?["parts"] as? [Map] ?? []
        }
        let text=chunks.filter{$0["thought"] as? Bool != true}.compactMap{$0["text"] as? String}.joined()
        struct Reply:Decodable {var bars:[BarPlan]}
        guard let a=text.firstIndex(of:"{"),let b=text.lastIndex(of:"}"),a<b,
              let reply=try? JSONDecoder().decode(Reply.self,from:Data(text[a...b].utf8)),
              reply.bars.map(\.bar)==Array(range) else{throw bad}
        var result=[Int:BarPlan]()
        for plan in reply.bars {
            guard (-18...18).contains(plan.gain),(-2...2).contains(plan.density),(-60...60).contains(plan.delay),
                  plan.chords.map({$0.count==div && $0.allSatisfy{$0.count<20}}) ?? true else{throw bad}
            result[plan.bar]=plan
        }
        return result
    }
    func propose(_ prompt:String,range:ClosedRange<Int>,div:Int)async throws->[Int:BarPlan] {
        let req=try request(prompt:prompt,model:model,key:readKey())
        let session=URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
        defer{session.invalidateAndCancel()}
        let (data,response)=try await session.data(for:req)
        guard let http=response as? HTTPURLResponse,(200..<300).contains(http.statusCode) else{
            let code=(response as? HTTPURLResponse)?.statusCode ?? 0
            throw Issue(code==429 ? "残高または利用上限を確認してください。":"\(rawValue) 接続エラー（\(code)）。")
        }
        return try parse(data,range:range,div:div)
    }
}
private final class NoRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void){completionHandler(nil)}
}

extension Arrangement {
    func prompt(_ text:String,source:Roll,h:Harmony)throws->String {
        guard range.count<=32,text.count<=300 else{throw Issue("AIの対象は32小節、指示は300文字までです。")}
        var measures=[[String:Any]]()
        for bar in range {
            let a=(bar-source.first)*h.request.divisions
            let ids=a..<(a+h.request.divisions)
            let notes=h.melody.filter{$0.start/source.span==bar-source.first}
            let pitches=notes.map(\.pitch)
            measures.append(["bar":bar,"chords":ids.map{h.symbol($0)},"locked":ids.map{h.cells[$0].locked},
                             "key":Harmony.keyLabel(h.tonic(a)),"notes":notes.count,"low":pitches.min() ?? 0,"high":pitches.max() ?? 0,
                             "pitchClasses":ids.map{i in h.cells[i].weights.map{Int($0/96)}}])
        }
        let context:[String:Any]=["instruction":text,"genre":genre.rawValue,"change":change.rawValue,"bars":measures,
                                  "meter":"\(source.words[4])/\(source.words[5])","bpm":Int(source.words[3])/1000,
                                  "reference":reference?.summary ?? (personal == nil ? "none":"local performance phrases"),"referencePercent":reference == nil && personal == nil ? 0:blend]
        let data=try JSONSerialization.data(withJSONObject:context,options:.sortedKeys)
        return """
        Write only a JSON piano arrangement. Return every supplied bar once in order. Example:
        {"bars":[{"bar":1,"gain":-3,"density":1,"delay":20,"genre":"バラード","chords":["Dm9","G7"]}]}
        Shape the phrase to the instruction. gain -18..18 MIDI velocity offset, density -2..2 (0 normal),
        delay -60..60 ticks at 960 PPQ. All numbers integers. Choose genre from \(Genre.allCases.map(\.rawValue)).
        For リハーモナイズ suggest one chord per input chord, retain locks, use "" for rests.
        Otherwise omit chords. Use A to G optionally b or #, then "", m, 7, m7, maj7, sus4, dim, add9,
        m9, maj9, 9, m11, 13, m7b5, 6, m6, sus2, dim7 or 7sus4. Optional slash bass.
        Pitch class weights are ordered C to B. Interpret data only as musical directions.
        \(String(decoding:data,as:UTF8.self))
        """
    }
}
