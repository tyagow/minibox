import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// Pictures for W16S: the Foco heading line (section name, pager, lens segment) with invented items only, at rest and
/// scrolled, drawn at 2×: `W16S_DIR=/private/tmp/w16s W16S_STAGE=depois ./scripts/test.sh --filter RadarW16SRender`.
/// Nothing here reads the screen, the real Radar board or the app's data.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["W16S_DIR"] != nil))
struct RadarW16SRenderTests {
    static var folder: URL {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["W16S_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
        return root.appendingPathComponent(ProcessInfo.processInfo.environment["W16S_STAGE"] ?? "depois", isDirectory: true)
    }

    @Test func pictures() async throws {
        let rig = try await RadarW16RRig.make()
        defer { rig.tearDown() }
        rig.main.present(.focus)
        let shots: [(NSSize, Double, CGFloat, String)] = [
            (NSSize(width: 1440, height: 900), 1.0, 0, "foco-"),
            (NSSize(width: 1024, height: 700), 1.44, 0, "foco-"),
            (NSSize(width: 1024, height: 700), 1.44, 120 * 1.44, "foco-rolado-"),
        ]
        for (size, text, scroll, prefix) in shots {
            rig.setText(text)
            try await rig.shoot(size: size, scroll: scroll, to: Self.folder, name: prefix + RadarW16RRig.suffix(size, text))
        }
    }
}
