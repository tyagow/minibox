import CoreGraphics
import Foundation
import MiniBoxCore
@testable import SnapShotTool
import Testing

// MARK: - Fixtures

private func makeImage(
    width: Int = 100,
    height: Int = 100,
    base: (UInt8, UInt8, UInt8) = (40, 60, 90),
    block: CGRect? = nil,
    blockColor: (UInt8, UInt8, UInt8) = (240, 240, 240)
) -> CGImage? {
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let offset = (y * width + x) * 4
            let inBlock = block?.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) ?? false
            let color = inBlock ? blockColor : base
            pixels[offset] = color.0
            pixels[offset + 1] = color.1
            pixels[offset + 2] = color.2
        }
    }
    let data = Data(pixels)
    guard let provider = CGDataProvider(data: data as CFData) else { return nil }
    return CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
    )
}

private struct WatcherTestError: Error {}

@MainActor
private final class WatcherHarness {
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var alerts: [WatchAlertEvent] = []
    var notices: [(String, String)] = []
    var captureCalls = 0

    func makeService() -> RegionWatcherService {
        RegionWatcherService(
            textRecognizer: { image in image.width == 101 ? "Running" : "Completed" },
            alertSink: { [unowned self] event in self.alerts.append(event) },
            sleeper: { _ in await Task.yield() },
            noticeSink: { [unowned self] title, subtitle in self.notices.append((title, subtitle)) },
            now: { [unowned self] in self.clock }
        )
    }
}

private func spec(_ label: String = "Deploy", interval: TimeInterval = 2, expires: TimeInterval = 900) -> WatchedRegionSpec {
    WatchedRegionSpec(displayID: 1, screenRect: CGRect(x: 0, y: 0, width: 101, height: 100), label: label,
                      intervalSeconds: interval, expiresAfterSeconds: expires)
}

// MARK: - 2h · Vigia

@Suite("Snapshot Vigia region watcher", .serialized)
struct SnapshotRegionWatcherTests {

    @Test("Identical pictures never trigger")
    func identicalImagesDoNotTrigger() throws {
        let a = try #require(makeImage())
        let b = try #require(makeImage())
        let result = RegionChangeDetector.compare(baseline: a, current: b)
        #expect(result.changedRatio == 0)
        #expect(!result.isSignificantChange)
    }

    @Test("Colour jitter under the channel tolerance and a tiny cursor-sized block stay under threshold")
    func subThresholdJitterDoesNotTrigger() throws {
        let baseline = try #require(makeImage())
        let jitter = try #require(makeImage(base: (48, 66, 82)))
        let jitterResult = RegionChangeDetector.compare(baseline: baseline, current: jitter)
        #expect(jitterResult.changedRatio == 0)
        #expect(!jitterResult.isSignificantChange)

        // 10×10 block on 100×100 = 1% < 1.5% threshold.
        let cursor = try #require(makeImage(block: CGRect(x: 10, y: 10, width: 10, height: 10)))
        let cursorResult = RegionChangeDetector.compare(baseline: baseline, current: cursor)
        #expect(abs(cursorResult.changedRatio - 0.01) < 0.0001)
        #expect(!cursorResult.isSignificantChange)
    }

    @Test("A real change above the threshold triggers, also after downsampling a large region")
    func realChangeTriggers() throws {
        let baseline = try #require(makeImage())
        let changed = try #require(makeImage(block: CGRect(x: 30, y: 30, width: 40, height: 40)))
        let result = RegionChangeDetector.compare(baseline: baseline, current: changed)
        #expect(abs(result.changedRatio - 0.16) < 0.0001)
        #expect(result.isSignificantChange)

        let bigBase = try #require(makeImage(width: 640, height: 400))
        let bigChanged = try #require(makeImage(width: 640, height: 400, block: CGRect(x: 0, y: 0, width: 320, height: 400)))
        #expect(RegionChangeDetector.gridSize(for: bigBase) == (128, 80))
        let big = RegionChangeDetector.compare(baseline: bigBase, current: bigChanged)
        #expect(big.isSignificantChange)
        #expect(big.changedRatio > 0.45 && big.changedRatio < 0.55)
    }

