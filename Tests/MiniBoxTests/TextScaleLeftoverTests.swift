import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import PrismTool
@testable import SnapShotTool
@testable import TickerTool

/// Leftovers of the text-size pass: views that stayed small at 1.44× while their neighbours grew.
@MainActor @Suite(.serialized)
struct TextScaleLeftoverTests {
    private func size(_ view: some View, width: CGFloat? = nil) throws -> CGSize {
        let renderer = ImageRenderer(content: view.frame(width: width).environment(\.colorScheme, .dark))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        return CGSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
    }

    /// The Audio Brief engine and voice menus were system pop-ups, which keep their size whatever Tiago picks.
    @Test func audioBriefMenuLabelGrowsWithTheTextSize() throws {
        let label = AudioBriefMenuLabel(title: "Thalita Multilingual · Natural & warm (Default)").fixedSize()
        let small = try size(label.environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1)))
        let large = try size(label.environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1.44)))
        #expect(small.height == 20)
        #expect(abs(large.height - 20 * 1.44) < 1)
        #expect(large.width > small.width * 1.3)
    }

    /// The AppKit push button, segmented control and switch keep 24 pt at every text size (W15Y). The drawn ones keep that
    /// height at 1.0× and grow with the text, so "Cancelar" and "Enviar" no longer sit small beside 1.44× words.
    @Test func drawnControlsKeepTheNativeHeightAndGrow() throws {
        func heights(_ view: some View) throws -> (CGFloat, CGFloat) {
            let small = try size(view.fixedSize().environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1)))
            let large = try size(view.fixedSize().environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1.44)))
            return (small.height, large.height)
        }
        let button = try heights(Button("Cancelar") {}.buttonStyle(.miniBoxSecondary))
        #expect(abs(button.0 - 24) <= 2)
        #expect(abs(button.1 - 24 * 1.44) < 1.5)
        let small = try heights(Button("Copiar") {}.buttonStyle(.miniBoxPrimary).controlSize(.small))
        #expect(abs(small.0 - 20) <= 2)
        let segments = try heights(MiniBoxSegmentedPicker("Prioridade", selection: .constant(1), options: [1, 2, 3]) { "Opção \($0)" })
        #expect(abs(segments.0 - 24) <= 2)
        #expect(segments.1 > segments.0 * 1.35)
        let toggle = try heights(Toggle("Mostrar", isOn: .constant(true)).toggleStyle(.miniBoxSwitch))
        #expect(abs(toggle.0 - 24) <= 2)
        #expect(toggle.1 > toggle.0 * 1.35)
        let field = try heights(MiniBoxMenuField(title: "Qualquer data"))
        #expect(abs(field.0 - 24) <= 2)
        #expect(field.1 > field.0 * 1.35)
    }

    /// The push button colors are the R18 pairs: never white on a place accent.
    @Test func drawnPushButtonsUseTheContrastPairs() {
        for role in [MiniBoxTheme.ActionRole.secondary, .primary, .destructive] {
            let ratio = MiniBoxTheme.actionToken(for: role).contrastRatio
            #expect(ratio >= (role == .secondary ? 4.5 : 5.3), "\(role) is \(ratio):1")
        }
        #expect(MiniBoxPushButtonStyle.miniBoxPrimary.role == .primary)
        #expect(MiniBoxPushButtonStyle.miniBoxSecondary.role == .secondary)
    }

    /// The stalled card's step labels may shrink to fit a narrow column. A parent stack short on height used that to
    /// squeeze them (tiny labels at 1.44× in XL) instead of growing the card.
    @Test func stalledDeliveryCardKeepsItsHeightInATightStack() async throws {
        let t0 = Date(timeIntervalSince1970: 1_797_284_926)
        let utc = try #require(TimeZone(identifier: "UTC"))
        var facts = TickerDeliveryFacts(sender: "Agente Demo", status: .responded, respondedAt: t0)
        facts.nextRecoveryAt = t0.addingTimeInterval(300)
        let stalled = TickerDeliveryPhase.evaluate(facts, now: t0.addingTimeInterval(120), timeZone: utc)
        #expect(stalled.needsEscalation)
        let metrics = MiniBoxScaleMetrics(text: 1.44, density: .xl)
        let card = TickerDeliveryTrack(evaluation: stalled, onWake: {}, onCopy: {}).environment(\.miniboxScale, metrics)
        let ideal = try size(card, width: 440).height

        final class Box { var height: CGFloat = 0 }
        let box = Box()
        // A sibling that also takes height, as the Radar's own rows do: the stack gives each a share.
        let stack = VStack(spacing: 0) {
            card.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { box.height = $0 }
            Color.clear.frame(minHeight: 0, maxHeight: .infinity)
        }
        .frame(width: 440, height: ideal * 1.6)
        _ = NSApplication.shared
        let host = NSHostingView(rootView: stack)
        host.frame = NSRect(x: 0, y: 0, width: 440, height: ideal * 1.6)
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        #expect(box.height >= ideal - 1, "card got \(box.height) pt of its \(ideal) pt")
    }

    private static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// The header's language menu used `.menuStyle(.borderlessButton)`, which adds its own arrow left of the label and
    /// drops the label's background: "AudioBrief ⌄ AUTO · PT-BR ⌄" with no capsule. It now draws the same label as the
    /// engine and voice menus: one ↕ glyph, a capsule, and the system arrow hidden.
    @Test func audioBriefLanguageMenuHasOneChevronAndACapsule() throws {
        let hud = try Self.source("Sources/PrismTool/AudioBriefPlayerHUD.swift")
        let picker = try Self.source("Sources/PrismTool/AudioBriefVoicePicker.swift")
        #expect(!hud.contains(".menuStyle(.borderlessButton)"))
        #expect(hud.components(separatedBy: ".audioBriefMenuStyle()").count - 1 == 2, "language and engine menus")
        #expect(hud.contains("form: .badge"))
        #expect(!hud.contains("Image(systemName: \"chevron.down\")"))
        let label = try #require(picker.range(of: "struct AudioBriefMenuLabel")).upperBound
        let labelEnd = try #require(picker.range(of: "extension View {")).lowerBound
        #expect(picker[label..<labelEnd].components(separatedBy: "Image(systemName:").count - 1 == 1, "one glyph")
        #expect(picker.contains(".menuIndicator(.hidden)"))

        let badge = AudioBriefMenuLabel(title: "AUTO · PT-BR", form: .badge, ink: AudioBriefTheme.accent).fixedSize()
        let small = try size(badge.environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1)))
        let large = try size(badge.environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1.44)))
        #expect(small.height == 18)
        #expect(abs(large.height - 18 * 1.44) < 1)
        #expect(large.width > small.width * 1.3)
    }

    /// In the stalled card at 1.44× and XL, a column of 370 pt left about 3 pt between "21:48:46 21:48:46" and between
    /// "Entregue Recebido". The rail now takes the widest form whose words keep a gap in a fifth of the column.
    @Test(arguments: [300, 370, 520] as [CGFloat])
    func stalledRailKeepsAGapBetweenStepsAtXL(width: CGFloat) throws {
        let t0 = Date(timeIntervalSince1970: 1_797_284_926)
        let utc = try #require(TimeZone(identifier: "UTC"))
        var facts = TickerDeliveryFacts(sender: "Agente Demo", status: .responded, respondedAt: t0)
        facts.nextRecoveryAt = t0.addingTimeInterval(300)
        let stalled = TickerDeliveryPhase.evaluate(facts, now: t0.addingTimeInterval(120), timeZone: utc)
        let metrics = MiniBoxScaleMetrics(text: 1.44, density: .xl)
        let inner = width - 2 * metrics.space(12)

        // The form `ViewThatFits` takes: the first whose ideal width fits the column.
        var chosen: TickerDeliveryRail.RailForm?
        for form in TickerDeliveryRail.RailForm.allCases {
            let ideal = try size(TickerDeliveryRail(evaluation: stalled, form: form).fixedSize().environment(\.miniboxScale, metrics)).width
            if ideal <= inner + 0.5 { chosen = form; break }
        }
        let form = try #require(chosen)

        // Measured apart from the view: the widest word of the form against a fifth of the column.
        if form.showsStepText {
            let scale = metrics.text
            var widths: [CGFloat] = []
            for step in stalled.steps {
                let weight: NSFont.Weight = step.state == .current ? .semibold : .regular
                widths.append((step.label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: form.labelSize * scale, weight: weight)]).width)
                let time = form.dropsSeconds ? "00:00" : "00:00:00"
                widths.append((time as NSString).size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: form.timeSize * scale, weight: .medium)]).width)
            }
            let gap = inner / CGFloat(stalled.steps.count) - (widths.max() ?? 0)
            #expect(gap >= 4, "\(width) pt, \(form): \(gap) pt between steps")
        }
        switch width {
        case 520: #expect(form == .full)
        case 370: #expect(form.showsStepText)
        default: break
        }
        #expect(!(try Self.source("Sources/TickerTool/TickerDeliveryTrack.swift")).contains(".minimumScaleFactor("))
    }

    @Test func deliveryShortTimeDropsSecondsOnly() {
        #expect(TickerDeliveryRail.shortTime("21:48:46") == "21:48")
        #expect(TickerDeliveryRail.shortTime(TickerDeliveryPhase.unknownTimePlaceholder) == TickerDeliveryPhase.unknownTimePlaceholder)
    }

    /// The SnapShot "Mandar ao Radar" sheet used `.font(.headline)` and `.font(.body)`, which keep the system size.
    @Test func snapShotRadarSheetFollowsTheTextSize() throws {
        let file = try Self.source("Sources/SnapShotTool/FloatingToolbarView.swift")
        let sheet = try #require(file.range(of: "struct SnapShotTickerPreview")).upperBound
        let body = file[sheet...]
        #expect(!body.contains(".font(.headline)"))
        #expect(!body.contains(".font(.body)"))

        _ = NSApplication.shared
        let image = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpaceCreateDeviceRGB(),
                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let draft = SnapShotTickerDraft(image: image, initialText: "Texto de exemplo.", onSent: {})
        func fitting(_ text: Double) -> NSSize {
            NSHostingView(rootView: SnapShotTickerPreview(draft: draft).environment(\.miniboxScale, MiniBoxScaleMetrics(text: text))).fittingSize
        }
        let small = fitting(1), large = fitting(1.44)
        #expect(small.width == 480)
        #expect(abs(large.width - 480 * 1.44) < 1)
        // Padding and spacing keep their size, so the sheet grows a little less than its text. Before: 1.0×.
        #expect(large.height > small.height * 1.2)
    }
}
