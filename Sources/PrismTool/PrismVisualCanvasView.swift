import AppKit
import MiniBoxCore
import SwiftUI
import WebKit

private struct PrismAskKey: EnvironmentKey {
    static let defaultValue: (@MainActor (String) -> Void)? = nil
}

extension EnvironmentValues {
    /// Sends a question to the open conversation.
    var prismAsk: (@MainActor (String) -> Void)? {
        get { self[PrismAskKey.self] }
        set { self[PrismAskKey.self] = newValue }
    }
}

struct PrismInlineVisual: View {
    let artifact: PrismVisualArtifact
    let isRunning: Bool
    let isHealing: Bool
    let onMermaidError: ((String, String) -> Void)?
    /// Opens the large viewer (the one "Expandir").
    var onStudio: (() -> Void)?
    var inStudio = false
    /// Set in the large viewer: the viewer's − % + drive the drawing or the page.
    var viewerZoom: MiniBoxViewerStepZoom?
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.prismAsk) private var onAsk
    @State private var pendingError: String?

    var body: some View {
        if case .mermaid(let source) = artifact, let diagram = MiniBoxDiagram(mermaid: source) {
            // On the stage the drawing fills the room under its header, centered, at the largest size that fits.
            MiniBoxDiagramView(diagram, source: source, accent: PrismChatMode.visual.color, fillsSpace: inStudio, zoom: viewerZoom,
                               onOpen: onStudio, onAsk: onAsk)
                .padding(inStudio ? .all : .vertical, metrics.space(inStudio ? 4 : 6))
        } else {
            page
        }
    }

    /// Kinds of Mermaid that the app does not draw yet, and pages the user asked for.
    private var page: some View {
        PrismVisualCanvasView(
            artifact: artifact,
            isHealing: isHealing && artifact.kind == .mermaid,
            onMermaidError: { message in
                // A closed fence may render before the provider finishes the rest
                // of the turn. Wait for its final source before requesting repair.
                if isRunning { pendingError = message }
                else { onMermaidError?(artifact.rawSource, message) }
            },
            onStudio: onStudio, inStudio: inStudio, viewerZoom: viewerZoom
        )
        // Inline the page fits the column at a reading height; "Expandir" opens it large in the viewer.
        .frame(height: inStudio ? nil : min(420, max(300, metrics.space(320))))
        .onChange(of: artifact) { pendingError = nil }
        .onChange(of: isRunning) {
            if !isRunning, let pendingError {
                onMermaidError?(artifact.rawSource, pendingError)
                self.pendingError = nil
            }
        }
    }
}

/// Renders Mermaid diagrams, inline SVG, or self-contained HTML inside a clean macOS WebKit canvas.
public struct PrismVisualCanvasView: View {
    public let artifact: PrismVisualArtifact
    public let isHealing: Bool
    public let onMermaidError: (@MainActor (String) -> Void)?

    private let onStudio: (() -> Void)?
    private let inStudio: Bool
    private let viewerZoom: MiniBoxViewerStepZoom?
    @Environment(\.miniboxScale) private var metrics
    @State private var webViewRef = WeakWebViewBox()
    /// The scale the page applied last, exactly as it reports it. Inline its percent shows rounded; in the viewer it
    /// is the viewer's level (`MiniBoxViewerStepZoom.contentApplied`), so the two never drift (W16N).
    @State private var pageScale: CGFloat = 1
    @State private var showSource = false

    private var supportsSourceToggle: Bool {
        artifact.kind == .html || artifact.kind == .svg
    }

    public init(
        artifact: PrismVisualArtifact,
        isHealing: Bool = false,
        onMermaidError: (@MainActor (String) -> Void)? = nil,
        onStudio: (() -> Void)? = nil,
        inStudio: Bool = false,
        viewerZoom: MiniBoxViewerStepZoom? = nil
    ) {
        self.artifact = artifact
        self.isHealing = isHealing
        self.onMermaidError = onMermaidError
        self.onStudio = onStudio
        self.inStudio = inStudio || viewerZoom != nil
        self.viewerZoom = viewerZoom
    }

