import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import PrismTool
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
}