    @Test("A single flicker resets the streak; two changed samples in a row fire exactly once")
    func persistenceTracker() {
        let changed = RegionSampleComparison(changedRatio: 0.2, isSignificantChange: true)
        let quiet = RegionSampleComparison(changedRatio: 0, isSignificantChange: false)
        var tracker = RegionPersistenceTracker()
        #expect(tracker.requiredConsecutiveMatches == 2)

        let first = tracker.record(changed)
        #expect(!first)
        #expect(tracker.consecutiveMatches == 1)
        let flickerBack = tracker.record(quiet)
        #expect(!flickerBack)
        #expect(tracker.consecutiveMatches == 0)

        let again = tracker.record(changed)
        let fires = tracker.record(changed)
        let afterFire = tracker.record(changed)
        #expect(!again)
        #expect(fires)
        #expect(!afterFire)
        #expect(tracker.hasFired)

        tracker.reset()
        #expect(!tracker.hasFired)
        #expect(tracker.consecutiveMatches == 0)
    }

    @Test("Summary states only the pixel change and the literal OCR diff")
    func summaryIsLiteral() {
        let summary = WatchAlertEvent.makeSummaryPTBR(label: "CI", changedRatio: 0.123, beforeOCR: "Build #42\nRunning",
                                                     afterOCR: "Build #42\nCompleted")
        #expect(summary == "Mudança detectada na região “CI” · 12% da área mudou · Texto: Running → Completed")
        #expect(!summary.localizedCaseInsensitiveContains("sucesso"))

        let noText = WatchAlertEvent.makeSummaryPTBR(label: "Gráfico", changedRatio: 0.4, beforeOCR: nil, afterOCR: nil)
        #expect(noText == "Mudança detectada na região “Gráfico” · 40% da área mudou")
        #expect(RegionTextDiff.literalDiff(before: "A", after: "A") == nil)
        #expect(RegionTextDiff.literalDiff(before: nil, after: "Erro 500") == "novo texto: Erro 500")
        #expect(RegionTextDiff.literalDiff(before: "Carregando…", after: nil) == "texto sumiu: Carregando…")
    }

