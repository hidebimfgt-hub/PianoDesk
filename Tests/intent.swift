import Foundation
@main struct TestAI {
 static func main() async throws {
 for text in ["低音を少し抑えて、高音をもうちょっと前に出して","33〜40小節を少しずつ盛り上げて、37小節はそのまま","和音をシンプルにして音を短く","自分らしいタッチでやさしく"] {
 do {print(text,try await LocalAI.interpret(text,current:.zero))} catch {print(error)}
 }
 }
}
