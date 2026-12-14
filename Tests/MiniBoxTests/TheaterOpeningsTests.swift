import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// Tiago: "as aberturas no modo teatro live estao ainda precarias abre pequenas e sobrepostas tem um grande gap la".
/// Every way something opens while the Theater is on screen, drawn frame by frame with invented items, at the window
/// size the Theater picks on a 1280 × 800, a 1440 × 900 and a 1728 × 1117 screen.
/// Frames: `MINIBOX_OPENINGS_DIR=/tmp/x ./scripts/test.sh --filter TheaterOpenings`.
@MainActor @Suite(.serialized)
struct TheaterOpeningsTests {
    /// The window the Theater opens on each screen, after the menu bar.
    static let screens: [(name: String, size: NSSize)] = [(1280, 800), (1440, 900), (1728, 1117)].map { w, h in
        let visible = NSRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h) - 25)
        return ("\(w)x\(h)", TickerTheaterWindowController.openingSize(in: visible))
    }

    static let secondTitle = "Deploy da API: 3 de 4 regiões no ar"
    static let secondBody = """
    # Deploy da API: 3 de 4 regiões no ar

    ## Resumo
    O deploy 2.1.215 subiu em 3 de 4 regiões. A região sa-east-1 parou no health check.

    ## O que mudou
    - us-east-1, eu-west-1 e ap-south-1 respondem em 180 ms.
    - sa-east-1 devolve erro 502 em 12% das chamadas.

    ## Decisão
    1. Dizer se posso voltar sa-east-1 para a versão 2.1.214.
    """

    /// A stage hosted in a real window, so scroll views and geometry behave as on screen.
    @MainActor final class Stage {
        let window: NSWindow
        let host: NSHostingView<AnyView>

        init(_ view: AnyView, size: NSSize) {
            _ = NSApplication.shared
            host = NSHostingView(rootView: view)
            host.sizingOptions = []
            window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = NSRect(origin: .zero, size: size)
        }

        func settle(_ ms: Int) async throws {
            let step = 40
            for _ in 0..<max(1, ms / step) {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(step))
            }
        }

        func png() throws -> Data {
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            return try #require(rep.representation(using: .png, properties: [:]))
        }

        func close() {
            window.contentView = nil
            window.close()
        }
    }

    /// The frames of the Theater's named parts, as the window last laid them out.
    @MainActor final class Probe {
        var frames: [String: CGRect] = [:]
    }

    static func stage(_ hud: TickerHUDController, _ id: UUID, depth: TheaterReadingDepth = .gist, probe: Probe? = nil) -> AnyView {
        AnyView(TickerTheaterStageView(itemID: id, controller: hud, onToggleNativeFullScreen: {}, onClose: {}, startDepth: depth)
            .id(id)
            .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1))
            .environment(\.colorScheme, .dark)
            .environment(\.miniboxShellNativeBlur, false)
            .onPreferenceChange(TheaterLayerFrames.self) { frames in
                MainActor.assumeIsolated { probe?.frames = frames }
            })
    }

    /// Frames right after an event and as it settles.
    static let times = [0, 120, 300, 700, 1_400]

    static func frames(_ stage: Stage, _ event: () throws -> Void) async throws -> [Data] {
        try event()
        var shots: [Data] = []
        var elapsed = 0
        for t in times {
            if t > elapsed { try await stage.settle(t - elapsed); elapsed = t } else { stage.host.layoutSubtreeIfNeeded() }
            shots.append(try stage.png())
        }
        return shots
    }

    /// One row per event: its frames left to right at half size, with the event's name and each frame's time.
    static func strip(_ rows: [(name: String, frames: [Data])], size: NSSize) throws -> Data {
        let scale: CGFloat = 0.5, gap: CGFloat = 12, label: CGFloat = 34
        let cell = NSSize(width: size.width * scale, height: size.height * scale)
        let columns = rows.map(\.frames.count).max() ?? 1
        let canvas = NSSize(width: CGFloat(columns) * (cell.width + gap) + gap,
                            height: CGFloat(rows.count) * (cell.height + label + gap) + gap)
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width), pixelsHigh: Int(canvas.height),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.08, alpha: 1).setFill()
        NSRect(origin: .zero, size: canvas).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white]
        for (r, row) in rows.enumerated() {
            let top = canvas.height - gap - CGFloat(r) * (cell.height + label + gap)
            for (c, data) in row.frames.enumerated() {
                let x = gap + CGFloat(c) * (cell.width + gap)
                let time = c < times.count ? " · \(times[c]) ms" : ""
                (row.name + time as NSString).draw(at: NSPoint(x: x, y: top - 22), withAttributes: attributes)
                NSImage(data: data)?.draw(in: NSRect(x: x, y: top - label - cell.height, width: cell.width, height: cell.height))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINIBOX_OPENINGS_DIR"] != nil))
    func openingFrames() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_OPENINGS_DIR"]))
        let tag = ProcessInfo.processInfo.environment["MINIBOX_OPENINGS_TAG"] ?? "before"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for screen in Self.screens {
            var rows: [(name: String, frames: [Data])] = []
            let rig = try await TheaterDirectorRenderTests().rig(ai: true)
            defer { rig.cleanup() }
            let hud = rig.hud
            let stage = Stage(Self.stage(hud, rig.item.id), size: screen.size)
            defer { stage.close() }

            rows.append(("1 Abre a janela", try await Self.frames(stage) {}))
            let id = try #require(rig.item.interaction?.interactionID)
            let answeredAt = Date()
            rows.append(("2 Resposta enviada", try await Self.frames(stage) {
                _ = hud.store.updateInteraction(interactionID: id) { state in
                    state.status = .responded
                    state.response = TickerUserResponse(actionID: "reply", actionLabel: "Responder",
                                                        inputText: "1. Aprovar o atraso de 350 ms? Aprovar", respondedAt: answeredAt)
                    state.threadMessages = [.init(role: .human, author: "Tiago", text: "1. Aprovar o atraso de 350 ms? Aprovar",
                                                  timestamp: answeredAt)]
                }
            }))
            rows.append(("3 Chega a resposta do agente", try await Self.frames(stage) {
                _ = hud.store.updateInteraction(interactionID: id) { state in
                    state.agentReceipt = TickerAgentReceipt(phase: .received, declaredByAgent: true, updatedAt: answeredAt.addingTimeInterval(30))
                    state.threadMessages.append(.init(role: .agent, author: "Opus driver",
                                                      text: "Recebido. Sigo com 350 ms e testo no monitor vertical antes do build.",
                                                      timestamp: answeredAt.addingTimeInterval(60)))
                }
            }))
            let next = try #require(hud.store.postWithOutcome(
                text: Self.secondTitle, fullContent: Self.secondBody, source: "Codex deploy",
                interaction: TickerInteractionState(ownerPrincipalID: "agent-codex", actions: [.init(id: "reply", label: "Responder")]))?.item)
            rows.append(("4 Chega um item novo", try await Self.frames(stage) {
                stage.host.rootView = Self.stage(hud, next.id)
            }))
            rows.append(("5 Tudo", try await Self.frames(stage) {
                stage.host.rootView = Self.stage(hud, rig.item.id, depth: .all)
            }))
            rows.append(("6 2 min", try await Self.frames(stage) {
                stage.host.rootView = Self.stage(hud, next.id, depth: .deep)
            }))
            try Self.strip(rows, size: screen.size).write(to: folder.appendingPathComponent("\(tag)-\(screen.name).png"))
            for (n, row) in rows.enumerated() {
                try row.frames.last?.write(to: folder.appendingPathComponent("\(tag)-\(screen.name)-\(n + 1)-settled.png"))
            }
        }
    }

    /// The parts that sit side by side on screen. A part inside another (the conversation in the left column,
    /// the footer in the stage) is checked against its parent's neighbours only.
    static let layers = [TheaterLayer.topBar, TheaterLayer.column, TheaterLayer.stage, TheaterLayer.dock,
                         TheaterLayer.band, TheaterLayer.composer, TheaterLayer.sideConversation]

    /// What the eye checks after each opening settles: nothing on top of anything, nothing outside the window,
    /// and no empty card: the stage's last part and the column's last part end at their card's bottom edge.
    static func problems(_ frames: [String: CGRect], window: NSSize, event: String) -> [String] {
        var out: [String] = []
        let bounds = CGRect(origin: .zero, size: window).insetBy(dx: -1, dy: -1)
        let present = layers.compactMap { name in frames[name].map { (name, $0) } }
        for (name, frame) in present where !bounds.contains(frame) {
            out.append("\(event): \(name) \(frame) leaves the window \(window)")
        }
        for (i, a) in present.enumerated() {
            for b in present.dropFirst(i + 1) {
                let overlap = a.1.intersection(b.1)
                if !overlap.isNull, overlap.width > 1, overlap.height > 1 {
                    out.append("\(event): \(a.0) and \(b.0) overlap by \(Int(overlap.width)) × \(Int(overlap.height)) pt")
                }
            }
        }
        if let conversation = frames[TheaterLayer.conversation], let stage = frames[TheaterLayer.stage],
           frames[TheaterLayer.column].map({ !$0.contains(conversation) }) ?? true {
            let overlap = conversation.intersection(stage)
            if !overlap.isNull, overlap.width > 1, overlap.height > 1 { out.append("\(event): conversation covers the stage") }
        }
        // The stage card is filled: when its content is shorter than the card, the last part sits at the bottom edge.
        if let stage = frames[TheaterLayer.stage], let footer = frames[TheaterLayer.stageFooter], footer.maxY <= stage.maxY + 1 {
            let gap = stage.maxY - footer.maxY
            if gap > 40 { out.append("\(event): \(Int(gap)) pt of empty stage under the last part") }
        }
        // The left column is filled down to the stage's bottom edge.
        if let column = frames[TheaterLayer.column], column.width > column.height / 3, let stage = frames[TheaterLayer.stage] {
            let last = frames[TheaterLayer.conversation].flatMap { column.contains($0) ? $0 : nil } ?? frames[TheaterLayer.railRows]
            if let last, stage.maxY - last.maxY > 40 {
                out.append("\(event): \(Int(stage.maxY - last.maxY)) pt of empty column under the last part")
            }
        }
        if let composer = frames[TheaterLayer.composer], window.height - composer.maxY > 24 {
            out.append("\(event): \(Int(window.height - composer.maxY)) pt of empty window under the reply box")
        }
        return out
    }

    /// Fails on the build Tiago has: the conversation took 361 pt from the stage when a reply arrived, the left column
    /// ran past the window, the stage card kept about 300 pt of empty space and the dock stacked one decision per row.
    @Test func openingsFillTheStageWithoutOverlap() async throws {
        var found: [String] = []
        for screen in Self.screens {
            let rig = try await TheaterDirectorRenderTests().rig(ai: true)
            defer { rig.cleanup() }
            let hud = rig.hud
            let probe = Probe()
            let stage = Stage(Self.stage(hud, rig.item.id, probe: probe), size: screen.size)
            defer { stage.close() }
            func settled(_ name: String, _ event: () -> Void) async throws -> [String: CGRect] {
                event()
                try await stage.settle(1_000)
                found += Self.problems(probe.frames, window: screen.size, event: "\(screen.name) \(name)")
                return probe.frames
            }

            let opened = try await settled("abre") {}
            let id = try #require(rig.item.interaction?.interactionID)
            let answeredAt = Date()
            _ = try await settled("resposta enviada") {
                _ = hud.store.updateInteraction(interactionID: id) { state in
                    state.status = .responded
                    state.response = TickerUserResponse(actionID: "reply", actionLabel: "Responder",
                                                        inputText: "1. Aprovar o atraso de 350 ms? Aprovar", respondedAt: answeredAt)
                    state.threadMessages = [.init(role: .human, author: "Tiago", text: "1. Aprovar o atraso de 350 ms? Aprovar",
                                                  timestamp: answeredAt)]
                }
            }
            let replied = try await settled("resposta do agente") {
                _ = hud.store.updateInteraction(interactionID: id) { state in
                    state.agentReceipt = TickerAgentReceipt(phase: .received, declaredByAgent: true, updatedAt: answeredAt.addingTimeInterval(30))
                    state.threadMessages.append(.init(role: .agent, author: "Opus driver",
                                                      text: "Recebido. Sigo com 350 ms e testo no monitor vertical antes do build.",
                                                      timestamp: answeredAt.addingTimeInterval(60)))
                }
            }
            // A reply never takes width from the stage, and the stage keeps most of the window's height.
            if let before = opened[TheaterLayer.stage], let after = replied[TheaterLayer.stage] {
                if abs(before.width - after.width) > 1 {
                    found.append("\(screen.name): the stage went from \(Int(before.width)) to \(Int(after.width)) pt wide when the reply arrived")
                }
                if after.height < screen.size.height * 0.5 {
                    found.append("\(screen.name): after the reply the stage is \(Int(after.height)) pt tall in a \(Int(screen.size.height)) pt window")
                }
            } else {
                found.append("\(screen.name): the stage reported no frame")
            }
            if let dock = opened[TheaterLayer.dock], dock.height > 120 {
                found.append("\(screen.name): the decision dock is \(Int(dock.height)) pt tall")
            }
            let next = try #require(hud.store.postWithOutcome(
                text: Self.secondTitle, fullContent: Self.secondBody, source: "Codex deploy",
                interaction: TickerInteractionState(ownerPrincipalID: "agent-codex", actions: [.init(id: "reply", label: "Responder")]))?.item)
            _ = try await settled("item novo") { stage.host.rootView = Self.stage(hud, next.id, probe: probe) }
            let all = try await settled("Tudo") { stage.host.rootView = Self.stage(hud, rig.item.id, depth: .all, probe: probe) }
            if let side = all[TheaterLayer.sideConversation], screen.size.width - side.width - 1 < TheaterOpeningLayout.canvasMinWidth {
                found.append("\(screen.name) Tudo: the conversation leaves the canvas \(Int(screen.size.width - side.width)) pt")
            }
            _ = try await settled("2 min") { stage.host.rootView = Self.stage(hud, next.id, depth: .deep, probe: probe) }
        }
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
    }

    /// The agent's reply changes the card's key, but not the report: the private AI's staging stays and is not run again.
    @Test func aReplyKeepsTheStaging() {
        var item = TickerItem(text: "Dica com atraso de 350 ms", fullContent: "Relatório inventado.", source: "Opus driver")
        item.interaction = TickerInteractionState(ownerPrincipalID: "agent-opus", actions: [.init(id: "reply", label: "Responder")])
        let key = TickerReader.key(item)
        let report = TickerReader.reportKey(item)
        item.interaction?.threadMessages.append(.init(role: .agent, author: "Opus driver", text: "Recebido.", timestamp: Date()))
        #expect(TickerReader.key(item) != key)
        #expect(TickerReader.reportKey(item) == report)
    }

    @Test func theSideConversationKeepsTheCanvasWide() {
        #expect(!TheaterOpeningLayout.sideConversationFits(width: 1_152))
        #expect(TheaterOpeningLayout.sideConversationFits(width: 1_296))
        #expect(TheaterOpeningLayout.showsSideConversation(isVisible: true, asked: true, width: 1_152))
        #expect(!TheaterOpeningLayout.showsSideConversation(isVisible: false, asked: true, width: 1_600))
    }
}
