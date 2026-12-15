import AppKit
import CoreGraphics
import Foundation
@testable import MiniBoxCore
@testable import PrismTool
import SwiftUI
import Testing

/// Pictures of the Estúdio inspector (Seleção, IA, Ajustes, Camadas) at 1.0× and 1.44×, with one tooltip on a left-rail
/// and one on a right-rail tool. Runs only with `W16H_DIR` set; never in the normal suite. Invented content only: a
/// drawn landscape with a cyclist, a temporary library, no user data.
@Suite("Image Studio · Inspector pictures")
@MainActor
struct ImageStudioInspectorRenderTests {
    @Test("Renders the inspector tabs and two tooltips when W16H_DIR is set")
    func renderInspectorTabs() async throws {
        guard let dir = ProcessInfo.processInfo.environment["W16H_DIR"], !dir.isEmpty else { return }
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let size = CGSize(width: 1440, height: 900)
        let tabs: [(ImageStudioInspectorTab, String)] = [(.selection, "selecao"), (.ai, "ia"), (.adjust, "ajustes"), (.layers, "camadas")]
        for text in [1.0, 1.44] {
            let scaleName = text == 1 ? "1.0x" : "1.44x"
            for (tab, name) in tabs {
                let context = InspectorRenderContext()
                defer { context.tearDown() }
                let state = try await context.studio(tab: tab)
                let view = ChatImageStudioView(state: state, session: nil, drawer: AnyView(Color.clear))
                    .frame(width: size.width, height: size.height)
                    .environment(\.colorScheme, .dark)
                    .environment(\.miniboxScale, MiniBoxScaleMetrics(text: text))
                let rep = try await Self.render(view, size: size)
                try rep.representation(using: .png, properties: [:])?
                    .write(to: folder.appendingPathComponent("estudio-\(name)-\(scaleName).png"))
            }
            // Tooltips: the pill the app shows on hover, placed by the app's own placement rule, on the magic tool
            // (left rail, tip on its trailing side) and on Girar 90° (right rail, tip on its leading side).
            let context = InspectorRenderContext()
            defer { context.tearDown() }
            let state = try await context.studio(tab: .selection)
            let metrics = MiniBoxScaleMetrics(text: text)
            let column = ImageStudioSidebarMetrics.clamp(state.sidebarWidth, available: size.width) + ImageStudioSidebarMetrics.inset
            let layout = ImageStudioCanvasLayout.make(canvas: CGSize(width: size.width - column, height: size.height), imageAspect: 1.6,
                                                      showsRail: true, showsStrip: true, showsTools: true, inspector: 300)
            let tools = try #require(layout.tools), rail = try #require(layout.rail)
            // Each rail button is 34 pt with 6 pt between, under 8 pt of padding; the magic tool is the second.
            let magic = CGRect(x: column + tools.minX + 8, y: tools.minY + 8 + 40, width: 34, height: 34)
            let rotate = CGRect(x: column + rail.minX + 8, y: rail.minY + 8 + 40, width: 34, height: 34)
            let tips: [(String, CGRect, Edge)] = [("\(ImageStudioTool.magic.title) · \(ImageStudioTool.magic.hint) · M", magic, .trailing),
                                                  ("Girar 90° · ⌘R", rotate, .leading)]
            let view = ZStack(alignment: .topLeading) {
                ChatImageStudioView(state: state, session: nil, drawer: AnyView(Color.clear))
                ForEach(Array(tips.enumerated()), id: \.offset) { _, tip in
                    let pill = MiniBoxTooltipPill(text: tip.0, maxWidth: 360 * metrics.text)
                    let host = NSHostingView(rootView: pill.environment(\.miniboxScale, metrics))
                    let pillSize = host.fittingSize
                    // The placement works in AppKit screen coordinates (y up): flip the frame into them and back.
                    let screen = CGRect(origin: .zero, size: size)
                    let anchor = CGRect(x: tip.1.minX, y: size.height - tip.1.maxY, width: tip.1.width, height: tip.1.height)
                    let origin = MiniBoxTooltipPlacement.origin(anchor: anchor, size: pillSize, visible: screen, side: tip.2)
                    pill.fixedSize().offset(x: origin.x, y: size.height - origin.y - pillSize.height)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .environment(\.colorScheme, .dark)
            .environment(\.miniboxScale, metrics)
            let rep = try await Self.render(view, size: size)
            try rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("estudio-tooltips-\(scaleName).png"))
        }
    }

    private static func render(_ view: some View, size: CGSize) async throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<8 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        window.close()
        return rep
    }
}

private final class OfflineTransport: MiniBoxImageHTTPTransport, @unchecked Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.notConnectedToInternet) }
}

