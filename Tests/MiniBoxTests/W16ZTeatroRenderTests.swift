import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// The invented Radar of W16Z: a long weekly report of "Agente Exemplo" about "Projeto Horta", two short reports and
/// one question. Nothing here reads the screen, the real Radar board or the app's data.
@MainActor enum W16ZFixtures {
    nonisolated static let reportTitle = "Relatório semanal da horta"
    nonisolated static let rainTitle = "Rega da madrugada ligada na horta norte"
    nonisolated static let climateTitle = "Previsão de chuva forte amanhã à tarde"
    nonisolated static let questionTitle = "Comprar mais 4 sensores de umidade?"

    /// An invented report of about 2,000 words.
    static var longReport: String {
        var parts = ["# Relatório semanal do Projeto Horta",
                     "A rega automática da horta norte foi ligada e economizou 40 litros por dia na primeira semana de teste.",
                     "## O que mudou",
                     "- O sensor de umidade do canteiro 3 foi trocado por um modelo novo.",
                     "- A bomba agora liga só entre 5h e 7h da manhã.",
                     "## Risco",
                     "Se chover forte, o sensor novo ainda não foi testado com água parada."]
        for chapter in 1...18 {
            parts.append("## Capítulo \(chapter) do diário de campo")
            for day in 1...4 {
                parts.append("No dia \(day) do capítulo \(chapter) a equipe mediu a umidade de cada canteiro, anotou as plantas que murcharam, conferiu o filtro da bomba e comparou os números com a semana anterior para ver se a mudança de horário ajudou as mudas novas.")
            }
        }
        return parts.joined(separator: "\n\n")
    }

    static let origin = TickerReplyOrigin(["app": "t3code", "environment_id": "env-exemplo", "thread_id": "conversa-exemplo"])

    /// Posts the four invented items. The long report is the newest report, so it is the one the tests put on stage.
    static func post(_ store: TickerStore, now: Date = Date()) throws {
        var climate = try #require(store.post(text: climateTitle, fullContent: "A previsão inventada diz 40 mm entre 14h e 18h. Cobrir os canteiros 1 a 4.",
                                              source: "Agente Clima", messageType: "report"))
        climate.updatedAt = now.addingTimeInterval(-40 * 60)
        store.restore(climate)
        var rain = try #require(store.post(text: rainTitle, fullContent: "A bomba liga às 5h e desliga às 7h. Gasto de energia caiu 18%.",
                                           source: "Agente Rega · Projeto Horta", messageType: "report"))
        rain.origin = origin
        rain.updatedAt = now.addingTimeInterval(-25 * 60)
        store.restore(rain)
        var report = try #require(store.post(text: reportTitle, fullContent: longReport,
                                             source: "Agente Exemplo · Projeto Horta", messageType: "report"))
        report.origin = origin
        report.updatedAt = now.addingTimeInterval(-12 * 60)
        store.restore(report)
        var question = try #require(store.post(text: questionTitle, details: "O canteiro 3 ficou seco duas vezes nesta semana.",
                                               source: "Agente Compras · Projeto Horta",
                                               interaction: .init(actions: [.init(id: "y", label: "Comprar", style: .primary),
                                                                            .init(id: "n", label: "Esperar")])))
        question.updatedAt = now.addingTimeInterval(-5 * 60)
        store.restore(question)
    }

    /// The private reading of the invented items, in the reader's JSON.
    nonisolated static func reading(_ prompt: String) -> String? {
        let sentences = [(reportTitle, "A rega automática da horta norte economizou 40 litros por dia na primeira semana."),
                         (rainTitle, "A bomba da horta norte agora liga às 5h e gasta 18% menos energia."),
                         (climateTitle, "Deve chover 40 mm amanhã entre 14h e 18h nos canteiros 1 a 4."),
                         (questionTitle, "O agente quer comprar 4 sensores porque o canteiro 3 secou duas vezes.")]
        guard let sentence = sentences.first(where: { prompt.contains($0.0) })?.1 else { return nil }
        let verdict = prompt.contains(questionTitle) ? "precisa" : "saber"
        return #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"inventado","falta":[],"fatos":[],"trecho":""}"#
    }

    static func item(_ title: String, in store: TickerStore) throws -> TickerItem {
        try #require(store.items.first { $0.text == title })
    }
}

