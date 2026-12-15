import AppKit
import SwiftUI
import Testing
import WebKit
@testable import MiniBoxCore
@testable import PrismTool

/// W16T pictures: an invented HTML page in the Chat's large viewer at fit (100%), after a pinch to 200% over one spot of
/// the page, and after ⌘+ three times (200%), at 1440 × 900 and 1024 × 700. Set `MINIBOX_W16T_DIR` and
/// `MINIBOX_W16T_STAGE` (before or after) to write them; `compare` joins both side by side.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_W16T_DIR"] != nil))
struct ChatW16TRenderTests {
    static let sizes: [NSSize] = [NSSize(width: 1440, height: 900), NSSize(width: 1024, height: 700)]

    private static var root: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_W16T_DIR"] ?? NSTemporaryDirectory()) }
    private static var stage: String { ProcessInfo.processInfo.environment["MINIBOX_W16T_STAGE"] ?? "after" }

    static let page = """
    O relatório da volta:

    ```html
    <!doctype html><html><head><meta charset="utf-8"><style>
    body { margin:0; padding:28px 36px; background:#0B0D12; color:#EDF1F7; font:15px/1.6 -apple-system, sans-serif; }
    h1 { font-size:26px; margin:0 0 6px; } .sub { color:#9AA3B2; margin:0 0 22px; }
    .row { display:flex; gap:24px; align-items:flex-start; }
    .text { flex:1; } .text p { margin:0 0 14px; }
    #mirante { width:240px; flex:none; padding:16px 18px; border-radius:12px; background:#13161E;
      border:1px solid rgba(255,255,255,0.14); }
    #mirante b { display:block; font-size:20px; color:#FF8A64; } #mirante span { color:#9AA3B2; font-size:13px; }
    table { border-collapse:collapse; width:100%; margin-top:18px; }
    th, td { padding:8px 10px; border-bottom:1px solid rgba(255,255,255,0.10); text-align:left; }
    th { color:#9AA3B2; font-size:12px; text-transform:uppercase; letter-spacing:.04em; }
    </style></head><body>
    <h1>Volta da Serra do Rio d'Una</h1>
    <p class="sub">Domingo, 42 km, 1.180 m de subida · relatório inventado para o teste</p>
    <div class="row">
      <div class="text">
        <p>A largada foi na praça às 7h10, com neblina baixa e pneus a 24 psi. Os primeiros 9 km sobem pela estrada de chão
        até a capela, num ritmo de conversa.</p>
        <p>Depois da capela a trilha estreita e entra na mata. Há três trechos de pedra solta antes do mirante; o segundo
        pede descer da bicicleta e empurrar por uns 200 metros.</p>
        <p>Na descida, o trecho de raízes perto do córrego estava seco. O grupo parou no café da padaria às 11h40.</p>
      </div>
      <div id="mirante"><b>Mirante · 1.240 m</b><span>Ponto mais alto da volta, vista para a lagoa e para o mar.</span></div>
    </div>
    <table>
      <tr><th>Trecho</th><th>Distância</th><th>Subida</th><th>Tempo</th></tr>
      <tr><td>Praça → capela</td><td>9,2 km</td><td>410 m</td><td>48 min</td></tr>
      <tr><td>Capela → mirante</td><td>7,8 km</td><td>630 m</td><td>1 h 12 min</td></tr>
      <tr><td>Mirante → córrego</td><td>11,5 km</td><td>80 m</td><td>39 min</td></tr>
      <tr><td>Córrego → padaria</td><td>13,5 km</td><td>60 m</td><td>41 min</td></tr>
    </table>
    </body></html>
    ```
    """

