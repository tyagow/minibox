import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// W16X pictures, invented content only: (a) the Foco closed, (b) a card opened on step 1, (c) step 2 open,
/// (d) the Foco right after Arquivar, (e) the empty Foco. Runs only with `MINIBOX_W16X_DIR` set and writes into
/// `<dir>/<MINIBOX_W16X_LABEL>/` (before | after). `compare` joins before and after side by side.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_W16X_DIR"] != nil))
struct W16XRenderTests {
    static var root: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_W16X_DIR"] ?? NSTemporaryDirectory()) }
    static var label: String { ProcessInfo.processInfo.environment["MINIBOX_W16X_LABEL"] ?? "after" }
    static let shots = ["a-foco-fechado", "b-aberto-degrau-1", "c-degrau-2", "d-depois-de-arquivar", "e-tudo-lido"]

    /// An invented report of about 2,000 words.
    static var report: String {
        var parts = ["# Relatório semanal do Projeto Horta",
                     "A rega automática da horta norte foi ligada e economizou 40 litros por dia na primeira semana de teste.",
                     "## O que mudou",
                     "- O sensor de umidade do canteiro 3 foi trocado por um modelo novo.",
                     "- A bomba agora liga só entre 5h e 7h da manhã.",
                     "## Decisão",
                     "Precisamos decidir se compramos mais 4 sensores para os canteiros do sul antes de janeiro.",
                     "## Risco",
                     "Se chover forte, o sensor novo ainda não foi testado com água parada."]
        for chapter in 1...18 {
            parts.append("## Capítulo \(chapter) do diário de campo")
            for day in 1...4 {
                parts.append("No dia \(day) do capítulo \(chapter) a equipe mediu a umidade de cada canteiro, anotou as plantas que murcharam, conferiu o filtro da bomba e comparou os números com a semana anterior para ver se a mudança de horário ajudou as mudas novas.")
            }
        }
        return parts.joined(separator: "\n\n")
    }

    static func background() -> some View {
        LinearGradient(colors: [RadarGlass.paneTop, RadarGlass.paneMiddle, RadarGlass.paneBottom], startPoint: .top, endPoint: .bottom)
            .background(Color(red: 0.05, green: 0.07, blue: 0.11))
    }

    static func write(_ view: some View, size: CGSize, name: String) throws {
        let dir = root.appendingPathComponent(label, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let framed = view.frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(background())
            .environment(\.miniboxIsGlassShell, true)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: framed)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let rep = NSBitmapImageRep(cgImage: image)
        try #require(rep.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent(name + ".png"))
    }

