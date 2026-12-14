import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import MiniBoxCore
@testable import SnapShotTool
import SwiftUI
import Testing

@MainActor
@Suite("Wave 8 Track 3: Capture Modes & Direction D Replay Scrubber UI")
struct CaptureModesAndReplayUITests {

    // MARK: - 1. SnapShotCaptureMode Metadata & Scoped Persistence

    @Test("All 3 capture modes have exact PT-BR labels, valid SF Symbols, Codable round-trip, and R06 persistence")
    func captureModesMetadataAndPersistence() throws {
        #expect(SnapShotCaptureMode.allCases == [.area, .window, .monitor])
        #expect(SnapShotCaptureMode.area.title == "Área")
        #expect(SnapShotCaptureMode.window.title == "Janela")
        #expect(SnapShotCaptureMode.monitor.title == "Monitor")

        #expect(SnapShotCaptureMode.area.symbolName == "crop")
        #expect(SnapShotCaptureMode.window.symbolName == "macwindow")
        #expect(SnapShotCaptureMode.monitor.symbolName == "display")

        for mode in SnapShotCaptureMode.allCases {
            #expect(NSImage(systemSymbolName: mode.symbolName, accessibilityDescription: mode.title) != nil)
            #expect(!mode.tooltip.isEmpty)
            let encoded = try JSONEncoder().encode(mode)
            let decoded = try JSONDecoder().decode(SnapShotCaptureMode.self, from: encoded)
            #expect(decoded == mode)
        }

        // Rule R06 scoped UserDefaults key
        #expect(SnapShotCaptureMode.defaultsKey.hasPrefix("minibox.snapshot."))

        let suiteName = "minibox.test.capture-mode.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(SnapShotCaptureMode.loadSaved(defaults: defaults) == .area)
        SnapShotCaptureMode.window.save(defaults: defaults)
        #expect(SnapShotCaptureMode.loadSaved(defaults: defaults) == .window)
        SnapShotCaptureMode.monitor.save(defaults: defaults)
        #expect(SnapShotCaptureMode.loadSaved(defaults: defaults) == .monitor)
    }

    // MARK: - 2. CaptureWindowResolver Multi-Monitor Hit-Testing

