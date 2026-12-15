import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool
@testable import SnapShotTool

/// R18 on rendered pixels (W15K): the Chat, the Replay and the Ajustes pages in the main window at Vidro, Fosco and Sólido,
/// each over three invented desktops (dark, near white, a busy photo-like gradient), at 1440 × 900 drawn at 2×.
///
/// `W15K_DIR=/private/tmp/w15k W15K_STAGE=before|after ./scripts/test.sh --filter RenderedContrastAudit`
/// (`W15K_ONLY=chat,replay` keeps only the screens whose name starts with one of the words). Never in the normal suite.
///
/// How the window server is simulated. The main window is a clear window (`isOpaque = false`, clear background) whose only
/// AppKit material is `GlassVibrancy`: `.titlebar`, aqua, at alpha 0.14, behind the window. An offscreen render cannot
/// sample the desktop, so the scene draws (1) the invented desktop sharp under the whole window, then (2) where the level
/// still blurs (`MiniBoxAppearanceMath.usesBlur`) a copy of it blurred at 20 pt under a light aqua wash (white 93% at 50%),
/// laid at 0.14 opacity, which is what that material adds, then (3) the window with `mainGlassNativeBlur` off, so its own
/// veil, tint and sheen are drawn by SwiftUI as in the app. The wallpaper reading the app takes is reproduced with the same
/// code (`MiniBoxWallpaperTone`, 90th percentile of a 12 × 8 grid) on the invented desktop and forced through
/// `miniboxDesktopLuminance`, so the adaptive veil of Vidro reacts as it would over that wallpaper.
///
/// How a row is measured. Every accessibility element that shows text (static text, button, link, field, pop-up, tab)
/// gives a box (SwiftUI builds that tree only after the app's enhanced-interface switch is set, as a screen reader does).
/// The glyphs of each box are found once per screen in its Sólido render, where no desktop shows through: the median of
/// the box is the ground, the pixels on the far side of it are the glyphs, and their 15% most contrasted are the core.
/// In every render of the screen the text color is the median core pixel, and the ratio is WCAG between it and the
/// 10th-percentile worst pixel of a ring 1–4 pt around the glyphs (inside the box when it holds enough of them).
/// The pixels are read as sRGB, checked first against a known patch.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["W15K_DIR"] != nil))
struct RenderedContrastAuditTests {
    static let size = NSSize(width: 1440, height: 900)
    static let modes: [(name: String, level: Double)] = [("Vidro", 0), ("Fosco", 0.6), ("Sólido", 1)]