    /// The Foco scrolls, and `ImageRenderer` leaves a `ScrollView` empty: the deck is drawn from an off-screen
    /// hosting view at 2× instead.
    static func host(_ view: some View, size: CGSize, name: String) async throws {
        let dir = root.appendingPathComponent(label, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let framed = view.frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(background())
            .environment(\.miniboxIsGlassShell, true)
            .environment(\.colorScheme, .dark)
            .transaction { $0.animation = nil }
        let hosting = NSHostingView(rootView: framed)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        for _ in 0..<8 {
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent(name + ".png"))
        window.contentView = nil
        window.close()
    }

    @Test func states() async throws {
        let suite = "minibox.test.w16x.render.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let reader = TickerReader(cacheURL: FileManager.default.temporaryDirectory.appendingPathComponent(suite + "-reader.json"),
                                  infer: { _, _ in "" })
        let hud = TickerHUDController(store: TickerStore(storageURL: url), config: .init(defaults: defaults),
                                      urgency: .init(defaults: defaults), defaults: defaults, reader: reader)
        let store = hud.store
        let origin = TickerReplyOrigin(["app": "t3code", "environment_id": "env-exemplo", "thread_id": "conversa-exemplo"])
        let now = Date()
        let questions: [(String, String, String, [String])] = [
            ("Agente Exemplo · Projeto Horta", "Comprar mais 4 sensores de umidade para a horta sul?", "O canteiro 3 ficou seco duas vezes nesta semana.", ["Comprar", "Esperar"]),
            ("Agente Rega · Projeto Horta", "Mudar a rega para 5h da manhã?", "A bomba gasta menos energia de madrugada.", ["Mudar", "Manter"]),
            ("Agente Compras", "Aprovar o pedido de mudas de alface?", "São 120 mudas, entrega na sexta.", ["Aprovar", "Recusar"]),
            ("Agente Clima", "Cobrir os canteiros antes da chuva de amanhã?", "A previsão diz 40 mm entre 14h e 18h.", ["Cobrir", "Não cobrir"]),
            ("Agente Exemplo · Projeto Pomar", "Podar as laranjeiras esta semana?", "Três árvores têm galhos secos.", ["Podar", "Adiar"]),
            ("Agente Solo", "Pedir a análise do solo do canteiro 5?", "O pH caiu de 6,4 para 5,8.", ["Pedir", "Não pedir"]),
        ]
        for (index, (source, text, details, labels)) in questions.enumerated() {
            let actions = labels.enumerated().map { TickerCardAction(id: "a\($0.offset)", label: $0.element, style: $0.offset == 0 ? .primary : .secondary) }
            var item = try #require(store.post(text: text, details: details, source: source,
                                               interaction: TickerInteractionState(templateID: "decision", ownerPrincipalID: "agente-\(index)", actions: actions)))
            item.origin = index % 2 == 0 ? origin : nil
            item.updatedAt = now.addingTimeInterval(-Double(index + 1) * 7 * 60)
            store.restore(item)
        }
        var report = try #require(store.post(text: "Relatório semanal da horta", fullContent: Self.report,
                                             source: "Agente Exemplo · Projeto Horta", messageType: "report"))
        report.origin = origin
        report.updatedAt = now.addingTimeInterval(-12 * 60)
        store.restore(report)

        hud.layout.view = .focus
        let palette = TickerHUDPalette(accent: TickerTheme.radar)
        let deckSize = CGSize(width: 1180, height: 760)
        func deck() -> some View { TickerFocusDeck(controller: hud, palette: palette) }

        // (a) The Foco, closed, on the second card so both side cards show.
        hud.focusPreviewID = hud.focusOrder.item(at: 1)?.id
        try await Self.host(deck(), size: deckSize, name: Self.shots[0])

        // (b) The report opened: step 1. (c) Step 2.
        func reading() -> some View {
            TickerReadingView(item: store.items.first { $0.id == report.id } ?? report, controller: hud, palette: palette)
                .padding(28)
        }
        let readingSize = CGSize(width: 820, height: 1100)
        try Self.write(reading(), size: readingSize, name: Self.shots[1])
        reader.setStep(.context, for: report) // AFTER-ONLY
        try Self.write(reading(), size: readingSize, name: Self.shots[2])

        // (d) Arquivar on the front card: the next one comes to the front.
        let front = try #require(hud.focusOrder.item(at: 0))
        hud.archiveItem(front)
        try await Self.host(deck(), size: deckSize, name: Self.shots[3])

        // (e) Everything archived.
        for _ in 0..<12 {
            guard let card = hud.focusOrder.item(at: 0) else { break }
            hud.archiveItem(card)
        }
        try await Self.host(deck(), size: deckSize, name: Self.shots[4])
    }

    /// Joins `before/<shot>.png` and `after/<shot>.png` side by side into `compare/<shot>.png`.
    @Test func compare() throws {
        let out = Self.root.appendingPathComponent("compare", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for shot in Self.shots {
            guard let before = NSImage(contentsOf: Self.root.appendingPathComponent("before/\(shot).png")),
                  let after = NSImage(contentsOf: Self.root.appendingPathComponent("after/\(shot).png")),
                  let b = before.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let a = after.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let gap = 40, band = 80
            let width = b.width + gap + a.width, height = max(b.height, a.height) + band
            let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(red: 0.04, green: 0.05, blue: 0.07, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(b, in: CGRect(x: 0, y: height - band - b.height, width: b.width, height: b.height))
            context.draw(a, in: CGRect(x: b.width + gap, y: height - band - a.height, width: a.width, height: a.height))
            let graphics = NSGraphicsContext(cgContext: context, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 40, weight: .semibold),
                                                             .foregroundColor: NSColor.white]
            NSAttributedString(string: "ANTES", attributes: attributes).draw(at: CGPoint(x: 24, y: height - band + 18))
            NSAttributedString(string: "DEPOIS", attributes: attributes).draw(at: CGPoint(x: b.width + gap + 24, y: height - band + 18))
            NSGraphicsContext.restoreGraphicsState()
            let image = try #require(context.makeImage())
            try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                .write(to: out.appendingPathComponent(shot + ".png"))
        }
    }
}
