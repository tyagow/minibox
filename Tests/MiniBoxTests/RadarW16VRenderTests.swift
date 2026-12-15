import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// Pictures for W16V: an invented agent sends 4 decisions as numbered prose, without a decision sheet. Lista with the
/// card open and Foco with it in front, 1440×900 and 1024×700, drawn at 2×:
/// `W16V_DIR=/private/tmp/w16v W16V_STAGE=depois ./scripts/test.sh --filter RadarW16VRender`.
/// Nothing here reads the screen, the real Radar board or the app's data.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["W16V_DIR"] != nil))
struct RadarW16VRenderTests {
    static var folder: URL {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["W16V_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
        return root.appendingPathComponent(ProcessInfo.processInfo.environment["W16V_STAGE"] ?? "depois", isDirectory: true)
    }

    /// Four invented decisions, written the way agents send them when they forget `decision_sheet`.
    nonisolated static let prose = """
    Preciso de 4 decisões sobre a horta inventada antes de seguir. Este cartão não aprova nada.

    1. **Trocar a mangueira inventada por gotejamento?** Recomendo sim: gasta 40% menos água de teste.
    2. **Plantar o canteiro B antes da chuva inventada?** Recomendo não: o solo de teste ainda está encharcado.
    3. **Comprar 12 mudas de alface inventada?** Recomendo sim, o fornecedor fictício entrega amanhã.
    4. **Mover a composteira para o fundo?** Depende do espaço; não tenho dados para recomendar.

    Confirma na página de decisões: https://horta.example.com/decisoes
    """

    @Test func pictures() async throws {
        let rig = try await RadarW16RRig.make()
        defer { rig.tearDown() }
        let card = try #require(rig.store.post(
            text: "Horta inventada: 4 decisões antes de seguir", fullContent: Self.prose, source: "Agente Horta de teste",
            interaction: .init(ownerPrincipalID: "local:horta-teste",
                               actions: [.init(id: "duvida", label: "Enviar dúvida")])
        ))
        _ = await rig.main.reader.waitForReading(card, seconds: 30)
        let shots: [NSSize] = [NSSize(width: 1440, height: 900), NSSize(width: 1024, height: 700)]
        for size in shots {
            rig.setText(1.0)
            rig.main.present(.list)
            rig.main.open(card)
            try await rig.shoot(size: size, to: Self.folder, name: "lista-" + RadarW16RRig.suffix(size, 1.0))
            try await Self.shootReadingEnd(rig, size: size, name: "lista-rolada-" + RadarW16RRig.suffix(size, 1.0))
            rig.main.present(.focus)
            rig.main.open(card)
            try await rig.shoot(size: size, to: Self.folder, name: "foco-" + RadarW16RRig.suffix(size, 1.0))
        }
    }

    /// The Lista with its reading pane (the right-hand scroll view) scrolled to the end, where the sheet's send button is.
    static func shootReadingEnd(_ rig: RadarW16RRig, size: NSSize, name: String) async throws {
        let (window, host) = try await rig.host(size: size)
        defer { window.contentView = nil; window.close() }
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView { found.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(host)
        let pane = found.filter {
            $0.convert($0.bounds, to: host).minX > size.width * 0.35
                && ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 1
        }.max { $0.frame.height < $1.frame.height }
        if let pane, let document = pane.documentView {
            let room = max(0, document.frame.height - pane.contentView.bounds.height)
            pane.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? room : 0))
            pane.reflectScrolledClipView(pane.contentView)
        }
        for _ in 0..<8 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(90))
        }
        let rep = try RadarW16RRig.bitmap(host, size: size)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
    }
}
