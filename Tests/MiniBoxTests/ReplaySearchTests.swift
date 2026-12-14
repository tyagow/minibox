@preconcurrency import AVFoundation
import CoreGraphics
import CoreText
import Darwin
import Foundation
import MiniBoxCore
import SwiftUI
import Testing
@testable import SnapShotTool

/// Synthetic screens with invented text. Nothing here reads the real screen or the real Replay cache.
enum ReplaySearchFixtures {
    static let base = Date(timeIntervalSince1970: 1_800_000_000)
    static let now = base.addingTimeInterval(600)

    static func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("minibox.test.replaysearch.\(UUID().uuidString)", isDirectory: true)
    }

    static let dark = CGColor(srgbRed: 0.09, green: 0.10, blue: 0.12, alpha: 1)
    static let light = CGColor(srgbRed: 0.97, green: 0.97, blue: 0.96, alpha: 1)
    static let white = CGColor(srgbRed: 0.92, green: 0.93, blue: 0.94, alpha: 1)
    static let black = CGColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1)
    static let red = CGColor(srgbRed: 1, green: 0.27, blue: 0.23, alpha: 1)

    /// A screen with these lines of text drawn on it, top to bottom.
    static func frame(_ lines: [(String, CGColor)], background: CGColor = dark, width: Int = 1280, height: Int = 800,
                      top: CGFloat = 70) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(background)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 30, nil)
        var y = CGFloat(height) - top
        for (text, color) in lines {
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            context.textPosition = CGPoint(x: 60, y: y)
            CTLineDraw(line, context)
            y -= 58
        }
        return context.makeImage()!
    }

    static func context(_ bundle: String, _ app: String, _ title: String) -> ReplayWindowContext {
        ReplayWindowContext(bundleID: bundle, appName: app, windowTitle: title)
    }

    struct Scene {
        let display: String
        let offset: TimeInterval
        let context: ReplayWindowContext
        let lines: [(String, CGColor)]
        var background: CGColor = dark
    }

    static let terminal = ("com.apple.Terminal", "Terminal")
    static let chrome = ("com.google.Chrome", "Google Chrome")

    /// Ten minutes on two screens, with the moments the example sentences look for and lookalikes that must lose.
    static let scenes: [Scene] = [
        Scene(display: "A", offset: 0, context: context(terminal.0, terminal.1, "zsh — minibox"),
              lines: [("$ swift build", white), ("Compiling MiniBox", white), ("Build complete!", white)]),
        Scene(display: "B", offset: 30, context: context(chrome.0, chrome.1, "TypeError — Stack Overflow"),
              lines: [("TypeError: undefined is not a function", black), ("Asked 3 years ago", black)], background: light),
        Scene(display: "A", offset: 60, context: context(chrome.0, chrome.1, "Open a pull request · tyagow/minibox — GitHub"),
              lines: [("Open a pull request", black), ("tyagow/minibox", black), ("feat: replay search", black), ("Create pull request", black)],
              background: light),
        Scene(display: "B", offset: 90, context: context("com.apple.Notes", "Notes", "Lista de compras"),
              lines: [("Lista de compras", black), ("Preço do pão R$ 8,00", black)], background: light),
        Scene(display: "A", offset: 120, context: context(chrome.0, chrome.1, "Hotel Copacabana — Booking"),
              lines: [("Hotel Copacabana Palace", black), ("Diária R$ 1.299,90", black), ("Café da manhã incluído", black)],
              background: light),
        Scene(display: "B", offset: 150, context: context(chrome.0, chrome.1, "Planilha de horas — Google Sheets"),
              lines: [("Planilha de horas", black), ("Segunda 8h", black), ("Terça 7h", black)], background: light),
        Scene(display: "A", offset: 180, context: context(terminal.0, terminal.1, "zsh — build"),
              lines: [("$ swift build", white), ("error: build failed with 3 errors", red), ("note: see the log above", white)]),
        Scene(display: "B", offset: 270, context: context(terminal.0, terminal.1, "zsh — disk"),
              lines: [("$ df -h", white), ("Disk almost full: 2 GB free", red)]),
        Scene(display: "A", offset: 300, context: context("com.apple.iWork.Numbers", "Numbers", "Orçamento 2027"),
              lines: [("Orçamento anual", black), ("Despesas de marketing 12.000", black), ("Total previsto 48.500", black)],
              background: light),
        Scene(display: "A", offset: 360, context: context(chrome.0, chrome.1, "Teatro Municipal — Ingressos"),
              lines: [("Teatro Municipal", black), ("Escolha seu assento", black)], background: light),
        Scene(display: "B", offset: 390, context: context("com.tinyspeck.slackmacgap", "Slack", "geral"),
              lines: [("Alguém viu o deploy de hoje?", black)], background: light),
        Scene(display: "A", offset: 480, context: context(chrome.0, chrome.1, "Notícias do dia"),
              lines: [("Mercado fecha em alta", black), ("Dólar cai pela terceira vez", black)], background: light),
        Scene(display: "B", offset: 560, context: context(terminal.0, terminal.1, "zsh"),
              lines: [("$ git status", white), ("On branch main", white)])
    ]

    /// Movie of a display at a time: one every 30 s, like the recorder.
    static func segmentID(_ display: String, _ offset: TimeInterval) -> UUID {
        let bucket = Int(offset / 30)
        let hex = String(format: "%012x", bucket)
        return UUID(uuidString: (display == "A" ? "AAAAAAAA" : "BBBBBBBB") + "-0000-0000-0000-" + hex)!
    }

    /// Reads every scene through the real indexer and the real Vision text reader, two frames each.
    static func library(at folder: URL = folder(), recognizer: ReplayTextRecognizing = ReplayVisionTextRecognizer()) async -> ReplaySearchLibrary {
        let library = ReplaySearchLibrary(root: folder)
        let indexer = ReplayTextIndexer(recognizer: recognizer, pause: .zero)
        var latest: [UUID: ReplaySearchMoment] = [:]
        var segments: [UUID: ReplaySearchSegmentRef] = [:]
        for scene in scenes {
            let image = frame(scene.lines, background: scene.background)
            for step in [0.0, 2.0] {
                let offset = scene.offset + step
                let segment = segmentID(scene.display, offset)
                let start = base.addingTimeInterval(Double(Int(offset / 30) * 30))
                segments[segment] = ReplaySearchSegmentRef(id: segment, displayID: scene.display, start: start, end: start.addingTimeInterval(30))
                if let moment = await indexer.index(.init(image: image, time: base.addingTimeInterval(offset)), display: scene.display,
                                                    displayName: scene.display == "A" ? "Studio Display" : "MacBook",
                                                    segment: segment, context: scene.context, blocked: ReplaySettings().blockedBundleIDs) {
                    latest[moment.id] = moment
                }
            }
        }
        for ref in segments.values.sorted(by: { $0.start < $1.start }) {
            await library.commit(Array(latest.values), segment: ref)
        }
        return library
    }
}