    static var root: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["W15K_DIR"] ?? NSTemporaryDirectory(), isDirectory: true) }
    static var stage: String { ProcessInfo.processInfo.environment["W15K_STAGE"] ?? "after" }
    static var only: [String]? { ProcessInfo.processInfo.environment["W15K_ONLY"].map { $0.split(separator: ",").map(String.init) } }

    // MARK: Desktops

    enum Desktop: String, CaseIterable {
        case dark = "escura", bright = "clara", busy = "foto"

        @ViewBuilder var view: some View {
            switch self {
            case .dark: W15KDarkDesktop()
            case .bright: W15KBrightDesktop()
            case .busy: W15KBusyDesktop()
            }
        }
    }

    // MARK: Rendering

    struct Shot {
        let pixels: W15KPixels
        let boxes: [W15KBox]
        let image: NSBitmapImageRep
    }

    /// Draws `view` in a borderless window that is never ordered on screen, lets it settle, reads its accessibility tree.
    static func render(_ view: some View, _ size: NSSize) async throws -> Shot {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        // SwiftUI builds its accessibility tree only for an assistive client. The same switch a screen reader sets turns it on
        // in this test process (it changes nothing else here); without it the hosting view has no children.
        NSApp.perform(Selector(("accessibilitySetEnhancedUserInterfaceAttribute:")), with: NSNumber(value: true))
        _ = host.accessibilityChildren()
        for _ in 0..<8 {
            host.layoutSubtreeIfNeeded()
            _ = host.accessibilityChildren()
            try await Task.sleep(for: .milliseconds(90))
        }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let pixels = try W15KPixels(rep)
        let boxes = W15KAccessibility.boxes(in: host, window: window)
        return Shot(pixels: pixels, boxes: boxes, image: rep)
    }

    /// The window over a desktop, as the window server would show it (see the type comment).
    static func scene(_ window: some View, desktop: Desktop, level: Double, luminance: Double) -> some View {
        ZStack {
            desktop.view
            if MiniBoxAppearanceMath.usesBlur(level) {
                ZStack {
                    desktop.view.blur(radius: 20, opaque: true)
                    Color(white: 0.93).opacity(0.5)
                }
                .opacity(0.14)
            }
            window
                .environment(\.mainGlassNativeBlur, false)
                .environment(\.miniboxShellNativeBlur, false)
        }
        .environment(\.miniboxAppearanceLevel, level)
        .environment(\.miniboxDesktopLuminance, luminance)
    }

    /// The wallpaper reading of the app (`MiniBoxWallpaperTone`) over the invented desktop.
    static func luminance(_ desktop: Desktop) async throws -> Double {
        let shot = try await render(desktop.view, size)
        let image = try #require(shot.image.cgImage)
        return W14VTone.luminance(image, canvas: size, window: CGRect(origin: .zero, size: size))
    }

    // MARK: Screens

    enum Kind {
        case chatEmpty, chatConversation, chatPopover, chatDiagram, replay
        case settings(SettingsPane)
    }

    struct Screen {
        let name: String
        let group: String
        let kind: Kind
    }

    static let screens: [Screen] = [
        Screen(name: "chat-vazio-com-pasta", group: "Chat", kind: .chatEmpty),
        Screen(name: "chat-conversa", group: "Chat", kind: .chatConversation),
        Screen(name: "chat-pasta-popover", group: "Chat", kind: .chatPopover),
        Screen(name: "chat-diagrama-expandido", group: "Chat", kind: .chatDiagram),
        Screen(name: "replay", group: "Replay", kind: .replay),
    ] + SettingsPane.allCases.map { Screen(name: "ajustes-\($0.rawValue)", group: "Ajustes", kind: .settings($0)) }

    private final class Page: MiniApp {
        let id: String, name = "Exemplo", tagline = "Exemplo", symbolName = "star", accentColor = Color.blue
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        init(_ id: String) { self.id = id }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { nil }
    }

    static let answer = """
    ## Somar só os pedidos pagos

    Troque o laço por um `reduce`. Fica mais curto e diz o que faz:

    ```swift
    let total = pedidos
        .filter { $0.pago }
        .reduce(0) { $0 + $1.valor }
    ```

    - Rode os testes antes de trocar.
    - Guarde o laço antigo só até o próximo commit.

    | Jeito | Linhas |
    | --- | --- |
    | Laço `for` | 6 |
    | `reduce` | 3 |
    """

    static let diagram = """
    Um pedido passa por quatro etapas:

    ```mermaid
    flowchart TD
      A[Pedido feito] --> B[Pagamento aprovado]
      B --> C[Separação]
      C --> D[Entrega]
    ```
    """

    /// Keeps every object a screen needs alive while it is drawn.
    final class Keep { var objects: [AnyObject] = [] }

    static let metrics = MiniBoxScaleMetrics(text: 1.0)

    static func main(_ place: MainPlace, defaults: UserDefaults, keep: Keep, settings: SettingsNavigationModel? = nil,
                     _ view: AnyView) -> AnyView {
        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        for id in ["ticker", "prism", "snapshot"] { registry.register(Page(id)) }
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
        navigation.open(place)
        keep.objects += [registry, navigation]
        let window = MainWindowView(navigation: navigation, updater: .shared, onSearch: {}, placeView: { _, _ in view }) {
            if let settings { SettingsHome(navigation: settings) }
        }
        return AnyView(window.environment(\.miniboxScale, metrics).font(metrics.font(.body)))
    }

    static func session(_ kind: Kind, folder: URL) -> PrismCardSession {
        let session = ChatCoordinator.blank()
        switch kind {
        case .chatConversation:
            session.setExplicitTitle("Somar os pedidos pagos")
            session.workspacePath = folder.path
            session.turns = [PrismConversationTurn(prompt: "Como somo só os pedidos pagos em Swift?", markdown: Self.answer,
                                                   metrics: "Qwen · 1ª palavra em 310 ms", isRunning: false, tier: .quickSummary)]
        case .chatDiagram:
            session.setExplicitTitle("Etapas do pedido")
            session.turns = [PrismConversationTurn(prompt: "Desenhe as etapas de um pedido", markdown: Self.diagram,
                                                   metrics: "Qwen · 1ª palavra em 310 ms", isRunning: false, tier: .quickSummary)]
            if let turn = session.turns.first,
               let index = turn.segments.firstIndex(where: { if case .visual = $0 { true } else { false } }) {
                session.studioID = .init(turn: turn.id, index: index)
            }
        default:
            session.workspacePath = folder.path
        }
        return session
    }

    /// The window of a screen, built fresh for each shot.
    static func window(_ kind: Kind, defaults: UserDefaults, folder: URL, keep: Keep) throws -> AnyView {
        switch kind {
        case .chatEmpty, .chatConversation, .chatPopover, .chatDiagram:
            let chat = ChatCoordinator()
            chat.speak = { _, _, _ in }
            chat.main.showsList = true
            let session = session(kind, folder: folder)
            session.persistToStore()
            chat.show(session, in: chat.main)
            keep.objects.append(chat)
            return main(.chat, defaults: defaults, keep: keep, AnyView(ChatHome(chat: chat, onFloat: {})))
        case .replay:
            let now = Date(timeIntervalSince1970: 1_760_000_900)
            let recording = ReplayScrubberViewModel(isReplayEnabled: true, isRecording: true, recordingStatusLabel: "Gravando")
            recording.displays = [ReplayTimelineDisplay(id: 1, name: "Monitor", width: 1920, height: 1080)]
            recording.selectedDisplayID = 1
            recording.segmentsByDisplay = [1: [
                ReplayTimelineSegment(id: "exemplo-1", displayID: 1, url: URL(fileURLWithPath: "/tmp/w15k-exemplo-1.mov"),
                                      start: now.addingTimeInterval(-900), end: now.addingTimeInterval(-420)),
                ReplayTimelineSegment(id: "exemplo-2", displayID: 1, url: URL(fileURLWithPath: "/tmp/w15k-exemplo-2.mov"),
                                      start: now.addingTimeInterval(-360), end: now),
            ]]
            recording.selectedTimestamp = now.addingTimeInterval(-165)
            recording.referenceNow = now
            recording.previewImage = try Self.inventedScreen()
            keep.objects.append(recording)
            return main(.replay, defaults: defaults, keep: keep, AnyView(ReplayScrubberStageView(viewModel: recording, retentionMinutes: 15)))
        case .settings(let pane):
            let desk = SettingsDesk()
            desk.navigation.open(pane)
            keep.objects.append(desk)
            return main(.settings, defaults: defaults, keep: keep, settings: desk.navigation, AnyView(EmptyView()))
        }
    }

    /// The folder popover over the Chat. A real NSPopover is its own window and is not in an offscreen render, so its view
    /// is drawn over the window with its bottom edge 8 pt above the folder chip and its left edge 12 pt left of the chip,
    /// where AppKit opens it (arrow edge at the chip).
    static func overlay(_ kind: Kind, boxes: [W15KBox], folder: URL, keep: Keep) -> AnyView? {
        guard case .chatPopover = kind else { return nil }
        let name = folder.lastPathComponent
        guard let chip = boxes.filter({ $0.label.contains(name) }).max(by: { $0.rect.minY < $1.rect.minY }) else { return nil }
        let session = ChatCoordinator.blank()
        session.workspacePath = folder.path
        keep.objects.append(session)
        let popover = PrismWorkspacePopover(session: session).environment(\.miniboxScale, metrics).fixedSize()
        return AnyView(ZStack(alignment: .bottomLeading) {
            Color.clear
            popover.offset(x: max(12, chip.rect.minX - 12), y: -(Self.size.height - chip.rect.minY + 8))
        })
    }

    /// An invented recording frame: a window, a sidebar and lines of text. Never a real capture.
    static func inventedScreen() throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 1600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor(hue: 0.58, saturation: 0.35, brightness: 0.55, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 1600, height: 900))
        context.setFillColor(NSColor(white: 0.97, alpha: 1).cgColor)
        context.fill(CGRect(x: 160, y: 120, width: 1280, height: 660))
        context.setFillColor(NSColor(white: 0.88, alpha: 1).cgColor)
        context.fill(CGRect(x: 160, y: 120, width: 260, height: 660))
        context.setFillColor(NSColor(white: 0.55, alpha: 1).cgColor)
        for row in 0..<9 { context.fill(CGRect(x: 470, y: 690 - row * 60, width: 760 - (row % 3) * 140, height: 16)) }
        return try #require(context.makeImage())
    }

    // MARK: The audit

    @Test func audit() async throws {
        let sessions = PrismSessionStore.shared
        try #require(sessions.rootDirectory.path.contains("minibox-prism-tests-"), "the session store is not the test folder")
        let suite = "minibox.test.w15k.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("projeto-exemplo-w15k", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# Projeto exemplo\n".write(to: folder.appendingPathComponent("LEIAME.md"), atomically: true, encoding: .utf8)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
            for item in sessions.index { sessions.deleteSession(id: item.id) }
        }
        let out = Self.root.appendingPathComponent(Self.stage, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        // The reading is checked against a known patch first: a wrong color space would make every number wrong.
        let probe = try await Self.render(HStack(spacing: 0) {
            MiniBoxTheme.Obsidian.faint
            MiniBoxTheme.GlassShell.cardSRGB.color
        }, NSSize(width: 200, height: 100))
        let faint = probe.pixels.color(x: 100, y: 100), card = probe.pixels.color(x: 300, y: 100)
        let expectedFaint = MiniBoxTheme.Obsidian.RGB.faint
        #expect(abs(faint.r - expectedFaint.r) < 0.012 && abs(faint.g - expectedFaint.g) < 0.012 && abs(faint.b - expectedFaint.b) < 0.012,
                "the pixels are not read as sRGB: faint reads \(faint.hex), expected \(expectedFaint.hex)")
        let calibration = "Calibração: Obsidian.faint lido \(faint.hex) (esperado \(expectedFaint.hex)); GlassShell.card lido \(card.hex) (esperado \(MiniBoxTheme.GlassShell.cardSRGB.hex))."

        var luminances: [Desktop: Double] = [:]
        for desktop in Desktop.allCases { luminances[desktop] = try await Self.luminance(desktop) }

        let keep = Keep()
        var rows: [W15KRow] = []
        for screen in Self.screens
        where Self.only.map({ $0.contains { screen.name.hasPrefix($0) } }) ?? true {
            // The Sólido render first: its glyph masks are used for every render of this screen.
            var masks: [W15KMask] = []
            let ordered = Self.modes.reversed().flatMap { mode in Desktop.allCases.map { (mode, $0) } }
            for ((mode, level), desktop) in ordered {
                let luminance = luminances[desktop]!
                let first = try Self.window(screen.kind, defaults: defaults, folder: folder, keep: keep)
                var shot = try await Self.render(Self.scene(first, desktop: desktop, level: level, luminance: luminance), Self.size)
                if let layer = Self.overlay(screen.kind, boxes: shot.boxes, folder: folder, keep: keep) {
                    let window = try Self.window(screen.kind, defaults: defaults, folder: folder, keep: keep)
                    shot = try await Self.render(Self.scene(ZStack { window; layer }, desktop: desktop, level: level, luminance: luminance), Self.size)
                    // Only the popover is the subject of this screen: its rows are the ones inside it.
                    if let frame = W15KPopoverFrame.find(shot.boxes) {
                        shot = Shot(pixels: shot.pixels, boxes: shot.boxes.filter { frame.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) },
                                    image: shot.image)
                    }
                }
                let file = "\(screen.name)-\(mode.lowercased().folding(options: .diacriticInsensitive, locale: nil))-\(desktop.rawValue)"
                try W15KPNG.write(shot.image, to: out.appendingPathComponent(file + ".png"))
                if masks.isEmpty {
                    var seen = Set<String>()
                    masks = shot.boxes.filter { box in
                        seen.insert("\(Int(box.rect.minX)),\(Int(box.rect.minY)),\(Int(box.rect.width)),\(Int(box.rect.height))").inserted
                    }.compactMap { W15KMask.make($0, reference: shot.pixels) }
                }
                for mask in masks {
                    let measure = mask.measure(in: shot.pixels)
                    rows.append(W15KRow(screen: screen.name, group: screen.group, mode: mode, desktop: desktop.rawValue,
                                        luminance: luminance, element: mask.box.title, role: mask.box.role, rect: mask.box.rect,
                                        ratio: measure.ratio, floor: measure.floor, text: measure.text.hex, ground: measure.ground.hex))
                }
                for item in sessions.index { sessions.deleteSession(id: item.id) }
                keep.objects.removeAll()
            }
        }
        try W15KReport.write(rows, stage: Self.stage, root: Self.root, calibration: calibration, luminances: luminances)
    }

    // MARK: Before | after

    @Test func compare() async throws {
        try W15KReport.combined(root: Self.root)
        let before = Self.root.appendingPathComponent("before", isDirectory: true)
        let after = Self.root.appendingPathComponent("after", isDirectory: true)
        let out = Self.root.appendingPathComponent("compare", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: after.path)) ?? []
        for file in files.sorted() where file.hasSuffix(".png") {
            guard let left = NSImage(contentsOf: before.appendingPathComponent(file)),
                  let right = NSImage(contentsOf: after.appendingPathComponent(file)),
                  let a = try? Data(contentsOf: before.appendingPathComponent(file)),
                  let b = try? Data(contentsOf: after.appendingPathComponent(file)), a != b else { continue }
            let name = String(file.dropLast(4))
            let half = Self.size
            let sheet = HStack(alignment: .top, spacing: 16) {
                ForEach([("Antes", left), ("Depois", right)], id: \.0) { label, image in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(label) · \(name)").font(.system(size: 15, weight: .semibold)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                        Image(nsImage: image).resizable().frame(width: half.width, height: half.height)
                    }
                }
            }
            .padding(16).background(MiniBoxTheme.Obsidian.void)
            let shot = try await Self.render(sheet, NSSize(width: Self.size.width * 2 + 48, height: half.height + 62))
            try W15KPNG.write(shot.image, to: out.appendingPathComponent(file))
        }
    }
}

