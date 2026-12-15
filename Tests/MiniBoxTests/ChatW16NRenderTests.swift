import AppKit
import SwiftUI
import Testing
import WebKit
@testable import MiniBoxCore
@testable import PrismTool

/// W16N pictures: the Chat's large viewer on a diagram (with "Perguntar sobre isto" and "Ver código") and on an SVG page
/// after a mixed zoom sequence, at 1440 × 900 and 1024 × 700, text 1.0× and 1.44×. Invented content only. Set
/// `MINIBOX_W16N_DIR` and `MINIBOX_W16N_STAGE` (before or after) to write them; `compare` joins both side by side.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_W16N_DIR"] != nil))
struct ChatW16NRenderTests {
    static let texts: [(name: String, scale: Double)] = [("texto-100", 1.0), ("texto-144", 1.44)]
    static let sizes: [NSSize] = [NSSize(width: 1440, height: 900), NSSize(width: 1024, height: 700)]

    private static var root: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_W16N_DIR"] ?? NSTemporaryDirectory()) }
    private static var stage: String { ProcessInfo.processInfo.environment["MINIBOX_W16N_STAGE"] ?? "after" }

    static let diagram = """
    Os passos de uma volta de domingo:

    ```mermaid
    flowchart LR
      A[Calibrar os pneus] --> B[Subir a serra]
      B --> C{Chuva?}
      C -->|sim| D[Voltar pela estrada]
      C -->|não| E[Descer pela trilha]
      E --> F[Café na padaria]
      D --> F
    ```
    """

    static let svg = """
    O mapa da trilha:

    ```svg
    <svg xmlns="http://www.w3.org/2000/svg" width="320" height="200" viewBox="0 0 320 200">
    <rect width="320" height="200" fill="#13161E"/>
    <path d="M20 170 C80 40 140 160 200 60 S290 120 300 30" stroke="#FF8A64" stroke-width="6" fill="none"/>
    <circle cx="20" cy="170" r="9" fill="#74CBE8"/><circle cx="300" cy="30" r="9" fill="#BBAAFF"/>
    <text x="34" y="186" fill="#EDF1F7" font-family="-apple-system" font-size="13">Largada</text>
    <text x="238" y="24" fill="#EDF1F7" font-family="-apple-system" font-size="13">Mirante</text>
    </svg>
    ```
    """

    /// One invented conversation with `markdown` as the answer.
    static func session(_ prompt: String, _ markdown: String) -> PrismCardSession {
        let session = ChatCoordinator.blank()
        session.turns = [PrismConversationTurn(prompt: prompt, markdown: markdown, isRunning: false, tier: .quickSummary)]
        return session
    }

    static func viewer(_ items: [MiniBoxViewerItem], metrics: MiniBoxScaleMetrics) -> (MiniBoxViewerSession, AnyView) {
        let session = MiniBoxViewerSession(items: items, index: 0, ask: { _ in })
        let view = AnyView(MiniBoxViewerPage(session: session, accent: prismAccent) {}
            .environment(\.miniboxIsGlassShell, false)
            .padding(MiniBoxTheme.Space.s3)
            .miniBoxWindowShell()
            .environment(\.miniboxScale, metrics))
        return (session, view)
    }