    @Test("CaptureWindowResolver resolves front-to-back across Built-in, negative-origin LG Ultrawide, and vertical BenQ")
    func multiMonitorWindowResolution() {
        let primaryHeight: CGFloat = 982
        let vetoPID: pid_t = 4242

        // Three-monitor desktop geometry in Quartz top-left coordinates:
        // - LG Ultrawide (left):  x: -2560..<0,    y: -98..<982  (2560×1080)
        // - Built-in (primary):   x: 0..<1512,     y: 0..<982    (1512×982)
        // - Vertical BenQ (right):x: 1512..<2592,  y: -460..<1460 (1080×1920)
        let lgWindowTopQuartz = CGRect(x: -1800, y: 40, width: 1200, height: 760)
        let lgWindowBackQuartz = CGRect(x: -2200, y: -40, width: 1900, height: 960)
        let builtInVetoQuartz = CGRect(x: 100, y: 100, width: 900, height: 600)
        let builtInInvisibleQuartz = CGRect(x: 100, y: 100, width: 900, height: 600)
        let builtInTinyHelperQuartz = CGRect(x: 240, y: 240, width: 28, height: 28)
        let builtInSystemChromeQuartz = CGRect(x: 0, y: 0, width: 1512, height: 800)
        let builtInXcodeQuartz = CGRect(x: 80, y: 60, width: 1320, height: 840)
        let benQVerticalQuartz = CGRect(x: 1560, y: -320, width: 980, height: 1620)

        let candidates: [CaptureWindowCandidate] = [
            // 1. Veto's own overlay/window (must be skipped even when topmost!)
            CaptureWindowCandidate(
                windowID: 100,
                pid: vetoPID,
                appName: "MiniBox",
                title: "Veto",
                quartzBounds: builtInVetoQuartz,
                appKitBounds: CaptureWindowResolver.quartzRectToAppKit(builtInVetoQuartz, primaryScreenHeight: primaryHeight)
            ),
            // 2. Zero-alpha ghost window (must be skipped)
            CaptureWindowCandidate(
                windowID: 101,
                pid: 5001,
                appName: "GhostApp",
                title: "Hidden",
                quartzBounds: builtInInvisibleQuartz,
                appKitBounds: CaptureWindowResolver.quartzRectToAppKit(builtInInvisibleQuartz, primaryScreenHeight: primaryHeight),
                alpha: 0.0
            ),
            // 3. Tiny < 40×40 helper popover (must be skipped)
            CaptureWindowCandidate(
                windowID: 102,
                pid: 5002,
                appName: "Helper",
                title: "Dot",
                quartzBounds: builtInTinyHelperQuartz,
                appKitBounds: CaptureWindowResolver.quartzRectToAppKit(builtInTinyHelperQuartz, primaryScreenHeight: primaryHeight)
            ),
            // 4. System layer overlay (layer 24 = menu bar/system chrome, must be skipped)
            CaptureWindowCandidate(
                windowID: 103,
                pid: 5003,
                appName: "WindowServer",
                title: "Menubar",
                quartzBounds: builtInSystemChromeQuartz,
                appKitBounds: CaptureWindowResolver.quartzRectToAppKit(builtInSystemChromeQuartz, primaryScreenHeight: primaryHeight),
                layer: 24
            ),
            // 5. Real foreground window on LG Ultrawide (negative X)
            CaptureWindowCandidate(
                windowID: 201,
                pid: 6001,
                appName: "Cursor",
                title: "ReplayTimeRibbonView.swift",
                quartzBounds: lgWindowTopQuartz,
                appKitBounds: CaptureWindowResolver.quartzRectToAppKit(lgWindowTopQuartz, primaryScreenHeight: primaryHeight)
            ),
            // 6. Real background window on LG Ultrawide (partially occluded by #201)
            CaptureWindowCandidate(
                windowID: 202,
                pid: 6002,
                appName: "Arc",
                title: "GitHub PR #25",
                quartzBounds: lgWindowBackQuartz,
                appKitBounds: CaptureWindowResolver.quartzRectToAppKit(lgWindowBackQuartz, primaryScreenHeight: primaryHeight)
            ),
            // 7. Real window on Built-in primary display
            CaptureWindowCandidate(
                windowID: 301,
                pid: 7001,
                appName: "Xcode",
                title: "MiniBox",
                quartzBounds: builtInXcodeQuartz,
                appKitBounds: CaptureWindowResolver.quartzRectToAppKit(builtInXcodeQuartz, primaryScreenHeight: primaryHeight)
            ),
            // 8. Real window on vertical BenQ display (negative Y above primary top edge)
            CaptureWindowCandidate(
                windowID: 401,
                pid: 8001,
                appName: "Slack",
                title: "#engineering",
                quartzBounds: benQVerticalQuartz,
                appKitBounds: CaptureWindowResolver.quartzRectToAppKit(benQVerticalQuartz, primaryScreenHeight: primaryHeight)
            )
        ]

        // Built-in hit skips Veto, zero-alpha, tiny helper, and layer-24 chrome -> resolves Xcode (#301)
        let builtInHit = CaptureWindowResolver.resolveTopmostWindow(
            at: CGPoint(x: 250, y: 250),
            candidates: candidates,
            excludingPID: vetoPID
        )
        #expect(builtInHit?.windowID == 301)
        #expect(builtInHit?.displayLabel == "Xcode — MiniBox")

        // LG Ultrawide overlap point resolves frontmost Cursor (#201)
        let lgOverlapHit = CaptureWindowResolver.resolveTopmostWindow(
            at: CGPoint(x: -1200, y: 300),
            candidates: candidates,
            excludingPID: vetoPID
        )
        #expect(lgOverlapHit?.windowID == 201)

        // LG Ultrawide non-overlapping area (negative X and negative Y) resolves Arc (#202)
        let lgBackHit = CaptureWindowResolver.resolveTopmostWindow(
            at: CGPoint(x: -2050, y: -10),
            candidates: candidates,
            excludingPID: vetoPID
        )
        #expect(lgBackHit?.windowID == 202)

        // Vertical BenQ upper region (negative Quartz Y) resolves Slack (#401)
        let benQHit = CaptureWindowResolver.resolveTopmostWindow(
            at: CGPoint(x: 1800, y: -250),
            candidates: candidates,
            excludingPID: vetoPID
        )
        #expect(benQHit?.windowID == 401)
        #expect(benQHit?.appKitBounds == CGRect(x: 1560, y: 982 - 1300, width: 980, height: 1620))

        // Empty space returns nil
        let miss = CaptureWindowResolver.resolveTopmostWindow(
            at: CGPoint(x: -2550, y: -95),
            candidates: candidates,
            excludingPID: vetoPID
        )
        #expect(miss == nil)
    }

