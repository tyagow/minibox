import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import PrismTool

/// W16K: the Chat fits its column at every width. A narrow window at 1.44× text cut the question bubble, the composer and
/// the picture's Expandir off on the right. Invented content only: a drawn cyclist picture, a question, a text answer and
/// a page with a drawn bar chart.
enum ChatW16K {
    static let question = "Monte uma página com as voltas da semana e compare com a semana passada"
    static let shells: [(name: String, glass: Bool)] = [("solido", false), ("vidro", true)]
    /// Tall enough that the whole conversation, from the picture to the composer, is on screen at 1.44× text.
    static let height: CGFloat = 1600

    /// One invented conversation: a picture from SnapShot, a question about it, and a page.
    @MainActor static func chat() -> ChatCoordinator {
        let chat = ChatCoordinator()
        chat.speak = { _, _, _ in }
        let session = ChatCoordinator.blank()
        session.setExplicitTitle("Voltas da semana")
        session.turns = [
            PrismConversationTurn(prompt: "O que tem na foto?",
                                  markdown: "Um ciclista numa estrada de terra, ao fim da tarde, com duas montanhas ao fundo.",
                                  metrics: "Qwen · 1ª palavra em 310 ms", isRunning: false, tier: .quickSummary),
            PrismConversationTurn(prompt: question, markdown: ChatW16JRenderTests.answer("pagina").markdown,
                                  metrics: "Qwen · 1ª palavra em 290 ms", isRunning: false, tier: .quickSummary)
        ]
        session.updateIngestedSource(IngestedText(text: "", sourceAppName: "SnapShot", method: "Imagem",
                                                  imagePNGData: ChatW16JRenderTests.cyclistPNG(),
                                                  imagePixelSize: CGSize(width: 640, height: 400)))
        session.showSourcePreview = true
        session.persistToStore()
        chat.show(session, in: chat.main)
        return chat
    }

    @MainActor static func view(_ chat: ChatCoordinator, glass: Bool, metrics: MiniBoxScaleMetrics) -> some View {
        ChatView(chat: chat, window: chat.main)
            .environment(\.miniboxIsGlassShell, glass)
            .environment(\.miniboxScale, metrics)
            .background(MiniBoxTheme.Obsidian.canvas)
    }

    /// Hosts the view in a borderless window and lets it settle. The caller closes the window.
    @MainActor static func host(_ view: some View, _ size: NSSize) async throws -> (NSWindow, NSHostingView<AnyView>) {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: AnyView(view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        // SwiftUI builds its accessibility tree only for an assistive client; this is the switch a screen reader sets
        // (RadarRailOptionBTests and RenderedContrastAuditTests use the same one).
        NSApp.perform(Selector(("accessibilitySetEnhancedUserInterfaceAttribute:")), with: NSNumber(value: true))
        for _ in 0..<10 {
            host.layoutSubtreeIfNeeded()
            _ = host.accessibilityChildren()
            try await Task.sleep(for: .milliseconds(90))
        }
        return (window, host)
    }

    struct Element { let label: String; let frame: CGRect }

    /// Every named accessibility element, in the window's top-left coordinates.
    @MainActor static func elements(in host: NSView) -> [Element] {
        guard let window = host.window else { return [] }
        var found: [Element] = []
        var visited = Set<ObjectIdentifier>()
        func walk(_ element: Any, depth: Int) {
            guard depth < 80 else { return }
            let object = element as AnyObject
            guard visited.insert(ObjectIdentifier(object)).inserted else { return }
            // A web page's elements live in another process and answer only what they implement. A text reads as its value.
            func text(_ name: String) -> String {
                guard let object = object as? NSObject, object.responds(to: Selector((name))),
                      let value = object.perform(Selector((name)))?.takeUnretainedValue() else { return "" }
                return (value as? String) ?? (value as? NSAttributedString)?.string ?? ""
            }
            let label = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].lazy.map(text).first { !$0.isEmpty } ?? ""
            if !label.isEmpty, let screen = object.accessibilityFrame?(), screen.width > 0 {
                let inWindow = window.convertFromScreen(screen)
                found.append(Element(label: label, frame: CGRect(x: inWindow.minX, y: host.bounds.height - inWindow.maxY,
                                                                 width: inWindow.width, height: inWindow.height)))
            }
            for child in (object.accessibilityChildren?() ?? nil) ?? [] { walk(child, depth: depth + 1) }
        }
        walk(host, depth: 0)
        return found
    }

    @MainActor static func cleanUp(_ chat: ChatCoordinator) {
        chat.main.session.cancel()
        PrismSessionStore.shared.deleteSession(id: chat.main.session.sessionID)
    }
}

