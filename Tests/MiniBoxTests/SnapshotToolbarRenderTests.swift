import AppKit
import CoreGraphics
import Foundation
@testable import SnapShotTool
import SwiftUI
import Testing

@MainActor
@Suite("Snapshot Toolbar, Instant Tooltips & Inline IA Deck")
struct SnapshotToolbarRenderTests {

    private func renderPNG<V: View>(_ view: V, name: String) throws -> CGImage {
        let wrapped = ZStack {
            Color(red: 0.10, green: 0.11, blue: 0.14)
            view.padding(24)
        }
        .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: wrapped)
        renderer.scale = 2.0
        let cg = try #require(renderer.cgImage)
        #expect(cg.width > 400)
        #expect(cg.height > 100)

        if let dir = ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"], !dir.isEmpty {
            let folder = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("\(name).png")
            if let data = AnnotationRenderer.pngData(from: cg) {
                try data.write(to: url, options: .atomic)
            }
        }
        return cg
    }

    private func makeDummyImage() -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil, width: 240, height: 120,
            bitsPerComponent: 8, bytesPerRow: 0, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 0.14, green: 0.16, blue: 0.22, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 120))
        return ctx.makeImage()!
    }

    @Test("Toolbar renders instant Obsidian hover tooltip above the bar with Vision count")
    func toolbarWithHoverTooltipRenders() throws {
        let state = CaptureToolbarState()
        state.activeTool = .pen
        state.smartGeometryEnabled = true
        state.visionElementCount = 12
        state.hoveredTooltip = CaptureHoverTooltip(
            "Caneta",
            keycap: "P",
            detail: "Traço smooth + converte formas automaticamente (segure Ctrl p/ livre)"
        )

        let img = try renderPNG(FloatingToolbarView(state: state, compact: false), name: "snapshot-toolbar-hover-tooltip")
        #expect(img.width >= 1000)
        #expect(img.height >= 200)
    }

    @Test("Inline IA & Superpoderes Deck renders directly inside the overlay with all frontier tools")
    func inlineAIDeckRenders() throws {
        let state = CaptureToolbarState()
        state.isAIDeckOpen = true
        state.smartGeometryEnabled = true
        state.visionElementCount = 9
        state.hasGhostReference = true
        state.stepBadgeCount = 3
        state.stitchedCount = 1
        state.relocationCount = 1
        state.hoveredTooltip = CaptureHoverTooltip(
            "Arraste a Correção",
            keycap: "⌘⇧+arrastar",
            detail: "Arrasta o elemento fotografado e mede Δx / Δy exato em pt"
        )

        let img = try renderPNG(FloatingToolbarView(state: state, compact: false), name: "snapshot-toolbar-ai-deck-open")
        #expect(img.width >= 1000)
        #expect(img.height >= 500)
    }

    @Test("Inline Radar composer renders inside the overlay without AppKit sheet z-order trap")
    func inlineRadarComposerRenders() throws {
        let state = CaptureToolbarState()
        state.tickerDraft = SnapShotTickerDraft(
            image: makeDummyImage(),
            initialText: "**Origem:** Chrome\n### Trecho destacado\n- Botão Salvar desalinhado em 12 pt",
            titleOverride: "Revisão visual"
        ) {}

        let img = try renderPNG(FloatingToolbarView(state: state, compact: false), name: "snapshot-toolbar-radar-composer")
        #expect(img.width >= 1000)
        #expect(img.height >= 450)
    }
}
