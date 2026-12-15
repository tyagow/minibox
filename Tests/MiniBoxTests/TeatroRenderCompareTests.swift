import AppKit
import SwiftUI
import Testing
@testable import TickerTool
@testable import MiniBoxSharedCore

/// VETO_RENDER=1 only. Invented fixture report; writes PNGs to VETO_RENDER_DIR.
@MainActor @Suite(.serialized)
struct TeatroRenderCompare {
    @Test func render() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["VETO_RENDER"] == "1", let dir = env["VETO_RENDER_DIR"] else { return }
        let label = env["VETO_RENDER_LABEL"] ?? "after"
        let script = TheaterDirectorScript.build(title: TheaterReportFixture.title, body: TheaterReportFixture.body)
        for width in [520.0, 900.0, 1280.0] {
            for (name, chosen) in [("none", [Int: String]()), ("all", Dictionary(uniqueKeysWithValues: script.decisions.map { ($0.id, $0.options[0]) }))] {
                let view = TeatroFrame(script: script, chosen: chosen)
                    .frame(width: width)
                    .environment(\.colorScheme, .dark)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let image = try #require(renderer.nsImage)
                let tiff = try #require(image.tiffRepresentation)
                let png = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("teatro-\(label)-\(Int(width))-\(name).png"))
            }
        }
    }
}

private struct TeatroFrame: View {
    let script: TheaterDirectorScript
    @State var index: Int
    @State var chosen: [Int: String]
    init(script: TheaterDirectorScript, chosen: [Int: String]) {
        self.script = script
        _index = State(initialValue: script.questions.count - 1)
        _chosen = State(initialValue: chosen)
    }
    var body: some View {
        VStack(spacing: 0) {
            TickerTheaterDecisionDock(decisions: script.decisions, sender: "Agente Teste", canSend: true,
                                      chosen: $chosen ) { _ in }
                .padding(16)
        }
        .background(Color(red: 0.05, green: 0.06, blue: 0.09))
    }
}
