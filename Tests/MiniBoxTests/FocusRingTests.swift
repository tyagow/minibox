import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MiniBoxCore

/// The keyboard focus ring of the drawn controls (`MiniBoxScaledControls.swift`): WCAG 2.4.11 / 1.4.11 contrast, and every
/// control draws it when it has focus and only then.
@MainActor
struct FocusRingTests {
    @Test("The focus ring keeps 3:1 against every surface a control sits on")
    func ringContrast() {
        let ring = MiniBoxTheme.Focus.ringSRGB
        for (name, color) in MiniBoxTheme.Focus.backgrounds {
            let ratio = MiniBoxTheme.wcagContrastRatio(ring, color)
            #expect(ratio >= 3, "focus ring on \(name) is \(ratio):1")
        }
        // The lightest glass, the Radar pane top #2A3A6A, is the hardest case.
        let paneTop = MiniBoxTheme.VetoGlass.paneStops[0].color
        #expect(MiniBoxTheme.wcagContrastRatio(ring, paneTop) >= 6)
        // The dark halo separates the ring from a white desktop seen through clear glass.
        #expect(MiniBoxTheme.wcagContrastRatio(ring, MiniBoxTheme.Focus.haloSRGB) >= 3)
        #expect(MiniBoxTheme.wcagContrastRatio(MiniBoxTheme.Focus.haloSRGB, .init(r: 1, g: 1, b: 1)) >= 3)
        #expect(MiniBoxTheme.Focus.backgrounds.count >= 15, "the glass list lost surfaces")
    }

    @Test("The ring grows with the text size")
    func ringScales() {
        let base = MiniBoxFocusRingModifier.outset(nil, text: 1)
        #expect(base == MiniBoxTheme.Focus.gap + MiniBoxTheme.Focus.width)
        #expect(abs(MiniBoxFocusRingModifier.outset(nil, text: 1.44) - base * 1.44) < 0.001)
        #expect(MiniBoxFocusRingModifier.outset(0, text: 1.44) == 0)
    }

    final class Model: ObservableObject {
        @Published var text = ""
        @Published var on = false
        @Published var menu = "Equilibrado"
        @Published var segment = "Normal"
    }

    static let names = ["secundário", "principal", "destrutivo", "campo", "chave", "chave com nome", "menu", "segmentos"]

    @ViewBuilder static func control(_ index: Int, _ model: Model) -> some View {
        switch index {
        case 0: Button("Cancelar") {}.buttonStyle(.miniBoxSecondary).keyboardShortcut(.cancelAction)
        case 1: Button("Publicar") {}.buttonStyle(.miniBoxPrimary).keyboardShortcut(.defaultAction)
        case 2: Button("Apagar") {}.buttonStyle(.miniBoxDestructive)
        case 3: TextField("Aviso", text: Binding(get: { model.text }, set: { model.text = $0 })).textFieldStyle(.miniBoxField).frame(width: 200)
        case 4: Toggle("Ouvir", isOn: Binding(get: { model.on }, set: { model.on = $0 })).toggleStyle(.miniBoxSwitch)
        case 5: Toggle("Mostrar a origem", isOn: Binding(get: { model.on }, set: { model.on = $0 })).toggleStyle(.miniBoxLabeledSwitch)
        case 6: MiniBoxMenuPicker("Densidade", selection: Binding(get: { model.menu }, set: { model.menu = $0 }),
                                  options: ["Compacto", "Equilibrado"]) { $0 }
        default: MiniBoxSegmentedPicker("Prioridade", selection: Binding(get: { model.segment }, set: { model.segment = $0 }),
                                        options: ["Baixa", "Normal", "Alta"]) { $0 }
        }
    }

    /// Pixels in the picture close to the ring color.
    static func ringPixels(_ view: some View) throws -> Int {
        _ = NSApplication.shared
        let size = NSSize(width: 320, height: 90)
        let host = NSHostingView(rootView: AnyView(view.padding(16).frame(width: size.width, height: size.height)
            .background(MiniBoxTheme.VetoGlass.pane).environment(\.colorScheme, .dark)))
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let ring = MiniBoxTheme.Focus.ringSRGB
        var count = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if abs(c.redComponent - ring.r) < 0.12, abs(c.greenComponent - ring.g) < 0.12, c.blueComponent > 0.85 { count += 1 }
            }
        }
        return count
    }

    @Test("Every drawn control draws the ring when focused, and only then", arguments: 0..<8)
    func everyControlShowsFocus(_ index: Int) throws {
        let model = Model()
        for text in [1.0, 1.44] {
            let metrics = MiniBoxScaleMetrics(text: text)
            let idle = try Self.ringPixels(Self.control(index, model).environment(\.miniboxScale, metrics))
            let focused = try Self.ringPixels(Self.control(index, model).environment(\.miniboxScale, metrics)
                .environment(\.miniBoxForcesFocusRing, true))
            #expect(idle == 0, "\(Self.names[index]) at \(text)× draws a ring without focus (\(idle) px)")
            #expect(focused > 40, "\(Self.names[index]) at \(text)× draws no focus ring (\(focused) px)")
        }
    }

    @Test("Each drawn control reads focus where it is made")
    func controlsReadFocus() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/MiniBoxCore/MiniBoxScaledControls.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        // Push button, text field, switch, menu field and segment: one ring each.
        for face in ["struct MiniBoxPushButtonFace", "struct MiniBoxTextFieldFace", "struct MiniBoxSwitchFace",
                     "struct MiniBoxMenuField", "struct MiniBoxSegmentedPicker"] {
            let start = try #require(text.range(of: face), "\(face) is gone")
            let rest = text[start.upperBound...]
            let end = rest.range(of: "\n}\n")?.lowerBound ?? rest.endIndex
            #expect(rest[..<end].contains(".miniBoxFocusRing("), "\(face) draws no focus ring")
        }
        #expect(text.contains("@Environment(\\.isFocused)"), "the ring no longer reads the control's keyboard focus")
        #expect(text.contains("@FocusState private var isFocused"), "the text field no longer tracks its focus")
    }
}