    static func session() -> PrismCardSession {
        let session = ChatCoordinator.blank()
        session.turns = [PrismConversationTurn(prompt: "Monte o relatório da volta", markdown: page, isRunning: false, tier: .quickSummary)]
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

    /// The spot of the page the pinch is over: 30% across and 40% down the "Mirante" box, in the web view's points.
    static let spot = (x: 0.3, y: 0.4)

    /// Where the spot is now, in the web view's points (top-left). Nil before the page has laid out.
    static func spotPoint(_ web: WKWebView) async -> CGPoint? {
        let script = """
        (() => { const r = document.getElementById('mirante').getBoundingClientRect();
          return [r.left + \(spot.x) * r.width, r.top + \(spot.y) * r.height].join(','); })()
        """
        guard let text = await ChatW16NRenderTests.js(web, script) else { return nil }
        let parts = text.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        let zoom = Double(web.pageZoom)
        return CGPoint(x: parts[0] * zoom, y: parts[1] * zoom)
    }

    static func hasMirante(_ web: WKWebView) async -> Bool {
        await ChatW16NRenderTests.js(web, "document.getElementById('mirante') ? 'yes' : 'no'") == "yes"
    }

    enum Gesture { case none, pinch, keys }

    /// Opens the page in the viewer, runs `gesture` and draws it; one line of what the bar shows, the page's zoom and
    /// how far the spot under the pointer moved.
    static func shot(name: String, size: NSSize, metrics: MiniBoxScaleMetrics, gesture: Gesture, out: URL) async throws -> String {
        let items = ChatVisualViewer.items(session: Self.session(), sourceTitle: "Captura", ask: { _ in })
        let (viewer, view) = Self.viewer(items, metrics: metrics)
        var line = "\(name):"
        try await Self.write(view, size, to: out.appendingPathComponent("\(name).png")) { host in
            let web = try #require(ChatW16NRenderTests.webView(in: host))
            for _ in 0..<60 where !(await Self.hasMirante(web)) { try await Task.sleep(for: .milliseconds(100)) }
            try await Task.sleep(for: .milliseconds(300))
            let start = try #require(await Self.spotPoint(web))
            switch gesture {
            case .none:
                break
            case .pinch:
                // Ten trackpad steps of 7.18%: 1.0718^10 = 2.
                for _ in 0..<10 {
                    Self.pinch(web, by: 0.071_773_462_5, at: start)
                    try await Task.sleep(for: .milliseconds(60))
                }
            case .keys:
                for _ in 0..<3 {
                    viewer.zoom.stepIn()
                    try await Task.sleep(for: .milliseconds(400))
                }
            }
            try await Task.sleep(for: .milliseconds(600))
            let end = await Self.spotPoint(web) ?? .zero
            let moved = hypot(end.x - start.x, end.y - start.y)
            line += " mostra \(viewer.zoom.percentLabel), página \(String(format: "%.0f", Double(web.pageZoom) * 100))%"
            if gesture == .pinch { line += ", ponto sob o cursor andou \(String(format: "%.1f", moved)) pt" }
        }
        return line
    }

    /// Hosts `view` in an off-screen window, runs `steps`, then draws it at 2×. WebKit draws the page in its own
    /// process, so the page is added from its own snapshot at its place in the window.
    static func write(_ view: some View, _ size: NSSize, to url: URL,
                      steps: @MainActor (NSView) async throws -> Void) async throws {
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
        host.layoutSubtreeIfNeeded()
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        if let web = ChatW16NRenderTests.webView(in: host) {
            let config = WKSnapshotConfiguration()
            config.snapshotWidth = NSNumber(value: Double(web.bounds.width))
            let image = try await web.takeSnapshot(configuration: config)
            let frame = web.convert(web.bounds, to: host)
            // The host is flipped (top-left); the bitmap context is bottom-left.
            let rect = host.isFlipped ? NSRect(x: frame.minX, y: size.height - frame.maxY, width: frame.width, height: frame.height) : frame
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: rect)
            NSGraphicsContext.restoreGraphicsState()
        }
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
        window.contentView = nil
        window.close()
    }

    @Test func states() async throws {
        let store = PrismSessionStore.shared
        try #require(store.rootDirectory.path.contains("minibox-prism-tests-"), "the session store is not the test folder")
        let suite = "minibox.test.w16t.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let out = Self.root.appendingPathComponent(Self.stage, isDirectory: true)
        let metrics = MiniBoxDisplayScale(defaults: defaults).metrics
        var notes: [String] = []
        for size in Self.sizes {
            let sizeName = "\(Int(size.width))x\(Int(size.height))"
            notes.append(try await Self.shot(name: "pagina-100-\(sizeName)", size: size, metrics: metrics, gesture: .none, out: out))
            notes.append(try await Self.shot(name: "pagina-pinca-200-\(sizeName)", size: size, metrics: metrics, gesture: .pinch, out: out))
            notes.append(try await Self.shot(name: "pagina-teclas-200-\(sizeName)", size: size, metrics: metrics, gesture: .keys, out: out))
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
                result[String(parts[0]) + ".png"] = parts[1].trimmingCharacters(in: .whitespaces)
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
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 20), .foregroundColor: NSColor.white]
            let beforeLabel = ["Antes", beforeMeasures[file]].compactMap { $0 }.joined(separator: " · ")
            let afterLabel = ["Depois", afterMeasures[file]].compactMap { $0 }.joined(separator: " · ")
            (beforeLabel as NSString).draw(at: NSPoint(x: 12, y: size.height + 9), withAttributes: attrs)
            (afterLabel as NSString).draw(at: NSPoint(x: size.width + gap + 12, y: size.height + 9), withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
            let name = file.replacingOccurrences(of: ".png", with: "-antes-depois.png")
            try #require(rep.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent(name))
        }
    }

    // MARK: After W16T

    /// A trackpad pinch step over the page, as `magnify(with:)` hands it to the viewer's zoom. (Before W16T the pinch
    /// reached a WKWebView with magnification off and nothing zoomed.)
    static func pinch(_ web: WKWebView, by magnification: CGFloat, at point: CGPoint) {
        (web as? PrismCanvasWebView)?.viewerPinch(by: magnification, at: point)
    }
}