    @Test("Global AppKit rect becomes a display-local top-left source rect")
    func displayLocalSourceRect() {
        let screen = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let rect = CGRect(x: 1540, y: 980, width: 200, height: 60)
        #expect(RegionCapture.displayLocalSourceRect(screenRect: rect, screenFrame: screen)
            == CGRect(x: 100, y: 40, width: 200, height: 60))
        #expect(RegionCapture.displayLocalSourceRect(screenRect: CGRect(x: 0, y: 0, width: 10, height: 10),
                                                     screenFrame: screen).isNull)
    }

    @Test("Watch → flicker ignored → two changed samples → one alert → auto-stop")
    @MainActor
    func endToEndFire() async throws {
        let harness = WatcherHarness()
        let service = harness.makeService()
        let baseline = try #require(makeImage(width: 101))
        let same = try #require(makeImage(width: 101))
        let changed = try #require(makeImage(width: 100, block: CGRect(x: 0, y: 0, width: 60, height: 100)))
        let samples = [same, changed, same, changed, changed, changed]

        service.startWatching(spec: spec(), baselineImage: baseline) { _ in
            let image = samples[min(harness.captureCalls, samples.count - 1)]
            harness.captureCalls += 1
            return image
        }
        #expect(service.isWatching)
        #expect(service.activeLabel == "Deploy")
        await service.waitUntilStopped()

        #expect(harness.captureCalls == 5)
        #expect(harness.alerts.count == 1)
        let alert = try #require(harness.alerts.first)
        #expect(alert.label == "Deploy")
        #expect(alert.beforeOCR == "Running")
        #expect(alert.afterOCR == "Completed")
        #expect(alert.detectedAt == harness.clock)
        #expect(alert.summaryPTBR.hasPrefix("Mudança detectada na região"))
        #expect(alert.summaryPTBR.hasSuffix("Texto: Running → Completed"))
        #expect(service.lastAlert == alert)
        #expect(service.lastStopReason == .fired)
        #expect(!service.isWatching)
        #expect(service.activeLabel == nil)
    }

    @Test("stopWatching cancels cleanly: no alert, no further captures")
    @MainActor
    func cancellation() async throws {
        let harness = WatcherHarness()
        let service = harness.makeService()
        let baseline = try #require(makeImage(width: 101))
        let changed = try #require(makeImage(width: 101, block: CGRect(x: 0, y: 0, width: 80, height: 100)))

        service.startWatching(spec: spec(), baselineImage: baseline) { _ in
            harness.captureCalls += 1
            if harness.captureCalls == 2 { service.stopWatching() }
            return changed
        }
        await service.waitUntilStopped()

        #expect(harness.captureCalls == 2)
        #expect(harness.alerts.isEmpty)
        #expect(service.lastStopReason == .cancelled)
        #expect(!service.isWatching)
        service.stopWatching()
        #expect(service.lastStopReason == .cancelled)
    }

    @Test("Starting a second watch replaces the first: one active watcher at a time")
    @MainActor
    func replacement() async throws {
        let harness = WatcherHarness()
        let service = harness.makeService()
        let baseline = try #require(makeImage(width: 101))
        let changed = try #require(makeImage(width: 101, block: CGRect(x: 0, y: 0, width: 80, height: 100)))
        var firstCalls = 0

        service.startWatching(spec: spec("Primeira"), baselineImage: baseline) { _ in
            firstCalls += 1
            return changed
        }
        service.startWatching(spec: spec("Segunda"), baselineImage: baseline) { _ in
            harness.captureCalls += 1
            return changed
        }
        #expect(service.activeLabel == "Segunda")
        await service.waitUntilStopped()

        #expect(firstCalls == 0)
        #expect(harness.alerts.map(\.label) == ["Segunda"])
        #expect(service.lastStopReason == .fired)
    }

    @Test("Expires after the configured time without alerting")
    @MainActor
    func expiry() async throws {
        let harness = WatcherHarness()
        let service = harness.makeService()
        let baseline = try #require(makeImage(width: 101))
        let same = try #require(makeImage(width: 101))

        service.startWatching(spec: spec(expires: 900), baselineImage: baseline) { _ in
            harness.captureCalls += 1
            harness.clock = harness.clock.addingTimeInterval(300)
            return same
        }
        await service.waitUntilStopped()

        #expect(harness.captureCalls == 3)
        #expect(harness.alerts.isEmpty)
        #expect(service.lastStopReason == .expired)
        #expect(harness.notices.map(\.0) == ["Vigia encerrada"])
        #expect(harness.notices.first?.1 == "Deploy · 15 min sem mudança")
    }

    @Test("Stops after 3 capture failures in a row; a success in between resets the count")
    @MainActor
    func captureFailures() async throws {
        let harness = WatcherHarness()
        let service = harness.makeService()
        let baseline = try #require(makeImage(width: 101))
        let same = try #require(makeImage(width: 101))
        let outcomes = [false, false, true, false, false, false]

        service.startWatching(spec: spec(), baselineImage: baseline) { _ in
            let ok = outcomes[min(harness.captureCalls, outcomes.count - 1)]
            harness.captureCalls += 1
            if !ok { throw WatcherTestError() }
            return same
        }
        await service.waitUntilStopped()

        #expect(harness.captureCalls == 6)
        #expect(harness.alerts.isEmpty)
        #expect(service.lastStopReason == .captureFailed)
        #expect(harness.notices.map(\.0) == ["Vigia parada"])
        #expect(!service.isWatching)
    }
}

// MARK: - 2i · Raio-X

@Suite("Snapshot Raio-X element probe")
struct SnapshotElementProbeTests {

    private func fullSnapshot() -> ElementProbeSnapshot {
        ElementProbeSnapshot(
            appName: "Notas", bundleIdentifier: "com.apple.Notes", windowTitle: "Rascunho",
            axRole: "AXButton", axSubrole: "AXToolbarButton", axTitle: "Salvar", axDescription: "Salvar nota",
            axIdentifier: "save-button", axEnabled: true, axFrame: CGRect(x: 120.4, y: 88, width: 64, height: 28),
            visibleOCRText: "Publicar", hasAccessibilityPermission: true
        )
    }