@Suite(.serialized)
struct ReplaySearchTests {
    // MARK: Example sentences

    @Test func exampleSentencesFindTheRightMomentFirst() async throws {
        let library = await ReplaySearchFixtures.library()
        let now = ReplaySearchFixtures.now
        func top(_ query: String) async -> ReplaySearchResult? {
            await library.search(query, now: now).results.first
        }
        let cases: [(String, String, String)] = [
            ("aquele erro vermelho no terminal", "zsh — build", "error: build failed with 3 errors"),
            ("quando abri o PR do minibox", "Open a pull request · tyagow/minibox — GitHub", "minibox"),
            ("o preço que vi no site", "Hotel Copacabana — Booking", "Diária R$ 1.299,90"),
            ("planilha com orçamento", "Orçamento 2027", "Orçamento anual"),
            ("há 2 minutos no Chrome", "Notícias do dia", ""),
            ("agora há pouco", "zsh", ""),
            ("há 3 minutos", "geral", ""),
            ("antes do Teatro", "Orçamento 2027", ""),
            // Typos, missing accents and English.
            ("erro vermleho no termnal", "zsh — build", "error"),
            ("planilah com orcamneto", "Orçamento 2027", ""),
            ("red error in the terminal", "zsh — build", "error"),
            ("budget spreadsheet", "Orçamento 2027", "")
        ]
        for (query, title, words) in cases {
            let result = try #require(await top(query), "nothing for “\(query)”")
            #expect(result.windowTitle == title, "“\(query)” → \(result.windowTitle)")
            if !words.isEmpty { #expect(result.excerpt.contains(words) || words == "error" && result.excerpt.lowercased().contains("error"), "“\(query)” → \(result.excerpt)") }
        }
    }

    @Test func resultPointsAtTheExactFrameAndMarksTheWords() async throws {
        let library = await ReplaySearchFixtures.library()
        let result = try #require(await library.search("erro vermelho no terminal", now: ReplaySearchFixtures.now).results.first)
        #expect(result.time == ReplaySearchFixtures.base.addingTimeInterval(180))
        #expect(result.displayID == "A")
        let box = try #require(result.box)
        // The red line is the second line from the top.
        #expect(box.rect.minY > 0.1 && box.rect.maxY < 0.3)
        #expect(!result.marks.isEmpty)
        let marked = result.marks.map { mark in String(Array(result.excerpt)[mark]) }
        #expect(marked.contains { $0.lowercased().hasPrefix("error") })
        #expect(result.thumbnail != nil)
    }

    @Test func redLineIsReadAsRed() async throws {
        let image = ReplaySearchFixtures.frame([("all good", ReplaySearchFixtures.white), ("error: build failed", ReplaySearchFixtures.red)])
        let pixels = try #require(ReplayFramePixels(image))
        let lines = ReplayVisionTextRecognizer().recognize(image, bands: [0...1])
        let red = try #require(lines.first { $0.text.contains("failed") })
        let plain = try #require(lines.first { $0.text.contains("good") })
        #expect(pixels.tint(of: red.box) == .red)
        #expect(pixels.tint(of: plain.box) == .none)
    }

    // MARK: Changed regions only

    @Test func onlyChangedBandsAreReadAgain() async throws {
        let recognizer = CountingRecognizer()
        let indexer = ReplayTextIndexer(recognizer: recognizer, pause: .zero)
        let context = ReplaySearchFixtures.context("com.apple.Terminal", "Terminal", "zsh")
        let first = ReplaySearchFixtures.frame([("$ make", ReplaySearchFixtures.white)])
        let second = ReplaySearchFixtures.frame([("$ make", ReplaySearchFixtures.white), ("done in 2s", ReplaySearchFixtures.white)])
        let segment = UUID()
        for (index, image) in [first, first, second].enumerated() {
            _ = await indexer.index(.init(image: image, time: ReplaySearchFixtures.base.addingTimeInterval(Double(index) * 2)),
                                    display: "A", displayName: "A", segment: segment, context: context, blocked: [])
        }
        let calls = recognizer.calls()
        #expect(calls.count == 2, "unchanged frame must not be read: \(calls)")
        let band = try #require(calls.last?.first)
        #expect(band.upperBound - band.lowerBound < 0.3, "only the new line's band: \(band)")
        let stats = await indexer.stats
        #expect(stats.unchanged == 1 && stats.recognized == 2)
    }

    // MARK: Privacy

    @Test func excludedAppsAndSecureInputAreNeverIndexed() async throws {
        let indexer = ReplayTextIndexer(recognizer: ReplayVisionTextRecognizer(), pause: .zero)
        let image = ReplaySearchFixtures.frame([("Cofre pessoal", ReplaySearchFixtures.white), ("banco itau conta 1234", ReplaySearchFixtures.white)])
        let blocked = ReplaySettings().blockedBundleIDs.union(["com.example.diary"])
        let contexts = [
            ReplaySearchFixtures.context("com.1password.1password", "1Password", "Cofre"),
            ReplaySearchFixtures.context("com.example.diary", "Diário", "Hoje"),
            ReplayWindowContext(bundleID: "", appName: "", windowTitle: "", isPrivate: true),
            ReplayWindowContext(bundleID: "com.apple.Safari", appName: "Safari", windowTitle: "Entrar", isSecureInput: true)
        ]
        for (index, context) in contexts.enumerated() {
            let moment = await indexer.index(.init(image: image, time: ReplaySearchFixtures.base.addingTimeInterval(Double(index))),
                                             display: "A", displayName: "A", segment: UUID(), context: context, blocked: blocked)
            #expect(moment == nil, "\(context.bundleID) was indexed")
        }
        #expect(await indexer.stats.skippedPrivate == 4)
        // The sampler never stores a private app's name or title.
        let timeline = ReplayContextTimeline()
        timeline.record(ReplayWindowContext(bundleID: "", appName: "", windowTitle: "", isPrivate: true), display: "A", at: ReplaySearchFixtures.base)
        #expect(timeline.context(display: "A", at: ReplaySearchFixtures.base)?.appName == "")
    }

    @Test func secretsAreMaskedBeforeStoring() {
        #expect(ReplaySearchText.redact("senha: hunter2pass") == "senha: ••••")
        #expect(ReplaySearchText.redact("password = Tr0ub4dor&3") == "password = ••••")
        #expect(ReplaySearchText.redact("API_KEY=sk-live-abcdef1234567890XYZ") == "API_KEY=••••")
        #expect(ReplaySearchText.redact("export GITHUB_TOKEN=ghp_A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8") == "export GITHUB_TOKEN=••••")
        #expect(ReplaySearchText.redact("Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N") == "Authorization: Bearer ••••")
        #expect(ReplaySearchText.redact("cartão 4111 1111 1111 1111 vence 12/29") == "cartão •••• vence 12/29")
        #expect(ReplaySearchText.redact("••••••••") == nil)
        #expect(ReplaySearchText.redact("Senha ••••••••••") == "Senha ••••")
        #expect(ReplaySearchText.redact("session a8F3kQ9zL2xV7bN1mC4tR6yW") == "session ••••")
        // Ordinary text stays whole.
        #expect(ReplaySearchText.redact("error: build failed with 3 errors") == "error: build failed with 3 errors")
        #expect(ReplaySearchText.redact("Diária R$ 1.299,90") == "Diária R$ 1.299,90")
        #expect(ReplaySearchText.redact("ReplaySearchLibraryTests passed") == "ReplaySearchLibraryTests passed")
    }

    @Test func secretOnScreenNeverReachesTheIndex() async throws {
        let folder = ReplaySearchFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ReplaySearchLibrary(root: folder)
        let indexer = ReplayTextIndexer(recognizer: ReplayVisionTextRecognizer(), pause: .zero)
        let image = ReplaySearchFixtures.frame([("deploy config", ReplaySearchFixtures.white),
                                                ("API_KEY=sk-live-Zx81Qw72Er63Ty54Ui", ReplaySearchFixtures.white),
                                                ("senha: pinguim2027", ReplaySearchFixtures.white)])
        let segment = UUID()
        let moment = try #require(await indexer.index(.init(image: image, time: ReplaySearchFixtures.base), display: "A", displayName: "A",
                                                      segment: segment, context: ReplaySearchFixtures.context("com.apple.Terminal", "Terminal", "zsh"),
                                                      blocked: []))
        await library.commit([moment], segment: .init(id: segment, displayID: "A", start: ReplaySearchFixtures.base, end: ReplaySearchFixtures.base.addingTimeInterval(30)))
        await library.flush()
        let stored = try String(decoding: Data(contentsOf: library.fileURL), as: UTF8.self)
        let text = moment.lines.map(\.text).joined(separator: "\n")
        #expect(text.contains("deploy config"))
        for secret in ["Zx81Qw72Er63Ty54Ui", "sk-live", "pinguim2027"] {
            #expect(!text.contains(secret), "\(secret) in \(text)")
            #expect(!stored.contains(secret))
        }
        #expect(await library.search("pinguim2027", now: ReplaySearchFixtures.base).results.isEmpty)
    }

    // MARK: Retention

    @Test func evictedMoviesTakeTheirWordsAndPicturesWithThem() async throws {
        let folder = ReplaySearchFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = await ReplaySearchFixtures.library(at: folder)
        let now = ReplaySearchFixtures.now
        #expect(await library.search("pull request minibox", now: now).results.first != nil)
        let all = await library.indexedSegments
        // The first 150 s of display A leave the disk.
        let evicted = Set((0..<5).map { ReplaySearchFixtures.segmentID("A", Double($0) * 30) })
        await library.retain(live: all.subtracting(evicted))
        #expect(await library.search("pull request minibox", now: now).results.isEmpty)
        #expect(await library.search("Copacabana", now: now).results.isEmpty)
        let moments = await library.moments
        #expect(!moments.contains { $0.segments.contains(where: evicted.contains) })
        #expect(!moments.flatMap(\.thumbnails).contains { evicted.contains($0.segment) })
        #expect(!moments.flatMap(\.lines).contains { $0.segments.contains(where: evicted.contains) })
        // Later moments are still found, and the file on disk forgets the old words too.
        #expect(await library.search("erro vermelho no terminal", now: now).results.first?.windowTitle == "zsh — build")
        await library.flush()
        let stored = try String(decoding: Data(contentsOf: library.fileURL), as: UTF8.self)
        #expect(!stored.contains("Copacabana"))
        // Safe to run twice.
        await library.retain(live: all.subtracting(evicted))
        #expect(await library.moments.count == moments.count)
    }

    @Test @MainActor func serviceDropsEvictedMoviesAndWipesWhenTurnedOff() async throws {
        let folder = ReplaySearchFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: "minibox.test.replaysearch.\(UUID().uuidString)"))
        let service = ReplaySearchService(root: folder, defaults: defaults, runsInBackground: false,
                                          indexer: ReplayTextIndexer(recognizer: ReplayVisionTextRecognizer(), pause: .zero))
        #expect(service.isEnabled)
        let first = UUID(), second = UUID()
        let image = ReplaySearchFixtures.frame([("Orçamento anual", ReplaySearchFixtures.white)])
        for (segment, offset) in [(first, 0.0), (second, 30.0)] {
            let moments = await ReplayTextIndexer(recognizer: ReplayVisionTextRecognizer(), pause: .zero)
                .index(.init(image: image, time: ReplaySearchFixtures.base.addingTimeInterval(offset)), display: "A", displayName: "A",
                       segment: segment, context: ReplaySearchFixtures.context("com.apple.iWork.Numbers", "Numbers", "Plano \(Int(offset))"), blocked: [])
            await service.library.commit([try #require(moments)], segment: .init(id: segment, displayID: "A",
                start: ReplaySearchFixtures.base.addingTimeInterval(offset), end: ReplaySearchFixtures.base.addingTimeInterval(offset + 30)))
        }
        #expect(await service.library.moments.count == 2)
        let survivor = ReplaySegment(id: second, displayID: "A", url: folder.appendingPathComponent("b.mov"),
                                     start: ReplaySearchFixtures.base.addingTimeInterval(30), end: ReplaySearchFixtures.base.addingTimeInterval(60), bytes: 1)
        await service.sync([survivor])
        #expect(await service.library.moments.map(\.windowTitle) == ["Plano 30"])

        await service.library.flush()
        var info = stat()
        #expect(stat(service.library.fileURL.path, &info) == 0)
        #expect(info.st_mode & 0o777 == 0o600)
        #expect(stat(service.library.folder.path, &info) == 0)
        #expect(info.st_mode & 0o777 == 0o700)

        await service.setEnabled(false)
        #expect(!FileManager.default.fileExists(atPath: service.library.folder.path))
        #expect(await service.library.moments.isEmpty)
        #expect(defaults.bool(forKey: ReplaySearchService.enabledKey) == false)
    }

    @Test func indexSurvivesARelaunchAndForgetsBrokenFiles() async throws {
        let folder = ReplaySearchFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = await ReplaySearchFixtures.library(at: folder)
        await library.flush()
        let reopened = ReplaySearchLibrary(root: folder)
        await reopened.load()
        #expect(await reopened.moments.count == (await library.moments.count))
        try Data("broken".utf8).write(to: reopened.fileURL)
        let again = ReplaySearchLibrary(root: folder)
        await again.load()
        #expect(await again.moments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: again.fileURL.path))
    }

    // MARK: Movies

    @Test func readsTextFromARecordedMovie() async throws {
        let folder = ReplaySearchFixtures.folder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("segment.mov")
        let frames = [
            ReplaySearchFixtures.frame([("Inbox zero", ReplaySearchFixtures.white)]),
            ReplaySearchFixtures.frame([("Inbox zero", ReplaySearchFixtures.white), ("Fatura de dezembro vence amanhã", ReplaySearchFixtures.white)])
        ]
        try await MovieWriter.write(frames, secondsEach: 3, to: url)
        let segment = ReplaySegment(displayID: "A", url: url, start: ReplaySearchFixtures.base, end: ReplaySearchFixtures.base.addingTimeInterval(6), bytes: 1)
        let timeline = ReplayContextTimeline()
        timeline.record(ReplaySearchFixtures.context("com.apple.mail", "Mail", "Caixa de entrada"), display: "A", at: ReplaySearchFixtures.base)
        let indexer = ReplayTextIndexer(recognizer: ReplayVisionTextRecognizer(), pause: .zero)
        let moments = await indexer.index(segment: segment, displayName: "A", contexts: timeline, blocked: [])
        let moment = try #require(moments.first)
        #expect(moment.appName == "Mail")
        let invoice = try #require(moment.lines.first { $0.text.contains("Fatura") })
        #expect(invoice.first.timeIntervalSince(ReplaySearchFixtures.base) >= 2.5)
        let library = ReplaySearchLibrary(root: folder)
        await library.commit(moments, segment: .init(id: segment.id, displayID: "A", start: segment.start, end: segment.end))
        #expect(await library.search("invoice", now: segment.end).results.first?.excerpt.contains("Fatura") == true)
    }

    // MARK: Meaning

    @Test func wordsCloseInMeaningFindAMomentWithoutTheSameWords() async throws {
        let library = ReplaySearchLibrary(root: ReplaySearchFixtures.folder())
        let segment = UUID()
        let time = ReplaySearchFixtures.base
        let line = ReplaySearchLine(text: "Dog walker schedule for Tuesday", box: .init(x: 0.1, y: 0.1, width: 0.5, height: 0.03), tint: .none,
                                    hasPrice: false, first: time, last: time, firstSegment: segment, segments: [segment])
        let moment = ReplaySearchMoment(id: UUID(), displayID: "A", displayName: "A", bundleID: "com.apple.Notes", appName: "Notes",
                                        windowTitle: "Semana", start: time, end: time, segments: [segment], lines: [line], thumbnails: [],
                                        vector: nil, vectorLanguage: nil)
        await library.commit([moment], segment: .init(id: segment, displayID: "A", start: time, end: time.addingTimeInterval(30)))
        #expect(await library.search("passeador de cachorro", now: time).results.isEmpty)
        let found = await library.search("passeador de cachorro", now: time, semantic: StubMeaning()).results.first
        #expect(found?.excerpt == "Dog walker schedule for Tuesday")
        #expect(found?.marks.isEmpty == false)
    }

    @Test(.enabled(if: ReplayNaturalLanguageModel.shared.vector(for: "teste") != nil))
    func onDeviceSentenceMeaningIsReadyAndNormalized() throws {
        let model = ReplayNaturalLanguageModel.shared
        let error = try #require(model.vector(for: "the build failed with a compiler error"))
        let length = sqrt(error.vector.reduce(Float(0)) { $0 + $1 * $1 })
        #expect(abs(length - 1) < 0.01)
        let wanted = model.queryVectors(for: "compilation error")
        let other = try #require(model.vector(for: "a sunny beach holiday with friends"))
        func similarity(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }
        if let query = wanted[error.language], other.language == error.language {
            #expect(similarity(query, error.vector) > similarity(query, other.vector))
        }
    }

    // MARK: Reading the sentence

    @Test func readsTimeAppsAndAnchors() {
        let twoMinutes = ReplaySearchQuery.parse("há 2 minutos no Chrome")
        #expect(twoMinutes.time == .around(120, tolerance: 42))
        #expect(twoMinutes.apps.map(\.family.name) == ["Chrome"])
        #expect(twoMinutes.concepts.isEmpty)
        #expect(ReplaySearchQuery.parse("3 minutes ago").time == .around(180, tolerance: 63))
        #expect(ReplaySearchQuery.parse("faz 5min").time == .around(300, tolerance: 105))
        #expect(ReplaySearchQuery.parse("nos últimos 10 minutos").time == .within(600))
        #expect(ReplaySearchQuery.parse("agora há pouco no slack").time == .around(75, tolerance: 150))
        let anchor = ReplaySearchQuery.parse("o que vi antes do Teatro")
        #expect(anchor.anchor?.isBefore == true)
        #expect(anchor.anchor?.concepts.map(\.word) == ["teatro"])
        #expect(anchor.concepts.isEmpty)
        let error = ReplaySearchQuery.parse("aquele erro vermelho no terminal")
        #expect(error.concepts.map(\.word) == ["erro", "vermelho"])
        #expect(error.concepts.last?.signal == .tint(.red))
        #expect(error.apps.first?.isExplicit == true)
        let pr = ReplaySearchQuery.parse("quando abri o PR do minibox")
        #expect(pr.wantsFirstAppearance)
        #expect(pr.concepts.map(\.word) == ["pr", "minibox"])
        #expect(ReplaySearchQuery.parse("o preço que vi no site").concepts.first?.signal == .price)
    }

    @Test func typosAreForgiven() {
        func distance(_ a: String, _ b: String) -> Int { ReplaySearchText.distance(Array(a.utf8), Array(b.utf8), limit: 3) }
        #expect(distance("orcamneto", "orcamento") == 1)
        #expect(distance("orcamneto", "orcamentos") == 2)
        #expect(distance("minibox", "status") == 4)
        #expect(distance("termnial", "terminal") == 1)
        #expect(distance("vermleho", "vermelho") == 1)
        #expect(ReplaySearchText.fold("ORÇAMENTO Já") == "orcamento ja")
    }

    // MARK: Speed

    /// A full hour of three screens: 540 moments, about 32 000 lines. Every example query must answer quickly.
    @Test func queriesStayFastOnAFullRetentionWindow() async throws {
        let library = ReplaySearchLibrary(root: ReplaySearchFixtures.folder())
        var generator = SeededWords(seed: 7)
        let start = ReplaySearchFixtures.base
        var moments: [ReplaySearchMoment] = []
        let apps = [("com.apple.Terminal", "Terminal"), ("com.google.Chrome", "Google Chrome"), ("com.apple.iWork.Numbers", "Numbers"),
                    ("com.tinyspeck.slackmacgap", "Slack"), ("com.apple.dt.Xcode", "Xcode")]
        for index in 0..<540 {
            let display = ["A", "B", "C"][index % 3]
            let time = start.addingTimeInterval(Double(index / 3) * 20)
            let segment = UUID()
            let app = apps[index % apps.count]
            var lines: [ReplaySearchLine] = []
            for row in 0..<60 {
                let text = generator.sentence()
                lines.append(ReplaySearchLine(text: text, box: .init(x: 0.05, y: Double(row) / 60, width: 0.6, height: 0.012),
                                              tint: row == 7 ? .red : .none, hasPrice: row == 9, first: time, last: time.addingTimeInterval(18),
                                              firstSegment: segment, segments: [segment]))
            }
            moments.append(ReplaySearchMoment(id: UUID(), displayID: display, displayName: display, bundleID: app.0, appName: app.1,
                                              windowTitle: generator.sentence(), start: time, end: time.addingTimeInterval(18), segments: [segment],
                                              lines: lines, thumbnails: [], vector: nil, vectorLanguage: nil))
        }
        await library.commit(moments, segment: .init(id: UUID(), displayID: "A", start: start, end: start.addingTimeInterval(3600)))
        let lineCount = await library.lineCount
        #expect(lineCount == 32_400)
        let now = start.addingTimeInterval(3600)
        var report: [String] = []
        var worst = 0.0
        for query in ReplaySearchModel.examples + ["quando abri o PR do minibox", "antes do Teatro", "erro vermleho no termnal", "agora há pouco"] {
            _ = await library.search(query, now: now)
            let began = DispatchTime.now().uptimeNanoseconds
            let runs = 5
            for _ in 0..<runs { _ = await library.search(query, now: now) }
            let ms = Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000 / Double(runs)
            worst = max(worst, ms)
            report.append(String(format: "%@: %.1f ms", query, ms))
        }
        print("REPLAY_SEARCH_LATENCY lines=\(lineCount) vocabulary=\(await library.corpus.vocabulary.count) worst=\(String(format: "%.1f", worst)) ms\n" + report.joined(separator: "\n"))
        // Debug builds run several times slower than the app; the release target is 50 ms.
        #expect(worst < 250)
    }

    /// What one frame costs to read: full frame versus only the band that changed. Prints the numbers.
    @Test func indexingCostPerFrame() async throws {
        let indexer = ReplayTextIndexer(recognizer: ReplayVisionTextRecognizer(), pause: .zero)
        let context = ReplaySearchFixtures.context("com.apple.Terminal", "Terminal", "zsh")
        var lines: [(String, CGColor)] = (0..<10).map { ("linha \($0): compilando módulo \($0 * 7) de 70", ReplaySearchFixtures.white) }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let cpuBefore = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        let wallBefore = DispatchTime.now().uptimeNanoseconds
        var perFrame: [Double] = []
        let segment = UUID()
        for index in 0..<12 {
            if index % 3 == 2 { lines.append(("nova linha \(index): teste passou", ReplaySearchFixtures.white)) }
            let image = ReplaySearchFixtures.frame(Array(lines.suffix(12)), width: 1440, height: 900, top: 60)
            let began = DispatchTime.now().uptimeNanoseconds
            _ = await indexer.index(.init(image: image, time: ReplaySearchFixtures.base.addingTimeInterval(Double(index) * 2)),
                                    display: "A", displayName: "A", segment: segment, context: context, blocked: [])
            perFrame.append(Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000)
        }
        getrusage(RUSAGE_SELF, &usage)
        let cpuAfter = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        let wall = Double(DispatchTime.now().uptimeNanoseconds - wallBefore) / 1e9
        let stats = await indexer.stats
        let full = perFrame[0]
        let rest = perFrame.dropFirst()
        print(String(format: "REPLAY_INDEX_COST frames=%d full=%.0f ms mean_after=%.0f ms max_after=%.0f ms unchanged=%d recognized=%d band_share=%.2f cpu=%.2f s wall=%.2f s",
                     stats.frames, full, rest.reduce(0, +) / Double(rest.count), rest.max() ?? 0, stats.unchanged, stats.recognized,
                     stats.bandCoverage / Double(max(1, stats.recognized)), cpuAfter - cpuBefore, wall))
        #expect(stats.unchanged >= 3)
    }

    // MARK: Panel

    @Test @MainActor func panelModelDebouncesAndMovesWithTheArrows() async throws {
        let library = await ReplaySearchFixtures.library()
        let model = ReplaySearchModel(library: library, now: { ReplaySearchFixtures.now })
        model.query = "ter"
        model.query = "terminal"
        await model.settle()
        #expect(model.answered == "terminal")
        #expect(model.results.count >= 2)
        let first = model.selected?.id
        model.move(1)
        #expect(model.selected?.id != first)
        model.move(-1)
        #expect(model.selected?.id == first)
        model.move(-1)
        #expect(model.selected?.id == first)
        #expect(model.summary.hasSuffix("momentos"))
        model.reset()
        #expect(model.results.isEmpty && model.summary == "Tudo fica neste Mac")
    }

    @Test func searchPanelSourceUsesSharedTokens() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["ReplaySearchPanel.swift", "ReplaySearchService.swift", "ReplaySearchEngine.swift", "ReplayTextIndexer.swift"] {
            let source = try String(contentsOf: root.appendingPathComponent("Sources/SnapShotTool/\(name)"), encoding: .utf8)
            #expect(!source.contains(".spring("), "\(name) uses a raw spring")
            #expect(!source.contains("URLSession"), "\(name) touches the network")
            #expect(!source.contains("MiniBoxAIRunner"), "\(name) calls a model provider")
        }
    }

    /// Writes the panel pictures. Runs only with `MINIBOX_REPLAY_SEARCH_RENDER_DIR` set.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINIBOX_REPLAY_SEARCH_RENDER_DIR"] != nil)) @MainActor
    func pictures() async throws {
        let dir = try #require(ProcessInfo.processInfo.environment["MINIBOX_REPLAY_SEARCH_RENDER_DIR"])
        setenv("MINIBOX_PREVIEW_DIR", dir, 1)
        let library = await ReplaySearchFixtures.library()
        let outcome = await library.search("aquele erro vermelho no terminal", now: Date())
        let model = ReplaySearchModel(library: library)
        // Invented results with times near the real clock, so the row says "há 2 min".
        let shift = Date().timeIntervalSince(ReplaySearchFixtures.now)
        let shown = outcome.results.prefix(5).map { result in
            ReplaySearchResult(momentID: result.momentID, line: result.line, displayID: result.displayID, displayName: result.displayName,
                               bundleID: result.bundleID, appName: result.appName, windowTitle: result.windowTitle,
                               time: result.time.addingTimeInterval(shift), start: result.start, end: result.end, excerpt: result.excerpt,
                               marks: result.marks, titleMarks: result.titleMarks, box: result.box, thumbnail: result.thumbnail, score: result.score)
        }
        model.show(Array(shown), total: outcome.total, for: "aquele erro vermelho no terminal")
        let empty = ReplaySearchModel(library: library)
        for (size, name) in [(NSSize(width: 1440, height: 900), "1440x900"), (NSSize(width: 1000, height: 800), "1000x800")] {
            try await VisualCanvasRenderTests.write(ReplaySearchStageMock(model: model, size: size), size, .init(text: 1), "replay-search-results-\(name)")
            try await VisualCanvasRenderTests.write(ReplaySearchStageMock(model: empty, size: size), size, .init(text: 1), "replay-search-empty-\(name)")
        }
    }
}

