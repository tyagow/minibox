import Foundation
import FoundationModels

@Generable struct GItem { @Guide(description: "<=4 words") var label: String; @Guide(description: "<=10 chars, a number or short value from the text") var value: String; @Guide(.anyOf(["good","bad","neutral"])) var tone: String }
@Generable struct GSpec {
  @Guide(.anyOf(["status","compare","flow"])) var kind: String
  @Guide(description: "<=6 words, Portuguese") var title: String
  @Guide(description: "main number or recommended option, <=8 chars") var big: String
  @Guide(description: "status: 2-4 items; compare: exactly the 2 options") var items: [GItem]
  @Guide(description: "flow only: 3-6 steps of <=4 words; else empty") var steps: [String]
  @Guide(description: "next step stated in the text, <=8 words; never invent") var next: String
}
@main struct M { static func main() async throws {
  let model = SystemLanguageModel.default
  print("availability:", model.availability)
  guard case .available = model.availability else { return }
  let samples = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))) as! [[String: String]]
  for s in samples {
    let session = LanguageModelSession(instructions: "Turn an AI agent report into a visual card spec. Use only facts from the text.")
    let t = Date()
    let r = try await session.respond(to: s["text"]!, generating: GSpec.self)
    print(s["id"]!, String(format: "%.1f s", Date().timeIntervalSince(t)), r.content)
  }
}}
