import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore

/// What the render pictures need from the adaptive veil: the luminance of an invented desktop, read with the same
/// sampler as a wallpaper, and the environment value that hands it to the glass.
enum W14VTone {
    static func luminance(_ desktop: CGImage, canvas: CGSize, window: CGRect) -> Double {
        guard let image = MiniBoxWallpaperTone.luminanceImage(desktop) else { return 1 }
        return MiniBoxWallpaperTone.luminance(of: image, placement: .stretch, screen: canvas, window: window)
    }
}

extension View {
    func w14vDesktopLuminance(_ value: Double) -> some View { environment(\.miniboxDesktopLuminance, value) }
}

private func f(_ value: Double, _ digits: Int = 2) -> String { String(format: "%.\(digits)f", value) }

/// The luminance → veil table, the contrast numbers and the before/after sheets:
/// `W14V_DIR=/tmp/w14v ./scripts/test.sh --filter AdaptiveGlassReport`.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["W14V_DIR"] != nil))
struct AdaptiveGlassReportTests {
    static var root: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["W14V_DIR"] ?? NSTemporaryDirectory(), isDirectory: true) }

    @Test func contrastTable() async throws {
        typealias Glass = MiniBoxAdaptiveGlass
        let names: [MiniBoxGlassSurface: String] = [.window: "Janela destacada (pane)", .mainReading: "Radar na janela principal",
                                                     .mainClear: "Chat e Replay (vidro claro)"]
        var out = "# W14V — véu adaptativo do Vidro\n\n"
        out += "Luminância = luminância relativa WCAG do papel de parede sob a janela (0 preto … 1 branco), percentil 90 de uma grade 12×8.\n"
        out += "Meta do modelo: \(f(Glass.targetRatio)):1 (4,5 × 1,06). Véu = opacidade do palco Theater; painel = 0 (vidro antes de bd36c5c) … 1 (painel opaco de hoje).\n\n"
        out += "## Vidro: luminância → véu\n\n"
        let luminances = [0, 0.02, 0.05, 0.1, 0.15, 0.25, 0.5, 0.75, 1]
        for surface in MiniBoxGlassSurface.allCases {
            out += "### \(names[surface]!)\n\n| Luminância | Véu | Painel | Opacidade das 3 faixas | Mesa visível | Pior tinta (modelo) | Hoje (bd36c5c) |\n|---|---|---|---|---|---|---|\n"
            for luminance in luminances {
                let glass = Glass.veil(desktopLuminance: luminance, level: 0, surface: surface)
                let today = MiniBoxGlassVeil(veil: 0, pane: surface == .mainClear ? 0 : 1)
                let desktop = Glass.gray(luminance: luminance)
                let opacities = glass.paneOpacities(surface)
                let clear = glass.clearLayerOpacity(surface) * MiniBoxTheme.GlassShell.tintOpacity
                let topCover = surface == .mainClear ? clear : max(opacities[0], 0)
                let share = (1 - glass.veil) * (1 - topCover)
                out += "| \(f(luminance)) | \(f(glass.veil, 3)) | \(f(glass.pane, 3)) | \(opacities.map { f($0) }.joined(separator: " / ")) | \(Int((share * 100).rounded()))% | \(f(Glass.worstRatio(glass, surface: surface, desktop: desktop))):1 | \(f(Glass.worstRatio(today, surface: surface, desktop: desktop))):1 |\n"
            }
            out += "\n"
        }
        out += "Fosco (0,6) e Sólido (1) do painel e do Radar: véu 0,6 / 1 e painel 1 em toda luminância (AdaptiveGlassVeilTests.frostedAndSolidDoNotMove).\n\n"

        out += "## Contraste em pixels renderizados (Vidro, mesa cinza da luminância dada)\n\n"
        out += "Cada vidro desenhado numa janela fora da tela sobre um cinza liso, lido em 9 pontos (topo, meio, base × esquerda, centro, direita). Pior razão de cada tinta.\n\n"
        for surface in MiniBoxGlassSurface.allCases {
            let inks = Glass.inks(surface)
            out += "### \(names[surface]!)\n\n| Luminância | " + inks.map(\.name).joined(separator: " | ") + " |\n|---|" + inks.map { _ in "---" }.joined(separator: "|") + "|\n"
            for luminance in [0, 0.25, 0.5, 0.75, 1.0] {
                let glass: AnyView = switch surface {
                case .window: AnyView(Color.clear.miniBoxWindowShell())
                case .mainReading: AnyView(MainGlassBackdrop(reading: true).environment(\.mainGlassNativeBlur, false))
                // Chat and Replay text sits on its own cards: the 85% column is the most see-through of them.
            case .mainClear: AnyView(ZStack { MainGlassBackdrop(); MiniBoxTheme.GlassShell.column }.environment(\.mainGlassNativeBlur, false))
                }
                let scene = ZStack { Glass.gray(luminance: luminance).color; glass }
                    .environment(\.miniboxDesktopLuminance, luminance)
                    .environment(\.miniboxAppearanceLevel, 0)
                let seen = try await RadarGlassBackgroundTests.pixels(scene, size: NSSize(width: 360, height: 360), at: RadarGlassTextContrastTests.samples)
                let ratios = inks.map { ink in seen.map { MiniBoxTheme.wcagContrastRatio(ink.color, .init(r: $0.r, g: $0.g, b: $0.b)) }.min()! }
                out += "| \(f(luminance)) | " + ratios.map { f($0) }.joined(separator: " | ") + " |\n"
            }
            out += "\n"
        }

        out += "## Desktops inventados das imagens\n\n| Imagem | Luminância medida |\n|---|---|\n"
        let after = Self.root.appendingPathComponent("after", isDirectory: true)
        for file in ((try? FileManager.default.contentsOfDirectory(atPath: after.path)) ?? []).sorted() where file.hasSuffix(".luminance.txt") {
            let value = (try? String(contentsOf: after.appendingPathComponent(file), encoding: .utf8)) ?? "?"
            out += "| \(file.replacingOccurrences(of: ".luminance.txt", with: "")) | \(Double(value).map { f($0, 3) } ?? value) |\n"
        }
        try out.write(to: Self.root.appendingPathComponent("contrast.md"), atomically: true, encoding: .utf8)
    }

    /// Before and after side by side, one sheet per picture.
    @Test func compare() async throws {
        let before = Self.root.appendingPathComponent("before", isDirectory: true)
        let after = Self.root.appendingPathComponent("after", isDirectory: true)
        let out = Self.root.appendingPathComponent("compare", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for file in ((try? FileManager.default.contentsOfDirectory(atPath: after.path)) ?? []).sorted() where file.hasSuffix(".png") {
            guard let left = NSImage(contentsOf: before.appendingPathComponent(file)),
                  let right = NSImage(contentsOf: after.appendingPathComponent(file)) else { continue }
            let half = NSSize(width: left.size.width / 2, height: left.size.height / 2)
            let name = file.replacingOccurrences(of: ".png", with: "")
            let sheet = HStack(alignment: .top, spacing: 16) {
                ForEach([("Antes (f072e5b)", left), ("Depois (véu adaptativo)", right)], id: \.0) { label, image in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(label) · \(name) · Vidro").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        Image(nsImage: image).resizable().frame(width: half.width, height: half.height)
                    }
                }
            }
            .padding(16).background(MiniBoxTheme.Obsidian.void)
            try await ChatSearchPreviewTests.write(sheet, NSSize(width: half.width * 2 + 48, height: half.height + 62),
                                                   to: out.appendingPathComponent(file))
        }
    }
}
