import Foundation
import FoundationModels

enum HarmonyAI {
    static func interpret(_ prompt:String) async throws -> (Direction,String) {
        let text=prompt.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty,text.count<=300 else{throw Issue("日本語の指示を300文字以内で入力してください。")}
        var result=try Direction.parse(text)
        if text.range(of:#"(サビ|Aメロ|Bメロ|イントロ|後半|前半)"#,options:.regularExpression) != nil,
           result.first==nil && result.last==nil {
            throw Issue("区間を小節番号で指定してください。例「33小節目から半音上に転調」")
        }
        if text.contains("小節") && result.first==nil && result.last==nil {
            throw Issue("小節番号を「3小節目」または「1〜4小節」の形で指定してください。")
        }
        if result.motion != nil && (result.first != nil || result.last != nil) {
            throw Issue("弾き方の切替は取得範囲全体に適用されます。コードの小節指定とは分けてください。")
        }
        let negated=text.range(of:#"使わな|使わず|なし|無し|入れず|しない|禁止|抜き|不要|避け|入れない"#,options:.regularExpression) != nil
        if negated && result.mode==nil && ["裏コード","借用","セカンダリ"].contains(where:text.contains) {result.mode = .standard}
        var source="日本語ルール"
        // The model only sees the instruction. The deterministic parser owns all numeric ranges and keys.
        if LocalAI.available && !negated {
            do {
                let session=LanguageModelSession(instructions:"""
                Map a Japanese request for piano harmony to a musical color. Return 0 for unrelated requests, unsupported operations, or no color preference (including only key changes). 1 for straightforward or diatonic. 2 for wistful, poignant, bittersweet or borrowed chords. 3 for forward drive, building toward the next chord, secondary dominant. 4 for chromatic bass approaching from above or tritone substitution. 5 for jazzy, urbane, rich, unexpected. Do not treat tempo or velocity changes as harmonic color.
                """)
                let schema=try GenerationSchema(root:.init(name:"HarmonyPreference",properties:[
                    .init(name:"color",description:"0 unspecified, 1 simple, 2 borrowed, 3 secondary, 4 tritone, 5 rich",schema:.init(type:Int.self,guides:[.range(0...5)]))
                ]),dependencies:[])
                let response=try await session.respond(to:text,schema:schema,options:GenerationOptions(samplingMode:.greedy))
                let n=try response.content.value(Int.self,forProperty:"color")
                if result.mode==nil && result.shift==nil && result.target==nil && !result.redo && result.motion==nil {
                    result.mode=ColorMode(rawValue:n-1)
                }
                source="Mac内AI"
            } catch { if Task.isCancelled {throw CancellationError()} }
        }
        guard result.mode != nil || result.target != nil || result.shift != nil || result.redo || result.motion != nil else {
            throw Issue("コードの方向を指定してください。例「少し切なく」「3小節目からDに転調」")
        }
        return (result,source)
    }
}