// MARK: - Pixels

/// A rendered picture as sRGB values, rows from the top. 2 pixels per point.
struct W15KPixels {
    let width: Int, height: Int
    private let data: [UInt8]

    init(_ rep: NSBitmapImageRep) throws {
        let image = try #require(rep.cgImage)
        let width = image.width, height = image.height
        self.width = width
        self.height = height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        try #require(drawn)
        data = bytes
    }

    /// The pixel at (x, y), counted from the top left, in pixels.
    func color(x: Int, y: Int) -> MiniBoxTheme.SRGB {
        let x = min(max(x, 0), width - 1), y = min(max(y, 0), height - 1)
        let index = (y * width + x) * 4
        return .bytes(data[index], data[index + 1], data[index + 2])
    }
}

/// One box of text found in the accessibility tree, in points from the top left of the window.
struct W15KBox {
    let role: String
    let label: String
    let rect: CGRect

    var title: String {
        let text = label.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        let short = text.count > 46 ? String(text.prefix(45)) + "…" : text
        return "\(role): \(short.isEmpty ? "(sem nome)" : short)"
    }
}

@MainActor
enum W15KAccessibility {
    static let roles: [NSAccessibility.Role: String] = [
        .staticText: "texto", .button: "botão", .link: "link", .textField: "campo", .textArea: "campo",
        .popUpButton: "menu", .menuButton: "menu", .radioButton: "aba", .disclosureTriangle: "botão",
    ]