/// The deterministic check: from 360 to 1440 pt with 1.44× text, the question bubble, the composer's controls and the
/// picture's Expandir lie inside the window, on the solid page and on the glass.
@MainActor @Suite(.serialized)
struct ChatW16KWidthTests {
    @Test(arguments: [360.0, 520.0, 820.0, 1440.0])
    func everyControlFitsTheColumn(width: Double) async throws {
        let store = PrismSessionStore.shared
        try #require(store.rootDirectory.path.contains("minibox-prism-tests-"), "the session store is not the test folder")
        let metrics = MiniBoxScaleMetrics(text: 1.44, density: .xl)
        let size = NSSize(width: width, height: ChatW16K.height)
        for shell in ChatW16K.shells {
            let chat = ChatW16K.chat()
            defer { ChatW16K.cleanUp(chat) }
            let (window, host) = try await ChatW16K.host(ChatW16K.view(chat, glass: shell.glass, metrics: metrics), size)
            defer { window.contentView = nil; window.close() }
            let elements = ChatW16K.elements(in: host)

            // The three that overflowed, found by name, so a test that finds nothing cannot pass.
            let expand = elements.filter { $0.label == "Expandir o visual em tela cheia" }
            let bubble = elements.filter { $0.label.contains("Monte uma página") }
            let send = elements.filter { $0.label.hasPrefix("Enviar") }
            #expect(!expand.isEmpty, "no Expandir at \(width) pt, \(shell.name)")
            #expect(!bubble.isEmpty, "no question bubble at \(width) pt, \(shell.name)")
            #expect(!send.isEmpty, "no send button at \(width) pt, \(shell.name)")

            // No small control lies under an Expandir (the page's Preview/Código switch once ran under it).
            for button in expand {
                for other in elements where other.label != button.label && other.frame.width < 140 && other.frame.height < 60 {
                    let overlap = other.frame.intersection(button.frame)
                    #expect(overlap.isNull || overlap.width * overlap.height <= 4,
                            "\(shell.name) \(Int(width)) pt: “\(other.label)” lies under Expandir")
                }
            }

            for element in elements where element.frame.height > 0 {
                #expect(element.frame.minX >= -0.5 && element.frame.maxX <= width + 0.5,
                        "\(shell.name) \(Int(width)) pt: “\(element.label)” spans x \(Int(element.frame.minX))…\(Int(element.frame.maxX))")
            }
        }
    }
}

/// W16K pictures, before and after: the conversation at 360, 520 and 820 pt, text 1.0× and 1.44×, on the solid page
/// and on the glass. Set `MINIBOX_W16K_DIR` and `MINIBOX_W16K_STAGE` (before or after); `compare` joins them.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_W16K_DIR"] != nil))
struct ChatW16KRenderTests {
    static let widths: [Double] = [360, 520, 820]
    static let texts: [(name: String, scale: Double)] = [("texto-100", 1.0), ("texto-144", 1.44)]
    private static var root: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_W16K_DIR"] ?? NSTemporaryDirectory()) }
    private static var stage: String { ProcessInfo.processInfo.environment["MINIBOX_W16K_STAGE"] ?? "after" }

    @Test func states() async throws {
        let store = PrismSessionStore.shared
        try #require(store.rootDirectory.path.contains("minibox-prism-tests-"), "the session store is not the test folder")
        let out = Self.root.appendingPathComponent(Self.stage, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var report: [String] = []
        for (textName, scale) in Self.texts {
            let metrics = MiniBoxScaleMetrics(text: scale, density: scale > 1.3 ? .xl : .balanced)
            for width in Self.widths {
                for shell in ChatW16K.shells {
                    let size = NSSize(width: width, height: ChatW16K.height)
                    let chat = ChatW16K.chat()
                    let (window, host) = try await ChatW16K.host(ChatW16K.view(chat, glass: shell.glass, metrics: metrics), size)
                    let outside = ChatW16K.elements(in: host).filter { $0.frame.minX < -0.5 || $0.frame.maxX > width + 0.5 }
                    let name = "\(Int(width))-\(textName)-\(shell.name)"
                    report.append("\(name): " + (outside.isEmpty ? "fits"
                        : "overflows " + outside.map { "\($0.label) (\(Int($0.frame.maxX)))" }.joined(separator: ", ")))
                    let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width) * 2, pixelsHigh: Int(ChatW16K.height) * 2,
                                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                    rep.size = size
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try #require(rep.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent(name + ".png"))
                    window.contentView = nil
                    window.close()
                    ChatW16K.cleanUp(chat)
                }
            }
        }
        try report.joined(separator: "\n").write(to: out.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
    }

    @Test func compare() async throws {
        let before = Self.root.appendingPathComponent("before", isDirectory: true)
        let after = Self.root.appendingPathComponent("after", isDirectory: true)
        let out = Self.root.appendingPathComponent("compare", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: after.path))?.filter { $0.hasSuffix(".png") }.sorted() ?? []
        for file in files {
            guard let left = NSImage(contentsOf: before.appendingPathComponent(file)),
                  let right = NSImage(contentsOf: after.appendingPathComponent(file)) else { continue }
            let size = right.size
            let gap: CGFloat = 24, label: CGFloat = 40
            let canvas = NSSize(width: size.width * 2 + gap, height: size.height + label)
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width) * 2, pixelsHigh: Int(canvas.height) * 2,
                                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            rep.size = canvas
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.black.setFill()
            NSRect(origin: .zero, size: canvas).fill()
            left.draw(in: NSRect(x: 0, y: 0, width: size.width, height: size.height))
            right.draw(in: NSRect(x: size.width + gap, y: 0, width: size.width, height: size.height))
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.white]
            ("Antes" as NSString).draw(at: NSPoint(x: 12, y: size.height + 8), withAttributes: attrs)
            ("Depois" as NSString).draw(at: NSPoint(x: size.width + gap + 12, y: size.height + 8), withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
            try #require(rep.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent(file))
        }
    }
}