/// The Teatro report view ("Tudo") and the views it embeds: every button says its style where it is made, so none falls
/// back to an AppKit bezel. Menu and context-menu items are menu rows, not buttons on screen, and are skipped.
struct TheaterButtonStyleTests {
    static let teatroFiles = [
        "Sources/TickerTool/TickerTheaterAnswerBand.swift",
        "Sources/TickerTool/TickerTheaterChrome.swift",
        "Sources/TickerTool/TickerTheaterDirectorView.swift",
        "Sources/TickerTool/TickerTheaterEntry.swift",
        "Sources/TickerTool/TickerTheaterWindow.swift",
        "Sources/TickerTool/TickerDynamicCardView.swift",
        "Sources/TickerTool/TickerDock.swift",
        "Sources/TickerTool/TickerTalk.swift",
        "Sources/TickerTool/TickerContextPicker.swift",
        "Sources/TickerTool/TickerDeliveryTrack.swift",
        "Sources/MiniBoxCore/MiniBoxVisualCanvasView.swift",
        "Sources/MiniBoxCore/MiniBoxPlaceBar.swift",
    ]

    /// Every `Button` statement (with words, an action or a label closure) whose own modifier chain sets no style,
    /// outside `Menu { }` and `.contextMenu { }` content.
    static func unstyledButtons(in lines: [String]) -> [Int] {
        let button = DesignSystemShellGuardTests.regex(#"(?<![A-Za-z_.])Button\s*[({]"#)
        let menu = DesignSystemShellGuardTests.regex(#"(?<![A-Za-z_.])Menu\s*[({]|\.contextMenu\s*\{"#)
        func braces(_ line: String) -> Int { line.filter { $0 == "{" }.count - line.filter { $0 == "}" }.count }
        func has(_ regex: NSRegularExpression, _ line: String) -> Bool {
            regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }
        var inMenu = [Bool](repeating: false, count: lines.count)
        var depth = 0
        var menus: [Int] = []
        for (index, line) in lines.enumerated() {
            // A menu's `} label: {` ends its items; the label is drawn on screen.
            if line.hasPrefix("} label:"), let top = menus.last, depth - 1 == top { menus.removeLast() }
            inMenu[index] = !menus.isEmpty
            if has(menu, line) { menus.append(depth) }
            depth += braces(line)
            while let top = menus.last, depth <= top { menus.removeLast() }
        }
        var unstyled: [Int] = []
        for (index, line) in lines.enumerated() where !inMenu[index] && has(button, line) {
            let start = button.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))!.range
            let rest = String(line[Range(start, in: line)!.lowerBound...])
            var depth = braces(rest)
            var styled = rest.contains(".buttonStyle(")
            var next = index + 1
            while !styled, next < lines.count {
                let following = lines[next]
                if depth > 0 {
                    depth += braces(following)
                    if depth <= 0, following.contains(".buttonStyle(") { styled = true }
                } else if following.hasPrefix(".") || following.hasPrefix("}.") {
                    styled = following.contains(".buttonStyle(")
                    depth += braces(following)
                } else {
                    break
                }
                next += 1
            }
            if !styled { unstyled.append(index) }
        }
        return unstyled
    }

    @Test("The scan sees an unstyled button and skips menu items")
    func scanWorks() {
        let lines = DesignSystemShellGuardTests.code("""
        Button { go() } label: {
            Image(systemName: "xmark")
        }
        .help("x")
        Button { go() } label: {
            Text("ok")
        }
        .buttonStyle(.plain)
        Menu {
            Button("Copiar") { copy() }
        } label: {
            Text("Mais")
        }
        Button("Pronto") { done() }.buttonStyle(.plain).foregroundStyle(.mint)
        """)
        #expect(Self.unstyledButtons(in: lines) == [0])
    }

    @Test("No button in the Teatro report view is left without its own style")
    func teatroButtonsAreStyled() throws {
        for file in Self.teatroFiles {
            let lines = try #require(DesignSystemShellGuardTests.sources[file], "\(file) is gone")
            let left = Self.unstyledButtons(in: lines)
            #expect(left.isEmpty, "\(file): unstyled buttons at \(left.map { lines[$0] })")
        }
    }
}