    static func text(_ object: AnyObject, _ name: String) -> String? {
        let selector = Selector(name)
        guard let object = object as? NSObject, object.responds(to: selector),
              let value = object.perform(selector)?.takeUnretainedValue() else { return nil }
        if let string = value as? NSString { return string as String }
        if let attributed = value as? NSAttributedString { return attributed.string }
        return nil
    }

    static func boxes(in host: NSView, window: NSWindow) -> [W15KBox] {
        var out: [W15KBox] = []
        var visited = Set<ObjectIdentifier>()
        func walk(_ element: Any, depth: Int) {
            guard depth < 80 else { return }
            let object = element as AnyObject
            guard visited.insert(ObjectIdentifier(object)).inserted else { return }
            let role = (object.accessibilityRole?()).flatMap { $0 }
            if let role, let name = roles[role], let frame = object.accessibilityFrame?() {
                // Labels may come back as attributed strings: read them as objects, never through a String bridge.
                let label = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].lazy
                    .compactMap { text(object, $0) }.first { !$0.isEmpty } ?? ""
                let inWindow = window.convertFromScreen(frame)
                var rect = host.convert(inWindow, from: nil)
                if !host.isFlipped { rect.origin.y = host.bounds.height - rect.maxY }
                let visible = rect.intersection(host.bounds)
                if !visible.isNull, visible.width >= 4, visible.height >= 6, visible.width * visible.height >= 0.5 * rect.width * rect.height {
                    out.append(W15KBox(role: name, label: label, rect: visible))
                }
            }
            for child in (object.accessibilityChildren?() ?? nil) ?? [] { walk(child, depth: depth + 1) }
        }
        walk(host, depth: 0)
        return out
    }
}