@MainActor
private struct InspectorRenderContext {
    let suiteName = "minibox.test.w16h.\(UUID().uuidString)"
    let defaults: UserDefaults
    let store: MiniBoxImageProviderStore
    let library: ImageStudioLibrary

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
        store = MiniBoxImageProviderStore(defaults: defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(), environmentProvider: { [:] })
        library = ImageStudioLibrary(root: TestScratchFolder.make("w16h-estudio")) { url in
            try FileManager.default.removeItem(at: url)
            return nil
        }
    }

    func tearDown() { defaults.removePersistentDomain(forName: suiteName) }

    /// A picture with two versions, the inspector open on `tab`, and on Seleção a magic selection of the sky.
    func studio(tab: ImageStudioInspectorTab) async throws -> ChatImageStudioState {
        let engine = MiniBoxImageGenerationEngine(store: store, transport: OfflineTransport(), pollTimeout: .seconds(5), sleep: { _ in })
        let state = ChatImageStudioState(store: store, engine: engine, defaults: defaults, library: library)
        state.load(imageData: CyclistScene.png(warm: false), sourceLabel: "Paisagem")
        let original = try #require(state.original)
        let model = try #require(MiniBoxImageModel.model(id: "gemini-3-pro-image-preview"))
        let warm = state.appendVersion(imageData: CyclistScene.png(warm: true), prompt: "Pôr do sol", model: model, parentID: original.id)
        state.select(warm.id)
        state.pro.isInspectorOpen = true
        state.pro.inspectorTab = tab
        if tab == .selection {
            state.selectTool(.magic)
            await state.magicSelect(at: CGPoint(x: 0.5, y: 0.12), combine: .replace)?.value
            state.pro.inspectorTab = .selection
        }
        return state
    }
}

/// An invented landscape: sky, sun, two hills, a road and a cyclist drawn with circles and lines.
private enum CyclistScene {
    static func png(warm: Bool) -> Data {
        let w = 1600, h = 1000
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let top = warm ? NSColor(red: 0.98, green: 0.62, blue: 0.38, alpha: 1) : NSColor(red: 0.42, green: 0.66, blue: 0.92, alpha: 1)
        let low = warm ? NSColor(red: 1.0, green: 0.86, blue: 0.62, alpha: 1) : NSColor(red: 0.80, green: 0.90, blue: 0.98, alpha: 1)
        let sky = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [low.cgColor, top.cgColor] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: CGFloat(h) * 0.4), end: CGPoint(x: 0, y: CGFloat(h)), options: [.drawsBeforeStartLocation])
        ctx.setFillColor(NSColor(red: 1, green: 0.95, blue: 0.7, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: 1150, y: 640, width: 150, height: 150))
        for (index, color) in [NSColor(red: 0.30, green: 0.52, blue: 0.36, alpha: 1), NSColor(red: 0.20, green: 0.40, blue: 0.26, alpha: 1)].enumerated() {
            let path = CGMutablePath()
            let base = CGFloat(index == 0 ? 470 : 360)
            path.move(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: 0, y: base))
            for step in 0...40 {
                let x = CGFloat(step) / 40 * CGFloat(w)
                path.addLine(to: CGPoint(x: x, y: base + sin(CGFloat(step) / 40 * .pi * (index == 0 ? 2.2 : 1.4) + CGFloat(index)) * 90))
            }
            path.addLine(to: CGPoint(x: w, y: 0))
            ctx.addPath(path)
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()
        }
        ctx.setFillColor(NSColor(white: 0.28, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 140, width: w, height: 70))
        // The cyclist: two wheels, a frame, a rider.
        ctx.setStrokeColor(NSColor(white: 0.08, alpha: 1).cgColor)
        ctx.setLineWidth(10)
        ctx.strokeEllipse(in: CGRect(x: 620, y: 200, width: 150, height: 150))
        ctx.strokeEllipse(in: CGRect(x: 860, y: 200, width: 150, height: 150))
        ctx.setLineWidth(9)
        ctx.addLines(between: [CGPoint(x: 695, y: 275), CGPoint(x: 790, y: 360), CGPoint(x: 935, y: 275), CGPoint(x: 820, y: 275),
                               CGPoint(x: 790, y: 360), CGPoint(x: 900, y: 380), CGPoint(x: 935, y: 275)])
        ctx.strokePath()
        ctx.setFillColor(NSColor(red: 0.85, green: 0.25, blue: 0.2, alpha: 1).cgColor)
        ctx.addLines(between: [CGPoint(x: 790, y: 380), CGPoint(x: 860, y: 520), CGPoint(x: 900, y: 500), CGPoint(x: 830, y: 370)])
        ctx.fillPath()
        ctx.setFillColor(NSColor(white: 0.1, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: 870, y: 520, width: 56, height: 56))
        return ChatImageStudioState.pngData(from: ctx.makeImage()!)!
    }
}
