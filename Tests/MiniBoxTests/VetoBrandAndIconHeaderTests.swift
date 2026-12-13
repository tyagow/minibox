import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore

@MainActor
struct VetoBrandAndIconHeaderTests {
    @Test func displayNames() throws {
        let commands = AppCommands()
        let app = try #require(NSMenu.main(commands: commands).items.first?.submenu)
        #expect(app.title == "Veto")
        #expect(app.items.last?.title == "Sair do Veto")

        let registry = MiniAppRegistry(registerSystemHotkeys: false)
        let entries = MenuEntry.all(registry: registry, commands: commands, update: .idle, version: "v5.2.0", captures: [])
        let titles = entries.map { ActionMenuItem($0).title }
        #expect(titles.contains("Abrir o Veto"))
        #expect(titles.last == "Sair do Veto")

        let data = Data(#"{"tag_name":"v5.2.0","name":"MiniBox v5.2.0","html_url":"https://example.org"}"#.utf8)
        let release = try #require(try GitHubReleaseParser.parseRelease(data: data))
        #expect(release.title == "Veto v5.2.0")
    }

    @Test func headerIconsKeepSquareTargets() throws {
        let tools = HStack(spacing: 4) {
            MiniBoxBarButton(icon: "archivebox", "Arquivar card", keycap: "E") {}
            MiniBoxBarButton(icon: "rectangle.expand.vertical", "Abrir no Teatro", keycap: "⌘⇧T") {}
            MiniBoxBarButton(icon: "arrow.up.left.and.arrow.down.right", "Maximizar janela do Veto") {}
            MiniBoxBarButton(icon: "pip.fill", "Esconder a janela flutuante", isOn: true) {}
        }
        for scale in [1.0, 1.25, 1.44] {
            let metrics = MiniBoxScaleMetrics(text: scale, density: scale == 1.44 ? .xl : .balanced)
            let renderer = ImageRenderer(content: tools.fixedSize().environment(\.miniboxScale, metrics))
            let image = try #require(renderer.cgImage)
            let side = scale == 1.44 ? 32 : 28
            #expect(image.height == side)
            #expect(image.width == 4 * side + 3 * 4)
        }
    }
}