    @Test("Full AX report lists every exposed field in aligned sections and flags the divergence")
    func fullReport() {
        let report = fullSnapshot().formattedReportPTBR
        let expected = """
        Raio-X do elemento

        Aplicativo / Janela
          App           Notas
          Bundle        com.apple.Notes
          Janela        Rascunho

        Acessibilidade (AX)
          Papel         AXButton
          Subpapel      AXToolbarButton
          Título        Salvar
          Descrição     Salvar nota
          Identificador save-button
          Ativo         sim
          Quadro        x 120 · y 88 · 64×28

        Texto visível (OCR)
          Publicar

        ⚠ Divergência: a tela mostra “Publicar”, mas a acessibilidade diz “Salvar”.
        """
        #expect(report == expected)
    }

    @Test("Missing permission keeps app and window data and explains how to grant access")
    func missingPermission() {
        let snapshot = ElementProbeSnapshot(appName: "Safari", bundleIdentifier: "com.apple.Safari",
                                            hasAccessibilityPermission: false)
        let report = snapshot.formattedReportPTBR
        #expect(report.contains("  App           Safari"))
        #expect(report.contains("sem permissão"))
        #expect(!report.contains("Papel"))
        #expect(!report.contains("Texto visível (OCR)"))
        #expect(!snapshot.hasLabelDivergence)
    }

    @Test("Absent AX fields are omitted rather than printed empty")
    func absentFieldsOmitted() {
        let snapshot = ElementProbeSnapshot(appName: "Chrome", axRole: "AXGroup", hasAccessibilityPermission: true)
        let report = snapshot.formattedReportPTBR
        #expect(report.contains("  Papel         AXGroup"))
        for missing in ["Subpapel", "Título", "Descrição", "Identificador", "Ativo", "Quadro", "Bundle", "Janela"] {
            #expect(!report.contains("\n  \(missing) "))
        }
        let bare = ElementProbeSnapshot(hasAccessibilityPermission: true).formattedReportPTBR
        #expect(bare.contains("nenhuma janela encontrada neste ponto"))
        #expect(bare.contains("o app não expôs nenhum atributo neste ponto"))
    }

    @Test("Label divergence: Publicar vs Salvar diverges; case, accents and shortcut suffixes do not")
    func labelDivergence() {
        #expect(fullSnapshot().hasLabelDivergence)

        var same = fullSnapshot()
        same.visibleOCRText = "  SALVAR "
        #expect(!same.hasLabelDivergence)

        var suffix = fullSnapshot()
        suffix.visibleOCRText = "Salvar ⌘S"
        #expect(!suffix.hasLabelDivergence)

        var accents = ElementProbeSnapshot(axDescription: "Configurações", visibleOCRText: "configuracoes",
                                           hasAccessibilityPermission: true)
        #expect(!accents.hasLabelDivergence)
        accents.visibleOCRText = "Sair"
        #expect(accents.hasLabelDivergence)

        let noLabel = ElementProbeSnapshot(visibleOCRText: "Publicar", hasAccessibilityPermission: true)
        #expect(!noLabel.hasLabelDivergence)
    }

    @Test("Topmost window lookup skips our own PID and invisible windows")
    func topmostWindowSkipsOwnOverlay() {
        let windows = Self.windowList(ownPID: 42)
        let hit = CaptureElementProbe.topmostWindow(at: CGPoint(x: 150, y: 150), in: windows, excludingPID: 42)
        #expect(hit?.pid == 777)
        #expect(hit?.ownerName == "Google Chrome")
        #expect(hit?.windowTitle == "Pull request")
        #expect(CaptureElementProbe.topmostWindow(at: CGPoint(x: 5000, y: 5000), in: windows, excludingPID: 42) == nil)
    }