/// The Replay stage behind the panel, drawn with a synthetic frame, for the pictures.
private struct ReplaySearchStageMock: View {
    let model: ReplaySearchModel
    let size: NSSize

    var body: some View {
        let frame = MiniBoxFloatingPanelLayout.frame(anchor: CGRect(x: size.width - 70, y: 22, width: 36, height: 36), in: size,
                                                     preferredWidth: 560, attachment: .below)
        let x = min(max(12, size.width - 34 - frame.width), size.width - 12 - frame.width)
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.15, green: 0.25, blue: 0.40), Color(red: 0.38, green: 0.35, blue: 0.47),
                                    Color(red: 0.09, green: 0.16, blue: 0.23)], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 14) {
                HStack {
                    Text("Todas · Studio Display · MacBook").font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Image(systemName: "magnifyingglass").frame(width: 36, height: 36).background(Color.white.opacity(0.18), in: Circle())
                    Label("Gravando 2 telas", systemImage: "record.circle").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                .padding(8).background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 18))
                Image(decorative: ReplaySearchFixtures.frame([("$ swift build", ReplaySearchFixtures.white),
                                                              ("error: build failed with 3 errors", ReplaySearchFixtures.red)]), scale: 1)
                    .resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 16))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                RoundedRectangle(cornerRadius: 18).fill(Color.black.opacity(0.25)).frame(height: 60)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            ReplaySearchPanel(model: model, maxHeight: frame.height, onOpen: { _ in }, onClose: {})
                .frame(width: frame.width)
                .fixedSize(horizontal: false, vertical: true)
                .offset(x: x, y: frame.minY)
        }
        .frame(width: size.width, height: size.height)
    }
}