/// W16Z pictures of the Teatro lens: `W16Z_DIR=/private/tmp/w16z W16Z_STAGE=depois ./scripts/test.sh --filter W16ZTeatroRender`.
/// With pictures of the base build in `antes`, each pair is also drawn side by side ("ANTES | DEPOIS") in `compare`.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["W16Z_DIR"] != nil))
struct W16ZTeatroRenderTests {
    static var root: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["W16Z_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
    }
    static var stage: String { ProcessInfo.processInfo.environment["W16Z_STAGE"] ?? "depois" }
    static var folder: URL { root.appendingPathComponent(stage, isDirectory: true) }
    static let sizes = [NSSize(width: 1440, height: 900), NSSize(width: 1024, height: 700)]

    @Test func pictures() async throws {
        let rig = try await RadarW16RRig.make(posts: { try W16ZFixtures.post($0) }, answers: W16ZFixtures.reading)
        defer { rig.tearDown() }
        rig.main.theaterOwner = rig.floating
        var names: [String] = []
        let report = try W16ZFixtures.item(W16ZFixtures.reportTitle, in: rig.store)
        for text in [1.0, 1.44] {
            for size in Self.sizes {
                rig.setText(text)
                rig.main.present(.focus)
                rig.main.showTheaterLens(report)
                let name = "teatro-na-janela-" + RadarW16RRig.suffix(size, text)
                try await rig.shoot(size: size, to: Self.folder, name: name)
                rig.main.leaveTheaterLens()
                names.append(name)
            }
        }

        // The detached Teatro window (the floating Radar's), same stage without the main window around it.
        let detached = TickerTheaterNavigator(itemID: report.id)
        try await Self.shootDetached(rig, navigator: detached, size: NSSize(width: 1320, height: 860), name: "teatro-janela-separada")
        names.append("teatro-janela-separada")

        // Arquivar on stage: the next item arrives with "Próximo · N de M · de <agente>"; then the last one leaves.
        let size = NSSize(width: 1440, height: 900)
        rig.setText(1.0)
        rig.main.present(.focus)
        rig.main.showTheaterLens(report)
        let lens = try #require(rig.main.theaterLens)
        lens.navigator.handoffDuration = 60 // the label stays while the picture is drawn
        rig.floating.theaterArchive(report, navigator: lens.navigator)
        try await rig.shoot(size: size, to: Self.folder, name: "arquivar-proximo")
        names.append("arquivar-proximo")
        for _ in 0..<6 {
            guard let current = rig.store.items.first(where: { $0.id == lens.navigator.itemID }) else { break }
            rig.floating.theaterArchive(current, navigator: lens.navigator)
        }
        try await rig.shoot(size: size, to: Self.folder, name: "tudo-lido")
        names.append("tudo-lido")
        rig.main.leaveTheaterLens()
        try Self.compare(names)
    }

    static func shootDetached(_ rig: RadarW16RRig, navigator: TickerTheaterNavigator, size: NSSize, name: String) async throws {
        let root = TickerTheaterRoot(navigator: navigator, controller: rig.floating, onToggleNativeFullScreen: {}, onClose: {})
            .environment(\.miniboxScale, rig.config.displayScale.metrics)
            .environment(\.colorScheme, .dark)
            .environment(\.miniboxShellNativeBlur, false)
            .frame(width: size.width, height: size.height)
            .background(Color(red: 0.07, green: 0.09, blue: 0.14))
        let host = NSHostingView(rootView: AnyView(root))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        for _ in 0..<12 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(90))
        }
        let rep = try RadarW16RRig.bitmap(host, size: size)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
    }

    static func compare(_ names: [String]) throws {
        let antes = root.appendingPathComponent("antes", isDirectory: true)
        let depois = root.appendingPathComponent("depois", isDirectory: true)
        for name in names {
            guard let before = load(antes.appendingPathComponent(name + ".png")),
                  let after = load(depois.appendingPathComponent(name + ".png")),
                  let sheet = RadarW16WRenderTests.sideBySide([before, after], labels: ["ANTES", "DEPOIS"], width: 1200) else { continue }
            let url = root.appendingPathComponent("compare/" + name + ".png")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try #require(NSBitmapImageRep(cgImage: sheet).representation(using: .png, properties: [:])).write(to: url)
        }
    }

    private static func load(_ url: URL) -> CGImage? {
        NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
