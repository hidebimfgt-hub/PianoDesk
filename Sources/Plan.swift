import Foundation
import FoundationModels
struct Plan: Codable, Equatable, Sendable {
    var style=0, mix=0, gain=0, bass=0, high=0, off=0, ramp=0, length=100, thin=0, first=1, last=0, keep=0
    var invalid: String? {
        if last != 0 && last < first {return "終了小節は開始小節以降に設定してください。"}
        if ramp != 0 && last == 0 {return "盛り上がりの終わりを「終了」で指定してください。"}
        return nil
    }
    var live: Bool { mix != 0 || gain != 0 || bass != 0 || high != 0 || off != 0 || ramp != 0 }
    var fileOnly: Bool { length != 100 || thin != 0 }
    func applies(_ bar:Int)->Bool {bar >= first && (last==0 || bar<=last) && bar != keep}
    static let palette=["やさしく","盛り上げ","力強く"]
    static let zero=Plan()
    static let standard=Plan(style:0,mix:32)
    static let table:[Int] = {
        guard let file=Bundle.main.url(forResource:"Velocity",withExtension:"json"),
              let data=try? Data(contentsOf:file),let table=try? JSONDecoder().decode([Int].self,from:data),table.count==1392 else {return []}
        return table
    }()
    func velocity(_ v:Int,_ p:Int,_ beat:Double,_ bar:Double)->Int {
        let slot=Int((beat*4).rounded())%16
        let idx=style*464+slot*29+max(0,min(28,Int((Double(p-24)/3).rounded())))
        let target=Self.table.indices.contains(idx) ? Self.table[idx] : v
        let adjust=gain+(p<53 ? bass:0)+(p>=72 ? high:0)+(slot%4 != 0 ? off:0)
        let change=last>0 ? Double(ramp)*min(1,max(0,(bar-Double(first))/Double(max(1,last-first+1)))) : 0
        return max(1,min(127,Int((Double(v)+Double(target-v)*Double(mix)/100+Double(adjust)+change).rounded())))
    }
}
struct Issue: LocalizedError {
    let errorDescription:String?
    init(_ s:String){errorDescription=s}
}
enum LocalAI {
    static var available:Bool {SystemLanguageModel.default.isAvailable}
    static func interpret(_ text:String, current:Plan) async throws -> Plan {
        let session=LanguageModelSession(instructions:"""
        Translate a Japanese piano performance edit into numeric controls. Return neutral values for all unspecified features. 小節 numbers are handled separately, never use them as velocity. 少し means 5, 通常 10, かなり 16. 抑える and 控えめ mean negative. For example 低音を少し抑える changes only bass to -5. 高音を前に changes only high to 8. シンプル means thin 1. A gradual change means ramp instead of gain. Never change the mix unless the user wants learned touch, humanization or a particular playing style. Never interpret an unsupported request as another operation.
        """)
        let schema=try GenerationSchema(root:.init(name:"Edit",properties:[
            .init(name:"gain",description:"Velocity change for all notes. Zero unless requested. Negative softer, positive louder.",schema:.init(type:Int.self,guides:[.range(-24...24)])),
            .init(name:"bass",description:"Bass velocity change, 0 unless requested.",schema:.init(type:Int.self,guides:[.range(-24...24)])),
            .init(name:"high",description:"High register velocity change, 0 unless requested.",schema:.init(type:Int.self,guides:[.range(-24...24)])),
            .init(name:"off",description:"Velocity change on offbeats, 0 unless requested.",schema:.init(type:Int.self,guides:[.range(-24...24)])),
            .init(name:"length",description:"Gate duration percent. Default 100. Short 80, long 115.",schema:.init(type:Int.self,guides:[.range(40...150)])),
            .init(name:"thin",description:"Thin inner voices of dense chords. 0 unchanged, 1 remove one inner voice, 2 leave upper and lower notes.",schema:.init(type:Int.self,guides:[.range(0...2)])),
            .init(name:"mix",description:"Amount of learned touch in percent. Default 0. Natural 35, imitate 70.",schema:.init(type:Int.self,guides:[.range(0...100)])),
            .init(name:"style",description:"Style for learned touch. 0 gentle, 1 build, 2 full.",schema:.init(type:Int.self,guides:[.range(0...2)])),
            .init(name:"ramp",description:"End velocity delta for a crescendo or diminuendo over a range, zero by default.",schema:.init(type:Int.self,guides:[.range(-24...24)])),
        ]),dependencies:[])
        let reply=try await session.respond(to:text,schema:schema,options:GenerationOptions(samplingMode:.greedy))
        func num(_ key:String)throws->Int {try reply.content.value(Int.self,forProperty:key)}
        var p=Plan(style:try num("style"),mix:try num("mix"),gain:try num("gain"),bass:try num("bass"),high:try num("high"),off:try num("off"),ramp:try num("ramp"),length:try num("length"),thin:try num("thin"),first:current.first,last:current.last,keep:current.keep)
        let t=text.applyingTransform(.fullwidthToHalfwidth,reverse:false) ?? text
        func match(_ pat:String)->[Int]? {
            guard let r=try? NSRegularExpression(pattern:pat),let m=r.firstMatch(in:t,range:NSRange(t.startIndex...,in:t)) else{return nil}
            return (1..<m.numberOfRanges).compactMap{Range(m.range(at:$0),in:t).flatMap{Int(t[$0])}}.map{min(9999,max(1,$0))}
        }
        if let r=match(#"(\d+)\s*(?:小節目?)?\s*(?:から|〜|～|-|~)\s*(\d+)\s*小節"#),r.count==2 {p.first=r[0];p.last=r[1]}
        else if let r=match(#"(\d+)\s*小節目?から"#){p.first=r[0];p.last=0}
        else if let r=match(#"(\d+)\s*小節目?(?:だけ|のみ)"#){p.first=r[0];p.last=r[0]}
        if let r=match(#"(\d+)\s*小節目?(?:だけ)?(?:は|を)?(?:除外|残|そのまま|保護|変えない|触らない)"#){p.keep=r[0]}
        if t.contains("全体") || t.contains("全曲"){p.first=1;p.last=0}
        func contains(_ words:[String])->Bool { words.contains{t.contains($0)} }
        let small=contains(["少し","ちょっと","気持ち","やや"])
        let amount=small ? 5 : (contains(["かなり","ぐっと","大きく"]) ? 16:10)
        let rise=contains(["盛り上","クレッシェンド","徐々に強","だんだん強"])
        let fall=contains(["デクレッシェンド","徐々に弱","だんだん弱","徐々に静か"])
        let learn=contains(["学習","自分","タッチ","人間","自然な","私の","自分らしく"])
        if rise || fall {
            p.ramp=fall ? -amount:amount
            if !contains(["全体を","全体の"]) {p.gain=0}
            if !contains(["高","右手"]) {p.high=0}
            if !contains(["低","左手"]) {p.bass=0}
            if !contains(["裏","オフビート"]) {p.off=0}
        }
        if learn {
            if p.mix==0 {p.mix=contains(["自分","学習"]) ? 60:35}
            if contains(["やさし","優し","柔らか"]) {p.style=0}
            if contains(["力強","パワフル"]) {p.style=2}
        }
        if !contains(["和音","音数","減ら","整理","シンプル","間引","すっきり","スッキリ","薄く"]) {p.thin=0}
        if !contains(["長","短","切","ゲート","伸ば","スタッカート","レガート","歯切","音価"]) {p.length=100}
        if contains(["そのままの長さ","長さはそのまま","長さは変えない"]) {p.length=100}
        if !learn && (rise || fall) {p.mix=0}
        if !p.live && !p.fileOnly {throw Issue("解釈できませんでした。音の強さ、長さ、和音の整理などを指定してください。")}
        return p
    }
}