// MARK: - Test doubles

/// Records which bands were sent to the reader and finds nothing.
private final class CountingRecognizer: ReplayTextRecognizing, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [[ClosedRange<Double>]] = []
    func recognize(_ image: CGImage, bands: [ClosedRange<Double>]) -> [ReplayRecognizedLine] {
        lock.lock(); log.append(bands); lock.unlock()
        return []
    }
    func calls() -> [[ClosedRange<Double>]] { lock.lock(); defer { lock.unlock() }; return log }
}

/// A meaning model that knows two pairs of words, so the semantic path is tested without the real model.
private struct StubMeaning: ReplaySemanticModel {
    func vector(for text: String) -> (language: String, vector: [Float])? { nil }
    func queryVectors(for text: String) -> [String: [Float]] { [:] }
    func neighbors(of word: String) -> [String] {
        ["cachorro": ["dog", "puppy"], "passeador": ["walker"]][word] ?? []
    }
}

/// Deterministic words in Portuguese and English for the speed test.
private struct SeededWords {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    static let words: [String] = {
        let roots = ["cliente", "pedido", "arquivo", "projeto", "relatorio", "servidor", "build", "deploy", "commit", "branch", "conta",
                     "pagamento", "agenda", "reuniao", "planilha", "imagem", "texto", "tabela", "grafico", "usuario", "config", "modulo",
                     "request", "response", "token", "cache", "thread", "window", "screen", "folder", "invoice", "budget", "market",
                     "update", "release", "network", "storage", "memory", "process", "service"]
        var list: [String] = []
        for root in roots { for suffix in ["", "s", "ado", "ing", "er", "cao", "ista", "ivo", "mente", "zinho"] { list.append(root + suffix) } }
        for index in 0..<4000 { list.append("w\(String(index, radix: 36))q\(index % 97)") }
        return list
    }()
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }
    mutating func sentence() -> String {
        (0..<(4 + Int(next() % 6))).map { _ in Self.words[Int(next() % UInt64(Self.words.count))] }.joined(separator: " ")
    }
}

/// Writes a short H.264 movie from frames, like a Replay segment.
private enum MovieWriter {
    static func write(_ frames: [CGImage], secondsEach: Double, to url: URL) async throws {
        let width = frames[0].width, height = frames[0].height
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
                                                                           AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var time = 0.0
        for frame in frames {
            for _ in 0..<Int(secondsEach * 2) {
                while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
                var buffer: CVPixelBuffer?
                CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
                let pixel = buffer!
                CVPixelBufferLockBaseAddress(pixel, [])
                let context = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height, bitsPerComponent: 8,
                                        bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
                CVPixelBufferUnlockBaseAddress(pixel, [])
                adaptor.append(pixel, withPresentationTime: CMTime(seconds: time, preferredTimescale: 600))
                time += 0.5
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