    @Test("Probe without Accessibility returns app data and OCR, and never queries AX")
    func probeWithoutPermission() async {
        let snapshot = await CaptureElementProbe.probe(
            at: CGPoint(x: 150, y: 150), excludingPID: 42, visibleOCRText: "Publicar",
            windowList: { Self.windowList(ownPID: 42) },
            isTrusted: { false },
            axReader: { _, _ in AXElementFields(role: "AXButton") },
            appInfo: { _ in ("Google Chrome", "com.google.Chrome") },
            timeout: 0.25
        )
        #expect(snapshot.appName == "Google Chrome")
        #expect(snapshot.bundleIdentifier == "com.google.Chrome")
        #expect(snapshot.windowTitle == "Pull request")
        #expect(snapshot.visibleOCRText == "Publicar")
        #expect(!snapshot.hasAccessibilityPermission)
        #expect(snapshot.axRole == nil)
    }

    @Test("Probe with Accessibility fills AX fields for the app under the point")
    func probeWithPermission() async {
        let snapshot = await CaptureElementProbe.probe(
            at: CGPoint(x: 150, y: 150), excludingPID: 42, visibleOCRText: nil,
            windowList: { Self.windowList(ownPID: 42) },
            isTrusted: { true },
            axReader: { pid, _ in
                pid == 777 ? AXElementFields(role: "AXButton", title: "Salvar", enabled: false,
                                             frame: CGRect(x: 140, y: 140, width: 20, height: 20)) : nil
            },
            appInfo: { _ in (nil, "com.google.Chrome") },
            timeout: 0.25
        )
        #expect(snapshot.appName == "Google Chrome")
        #expect(snapshot.axRole == "AXButton")
        #expect(snapshot.axTitle == "Salvar")
        #expect(snapshot.axEnabled == false)
        #expect(snapshot.axFrame == CGRect(x: 140, y: 140, width: 20, height: 20))
    }

    @Test("A sluggish AX answer is dropped at the deadline instead of stalling the capture")
    func probeTimeout() async {
        final class AtomicFlag: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            func set() { lock.lock(); value = true; lock.unlock() }
            var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        }
        let releaseBlocker = DispatchSemaphore(value: 0)
        let readerFinished = AtomicFlag()
        defer { releaseBlocker.signal() }

        let snapshot = await CaptureElementProbe.probe(
            at: CGPoint(x: 150, y: 150), excludingPID: 42, visibleOCRText: "Publicar",
            windowList: { Self.windowList(ownPID: 42) },
            isTrusted: { true },
            axReader: { _, _ in
                _ = releaseBlocker.wait(timeout: .now() + 10)
                readerFinished.set()
                return AXElementFields(role: "AXButton")
            },
            appInfo: { _ in ("Slack", "com.tinyspeck.slackmacgap") },
            timeout: 0.1
        )
        #expect(!readerFinished.isSet)
        #expect(snapshot.axRole == nil)
        #expect(snapshot.hasAccessibilityPermission)
        #expect(snapshot.appName == "Slack")
        #expect(snapshot.visibleOCRText == "Publicar")
        #expect(CaptureElementProbe.accessibilityTimeout <= 0.25)
    }

    private static func windowList(ownPID: Int32) -> [[String: Any]] {
        [
            [
                kCGWindowOwnerPID as String: NSNumber(value: ownPID),
                kCGWindowOwnerName as String: "MiniBox",
                kCGWindowBounds as String: CGRect(x: 0, y: 0, width: 3000, height: 2000).dictionaryRepresentation,
                kCGWindowAlpha as String: NSNumber(value: 1.0),
            ],
            [
                kCGWindowOwnerPID as String: NSNumber(value: 555),
                kCGWindowOwnerName as String: "Ghost",
                kCGWindowBounds as String: CGRect(x: 0, y: 0, width: 400, height: 400).dictionaryRepresentation,
                kCGWindowAlpha as String: NSNumber(value: 0.0),
            ],
            [
                kCGWindowOwnerPID as String: NSNumber(value: 777),
                kCGWindowOwnerName as String: "Google Chrome",
                kCGWindowName as String: "Pull request",
                kCGWindowBounds as String: CGRect(x: 100, y: 100, width: 800, height: 600).dictionaryRepresentation,
                kCGWindowAlpha as String: NSNumber(value: 1.0),
            ],
        ]
    }
}