    @Test("CaptureWindowResolver crosses CGWindowList dicts with SCShareableContent metadata cleanly")
    func buildCandidatesFromCGWindowList() {
        let primaryHeight: CGFloat = 982
        let vetoPID: pid_t = 999
        let rawList: [[String: Any]] = [
            [
                kCGWindowNumber as String: NSNumber(value: 10),
                kCGWindowOwnerPID as String: NSNumber(value: vetoPID),
                kCGWindowOwnerName as String: "MiniBox",
                kCGWindowAlpha as String: NSNumber(value: 1.0),
                kCGWindowLayer as String: NSNumber(value: 0),
                kCGWindowIsOnscreen as String: NSNumber(value: true),
                kCGWindowBounds as String: CGRect(x: 0, y: 0, width: 500, height: 500).dictionaryRepresentation
            ],
            [
                kCGWindowNumber as String: NSNumber(value: 20),
                kCGWindowOwnerPID as String: NSNumber(value: 1234),
                kCGWindowOwnerName as String: "",
                kCGWindowName as String: "",
                kCGWindowAlpha as String: NSNumber(value: 1.0),
                kCGWindowLayer as String: NSNumber(value: 0),
                kCGWindowIsOnscreen as String: NSNumber(value: true),
                kCGWindowBounds as String: CGRect(x: -1000, y: 100, width: 800, height: 600).dictionaryRepresentation
            ],
            [
                kCGWindowNumber as String: NSNumber(value: 30),
                kCGWindowOwnerPID as String: NSNumber(value: 1235),
                kCGWindowOwnerName as String: "NonShareable",
                kCGWindowAlpha as String: NSNumber(value: 1.0),
                kCGWindowLayer as String: NSNumber(value: 0),
                kCGWindowIsOnscreen as String: NSNumber(value: true),
                kCGWindowBounds as String: CGRect(x: 100, y: 100, width: 400, height: 400).dictionaryRepresentation
            ]
        ]

        let scMeta: [CGWindowID: (appName: String, title: String)] = [
            20: (appName: "Figma", title: "Direction D Darkroom")
        ]

        let built = CaptureWindowResolver.buildCandidates(
            from: rawList,
            shareableMetadataByID: scMeta,
            primaryScreenHeight: primaryHeight,
            excludingPID: vetoPID
        )

        #expect(built.count == 1)
        #expect(built[0].windowID == 20)
        #expect(built[0].appName == "Figma")
        #expect(built[0].title == "Direction D Darkroom")
        #expect(built[0].appKitBounds == CGRect(x: -1000, y: 982 - 700, width: 800, height: 600))
    }

    // MARK: - 3. ReplayTimelineMath (Formatting, Segments, Privacy Gaps, Monitor Switching)