/// The popover drawn over the Chat: its frame is the union of the boxes of its own words.
enum W15KPopoverFrame {
    static func find(_ boxes: [W15KBox]) -> CGRect? {
        guard let choose = boxes.first(where: { $0.label.contains("Escolher pasta") }) else { return nil }
        let inside = boxes.filter { abs($0.rect.minX - choose.rect.minX) < 60 && $0.rect.maxY <= choose.rect.maxY + 2 && $0.rect.minY > choose.rect.minY - 420 }
        return inside.reduce(choose.rect) { $0.union($1.rect) }.insetBy(dx: -8, dy: -8)
    }
}

/// What one box measures in one render.
struct W15KMeasure {
    let text: MiniBoxTheme.SRGB
    let ground: MiniBoxTheme.SRGB
    let ratio: Double
    let floor: Double

    static func ratio(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
}

/// Where the glyphs of a box are, learned once per screen from its Sólido render: no desktop shows through Sólido, so a
/// bright stripe of a busy desktop can never pass for text. Every render of the screen is then read through it: the text
/// color from the glyph cores, the ground from a ring 1–4 pt around the glyphs (never a box corner far from the text).
struct W15KMask {
    let box: W15KBox
    /// Pixels at the heart of the glyphs (the 15% most contrasted), absolute, at 2×.
    let core: [(x: Int, y: Int)]
    /// Ground pixels: within 4 pt of a glyph and more than 1 pt from it, inside the box when there are enough.
    let ring: [(x: Int, y: Int)]

    static let margin = 8

