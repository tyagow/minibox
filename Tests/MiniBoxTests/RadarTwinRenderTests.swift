import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// Draws the main-window Radar and the detached Radar side by side, with invented cards only:
/// `RADAR_TWIN_DIR=/tmp/w13r/compare/after ./scripts/test.sh --filter RadarTwinRender`.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["RADAR_TWIN_DIR"] != nil))
struct RadarTwinRenderTests {
    private static func bitmap(_ view: some View, _ size: NSSize) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        MiniBoxWindowDragInstaller.install(on: window)
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(70))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        window.close()
        return rep
    }

    /// Detached on the left, main window on the right, on one dark sheet with a label over each.
    private static func sideBySide(_ left: NSBitmapImageRep, _ right: NSBitmapImageRep, labels: (String, String), name: String) throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["RADAR_TWIN_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let gap: CGFloat = 32, top: CGFloat = 34
        let size = NSSize(width: left.size.width + right.size.width + gap * 3,
                          height: max(left.size.height, right.size.height) + top + gap)
        let canvas = NSImage(size: size)
        canvas.lockFocus()
        NSColor(srgbRed: 0.05, green: 0.06, blue: 0.08, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                                                         .foregroundColor: NSColor.white]
        let leftOrigin = NSPoint(x: gap, y: size.height - top - left.size.height)
        let rightOrigin = NSPoint(x: gap * 2 + left.size.width, y: size.height - top - right.size.height)
        left.draw(in: NSRect(origin: leftOrigin, size: left.size))
        right.draw(in: NSRect(origin: rightOrigin, size: right.size))
        (labels.0 as NSString).draw(at: NSPoint(x: gap, y: size.height - top + 9), withAttributes: attributes)
        (labels.1 as NSString).draw(at: NSPoint(x: rightOrigin.x, y: size.height - top + 9), withAttributes: attributes)
        canvas.unlockFocus()
        let data = try #require(canvas.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:]))
        try data.write(to: folder.appendingPathComponent(name + ".png"))
    }

    private nonisolated static func answer(_ verdict: String, _ sentence: String, facts: [(String, String)] = []) -> String {
        let list = facts.map { #"{"nome":"\#($0.0)","valor":"\#($0.1)"}"# }.joined(separator: ",")
        return #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"invented","falta":[],"fatos":[\#(list)],"trecho":""}"#
    }

    @Test func twins() async throws {
        let readings: [(String, String)] = [
            ("Renovar o domínio", Self.answer("precisa", "O domínio da loja de teste vence em 3 dias; renovar custa R$ 89.", facts: [("Prazo", "3 dias"), ("Custo", "R$ 89")])),
            ("Trocar a fonte", Self.answer("precisa", "O app de exemplo quer trocar a fonte dos títulos; nada quebra.")),
            ("Fila de e-mails", Self.answer("saber", "A fila de e-mails de teste caiu de 1.200 para 40 mensagens.", facts: [("Fila", "40")])),
            ("Backup", Self.answer("saber", "O backup inventado terminou em 4 minutos.")),
        ]
        let suite = "minibox.test.twin.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let reader = TickerReader { _, prompt in
            readings.first { prompt.contains($0.0) }?.1 ?? Self.answer("saber", "Atualização inventada para o teste.")
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        let floating = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                           place: .floating, defaults: defaults, reader: reader)
        let main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)

        func detached() -> some View {
            TickerSurfaceView(controller: floating).environment(\.miniboxShellNativeBlur, false)
        }
        func inMain() -> some View {
            TickerSurfaceView(controller: main, floatingRadar: floating)
                .environment(\.miniboxIsGlassShell, true)
                .background { MainGlassBackdrop() }
        }
        let pairs: [(String, NSSize, NSSize)] = [
            ("p", NSSize(width: 360, height: 660), NSSize(width: 820, height: 660)),
            ("m", NSSize(width: 480, height: 640), NSSize(width: 1100, height: 720)),
            ("g", NSSize(width: 720, height: 720), NSSize(width: 1400, height: 820)),
        ]
        func shoot(_ state: String) async throws {
            for (size, left, right) in pairs {
                let a = try await Self.bitmap(detached(), left)
                let b = try await Self.bitmap(inMain(), right)
                try Self.sideBySide(a, b, labels: ("Destacado \(Int(left.width))×\(Int(left.height))",
                                                   "Janela principal \(Int(right.width))×\(Int(right.height))"),
                                    name: "\(state)-\(size)")
            }
        }

        for host in [floating, main] { host.present(.list) }
        try await shoot("vazio-lista")
        for host in [floating, main] { host.present(.focus) }
        try await shoot("vazio-foco")

        let approve = TickerCardAction(id: "ok", label: "Renovar", style: .primary), later = TickerCardAction(id: "no", label: "Depois")
        store.post(text: "Backup noturno da loja de teste concluído", source: "Cron Demo")
        store.post(text: "Fila de e-mails de teste normalizada", fullContent: "A fila caiu de 1.200 para 40 mensagens.", source: "Mail Bot")
        store.post(text: "Trocar a fonte dos títulos do app de exemplo?", source: "Design Bot",
                   interaction: .init(actions: [.init(id: "y", label: "Trocar"), .init(id: "n", label: "Manter")]))
        store.post(text: "Renovar o domínio da loja de teste?", fullContent: "O domínio vence em 3 dias. Renovar custa R$ 89 por ano.",
                   source: "Infra Demo", priority: .urgent, interaction: .init(actions: [approve, later]))
        for item in store.activeItems { _ = await reader.waitForReading(item, seconds: 5) }

        for host in [floating, main] { host.present(.list) }
        try await shoot("lista")
        for host in [floating, main] { host.present(.focus) }
        try await shoot("foco")
    }
}
