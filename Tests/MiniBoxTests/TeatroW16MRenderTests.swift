import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// W16M pictures of the Teatro: a decision card, a report whose private AI found decisions, a plain report, and the
/// stage after OK (on an item with a next one, and on the last item). Invented cards only; the private AI is a stub.
/// Runs only with `MINIBOX_W16M_DIR` set (and `MINIBOX_W16L_LABEL` = before | after for the cut card's staging).
/// The rig is W16L's, so before and after show the same invented content.
@MainActor @Suite(.serialized)
struct TeatroW16MRenderTests {
    typealias Rig = TeatroW16LRenderTests.Rig

    static let sizes: [(name: String, size: NSSize)] = [("1440x900", NSSize(width: 1440, height: 900)),
                                                         ("1024x700", NSSize(width: 1024, height: 700))]
    static let texts: [CGFloat] = [1.0, 1.44]

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINIBOX_W16M_DIR"] != nil))
    func pictures() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_W16M_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (sizeName, size) in Self.sizes {
            for text in Self.texts {
                let suffix = "\(sizeName)-t\(text == 1 ? "100" : "144")"
                let only = ProcessInfo.processInfo.environment["MINIBOX_W16M_SCENES"]
                for scene in Scene.allCases where only.map({ $0.contains(scene.rawValue) }) ?? true {
                    let rig = try await TeatroW16LRenderTests.rig()
                    defer { rig.cleanup() }
                    let stage = try await scene.stage(rig)
                    let png = try await TeatroW16LRenderTests.render(stage, size: size, text: text)
                    try png.write(to: folder.appendingPathComponent("\(scene.rawValue)-\(suffix).png"))
                }
            }
        }
    }

    @MainActor enum Scene: String, CaseIterable {
        case decision = "1-cartao-de-decisao"
        case reportDecisions = "2-relatorio-com-decisoes-da-ia"
        case plain = "3-relatorio-simples"
        case afterOK = "4-depois-do-ok"
        case afterOKLast = "5-depois-do-ok-ultimo-item"

        func stage(_ rig: Rig) async throws -> AnyView {
            let hud = rig.hud
            switch self {
            case .decision:
                return AnyView(TickerTheaterStageView(itemID: rig.decision.id, controller: hud, onToggleNativeFullScreen: {}, onClose: {}))
            case .reportDecisions:
                let navigator = TickerTheaterNavigator(itemID: rig.report.id)
                return AnyView(TickerTheaterStageView(itemID: rig.report.id, controller: hud, onToggleNativeFullScreen: {}, onClose: {},
                                                      navigator: navigator))
            case .plain:
                let navigator = TickerTheaterNavigator(itemID: rig.plain.id)
                return AnyView(TickerTheaterStageView(itemID: rig.plain.id, controller: hud, onToggleNativeFullScreen: {}, onClose: {},
                                                      navigator: navigator))
            case .afterOK, .afterOKLast:
                // OK on the plain report (an item with rows after it), or on the Radar's last row.
                let entries = hud.theaterMap(current: rig.plain.id)
                let target = self == .afterOK ? rig.plain.id : try #require(entries.last?.id)
                let item = try #require(hud.store.items.first { $0.id == target })
                let navigator = TickerTheaterNavigator(itemID: item.id)
                hud.theaterOK(item, navigator: navigator)
                return AnyView(TickerTheaterStageView(itemID: navigator.itemID, controller: hud, onToggleNativeFullScreen: {}, onClose: {},
                                                      navigator: navigator))
            }
        }
    }
}