    static func make(_ box: W15KBox, reference pixels: W15KPixels) -> W15KMask? {
        let m = margin
        let bx0 = Int(box.rect.minX * 2), by0 = Int(box.rect.minY * 2)
        let bw = Int(box.rect.width * 2), bh = Int(box.rect.height * 2)
        guard bw * bh >= 40 else { return nil }
        let x0 = bx0 - m, y0 = by0 - m, w = bw + 2 * m, h = bh + 2 * m
        func inBox(_ x: Int, _ y: Int) -> Bool { x >= m && y >= m && x < m + bw && y < m + bh }
        var lums = [Double](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { lums[y * w + x] = pixels.color(x: x0 + x, y: y0 + y).relativeLuminance } }
        var inside = [Double]()
        for y in m..<(m + bh) { for x in m..<(m + bw) { inside.append(lums[y * w + x]) } }
        let ground = inside.sorted()[inside.count / 2]
        let ratio = W15KMeasure.ratio
        // The side most contrast lies on: lighter text or darker text.
        var lighter = 0.0, darker = 0.0
        for l in inside where ratio(l, ground) > 1.5 { if l > ground { lighter += ratio(l, ground) } else { darker += ratio(l, ground) } }
        guard lighter + darker > 0 else { return nil }
        let isLight = lighter >= darker
        func textSide(_ l: Double) -> Bool { isLight ? l > ground : l < ground }
        var candidates = [Int]()
        for y in m..<(m + bh) { for x in m..<(m + bw) where textSide(lums[y * w + x]) && ratio(lums[y * w + x], ground) >= 1.25 {
            candidates.append(y * w + x)
        } }
        guard candidates.count >= 6 else { return nil }
        let byContrast = candidates.sorted { ratio(lums[$0], ground) < ratio(lums[$1], ground) }
        let core = Array(byContrast.suffix(max(3, byContrast.count * 15 / 100)))
        let textL = core.map { lums[$0] }.sorted()[core.count / 2]
        let split = sqrt(ratio(textL, ground))
        var glyph = [Bool](repeating: false, count: w * h)
        for index in candidates where ratio(lums[index], ground) >= split { glyph[index] = true }
        let near = dilate(glyph, w: w, h: h, radius: 2), far = dilate(glyph, w: w, h: h, radius: 8)
        var ringInside = [(x: Int, y: Int)](), ringAll = [(x: Int, y: Int)]()
        for y in 0..<h { for x in 0..<w where far[y * w + x] && !near[y * w + x] {
            ringAll.append((x0 + x, y0 + y))
            if inBox(x, y) { ringInside.append((x0 + x, y0 + y)) }
        } }
        let ring = ringInside.count >= 20 ? ringInside : ringAll
        guard ring.count >= 8 else { return nil }
        return W15KMask(box: box, core: core.map { (x0 + $0 % w, y0 + $0 / w) }, ring: ring)
    }

    /// Square dilation by `radius` pixels, in two passes.
    static func dilate(_ mask: [Bool], w: Int, h: Int, radius r: Int) -> [Bool] {
        var rows = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            var sums = [Int](repeating: 0, count: w + 1)
            for x in 0..<w { sums[x + 1] = sums[x] + (mask[y * w + x] ? 1 : 0) }
            for x in 0..<w { rows[y * w + x] = sums[min(w, x + r + 1)] - sums[max(0, x - r)] > 0 }
        }
        var out = [Bool](repeating: false, count: w * h)
        for x in 0..<w {
            var sums = [Int](repeating: 0, count: h + 1)
            for y in 0..<h { sums[y + 1] = sums[y] + (rows[y * w + x] ? 1 : 0) }
            for y in 0..<h { out[y * w + x] = sums[min(h, y + r + 1)] - sums[max(0, y - r)] > 0 }
        }
        return out
    }

    /// The text color and the 10th-percentile worst ground of this box in one render.
    func measure(in pixels: W15KPixels) -> W15KMeasure {
        let texts = core.map { pixels.color(x: $0.x, y: $0.y) }.sorted { $0.relativeLuminance < $1.relativeLuminance }
        let text = texts[texts.count / 2]
        let grounds = ring.map { pixels.color(x: $0.x, y: $0.y) }.sorted { $0.relativeLuminance < $1.relativeLuminance }
        let ratios = grounds.map { W15KMeasure.ratio(text.relativeLuminance, $0.relativeLuminance) }.sorted()
        let ground = grounds[grounds.count / 2]
        // Solid red plates (primary, destructive) ask 5.3:1.
        let hsb = NSColor(srgbRed: ground.r, green: ground.g, blue: ground.b, alpha: 1)
        let isRedPlate = box.role == "botão" && hsb.saturationComponent > 0.5 && hsb.brightnessComponent > 0.35
            && (hsb.hueComponent < 0.05 || hsb.hueComponent > 0.95)
        return W15KMeasure(text: text, ground: ground, ratio: ratios[ratios.count / 10], floor: isRedPlate ? 5.3 : 4.5)
    }
}

struct W15KRow: Codable {
    let screen: String, group: String, mode: String, desktop: String
    let luminance: Double
    let element: String, role: String
    let rect: CGRect
    let ratio: Double, floor: Double
    let text: String, ground: String
    var passes: Bool { ratio >= floor }
    /// A scroll bar is an unnamed button a few points wide: no text, left out of the table.
    var isText: Bool { !(role == "botão" && element.hasSuffix("(sem nome)") && (rect.width < 10 || rect.height < 10)) }
    var key: String { "\(screen)|\(mode)|\(desktop)|\(element)" }
}