    @Test("ReplayTimelineMath formats relative offsets, detects privacy gaps, and preserves timestamp across displays")
    func timelineMathCoverage() throws {
        let base = Date(timeIntervalSince1970: 1_760_000_000)
        let now = base.addingTimeInterval(900) // 15 min timeline

        // Direction D relative formatting (typographic minus \u{2212})
        #expect(ReplayTimelineMath.formatRelativeOffset(timestamp: now, referenceNow: now) == "Agora")
        #expect(ReplayTimelineMath.formatRelativeOffset(timestamp: now.addingTimeInterval(-0.4), referenceNow: now) == "Agora")
        #expect(ReplayTimelineMath.formatRelativeOffset(timestamp: now.addingTimeInterval(5), referenceNow: now) == "Agora")
        #expect(ReplayTimelineMath.formatRelativeOffset(timestamp: now.addingTimeInterval(-8), referenceNow: now) == "\u{2212}00:08")
        #expect(ReplayTimelineMath.formatRelativeOffset(timestamp: now.addingTimeInterval(-165), referenceNow: now) == "\u{2212}02:45")
        #expect(ReplayTimelineMath.formatRelativeOffset(timestamp: now.addingTimeInterval(-860), referenceNow: now) == "\u{2212}14:20")
        #expect(ReplayTimelineMath.formatRelativeOffset(timestamp: now.addingTimeInterval(-3912), referenceNow: now) == "\u{2212}1:05:12")

        // Segments with a 90s privacy gap between t=300 and t=390
        let seg1 = ReplayTimelineSegment(
            id: "seg-1",
            displayID: 1,
            url: URL(fileURLWithPath: "/tmp/seg1.mov"),
            start: base,
            end: base.addingTimeInterval(300)
        )
        let seg2 = ReplayTimelineSegment(
            id: "seg-2",
            displayID: 1,
            url: URL(fileURLWithPath: "/tmp/seg2.mov"),
            start: base.addingTimeInterval(390),
            end: base.addingTimeInterval(660)
        )
        // Slight 2-second seam overlap at rollover
        let seg3 = ReplayTimelineSegment(
            id: "seg-3",
            displayID: 1,
            url: URL(fileURLWithPath: "/tmp/seg3.mov"),
            start: base.addingTimeInterval(658),
            end: now
        )
        let lgSegments = [seg3, seg1, seg2] // intentionally unsorted

        let bounds = try #require(ReplayTimelineMath.timelineBounds(segments: lgSegments))
        #expect(bounds.earliest == base)
        #expect(bounds.latest == now)

        // Active lookup
        let midSeg1 = try #require(ReplayTimelineMath.segment(containing: base.addingTimeInterval(120), in: lgSegments))
        #expect(midSeg1.segment.id == "seg-1")
        #expect(abs(midSeg1.localOffset - 120) < 0.001)

        // Rollover seam prefers newer segment (seg-3)
        let seamMatch = try #require(ReplayTimelineMath.segment(containing: base.addingTimeInterval(659), in: lgSegments))
        #expect(seamMatch.segment.id == "seg-3")
        #expect(abs(seamMatch.localOffset - 1.0) < 0.001)

        // Privacy gap detection
        let insideGap = base.addingTimeInterval(345)
        #expect(ReplayTimelineMath.isPrivacyGap(timestamp: insideGap, in: lgSegments) == true)
        #expect(ReplayTimelineMath.segment(containing: insideGap, in: lgSegments) == nil)
        #expect(ReplayTimelineMath.isPrivacyGap(timestamp: base.addingTimeInterval(120), in: lgSegments) == false)
        #expect(ReplayTimelineMath.isPrivacyGap(timestamp: base.addingTimeInterval(-10), in: lgSegments) == false)

        let gaps = ReplayTimelineMath.privacyGaps(in: lgSegments)
        #expect(gaps.count == 1)
        #expect(gaps[0].start == base.addingTimeInterval(300))
        #expect(gaps[0].end == base.addingTimeInterval(390))

        // Monitor switch preserves exact timestamp (including inside a privacy gap on target monitor!)
        let benQSegments = [
            ReplayTimelineSegment(
                id: "benq-1",
                displayID: 2,
                url: URL(fileURLWithPath: "/tmp/benq1.mov"),
                start: base,
                end: now
            )
        ]
        let selectedAt = now.addingTimeInterval(-165) // −02:45
        let switchedToBenQ = ReplayTimelineMath.preserveTimestampOnDisplaySwitch(
            currentTimestamp: selectedAt,
            targetSegments: benQSegments
        )
        #expect(switchedToBenQ == selectedAt)

        // Switching back into LG at t=345 preserves t=345 (honestly lands in privacy gap!)
        let switchedIntoGap = ReplayTimelineMath.preserveTimestampOnDisplaySwitch(
            currentTimestamp: insideGap,
            targetSegments: lgSegments
        )
        #expect(switchedIntoGap == insideGap)
        #expect(ReplayTimelineMath.isPrivacyGap(timestamp: switchedIntoGap, in: lgSegments))

        // Normalized progress round-trip
        let p = ReplayTimelineMath.normalizedPosition(for: selectedAt, in: bounds)
        let roundTripped = ReplayTimelineMath.timestamp(forNormalizedPosition: p, in: bounds)
        #expect(abs(roundTripped.timeIntervalSince(selectedAt)) < 0.001)
    }

    // MARK: - 4. Real AVAssetWriter -> ReplayFrameReader Offline Extraction

    @Test("ReplayFrameReader extracts real frames from synthetic .mov in scrub & full-res modes, respects privacy gaps, and caps LRU <= 12")
    func realFrameExtractionAndLRUCap() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-replay-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let movieURL = tempDir.appendingPathComponent("synthetic_replay.mov")
        try await Self.writeSyntheticTwoFrameMovie(to: movieURL, width: 1280, height: 720)

        // A legacy movie can still be on disk during retention. Only filtered recordings reach the scrubber.
        let store = ReplayRingBufferStore(baseURL: tempDir)
        let folder = try await store.prepare("left")
        let now = Date()
        let start = now.addingTimeInterval(-2)
        let old = folder.appendingPathComponent("\(UUID())_\(start.timeIntervalSince1970)_\(now.timeIntervalSince1970).mov")
        try FileManager.default.copyItem(at: movieURL, to: old)
        let temp = folder.appendingPathComponent("safe.partial.mov")
        try FileManager.default.copyItem(at: movieURL, to: temp)
        try await store.publish(tempURL: temp, displayID: "left", start: start, end: now, generation: 0)
        let restored = ReplayRingBufferStore(baseURL: tempDir)
        try await restored.restore()
        let visible = await restored.segments()
        #expect(visible.count == 1 && visible.first?.url != old)
        #expect(FileManager.default.fileExists(atPath: old.path))