    public var body: some View {
        VStack(spacing: 0) {
            // The one "Expandir" stays at the bar's right end. In a narrow column it moves up beside the badge and the
            // tools wrap under it instead of scrolling out of sight (W16K): every tool stays a visible icon.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    toolbar
                    expandButton
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: metrics.space(4)) {
                        if isHealing { healingSpinner }
                        if !inStudio { badgeLabel }
                        Spacer(minLength: 0)
                        expandButton
                    }
                    .padding(.leading, metrics.space(8)).padding(.top, metrics.space(4))
                    wrappedToolbar
                }
            }
            // The page keeps its own clicks; a double click on its bar opens the viewer.
            .background {
                if let onStudio { Color.clear.contentShape(Rectangle()).onTapGesture(count: 2, perform: onStudio) }
            }

            if showSource && supportsSourceToggle {
                ScrollView([.horizontal, .vertical]) {
                    Text(verbatim: artifact.rawSource)
                        .font(metrics.font(.mono))
                        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                        .lineSpacing(3.5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(metrics.space(12))
                }
                .frame(minHeight: 0, maxHeight: .infinity)
                .background(MiniBoxTheme.Obsidian.canvas)
            } else {
                PrismWebCanvasRepresentable(
                    html: Self.wrappedHTML(for: artifact),
                    artifact: artifact,
                    box: webViewRef,
                    scale: $pageScale,
                    onMermaidError: onMermaidError,
                    onLoad: applyViewerZoom
                )
                .id(artifact.kind)
                .frame(minHeight: 0, maxHeight: .infinity)
            }
        }
        .onChange(of: artifact) {
            pageScale = 1
            showSource = false
            if artifact.kind == .html { webViewRef.webView?.pageZoom = 1 }
        }
        // In the viewer one number is the zoom: its − % +, ⌘+ ⌘− ⌘0 set the level and the page applies it exactly;
        // a pinch inside the page reports the exact scale it applied, and that scale becomes the level.
        .onChange(of: viewerZoom?.level) { _, _ in applyViewerZoom() }
        .onChange(of: pageScale) { _, scale in viewerZoom?.contentApplied(scale) }
        .background(MiniBoxTheme.Obsidian.canvas)
        .clipShape(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
            .strokeBorder(MiniBoxTheme.Obsidian.lineStrong, lineWidth: 0.75))
    }

    private var toolbar: some View {
        HStack(spacing: metrics.space(4)) {
            if isHealing { healingSpinner }
            if !inStudio {
                badgeLabel
                Spacer(minLength: 0)
            }
            tools(wrapping: false)
        }
        .modifier(ToolbarStyle(metrics: metrics, compact: onStudio != nil))
    }

    /// The same tools in rows that wrap, for a column too narrow for one line. The badge sits above, beside Expandir.
    private var wrappedToolbar: some View {
        FlowWrapRow(spacing: metrics.space(4), alignment: .leading) {
            tools(wrapping: true)
        }
        .modifier(ToolbarStyle(metrics: metrics, compact: onStudio != nil))
    }

    @ViewBuilder private var expandButton: some View {
        if let onStudio {
            MiniBoxExpandButton(action: onStudio).padding(.trailing, metrics.space(6))
        }
    }

    private var healingSpinner: some View {
        ProgressView().controlSize(.mini).help("Corrigindo sintaxe…")
    }

    private var badgeLabel: some View {
        Text(isHealing ? "Corrigindo…" : badge)
            .foregroundStyle(.white.opacity(0.7))
            .lineLimit(1)
            .padding(.leading, metrics.space(4))
    }

    private struct ToolbarStyle: ViewModifier {
        let metrics: MiniBoxScaleMetrics
        let compact: Bool
        func body(content: Content) -> some View {
            content
                .buttonStyle(.plain)
                .font(metrics.font(11, weight: .medium))
                .foregroundStyle(.white.opacity(0.86))
                .padding(.horizontal, metrics.space(8))
                .padding(.vertical, metrics.space(compact ? 3 : 5))
        }
    }

    /// Source toggle, zoom, fit and copy. `wrapping` drops the spacer, which would fill a whole wrapped line.
    @ViewBuilder private func tools(wrapping: Bool) -> some View {
        if supportsSourceToggle {
            // The words when they fit, else two icons with their names on hover (W16K: 160 pt of words at 1.44×).
            ViewThatFits(in: .horizontal) {
                sourceToggle(icons: false)
                sourceToggle(icons: true)
            }
        }
        if !showSource && viewerZoom == nil {
            HStack(spacing: 0) {
                control("minus", "Reduzir") { adjust(0.8) }
                Button("\(Int((pageScale * 100).rounded()))%") { adjust(0) }
                    .monospacedDigit()
                    .fixedSize()
                    .help("Restaurar zoom")
                control("plus", "Ampliar") { adjust(1.25) }
            }
            .background(Capsule().fill(.white.opacity(0.055)))
            ViewThatFits(in: .horizontal) {
                Button("Ajustar") { adjust(0) }
                    .fixedSize()
                    .padding(.horizontal, metrics.space(6))
                control("arrow.up.left.and.down.right.magnifyingglass", "Ajustar") { adjust(0) }
            }
        }
        if inStudio {
            if !wrapping { Spacer(minLength: 0) }
            if !showSource {
                Button(action: snapshotToClipboard) { Label("Copiar PNG", systemImage: "photo") }.fixedSize()
            }
        } else {
            control("chevron.left.forwardslash.chevron.right", "Copiar código", copySource)
            if !showSource {
                control("photo", "Copiar imagem (PNG)", snapshotToClipboard)
            }
        }
    }

    private var badge: String {
        switch artifact {
        case .mermaid: "Mermaid"
        case .html: "HTML"
        case .svg: "SVG"
        }
    }

    private func sourceToggle(icons: Bool) -> some View {
        HStack(spacing: 2) {
            if icons {
                modeToggleIcon("eye", "Preview", isSelected: !showSource) { showSource = false }
                modeToggleIcon("curlybraces", "Código", isSelected: showSource) { showSource = true }
            } else {
                modeToggleButton("Preview", isSelected: !showSource) { showSource = false }
                modeToggleButton("Código", isSelected: showSource) { showSource = true }
            }
        }
        .padding(2)
        .background(Capsule().fill(.white.opacity(0.06)))
        .fixedSize()
    }

    private func modeToggleIcon(_ symbol: String, _ name: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(metrics.iconFont(11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? MiniBoxTheme.Obsidian.ink : Color.white.opacity(0.68))
                .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(22))
                .background(Capsule().fill(isSelected ? Color.white.opacity(0.14) : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: name, side: .bottom)
    }

    private func modeToggleButton(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(metrics.font(11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? MiniBoxTheme.Obsidian.ink : Color.white.opacity(0.68))
                .padding(.horizontal, metrics.space(8))
                .frame(height: metrics.controlHeight(22))
                .background(
                    Capsule().fill(isSelected ? Color.white.opacity(0.14) : Color.clear)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private func control(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(metrics.iconFont(11, weight: .medium))
                .frame(width: metrics.controlHeight(25), height: metrics.controlHeight(24))
                .contentShape(Rectangle())
        }
        .miniBoxIconLabel(name: title, side: .bottom)
    }

    /// Puts the viewer's level on the page, when the page does not show it yet: 1 is the page at its own size, fitted.
    /// The page gets the level itself, never a step relative to a rounded percent.
    private func applyViewerZoom() {
        guard let viewerZoom, let level = viewerZoom.pendingLevel, let webView = webViewRef.webView else { return }
        if artifact.kind == .html {
            webView.pageZoom = level
            pageScale = level
            viewerZoom.contentApplied(level)
            return
        }
        // The page answers with the scale it applied (`prismScale`), which lands in `pageScale`.
        webView.evaluateJavaScript(Self.zoomScript(to: level), in: nil, in: .defaultClient, completionHandler: nil)
    }

    /// The call that sets the page's scale to `level`, exactly.
    static func zoomScript(to level: CGFloat) -> String { "window.prismZoomTo(\(Double(level)))" }

    private func adjust(_ factor: Double) {
        guard let webView = webViewRef.webView else { return }
        if artifact.kind == .html {
            webView.pageZoom = factor == 0 ? 1 : min(4, max(0.5, webView.pageZoom * factor))
            pageScale = webView.pageZoom
            return
        }
        webView.evaluateJavaScript("window.prismZoom(\(factor))", in: nil, in: .defaultClient, completionHandler: nil)
    }

    // Only our isolated WebKit client can run the viewport controls. Generated SVG and
    // HTML keep content scripts disabled. SVG fitting also works before Mermaid loads.
    nonisolated static let zoomScript = """
    (() => {
      const surface = document.getElementById('surface');
      const scene = document.getElementById('scene');
      const svg = scene.querySelector('svg');
      if (svg && !svg.hasAttribute('viewBox')) {
        const w = parseFloat(svg.getAttribute('width')), h = parseFloat(svg.getAttribute('height'));
        if (w && h) svg.setAttribute('viewBox', '0 0 ' + w + ' ' + h);
      }
      let scale = 1, x = 0, y = 0, pinch = 1, drag, frame;
      function draw() {
        if (frame) return;
        frame = requestAnimationFrame(() => {
          frame = 0;
          const limit = (offset, size) => {
            const edge = size * Math.max(0, scale - 1) / 2;
            return Math.min(edge, Math.max(-edge, offset));
          };
          x = limit(x, scene.clientWidth);
          y = limit(y, scene.clientHeight);
          scene.style.transform = 'translate(' + x + 'px,' + y + 'px) scale(' + scale + ')';
        });
      }
      const clamp = s => Math.min(8, Math.max(.25, s));
      // Every scale the page applies goes back exactly, never rounded: the viewer shows this number (W16N).
      const report = () => { window.webkit.messageHandlers.prismScale.postMessage(scale); return scale; };
      window.prismZoom = (factor, cx = 0, cy = 0) => {
        const next = factor ? clamp(scale * factor) : 1;
        x = factor ? cx + (x - cx) * next / scale : 0;
        y = factor ? cy + (y - cy) * next / scale : 0;
        scale = next;
        draw();
        return report();
      };
      // The viewer's level, as is: its − % + and ⌘+ ⌘− ⌘0 set the scale itself, around the middle.
      window.prismZoomTo = level => {
        const next = clamp(level);
        x = x * next / scale;
        y = y * next / scale;
        scale = next;
        draw();
        return report();
      };
      function zoomAt(e, factor) {
        e.preventDefault();
        window.prismZoom(factor, e.clientX - innerWidth / 2, e.clientY - innerHeight / 2);
      }
      surface.addEventListener('wheel', e => {
        if (!scene.querySelector('pre')) zoomAt(e, Math.exp(-e.deltaY * .005));
      }, {passive:false});
      surface.addEventListener('gesturestart', e => { e.preventDefault(); pinch = 1; });
      surface.addEventListener('gesturechange', e => { zoomAt(e, e.scale / pinch); pinch = e.scale; });
      surface.onpointerdown = e => {
        surface.setPointerCapture(e.pointerId);
        drag = [e.clientX - x, e.clientY - y];
      };
      surface.onpointermove = e => {
        if (!drag) return;
        x = e.clientX - drag[0]; y = e.clientY - drag[1]; draw();
      };
      surface.onlostpointercapture = () => { drag = null; };
      surface.ondblclick = () => window.prismZoom(0);
    })();
    """

    static func allowsContentJavaScript(for artifact: PrismVisualArtifact) -> Bool {
        switch artifact {
        case .mermaid, .html: return true
        case .svg: return false
        }
    }

    static func navigationPolicy(for url: URL?) -> WKNavigationActionPolicy {
        guard let url else { return .cancel }
        let raw = url.absoluteString
        if raw == "about:blank" || raw.hasPrefix("about:blank#") || raw.hasPrefix("about:blank%23") {
            return .allow
        }
        return .cancel
    }

    static func copySourceToastTitle(for artifact: PrismVisualArtifact) -> String {
        switch artifact {
        case .html: return "HTML copiado"
        case .svg: return "SVG copiado"
        case .mermaid: return "Diagrama copiado"
        }
    }

    static let copyImageToastTitle = "Imagem copiada"

    static func wrappedHTML(for artifact: PrismVisualArtifact) -> String {
        let base = """
        <!doctype html><html><head><meta charset="utf-8">
        <style>
          \(MiniBoxTheme.obsidianCSSVariables)
          *, *::before, *::after { box-sizing: border-box; }
          :root { color-scheme: dark; }
          body { margin:0; background:var(--mb-bg); color:var(--mb-fg); font:13px/1.5 -apple-system,sans-serif; }
          button, .btn { background:var(--mb-secondary-bg); color:var(--mb-secondary-fg); border:1px solid var(--mb-border); border-radius:7px; padding:6px 12px; font-weight:600; }
          button.primary, .btn-primary { background:var(--mb-primary-bg); color:var(--mb-primary-fg); border-color:rgba(255,255,255,0.20); }
          button.destructive, .btn-destructive { background:var(--mb-destructive-solid-bg); color:var(--mb-destructive-solid-fg); border-color:rgba(255,255,255,0.18); }
          table { border-collapse:collapse; width:100%; background:var(--mb-card); border:1px solid var(--mb-border); border-radius:8px; overflow:hidden; }
          th, td { padding:8px 10px; border-bottom:1px solid var(--mb-border); text-align:left; }
          th { color:var(--mb-muted); font-size:11px; text-transform:uppercase; letter-spacing:0.04em; }
        </style>
        """
        if case .html(let raw) = artifact {
            if raw.localizedCaseInsensitiveContains("<html") || raw.localizedCaseInsensitiveContains("<!doctype html") {
                return raw
            }
            return base + "</head><body style='padding:16px'>\(raw)</body></html>"
        }
        let diagram: String
        if case .mermaid(let code) = artifact {
            let escaped = code.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            diagram = """
            <div id="loading">Desenhando diagrama Mermaid…</div>
            <pre hidden id="source">\(escaped)</pre>
            <script type="module">
              const scene = document.getElementById('scene');
              const source = document.getElementById('source').textContent;
              function showSource() {
                document.getElementById('loading').remove();
                document.getElementById('source').hidden = false;
              }
              let mermaid;
              try {
                mermaid = (await import('https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.esm.min.mjs')).default;
              } catch (_) { showSource(); }
              if (mermaid) {
                try {
                  mermaid.initialize({
                    startOnLoad:false, securityLevel:'strict', theme:'base', suppressErrorRendering:true,
                    flowchart:{padding:18, nodeSpacing:40, rankSpacing:52, curve:'basis'},
                    themeVariables:{
                      darkMode:true, background:'#0b0d12', primaryColor:'#161a24',
                      primaryTextColor:'#e8ecf4', primaryBorderColor:'#2d3548',
                      secondaryColor:'#20283a', secondaryTextColor:'#e8ecf4', secondaryBorderColor:'#495778',
                      tertiaryColor:'#11151e', tertiaryTextColor:'#e8ecf4', tertiaryBorderColor:'#2d3548',
                      lineColor:'#7c8cff', edgeLabelBackground:'#0b0d12', textColor:'#e8ecf4',
                      fontFamily:'-apple-system, BlinkMacSystemFont, sans-serif', fontSize:'14px'
                    },
                    themeCSS:'.node rect {rx:8px; ry:8px} .flowchart-link {stroke-width:1.5px} .marker {fill:#7c8cff; stroke:#7c8cff}'
                  });
                  const rendered = await mermaid.render('prismDiagram', source);
                  scene.innerHTML = rendered.svg;
                } catch (err) {
                  showSource();
                  window.webkit.messageHandlers.miniboxMermaidError.postMessage({source, message:String(err.message || err)});
                }
              }
            </script>
            """
        } else {
            diagram = artifact.rawSource
        }
        return base + """
        <style>
          #surface { position:fixed; inset:0; overflow:hidden; cursor:grab;
            background:radial-gradient(#ffffff10 .75px, transparent 1px) center/16px 16px; }
          #surface:active { cursor:grabbing; }
          #scene { position:absolute; inset:12px; transform-origin:center; }
          #scene > svg { width:100% !important; height:100% !important; max-width:none !important;
            display:block; user-select:none; }
          #loading { display:grid; height:100%; place-items:center; color:#adb7d4; }
          #source { margin:0; height:100%; overflow:auto; white-space:pre-wrap; font:12px/1.5 ui-monospace; }
        </style></head>
        <body><div id="surface"><div id="scene">\(diagram)</div></div></body></html>
        """
    }

    private func copySource() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(artifact.rawSource, forType: .string)
        ToastHUD.shared.show(
            title: Self.copySourceToastTitle(for: artifact),
            symbolName: "doc.on.clipboard.fill",
            accent: MiniBoxTheme.signalGreen
        )
    }

    private func snapshotToClipboard() {
        guard let webView = webViewRef.webView else { return }
        let config = WKSnapshotConfiguration()
        webView.takeSnapshot(with: config) { image, _ in
            guard let image else { return }
            Task { @MainActor in
                NSPasteboard.general.clearContents()
                if let tiff = image.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    NSPasteboard.general.declareTypes([.png, .tiff], owner: nil)
                    NSPasteboard.general.setData(png, forType: .png)
                    NSPasteboard.general.setData(tiff, forType: .tiff)
                } else {
                    NSPasteboard.general.writeObjects([image])
                }
                ToastHUD.shared.show(
                    title: Self.copyImageToastTitle,
                    symbolName: "photo.fill",
                    accent: MiniBoxTheme.signalGreen
                )
            }
        }
    }
}

