import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// VETO_RENDER=1 only. Renders Ajustes → Agentes over invented sessions in a temporary home.
/// Writes agents-<label>-<state>.png to VETO_RENDER_DIR. Uses only APIs present before and after D1/D2.
@MainActor @Suite(.serialized)
struct AgentsPaneRender {
    @Test func render() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["VETO_RENDER"] == "1", let dir = env["VETO_RENDER_DIR"] else { return }
        let label = env["VETO_RENDER_LABEL"] ?? "after"
        let desk = SettingsDesk()
        try desk.install(".codex")
        desk.defaults.set("digest", forKey: "minibox.ticker.session.local:agente-demo")
        desk.defaults.set("local:revisor-de-testes", forKey: "minibox.ticker.origin.exemplo")
        desk.context.agents.refresh()

        func shot(_ state: String) throws {
            let rows = desk.navigation.entries.filter { $0.pane == .agents && ($0.group == "Neste Mac" || $0.group == "Sessões das IAs") }
            let view = VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { entry in
                    Text(entry.group).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.top, 10).padding(.horizontal, 16)
                        .opacity(entry.id == rows.first { $0.group == entry.group }?.id ? 1 : 0)
                        .frame(height: entry.id == rows.first { $0.group == entry.group }?.id ? nil : 0)
                    SettingRow(entry: entry, navigation: desk.navigation)
                }
            }
            .padding(.vertical, 12)
            .frame(width: 760)
            .background(Color(red: 0.09, green: 0.09, blue: 0.11))
            .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try #require(renderer.nsImage)
            let tiff = try #require(image.tiffRepresentation)
            let png = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("agents-\(label)-\(state).png"))
        }

        try shot("1-off")
        try? desk.press("", in: "session-agente-demo")
        try shot("2-confirm")
        try? desk.press("Cancelar", in: "session-agente-demo")
        try? desk.flip("agents-wake")
        try shot("3-on")
        try? desk.flip("agents-wake")
        let project = desk.home.appendingPathComponent("projetos/meu-app")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        desk.context.pickFolderOverride = { _ in project }
        try? desk.press("Escolher pasta…", in: "agents-wake-folders")
        try shot("4-folder")
    }
}