enum W15KPNG {
    /// Written at 1× so a picture stays far under 10 MB; the measures use the 2× pixels.
    static func write(_ rep: NSBitmapImageRep, to url: URL) throws {
        let width = rep.pixelsWide / 2, height = rep.pixelsHigh / 2
        let small = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                  bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: small)
        NSGraphicsContext.current?.imageInterpolation = .high
        rep.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        try #require(small.representation(using: .png, properties: [:])).write(to: url)
    }
}

enum W15KReport {
    static func write(_ rows: [W15KRow], stage: String, root: URL, calibration: String,
                      luminances: [RenderedContrastAuditTests.Desktop: Double]) throws {
        let folder = root.appendingPathComponent(stage, isDirectory: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(rows).write(to: folder.appendingPathComponent("rows.json"))
        let all = rows.count
        let rows = rows.filter(\.isText)
        let failing = rows.filter { !$0.passes }
        var out = "# W15K — contraste medido em pixels renderizados (\(stage))\n\n"
        out += "\(rows.count) linhas medidas, \(failing.count) abaixo do mínimo (4,5:1; 5,3:1 em botão de placa vermelha). "
        out += "\(all - rows.count) barras de rolagem (botão sem nome com menos de 10 pt) ficaram fora: não têm texto.\n\n"
        out += calibration + "\n\n"
        out += "Luminância lida de cada mesa inventada (como o app lê o papel de parede): "
        out += RenderedContrastAuditTests.Desktop.allCases.map { "\($0.rawValue) \(String(format: "%.3f", luminances[$0] ?? 0))" }.joined(separator: ", ")
        out += ".\n\n## Por tela\n\n| Tela | Modo | Mesa | Linhas | Falham | Pior |\n|---|---|---|---|---|---|\n"
        var groups: [String: [W15KRow]] = [:]
        var order: [String] = []
        for row in rows {
            let key = "\(row.screen)|\(row.mode)|\(row.desktop)"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(row)
        }
        for key in order {
            let list = groups[key]!
            let parts = key.split(separator: "|")
            let worst = list.min { $0.ratio < $1.ratio }!
            out += "| \(parts[0]) | \(parts[1]) | \(parts[2]) | \(list.count) | \(list.filter { !$0.passes }.count) | \(String(format: "%.2f", worst.ratio)) |\n"
        }
        out += "\n## Todas as linhas (as que falham primeiro)\n\n| Tela | Modo | Mesa | Elemento | Texto | Fundo (mediana) | Razão | Mínimo | Resultado |\n|---|---|---|---|---|---|---|---|---|\n"
        for row in rows.sorted(by: { ($0.passes ? 1 : 0, $0.ratio) < ($1.passes ? 1 : 0, $1.ratio) }) {
            let element = row.element.replacingOccurrences(of: "|", with: "/")
            out += "| \(row.screen) | \(row.mode) | \(row.desktop) | \(element) | \(row.text) | \(row.ground) | \(String(format: "%.2f", row.ratio)) | \(String(format: "%.1f", row.floor)) | \(row.passes ? "passa" : "**falha**") |\n"
        }
        try out.write(to: folder.appendingPathComponent("contrast.md"), atomically: true, encoding: .utf8)
    }

    /// The report asked for: before and after side by side, then every after row. Written to `root/contrast.md`.
    static func combined(root: URL) throws {
        let decoder = JSONDecoder()
        func load(_ stage: String) throws -> [W15KRow] {
            try decoder.decode([W15KRow].self, from: Data(contentsOf: root.appendingPathComponent(stage).appendingPathComponent("rows.json")))
                .filter(\.isText)
        }
        let before = try load("before"), after = try load("after")
        // The same element after the change: same screen, step, desktop and name, the nearest box (a plate may move it).
        let afterByName = Dictionary(grouping: after, by: \.key)
        func match(_ row: W15KRow) -> W15KRow? {
            afterByName[row.key]?.min { hypot($0.rect.midX - row.rect.midX, $0.rect.midY - row.rect.midY)
                < hypot($1.rect.midX - row.rect.midX, $1.rect.midY - row.rect.midY) }
        }
        let f = { (value: Double) in String(format: "%.2f", value) }
        var out = "# W15K — contraste de R18 medido em pixels renderizados\n\n"
        out += "Chat, Replay e Ajustes na janela principal, 1440 × 900 desenhada a 2×, em Vidro, Fosco e Sólido, sobre 3 mesas inventadas "
        out += "(escura, clara, foto movimentada). Método e simulação do desfoque: comentário de `Tests/MiniBoxTests/RenderedContrastAuditTests.swift`.\n\n"
        out += "| Etapa | Linhas medidas | Falham |\n|---|---|---|\n"
        out += "| Antes | \(before.count) | \(before.filter { !$0.passes }.count) |\n| Depois | \(after.count) | \(after.filter { !$0.passes }.count) |\n\n"
        out += "## As 10 piores linhas de antes, e depois\n\n| Tela | Modo | Mesa | Elemento | Antes | Depois |\n|---|---|---|---|---|---|\n"
        for row in before.sorted(by: { $0.ratio < $1.ratio }).prefix(10) {
            let now = match(row).map { f($0.ratio) + ($0.passes ? " passa" : " **falha**") } ?? "não medido"
            out += "| \(row.screen) | \(row.mode) | \(row.desktop) | \(row.element) | \(f(row.ratio)) | \(now) |\n"
        }
        out += "\n## Todas as linhas de antes que falhavam\n\n| Tela | Modo | Mesa | Elemento | Antes | Depois |\n|---|---|---|---|---|---|\n"
        for row in before.filter({ !$0.passes }).sorted(by: { $0.ratio < $1.ratio }) {
            let now = match(row).map { f($0.ratio) + ($0.passes ? " passa" : " **falha**") } ?? "não medido"
            out += "| \(row.screen) | \(row.mode) | \(row.desktop) | \(row.element) | \(f(row.ratio)) | \(now) |\n"
        }
        out += "\n## Tabela completa (depois)\n\n| Tela | Modo | Mesa | Elemento | Texto | Fundo (mediana) | Razão | Mínimo | Resultado |\n|---|---|---|---|---|---|---|---|---|\n"
        for row in after.sorted(by: { ($0.screen, $0.mode, $0.desktop, $0.ratio) < ($1.screen, $1.mode, $1.desktop, $1.ratio) }) {
            let element = row.element.replacingOccurrences(of: "|", with: "/")
            out += "| \(row.screen) | \(row.mode) | \(row.desktop) | \(element) | \(row.text) | \(row.ground) | \(f(row.ratio)) | \(String(format: "%.1f", row.floor)) | \(row.passes ? "passa" : "**falha**") |\n"
        }
        try out.write(to: root.appendingPathComponent("contrast.md"), atomically: true, encoding: .utf8)
    }
}

// MARK: - Invented desktops (never the real wallpaper)

/// A dark desktop: a night-blue gradient with two dim shapes.
struct W15KDarkDesktop: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: [Color(red: 0.04, green: 0.05, blue: 0.09), Color(red: 0.10, green: 0.11, blue: 0.18)],
                               startPoint: .top, endPoint: .bottom)
                Circle().fill(Color(red: 0.16, green: 0.18, blue: 0.30)).frame(width: proxy.size.width * 0.4)
                    .position(x: proxy.size.width * 0.75, y: proxy.size.height * 0.3).blur(radius: 40)
                Ellipse().fill(Color(red: 0.07, green: 0.09, blue: 0.12)).frame(width: proxy.size.width * 1.2, height: proxy.size.height * 0.5)
                    .position(x: proxy.size.width * 0.4, y: proxy.size.height)
            }
        }
    }
}