@MainActor
private final class WeakWebViewBox {
    weak var webView: WKWebView?
}

// An inline canvas must not trap normal scrolling through the chat. Keep
// pinch, toolbar and command-wheel zoom, and ordinary wheel zoom in Studio.
private final class PrismCanvasWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        if let enclosingScrollView, !event.modifierFlags.contains(.command) {
            enclosingScrollView.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

private struct PrismWebCanvasRepresentable: NSViewRepresentable {
    let html: String
    let artifact: PrismVisualArtifact
    let box: WeakWebViewBox
    @Binding var scale: CGFloat
    let onMermaidError: (@MainActor (String) -> Void)?
    /// The page finished loading: a level set before it could apply is applied now.
    let onLoad: @MainActor () -> Void

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // Interactive HTML and Mermaid diagrams run inside an isolated non-persistent WebKit sandbox;
        // external top-level navigations remain strictly blocked by WKNavigationDelegate.
        config.defaultWebpagePreferences.allowsContentJavaScript = PrismVisualCanvasView.allowsContentJavaScript(for: artifact)
        let bridge = MermaidErrorBridge(coordinator: context.coordinator)
        config.userContentController.add(bridge, name: "miniboxMermaidError")
        if artifact.kind != .html {
            let controller = config.userContentController
            controller.addUserScript(WKUserScript(source: PrismVisualCanvasView.zoomScript,
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
            controller.add(context.coordinator, contentWorld: .defaultClient, name: "prismScale")
            context.coordinator.scale = $scale
        }
        let webView = PrismCanvasWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        box.webView = webView
        context.coordinator.onMermaidError = onMermaidError
        context.coordinator.onLoad = onLoad
        context.coordinator.expectedMermaidSource = mermaidSource(for: artifact)
        context.coordinator.lastHTML = html
        webView.loadHTMLString(html, baseURL: nil)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        box.webView = nsView
        context.coordinator.onMermaidError = onMermaidError
        context.coordinator.onLoad = onLoad
        if context.coordinator.lastHTML != html {
            context.coordinator.expectedMermaidSource = mermaidSource(for: artifact)
            context.coordinator.lastHTML = html
            nsView.loadHTMLString(html, baseURL: nil)
        }
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        coordinator.onMermaidError = nil
        coordinator.onLoad = nil
        nsView.navigationDelegate = nil
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "prismScale", contentWorld: .defaultClient)
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "miniboxMermaidError")
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    private func mermaidSource(for artifact: PrismVisualArtifact) -> String? {
        if case .mermaid(let code) = artifact {
            return code.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var lastHTML: String = ""
        var scale: Binding<CGFloat>?
        var onLoad: (@MainActor () -> Void)?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let applied = message.body as? NSNumber { scale?.wrappedValue = CGFloat(applied.doubleValue) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onLoad?()
        }

        var expectedMermaidSource: String?
        var onMermaidError: (@MainActor (String) -> Void)?

        func handleMermaidError(source: String?, message: String) {
            // Require the exact Mermaid source from the failing diagram and match it against the
            // currently displayed diagram so a sourceless or late error can never repair the wrong turn.
            guard let expected = expectedMermaidSource, let source else { return }
            let normalizedIncoming = source.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalizedIncoming.isEmpty, normalizedIncoming == expected else { return }
            onMermaidError?(message)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            // Allow only the initial local `loadHTMLString` (`about:blank` + in-page anchors); cancel all external links & remote navigations.
            decisionHandler(PrismVisualCanvasView.navigationPolicy(for: navigationAction.request.url))
        }
    }

    private final class MermaidErrorBridge: NSObject, WKScriptMessageHandler {
        weak var coordinator: Coordinator?

        init(coordinator: Coordinator) {
            self.coordinator = coordinator
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            let source: String?
            let errText: String
            if let dict = message.body as? [String: Any] {
                source = dict["source"] as? String
                errText = (dict["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Mermaid syntax error"
            } else {
                source = nil
                errText = (message.body as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Mermaid syntax error"
            }
            guard !errText.isEmpty else { return }
            Task { @MainActor [weak coordinator] in
                coordinator?.handleMermaidError(source: source, message: errText)
            }
        }
    }
}