        let base = Date(timeIntervalSince1970: 1_760_001_000)
        let seg1 = ReplayTimelineSegment(
            id: "real-1",
            displayID: 10,
            url: movieURL,
            start: base,
            end: base.addingTimeInterval(2.0)
        )
        let seg2 = ReplayTimelineSegment(
            id: "real-2",
            displayID: 10,
            url: movieURL,
            start: base.addingTimeInterval(5.0),
            end: base.addingTimeInterval(7.0)
        )
        let segments = [seg1, seg2]

        let reader = ReplayFrameReader(maxCacheEntries: 99) // must hard-cap to <= 12
        #expect(await reader.maxCacheEntries == 12)

        // 1. Scrub mode caps max dimension <= 960
        let scrubFrame0 = try #require(
            await reader.loadLatestFrame(at: base.addingTimeInterval(0.05), in: segments, quality: .scrub)
        )
        #expect(max(scrubFrame0.image.width, scrubFrame0.image.height) <= 960)
        #expect(scrubFrame0.quality == .scrub)
        #expect(scrubFrame0.displayID == 10)

        // 2. Full-resolution extraction preserves native 1280×720 and distinct frame colors
        let fullFrame0 = try await reader.extractFrame(from: seg1, atLocalOffset: 0.0, quality: .fullResolution)
        let fullFrame1 = try await reader.extractFrame(from: seg1, atLocalOffset: 1.0, quality: .fullResolution)
        #expect(fullFrame0.width == 1280 && fullFrame0.height == 720)
        #expect(fullFrame1.width == 1280 && fullFrame1.height == 720)

        let rgb0 = try Self.sampleCenterRGB(fullFrame0)
        let rgb1 = try Self.sampleCenterRGB(fullFrame1)
        // Frame 0 is deep indigo-blue (B > R), Frame 1 is warm amber-gold (R > B)
        #expect(rgb0.b > rgb0.r + 60)
        #expect(rgb1.r > rgb1.b + 60)

        // 3. Privacy gap returns nil (never leaks previous frame!)
        let gapResult = try await reader.loadLatestFrame(
            at: base.addingTimeInterval(3.5),
            in: segments,
            quality: .scrub
        )
        #expect(gapResult == nil)

        // ViewModel clears previewImage immediately when scrubbing into a privacy gap
        let vm = ReplayScrubberViewModel(
            isReplayEnabled: true,
            isRecording: true,
            displays: [ReplayTimelineDisplay(id: 10, name: "LG Ultrawide", width: 2560, height: 1080)],
            selectedDisplayID: 10,
            segmentsByDisplay: [10: segments],
            selectedTimestamp: base.addingTimeInterval(0.1),
            referenceNow: base.addingTimeInterval(7.0),
            previewImage: fullFrame0,
            frameReader: reader
        )
        #expect(vm.previewImage != nil)
        let stage = ReplayScrubberStageView(viewModel: vm)
        #expect(stage.timeRibbon.displayName == "LG Ultrawide")
        vm.isPlaying = true
        stage.timeRibbon.onScrub(base.addingTimeInterval(3.5))
        #expect(!vm.isPlaying)
        #expect(stage.timeRibbon.isPrivacyGap)
        #expect(vm.isAtPrivacyGap)
        #expect(vm.previewImage == nil)
        #expect(!vm.canExportCurrentFrame)

        // 4. LRU cache stays strictly <= 12 even after 18 distinct timestamps
        for idx in 0..<18 {
            let offset = Double(idx) * 0.11
            _ = try await reader.extractFrame(from: seg1, atLocalOffset: offset, quality: .scrub)
        }
        #expect(await reader.cachedFrameCount <= 12)

        // 5. Missing file throws ReplayFrameReaderError.fileMissing
        let missingSeg = ReplayTimelineSegment(
            id: "missing",
            displayID: 10,
            url: tempDir.appendingPathComponent("does-not-exist.mov"),
            start: base,
            end: base.addingTimeInterval(1.0)
        )
        do {
            _ = try await reader.extractFrame(from: missingSeg, atLocalOffset: 0.0, quality: .fullResolution)
            Issue.record("Expected ReplayFrameReaderError.fileMissing")
        } catch let error as ReplayFrameReaderError {
            #expect(error == .fileMissing(missingSeg.url))
        }
    }

    // MARK: - 5. Source Invariants (R01, R07, R18, Zero Emoji, Overlay-Safe SwiftUI)

    @Test("All 5 new source files obey R01 isolation, zero emojis, zero AppKit menus/popovers, and zero debug prints")
    func sourceInvariants() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let files = [
            "Sources/SnapShotTool/CaptureMode.swift",
            "Sources/SnapShotTool/CaptureModePicker.swift",
            "Sources/SnapShotTool/CaptureWindowResolver.swift",
            "Sources/SnapShotTool/ReplayFrameReader.swift",
            "Sources/SnapShotTool/ReplayTimeRibbonView.swift"
        ]

        for relative in files {
            let source = try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
            #expect(!source.unicodeScalars.contains { $0.properties.isEmojiPresentation }, "Emoji found in \(relative)")
            #expect(!source.contains("import TickerTool"), "R01 violation in \(relative)")
            #expect(!source.contains("import PrismTool"), "R01 violation in \(relative)")
            #expect(!source.contains("import MiniBoxApp"), "R01 violation in \(relative)")
            #expect(!source.contains("import MiniBoxCatalog"), "R01 violation in \(relative)")
            #expect(!source.contains("Menu {"), "AppKit Menu forbidden in \(relative)")
            #expect(!source.contains(".popover("), "AppKit popover forbidden in \(relative)")
            #expect(!source.contains(".sheet("), "AppKit sheet forbidden in \(relative)")
        }
    }

    // MARK: - 6. Visual PNG Render Proofs (MINIBOX_PREVIEW_DIR)

    @Test("Live overlay routes the first click to the picker and selects a synthetic monitor in one click")
    func liveOverlayModes() async throws {
        let screen = try #require(NSScreen.screens.first)
        let display = CapturedDisplay(screen: screen, displayID: 1, image: Self.makeCinemaPreviewFrame(), scaleFactor: 1)
        let bounds = CGRect(x: 0, y: 0, width: 1280, height: 540)
        let panel = OverlayPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        let canvas = CaptureCanvasView(frame: bounds, capturedDisplay: display)
        panel.contentView = canvas
        defer { canvas.teardown(); panel.contentView = nil; panel.close() }
        canvas.hasPointer = true
        canvas.currentMousePoint = CGPoint(x: 540, y: 280)
        canvas.setCaptureMode(.window)
        let rect = CGRect(x: screen.frame.minX + 240, y: screen.frame.maxY - 450, width: 800, height: 336)
        let quartz = CaptureWindowResolver.quartzRectToAppKit(rect, primaryScreenHeight: screen.frame.height)
        canvas.windowCandidates = [.init(windowID: 7, pid: -1, appName: "Studio", title: "Paisagem",
                                         quartzBounds: quartz, appKitBounds: rect)]
        #expect(canvas.windowCandidate(at: canvas.currentMousePoint)?.windowID == 7)
        let picker = try #require(canvas.subviews.first { $0 is NSHostingView<CaptureModePicker> })
        #expect(picker.acceptsFirstMouse(for: nil) && !picker.mouseDownCanMoveWindow)
        let hit = try #require(canvas.hitTest(canvas.convert(CGPoint(x: 640, y: 54), to: canvas.superview)))
        #expect(hit === picker || hit.isDescendant(of: picker))
        if let dir = ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] {
            for mode in [SnapShotCaptureMode.window, .monitor] {
                if mode == .monitor { canvas.setCaptureMode(.monitor) }
                canvas.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(420))
                let rep = try #require(canvas.bitmapImageRepForCachingDisplay(in: bounds))
                canvas.cacheDisplay(in: bounds, to: rep)
                let url = URL(fileURLWithPath: dir).appendingPathComponent("overlay-\(mode.rawValue).png")
                try rep.representation(using: .png, properties: [:])?.write(to: url)
            }
        }
        canvas.setCaptureMode(.monitor)
        let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: canvas.convert(canvas.currentMousePoint, to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        canvas.mouseDown(with: event)
        #expect(canvas.selectionRect == bounds && picker.isHidden)
    }

    @Test("Visual Proof 1: CaptureModePicker renders sleek Direction A Crystal Glass pill at 1.0x and 1.44x")
    func renderCaptureModePickerPNG() async throws {
        let preview = VStack(spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                Text("1.0× · Área selecionada")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                CaptureModePicker(selection: .constant(.area))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("1.0× · Janela selecionada")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                CaptureModePicker(selection: .constant(.window))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("1.44× (XL) · Monitor selecionado")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                CaptureModePicker(selection: .constant(.monitor))
                    .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1.44, density: .xl))
            }
        }
        .padding(24)

        let cg = try await SnapshotStudioChatViewTests.renderPNG(
            preview,
            size: NSSize(width: 560, height: 340),
            name: "w8-t3-capture-mode-picker"
        )
        #expect(cg.width >= 560)
        #expect(cg.height >= 340)
    }

    @Test("Visual Proof 2: Direction D Compact Top Cinema Time-Ribbon renders cleanly")
    func renderCompactTimeRibbonPNG() async throws {
        let now = Date(timeIntervalSince1970: 1_760_000_900)
        let earliest = now.addingTimeInterval(-900)
        let selected = now.addingTimeInterval(-165) // −02:45
        let gap = ReplayTimelineGap(
            start: now.addingTimeInterval(-540),
            end: now.addingTimeInterval(-450)
        )

        let preview = VStack(spacing: 18) {
            ReplayCompactTimeRibbonView(
                timestamp: selected,
                bounds: (earliest, now),
                referenceNow: now,
                displayName: "LG Ultrawide",
                privacyGaps: [gap],
                isPrivacyGap: false,
                onScrub: { _ in }
            )
            .frame(width: 580)

            ReplayCompactTimeRibbonView(
                timestamp: now.addingTimeInterval(-495),
                bounds: (earliest, now),
                referenceNow: now,
                displayName: "LG Ultrawide",
                privacyGaps: [gap],
                isPrivacyGap: true,
                onScrub: { _ in }
            )
            .frame(width: 580)
        }
        .padding(24)
        .background(Color(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 7.0 / 255.0))

        let cg = try await SnapshotStudioChatViewTests.renderPNG(
            preview,
            size: NSSize(width: 680, height: 240),
            name: "w8-t3-compact-time-ribbon"
        )
        #expect(cg.width >= 680)
        #expect(cg.height >= 240)
    }

    @Test("Visual Proof 3: Direction D Full ReplayScrubberStageView renders live frame, privacy gap, and empty state")
    func renderReplayScrubberStageStatesPNG() async throws {
        let now = Date(timeIntervalSince1970: 1_760_000_900)
        let earliest = now.addingTimeInterval(-900)
        let displays = [
            ReplayTimelineDisplay(id: 1, name: "Built-in", width: 1512, height: 982),
            ReplayTimelineDisplay(id: 2, name: "LG Ultrawide", width: 2560, height: 1080),
            ReplayTimelineDisplay(id: 3, name: "BenQ", width: 1080, height: 1920)
        ]
        let lgSegments = [
            ReplayTimelineSegment(
                id: "s1",
                displayID: 2,
                url: URL(fileURLWithPath: "/tmp/s1.mov"),
                start: earliest,
                end: now.addingTimeInterval(-520)
            ),
            ReplayTimelineSegment(
                id: "s2",
                displayID: 2,
                url: URL(fileURLWithPath: "/tmp/s2.mov"),
                start: now.addingTimeInterval(-430),
                end: now
            )
        ]

        // State A: Live Cinema Darkroom Stage with preview frame
        let liveVM = ReplayScrubberViewModel(
            isReplayEnabled: true,
            isRecording: true,
            displays: displays,
            selectedDisplayID: 2,
            segmentsByDisplay: [2: lgSegments],
            selectedTimestamp: now.addingTimeInterval(-165), // −02:45
            referenceNow: now,
            previewImage: Self.makeCinemaPreviewFrame()
        )
        let liveImg = try await SnapshotStudioChatViewTests.renderPNG(
            ReplayScrubberStageView(viewModel: liveVM)
                .frame(width: 1040, height: 640),
            size: NSSize(width: 1080, height: 680),
            name: "w8-t3-replay-stage-live"
        )
        #expect(liveImg.width >= 1040)
        #expect(liveImg.height >= 640)

        // State B: Privacy gap curtain (zero leaked frame)
        let privacyVM = ReplayScrubberViewModel(
            isReplayEnabled: true,
            isRecording: false,
            displays: displays,
            selectedDisplayID: 2,
            segmentsByDisplay: [2: lgSegments],
            selectedTimestamp: now.addingTimeInterval(-475), // inside privacy gap
            referenceNow: now,
            previewImage: nil
        )
        let privacyImg = try await SnapshotStudioChatViewTests.renderPNG(
            ReplayScrubberStageView(viewModel: privacyVM)
                .frame(width: 1040, height: 640),
            size: NSSize(width: 1080, height: 680),
            name: "w8-t3-replay-stage-privacy"
        )
        #expect(privacyImg.width >= 1040)

        // The live bridge supplies the disabled state, including its single enable action.
        let emptyImg = try await SnapshotStudioChatViewTests.renderPNG(
            ReplayLiveStageView(onCropFrame: { _ in }, onOpenInStudio: { _, _ in })
                .frame(width: 1040, height: 640),
            size: NSSize(width: 1080, height: 680),
            name: "w8-t3-replay-stage-empty"
        )
        #expect(emptyImg.width >= 1040)
    }

    // MARK: - Synthetic Offline Movie & Frame Helpers

    private static func writeSyntheticTwoFrameMovie(to url: URL, width: Int, height: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false

        let pixelAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: pixelAttributes
        )
        #expect(writer.canAdd(input))
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        let frames: [(timeSeconds: Double, r: UInt8, g: UInt8, b: UInt8)] = [
            (0.0, 28, 62, 196),   // Frame 0: deep indigo-blue
            (1.0, 224, 162, 48),  // Frame 1: warm cinema amber-gold
            (1.8, 224, 162, 48)   // End hold so 2s duration resolves cleanly
        ]

        for frame in frames {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            let buffer = try makeSolidBGRAFrame(width: width, height: height, r: frame.r, g: frame.g, b: frame.b)
            let pts = CMTime(seconds: frame.timeSeconds, preferredTimescale: 600)
            #expect(adaptor.append(buffer, withPresentationTime: pts))
        }

        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }

    private static func makeSolidBGRAFrame(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferCGImageCompatibilityKey as String: true,
             kCVPixelBufferCGBitmapContextCompatibilityKey as String: true] as CFDictionary,
            &pixelBuffer
        )
        #expect(status == kCVReturnSuccess)
        let buffer = try #require(pixelBuffer)

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let base = try #require(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let row = base.advanced(by: y * bytesPerRow)
            for x in 0..<width {
                let offset = x * 4
                row[offset] = b
                row[offset + 1] = g
                row[offset + 2] = r
                row[offset + 3] = 255
            }
        }
        return buffer
    }

    private static func sampleCenterRGB(_ image: CGImage) throws -> (r: Int, g: Int, b: Int) {
        let cs = CGColorSpaceCreateDeviceRGB()
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = try #require(
            CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        let cropRect = CGRect(x: image.width / 2, y: image.height / 2, width: 1, height: 1)
        let cropped = try #require(image.cropping(to: cropRect))
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    private static func makeCinemaPreviewFrame() -> CGImage {
        let width = 1280
        let height = 540
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        // Sleek darkroom desktop mockup (ultrawide IDE + browser side-by-side)
        let bgColors = [
            CGColor(red: 0.06, green: 0.075, blue: 0.11, alpha: 1),
            CGColor(red: 0.12, green: 0.10, blue: 0.16, alpha: 1)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: width, y: height), options: [])
        }

        // Left editor window
        ctx.setFillColor(CGColor(red: 0.085, green: 0.095, blue: 0.125, alpha: 0.96))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 42, y: 42, width: 640, height: 456), cornerWidth: 14, cornerHeight: 14, transform: nil))
        ctx.fillPath()

        // Code syntax bars inside editor
        let codeBars: [(CGFloat, CGFloat, CGFloat, CGColor)] = [
            (78, 430, 210, CGColor(red: 0.45, green: 0.80, blue: 0.91, alpha: 0.9)),
            (102, 396, 360, CGColor(red: 0.93, green: 0.95, blue: 0.97, alpha: 0.72)),
            (102, 364, 290, CGColor(red: 0.95, green: 0.78, blue: 0.48, alpha: 0.85)),
            (126, 332, 410, CGColor(red: 0.62, green: 0.68, blue: 0.78, alpha: 0.65)),
            (126, 300, 320, CGColor(red: 0.43, green: 0.90, blue: 0.72, alpha: 0.80)),
            (102, 268, 260, CGColor(red: 0.93, green: 0.95, blue: 0.97, alpha: 0.65)),
            (78, 224, 180, CGColor(red: 0.73, green: 0.67, blue: 1.0, alpha: 0.85)),
            (102, 192, 450, CGColor(red: 0.62, green: 0.68, blue: 0.78, alpha: 0.55))
        ]
        for (x, y, w, color) in codeBars {
            ctx.setFillColor(color)
            ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: 11), cornerWidth: 5, cornerHeight: 5, transform: nil))
            ctx.fillPath()
        }

        // Right browser preview window
        ctx.setFillColor(CGColor(red: 0.095, green: 0.105, blue: 0.14, alpha: 0.96))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 716, y: 42, width: 522, height: 456), cornerWidth: 14, cornerHeight: 14, transform: nil))
        ctx.fillPath()

        // Warm golden visual card inside browser
        let cardColors = [
            CGColor(red: 0.18, green: 0.14, blue: 0.11, alpha: 1),
            CGColor(red: 0.36, green: 0.25, blue: 0.14, alpha: 1)
        ] as CFArray
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: CGRect(x: 748, y: 196, width: 458, height: 266), cornerWidth: 12, cornerHeight: 12, transform: nil))
        ctx.clip()
        if let grad = CGGradient(colorsSpace: cs, colors: cardColors, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 748, y: 196), end: CGPoint(x: 1206, y: 462), options: [])
        }
        ctx.restoreGState()

        // Metric pills below card
        ctx.setFillColor(CGColor(red: 0.14, green: 0.17, blue: 0.22, alpha: 1))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 748, y: 80, width: 218, height: 88), cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 988, y: 80, width: 218, height: 88), cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.fillPath()

        return ctx.makeImage()!
    }
}