    /// Hosts `view` in a window, runs `steps` in it, then draws it at 2×.
    static func write(_ view: some View, _ size: NSSize, to url: URL,
                      steps: @MainActor (NSView) async throws -> Void = { _ in }) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<10 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(90))
        }
        try await steps(host)
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(90))
        }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
        window.contentView = nil
        window.close()
    }

    static func webView(in view: NSView) -> WKWebView? {
        if let web = view as? WKWebView { return web }
        for sub in view.subviews { if let web = webView(in: sub) { return web } }
        return nil
    }

    /// Runs `script` in the page's own client world (where the zoom script lives); its result as text.
    static func js(_ web: WKWebView, _ script: String) async -> String? {
        await withCheckedContinuation { done in
            web.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
                let text = (try? result.get()).map { "\($0)" }
                done.resume(returning: text)
            }
        }
    }

    /// The scale the page shows, read from the transform it applied.
    static func appliedScale(_ web: WKWebView) async -> Double? {
        guard let transform = await js(web, "document.getElementById('scene').style.transform") else { return nil }
        guard let range = transform.range(of: "scale(") else { return transform.isEmpty ? 1 : nil }
        return Double(transform[range.upperBound...].prefix { $0 != ")" })
    }

    typealias Step = (String, @MainActor () async -> Void)

    /// Opens `session`'s page in the viewer, runs the steps and draws it; one line of what the bar showed and what the
    /// page applied after each step.
    static func page(_ session: PrismCardSession, name: String, size: NSSize, metrics: MiniBoxScaleMetrics, out: URL,
                     steps: @escaping @MainActor (WKWebView, any MiniBoxViewerZoomControl) -> [Step]) async throws -> String {
        let (viewer, view) = Self.viewer(Self.items(session), metrics: metrics)
        var line = "\(name):"
        var gap = 0.0
        try await Self.write(view, size, to: out.appendingPathComponent("\(name).png")) { host in
            let web = try #require(Self.webView(in: host))
            for _ in 0..<30 where await Self.js(web, "typeof window.prismZoom") != "function" {
                try await Task.sleep(for: .milliseconds(100))
            }
            // A window off screen gets no animation frames: the page draws each zoom at once instead.
            _ = await Self.js(web, "window.requestAnimationFrame = f => { f(0); return 0; }; 1")
            for (title, step) in steps(web, viewer.zoom) {
                await step()
                try await Task.sleep(for: .milliseconds(350))
                let applied = await Self.appliedScale(web) ?? 0
                let level = Double((viewer.zoom as? MiniBoxViewerStepZoom)?.level ?? 0)
                gap = max(gap, abs(level - applied) * 100)
                line += " \(title) → mostra \(viewer.zoom.percentLabel), aplicado \(String(format: "%.2f", applied * 100))%;"
            }
        }
        return line + " nível≠página até \(String(format: "%.2f", gap)) pt"
    }

    @Test func states() async throws {
        let store = PrismSessionStore.shared
        try #require(store.rootDirectory.path.contains("minibox-prism-tests-"), "the session store is not the test folder")
        let suite = "minibox.test.w16n.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let out = Self.root.appendingPathComponent(Self.stage, isDirectory: true)
        var notes: [String] = []

        for size in Self.sizes {
            let sizeName = "\(Int(size.width))x\(Int(size.height))"
            for (textName, textScale) in Self.texts {
                let scale = MiniBoxDisplayScale(defaults: defaults)
                scale.set(readingScale: textScale, density: textScale > 1.3 ? .xl : .balanced, persist: false)
                let metrics = scale.metrics

                // 1. A diagram in the viewer, with the bar's ask action.
                let flow = Self.session("Desenhe a volta de domingo", Self.diagram)
                let (_, diagramView) = Self.viewer(Self.items(flow), metrics: metrics)
                try await Self.write(diagramView, size, to: out.appendingPathComponent("diagrama-perguntar-\(sizeName)-\(textName).png"))

                // 2. The same diagram with its Mermaid source open.
                let (diagramSession, codeView) = Self.viewer(Self.items(flow), metrics: metrics)
                Self.showCode(diagramSession)
                try await Self.write(codeView, size, to: out.appendingPathComponent("diagrama-codigo-\(sizeName)-\(textName).png"))

                // 3. A page after pinch 1.07, ⌘+, pinch 0.93, ⌘−, button +, pinch 1.096: 137%.
                let map = Self.session("Desenhe o mapa da trilha", Self.svg)
                notes.append(try await Self.page(map, name: "pagina-137-\(sizeName)-\(textName)", size: size, metrics: metrics, out: out) { web, zoom in
                    [("pinça 1,07", { _ = await Self.js(web, "window.prismZoom(1.07)") }),
                     ("⌘+", { zoom.stepIn() }),
                     ("pinça 0,93", { _ = await Self.js(web, "window.prismZoom(0.93)") }),
                     ("⌘−", { zoom.stepOut() }),
                     ("botão +", { zoom.stepIn() }),
                     ("pinça 1,096", { _ = await Self.js(web, "window.prismZoom(1.096)") })]
                })
                // 4. A pinch to 149,5%, then ⌘+: the next stop is 200%.
                notes.append(try await Self.page(map, name: "pagina-passo-\(sizeName)-\(textName)", size: size, metrics: metrics, out: out) { web, zoom in
                    [("pinça 1,495", { _ = await Self.js(web, "window.prismZoom(1.495)") }),
                     ("⌘+", { zoom.stepIn() })]
                })
                for session in [flow, map] { store.deleteSession(id: session.sessionID) }
            }
        }
        try notes.joined(separator: "\n").write(to: out.appendingPathComponent("medidas.txt"), atomically: true, encoding: .utf8)
    }

    @Test func compare() async throws {
        let before = Self.root.appendingPathComponent("before", isDirectory: true)
        let after = Self.root.appendingPathComponent("after", isDirectory: true)
        let out = Self.root.appendingPathComponent("compare", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let measures = { (dir: URL) -> [String: String] in
            let text = (try? String(contentsOf: dir.appendingPathComponent("medidas.txt"), encoding: .utf8)) ?? ""
            var result: [String: String] = [:]
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { continue }
                // The last step only: what the bar shows and what the page applies at the end.
                let steps = parts[1].split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
                let last = steps.dropLast().last.map { $0.components(separatedBy: "→ ").last ?? $0 } ?? ""
                result[String(parts[0]) + ".png"] = [last, steps.last ?? ""].joined(separator: " · ")
            }
            return result
        }
        let beforeMeasures = measures(before), afterMeasures = measures(after)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: after.path))?.filter { $0.hasSuffix(".png") }.sorted() ?? []
        for file in files {
            guard let left = NSImage(contentsOf: before.appendingPathComponent(file)),
                  let right = NSImage(contentsOf: after.appendingPathComponent(file)) else { continue }
            let size = right.size
            let gap: CGFloat = 24, label: CGFloat = 40
            let canvas = NSSize(width: size.width * 2 + gap, height: size.height + label)
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width), pixelsHigh: Int(canvas.height),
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
            let beforeLabel = ["Antes", beforeMeasures[file]].compactMap { $0 }.joined(separator: " · ")
            let afterLabel = ["Depois", afterMeasures[file]].compactMap { $0 }.joined(separator: " · ")
            (beforeLabel as NSString).draw(at: NSPoint(x: 12, y: size.height + 8), withAttributes: attrs)
            (afterLabel as NSString).draw(at: NSPoint(x: size.width + gap + 12, y: size.height + 8), withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
            try #require(rep.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent(file))
        }
    }

    // MARK: After W16N

    /// The conversation's ask reaches every item, so the bar shows "Perguntar sobre isto".
    static func items(_ session: PrismCardSession) -> [MiniBoxViewerItem] {
        ChatVisualViewer.items(session: session, sourceTitle: "Captura", ask: { _ in })
    }

    static func showCode(_ session: MiniBoxViewerSession) { session.showsCode = true }
}