/// A near-white desktop: paper white with a faint cool shade.
struct W15KBrightDesktop: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.98, green: 0.98, blue: 0.99), Color(red: 0.92, green: 0.93, blue: 0.95)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// A busy photo-like desktop: a bright sky, a white sun, saturated hills, a lake and sharp light stripes.
struct W15KBusyDesktop: View {
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(colors: [Color(red: 0.36, green: 0.62, blue: 0.92), Color(red: 0.98, green: 0.80, blue: 0.52),
                                        Color(red: 0.95, green: 0.45, blue: 0.30)], startPoint: .top, endPoint: .bottom)
                Circle().fill(Color.white).frame(width: size.width * 0.16)
                    .position(x: size.width * 0.22, y: size.height * 0.28)
                Ellipse().fill(Color(red: 0.12, green: 0.40, blue: 0.22)).frame(width: size.width * 1.1, height: size.height * 0.62)
                    .position(x: size.width * 0.3, y: size.height * 0.98)
                Ellipse().fill(Color(red: 0.62, green: 0.78, blue: 0.30)).frame(width: size.width * 0.8, height: size.height * 0.5)
                    .position(x: size.width * 0.85, y: size.height * 0.92)
                Rectangle().fill(Color(red: 0.55, green: 0.85, blue: 0.95)).frame(height: size.height * 0.1)
                    .position(x: size.width / 2, y: size.height * 0.95)
                ForEach(0..<9, id: \.self) { index in
                    Rectangle().fill(Color.white.opacity(index.isMultiple(of: 2) ? 0.85 : 0.35))
                        .frame(width: 10 + CGFloat(index % 3) * 14, height: size.height * 1.4)
                        .rotationEffect(.degrees(24))
                        .position(x: size.width * (0.08 + Double(index) * 0.11), y: size.height / 2)
                }
            }
        }
    }
}
