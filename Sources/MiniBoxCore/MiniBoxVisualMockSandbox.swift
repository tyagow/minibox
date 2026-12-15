import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

public enum MiniBoxVisualMockKind: String, Codable, Equatable, Hashable, Sendable {
    case html, svg, imageBase64 = "image_base64", imageFile = "image_file"

    public var isImage: Bool { self == .imageBase64 || self == .imageFile }
}

// Encode the wire format in snake_case. Also accept Swift property names from local callers.
private enum MockAlias: String, CodingKey {
    case filePath, reviewID, viewportWidth, viewportHeight, allowPins, variantID, xPct, yPct, viewportX, viewportY
}

public struct MiniBoxVisualMockVariant: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let kind: MiniBoxVisualMockKind
    public let content: String?
    public let filePath: String?
    public let notes: String?

    public init(id: String, label: String, kind: MiniBoxVisualMockKind, content: String? = nil,
                filePath: String? = nil, notes: String? = nil) {
        self.id = id
        self.label = label
        self.kind = kind
        self.content = content.flatMap {
            kind == .imageBase64 || $0.utf8.count <= MiniBoxVisualMockHTMLSanitizer.byteLimit ? $0 : nil
        }
        self.filePath = filePath.flatMap { Self.localPath($0) == nil ? nil : $0 }
        self.notes = notes
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, kind, content, filePath = "file_path", notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let aliases = try decoder.container(keyedBy: MockAlias.self)
        let id = try c.decode(String.self, forKey: .id)
        try self.init(id: id, label: c.decodeIfPresent(String.self, forKey: .label) ?? id,
                      kind: c.decode(MiniBoxVisualMockKind.self, forKey: .kind),
                      content: c.decodeIfPresent(String.self, forKey: .content),
                      filePath: c.decodeIfPresent(String.self, forKey: .filePath)
                        ?? aliases.decodeIfPresent(String.self, forKey: .filePath),
                      notes: c.decodeIfPresent(String.self, forKey: .notes))
        guard !id.isEmpty, kind == .imageFile ? filePath != nil : content?.isEmpty == false else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid mock variant"))
        }
    }

    // Normalize macOS temporary directory aliases and MiniBox's managed mock-assets folder before opening without symlinks.
    private static func localPath(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.utf8.contains(0), !path.split(separator: "/").contains(".."),
              ["png", "jpg", "jpeg", "webp", "svg"].contains((path as NSString).pathExtension.lowercased()) else { return nil }
        func canonical(_ value: String) -> String {
            value.hasPrefix("/tmp/") || value.hasPrefix("/var/") ? "/private" + value : value
        }
        let local = canonical(path)
        let temp = canonical(FileManager.default.temporaryDirectory.path)
        let managedAssets = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("MiniBox/mock-assets", isDirectory: true).path
        let isManagedAsset = managedAssets.map { local.hasPrefix($0 + "/") } ?? false
        return local.hasPrefix("/private/tmp/") || local.hasPrefix(temp + "/") || isManagedAsset ? local : nil
    }

    fileprivate func imageData() async -> Data? {
        if kind == .imageBase64, let content {
            let encoded = content.hasPrefix("data:image/") ? String(content.drop(while: { $0 != "," }).dropFirst()) : content
            return Data(base64Encoded: encoded)
        }
        guard kind == .imageFile, let filePath, let path = Self.localPath(filePath) else { return nil }
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid(), info.st_nlink == 1, info.st_size > 0 else { return nil }
        let svg = (path as NSString).pathExtension.lowercased() == "svg"
        guard !svg || info.st_size <= MiniBoxVisualMockHTMLSanitizer.byteLimit,
              let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: Int(info.st_size)),
              data.count == info.st_size else { return nil }
        if svg {
            guard String(data: data, encoding: .utf8)?.contains("<svg") == true else { return nil }
        } else {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let type = CGImageSourceGetType(source) as String?,
                  [UTType.png, .jpeg, .webP].contains(where: { $0.identifier == type }) else { return nil }
        }
        return data
    }
}

public struct MiniBoxVisualMock: Codable, Equatable, Hashable, Sendable {
    public let reviewID: String?
    public let revision: Int
    public let title: String?
    public let viewportWidth: Int
    public let viewportHeight: Int
    public let allowPins: Bool
    public let variants: [MiniBoxVisualMockVariant]

    public init(reviewID: String? = nil, revision: Int = 1, title: String? = nil,
                viewportWidth: Int = 800, viewportHeight: Int = 540, allowPins: Bool = true,
                variants: [MiniBoxVisualMockVariant]) {
        self.reviewID = reviewID
        self.revision = revision
        self.title = title
        self.viewportWidth = min(1920, max(240, viewportWidth))
        self.viewportHeight = min(1400, max(180, viewportHeight))
        self.allowPins = allowPins
        precondition(Self.valid(variants), "Expected 1–4 distinct variants")
        self.variants = variants
    }

    private static func valid(_ variants: [MiniBoxVisualMockVariant]) -> Bool {
        (1...4).contains(variants.count) && Set(variants.map(\.id)).count == variants.count
    }

    private enum CodingKeys: String, CodingKey {
        case reviewID = "review_id", revision, title, viewportWidth = "viewport_width"
        case viewportHeight = "viewport_height", allowPins = "allow_pins", variants
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let aliases = try decoder.container(keyedBy: MockAlias.self)
        let variants = try c.decode([MiniBoxVisualMockVariant].self, forKey: .variants)
        guard Self.valid(variants) else {
            throw DecodingError.dataCorruptedError(forKey: .variants, in: c, debugDescription: "Expected 1–4 distinct variants")
        }
        try self.init(reviewID: c.decodeIfPresent(String.self, forKey: .reviewID)
                        ?? aliases.decodeIfPresent(String.self, forKey: .reviewID),
                      revision: c.decodeIfPresent(Int.self, forKey: .revision) ?? 1,
                      title: c.decodeIfPresent(String.self, forKey: .title),
                      viewportWidth: c.decodeIfPresent(Int.self, forKey: .viewportWidth)
                        ?? aliases.decodeIfPresent(Int.self, forKey: .viewportWidth) ?? 800,
                      viewportHeight: c.decodeIfPresent(Int.self, forKey: .viewportHeight)
                        ?? aliases.decodeIfPresent(Int.self, forKey: .viewportHeight) ?? 540,
                      allowPins: c.decodeIfPresent(Bool.self, forKey: .allowPins)
                        ?? aliases.decodeIfPresent(Bool.self, forKey: .allowPins) ?? true, variants: variants)
    }
}

public struct MiniBoxVisualPin: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let number: Int
    public let variantID: String
    public let xPct: Double
    public let yPct: Double
    public let viewportX: Int
    public let viewportY: Int
    public let note: String

    public init(id: String = UUID().uuidString, number: Int, variantID: String, xPct: Double, yPct: Double,
                viewportX: Int, viewportY: Int, note: String) {
        self.id = id
        self.number = number
        self.variantID = variantID
        self.xPct = (min(100, max(0, xPct)) * 10).rounded() / 10
        self.yPct = (min(100, max(0, yPct)) * 10).rounded() / 10
        self.viewportX = viewportX
        self.viewportY = viewportY
        self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case id, number, variantID = "variant_id", xPct = "x_pct", yPct = "y_pct"
        case viewportX = "viewport_x", viewportY = "viewport_y", note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let aliases = try decoder.container(keyedBy: MockAlias.self)
        try self.init(id: c.decode(String.self, forKey: .id), number: c.decode(Int.self, forKey: .number),
                      variantID: c.decodeIfPresent(String.self, forKey: .variantID) ?? aliases.decode(String.self, forKey: .variantID),
                      xPct: c.decodeIfPresent(Double.self, forKey: .xPct) ?? aliases.decode(Double.self, forKey: .xPct),
                      yPct: c.decodeIfPresent(Double.self, forKey: .yPct) ?? aliases.decode(Double.self, forKey: .yPct),
                      viewportX: c.decodeIfPresent(Int.self, forKey: .viewportX) ?? aliases.decode(Int.self, forKey: .viewportX),
                      viewportY: c.decodeIfPresent(Int.self, forKey: .viewportY) ?? aliases.decode(Int.self, forKey: .viewportY),
                      note: c.decode(String.self, forKey: .note))
    }
}

public enum MiniBoxVisualPinGeometry: Sendable {
    /// Coordinates are relative to the rendered content, excluding margins and letterboxing.
    public static func makePin(id: String = UUID().uuidString, number: Int, variantID: String,
                               location: CGPoint, renderedRect: CGRect, viewport: CGSize, note: String = "") -> MiniBoxVisualPin? {
        guard renderedRect.width > 0, renderedRect.height > 0, renderedRect.contains(location) else { return nil }
        let x = (location.x - renderedRect.minX) / renderedRect.width
        let y = (location.y - renderedRect.minY) / renderedRect.height
        return MiniBoxVisualPin(id: id, number: number, variantID: variantID, xPct: x * 100, yPct: y * 100,
                               viewportX: Int((x * viewport.width).rounded()), viewportY: Int((y * viewport.height).rounded()), note: note)
    }
}

// MARK: - Offline rendering

public enum MiniBoxVisualMockHTMLSanitizer {
    fileprivate static let byteLimit = 256 * 1024

    public static func wrapOfflineDocument(_ markup: String, kind: MiniBoxVisualMockKind) -> String {
        // CSP and WebKit preferences enforce the policy. Remove scripts and speculative loads as defense in depth.
        let body = markup.utf8.count <= byteLimit ? markup.replacingOccurrences(
            of: #"(?is)<script\b[^>]*?/>|<script\b[^>]*>.*?(?:</script\s*>|\z)|</?script\b[^>]*>|<(?:link|meta)\b[^>]*>"#,
            with: "", options: .regularExpression
        ) : ""
        return """
        <!doctype html><html><head>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src 'none'; script-src 'none'; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none';">
        <meta charset="utf-8"><meta http-equiv="x-dns-prefetch-control" content="off">
        <style>
        \(MiniBoxTheme.obsidianCSSVariables)
        body { margin:0; font:14px -apple-system, sans-serif; color:var(--mb-fg); background:var(--mb-bg); }
        \(kind == .svg ? "body > svg { display:block; width:100vw; height:100vh; }" : "")
        </style></head><body>\(body)</body></html>
        """
    }
}

@MainActor
public struct MiniBoxOfflineMockWebView: NSViewRepresentable {
    private let markup: String
    private let kind: MiniBoxVisualMockKind
    private let zoom: CGFloat

    public init(markup: String, kind: MiniBoxVisualMockKind, zoom: CGFloat = 1) {
        self.markup = markup
        self.kind = kind
        self.zoom = zoom
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        return view
    }

    public func updateNSView(_ view: WKWebView, context: Context) {
        if view.pageZoom != zoom { view.pageZoom = zoom }
        let coordinator = context.coordinator
        guard coordinator.markup != markup || coordinator.kind != kind else { return }
        coordinator.markup = markup
        coordinator.kind = kind
        coordinator.initialLoad = true
        view.loadHTMLString(MiniBoxVisualMockHTMLSanitizer.wrapOfflineDocument(markup, kind: kind), baseURL: nil)
    }

    @MainActor
    public final class Coordinator: NSObject, WKNavigationDelegate {
        fileprivate var markup: String?
        fileprivate var kind: MiniBoxVisualMockKind?
        fileprivate var initialLoad = false

        public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard initialLoad, action.navigationType == .other, action.targetFrame?.isMainFrame == true,
                  action.request.url?.absoluteString == "about:blank" else {
                return decisionHandler(.cancel)
            }
            initialLoad = false
            decisionHandler(.allow)
        }
    }
}

// MARK: - Review canvas

@MainActor
public struct MiniBoxVisualMockReviewView: View {
    @Environment(\.miniboxIsGlassShell) private var isGlass
    @Environment(\.miniboxScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var variantSwitchNS
    private let mock: MiniBoxVisualMock
    let isStageMode: Bool
    private let onToggleTheater: (() -> Void)?
    /// Shows the "Expandir" button and opens the large viewer on a double click.
    private let allowsViewer: Bool
    /// Set only inside the large viewer (`MiniBoxVisualViewer`): free zoom and pan instead of Ajustar / 100%.
    private let zoom: MiniBoxVisualZoomModel?
    private let onCloseViewer: (() -> Void)?
    private var isViewer: Bool { zoom != nil }
    @State private var hostWindow = MiniBoxHostWindowBox()
    @Binding private var selectedVariantID: String
    @Binding private var pins: [MiniBoxVisualPin]
    @State private var commenting = true
    @State private var fit = true
    @State private var isComparing = false
    @State private var compareVariantID: String?
    @State private var forward = true
    @State private var showAll = false
    @State private var hoveredPinID: String?
    @State private var editing: MiniBoxVisualPin?
    @State private var note = ""
    @FocusState private var focused: Bool
    @FocusState private var focusedBadge: String?
    @FocusState private var focusedCard: String?

    private let mint = MiniBoxTheme.actionToken(for: .primaryMint)
    private let coral = MiniBoxTheme.actionToken(for: .destructive)
    private let neutral = MiniBoxTheme.actionToken(for: .secondary)
    private let positive = MiniBoxTheme.actionToken(for: .positive)
    private var selection: Color { isGlass ? Color.white.opacity(0.13) : positive.backgroundColor }
    private var selectedInk: Color { isGlass ? .white : positive.foregroundColor }
    private var panel: Color { isGlass ? Color.white.opacity(0.05) : Color(red: 19/255, green: 22/255, blue: 30/255) }
    private var inset: Color { isGlass ? Color.white.opacity(0.085) : Color(red: 26/255, green: 30/255, blue: 40/255) }
    private var canvasColor: Color { isGlass ? MiniBoxTheme.GlassShell.tintSRGB.color.opacity(0.22) : Color(red: 11/255, green: 13/255, blue: 18/255) }
    private var muted: Color { isGlass ? Color.white.opacity(0.84) : Color(red: 163/255, green: 172/255, blue: 188/255) }
    private nonisolated static let categories = ["Layout", "Texto", "Fluxo", "Visual"]

    public init(mock: MiniBoxVisualMock, selectedVariantID: Binding<String>, pins: Binding<[MiniBoxVisualPin]>,
                isStageMode: Bool = false, onToggleTheater: (() -> Void)? = nil, allowsViewer: Bool = true) {
        self.mock = mock
        self._selectedVariantID = selectedVariantID
        self._pins = pins
        self.isStageMode = isStageMode
        self.onToggleTheater = onToggleTheater
        self.allowsViewer = allowsViewer
        self.zoom = nil
        self.onCloseViewer = nil
    }

    /// The large viewer: the same option, pins and tools, with zoom from 25% to 800% and a close button.
    public init(viewerMock mock: MiniBoxVisualMock, selectedVariantID: Binding<String>, pins: Binding<[MiniBoxVisualPin]>,
                zoom: MiniBoxVisualZoomModel, onClose: @escaping () -> Void) {
        self.mock = mock
        self._selectedVariantID = selectedVariantID
        self._pins = pins
        self.isStageMode = true
        self.onToggleTheater = nil
        self.allowsViewer = false
        self.zoom = zoom
        self.onCloseViewer = onClose
    }

    init(mock: MiniBoxVisualMock, selectedVariantID: Binding<String>, pins: Binding<[MiniBoxVisualPin]>,
         isStageMode: Bool, comparingWith variantID: String) {
        self.init(mock: mock, selectedVariantID: selectedVariantID, pins: pins, isStageMode: isStageMode)
        _isComparing = State(initialValue: true)
        _showAll = State(initialValue: true)
        _compareVariantID = State(initialValue: variantID)
    }

    public nonisolated static func parseCategoryTag(from note: String) -> (category: String?, body: String) {
        for category in categories {
            let prefix = "[\(category)] "
            if note.hasPrefix(prefix) { return (category, String(note.dropFirst(prefix.count))) }
        }
        return (nil, note)
    }

    var canCompare: Bool { mock.variants.count >= 2 }

    private var selected: MiniBoxVisualMockVariant {
        mock.variants.first { $0.id == selectedVariantID } ?? mock.variants[0]
    }

    private var comparison: MiniBoxVisualMockVariant? {
        guard isComparing, canCompare else { return nil }
        let others = mock.variants.filter { $0.id != selected.id }
        return others.first { $0.id == compareVariantID } ?? others.first
    }

    private func letter(_ id: String) -> String {
        guard let index = mock.variants.firstIndex(where: { $0.id == id }) else { return "–" }
        return ["A", "B", "C", "D"][index]
    }

    private var rail: Bool { isStageMode && mock.allowPins }
    private var comments: [MiniBoxVisualPin] {
        let primary = selected.id, secondary = comparison?.id
        return pins.filter { pin in
            if rail && showAll { return mock.variants.contains { $0.id == pin.variantID } }
            return pin.variantID == primary || (!rail && pin.variantID == secondary)
        }
    }

    @State private var containerWidth: CGFloat = 820
    private var motion: Animation? { reduceMotion ? nil : MiniBoxTheme.Motion.settle }
    private var viewport: CGSize { CGSize(width: mock.viewportWidth, height: mock.viewportHeight) }

    /// The canvas height of a card: the visual at the card's full width, in its own proportions, so it never sits as a
    /// small thumbnail in a wide card. Very tall visuals stop at a height that leaves the decision in view.
    nonisolated static func inlineCanvasHeight(width: CGFloat, viewport: CGSize, glassCard: Bool) -> CGFloat {
        guard viewport.width > 0, width > 0 else { return glassCard ? 220 : 300 }
        let proportional = (width - 24) * viewport.height / viewport.width + 24
        return glassCard ? min(560, max(220, proportional)) : min(620, max(300, proportional))
    }

    public var body: some View {
        // The note line of the option sits above the canvas inside the same height: give it its room on top.
        let hasNote = comparison == nil && !(selected.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let height = Self.inlineCanvasHeight(width: containerWidth, viewport: viewport, glassCard: isGlass && !isStageMode)
            + (hasNote ? scale.controlHeight(36) : 0)
        let showsSideRail = rail && containerWidth >= 660
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    subtitle
                    GeometryReader { proxy in
                        if let zoom {
                            zoomWorkspace(available: proxy.size, zoom: zoom)
                        } else {
                            workspace(available: proxy.size)
                        }
                    }
                    .background(canvasColor)
                    .overlay(alignment: .topTrailing) {
                        if allowsViewer && !isViewer { expandButton.padding(MiniBoxTheme.Space.s2) }
                    }
                }
                if showsSideRail {
                    Divider()
                    commentRail.frame(width: 264)
                }
            }
            .frame(minHeight: isViewer ? 240 : isStageMode ? 240 : height, idealHeight: isViewer ? nil : height,
                   maxHeight: isViewer ? .infinity : nil)
            if !showsSideRail && !comments.isEmpty {
                Divider()
                commentList.fixedSize(horizontal: false, vertical: true)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { w in
            if w > 0, w != containerWidth { containerWidth = w }
        }
        .background(panel)
        .background(MiniBoxHostWindowReader(box: hostWindow))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(neutral.borderColor).allowsHitTesting(false) }
        .environment(\.colorScheme, .dark)
        .font(scale.font(.callout))
        .foregroundStyle(neutral.foregroundColor)
        .buttonStyle(.plain)
        .onChange(of: selected.id, initial: true) { _, id in
            if selectedVariantID != id { selectedVariantID = id }
        }
        .onChange(of: mock.revision) {
            editing = nil
            hoveredPinID = nil
        }
    }

    // MARK: - Studio controls

    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                variants
                Spacer(minLength: 0)
                controls
            }
            VStack(alignment: .leading, spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) { variants }
                ScrollView(.horizontal, showsIndicators: false) { controls }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .miniBoxWindowDragHandle()
    }

    private var variants: some View {
        HStack(spacing: 2) {
            ForEach(mock.variants) { variant in
                let count = pins.filter { $0.variantID == variant.id }.count
                let active = variant.id == selected.id
                let key = letter(variant.id)
                let label = variant.label.trimmingCharacters(in: .whitespacesAndNewlines)
                Button { select(variant.id) } label: {
                    HStack(spacing: 6) {
                        Text(key).bold().foregroundStyle(active ? (isGlass ? .white : mint.backgroundColor) : muted)
                        if !label.isEmpty && label.uppercased() != key {
                            Text(label).fixedSize()
                        }
                        if count > 0 {
                            Text("\(count)").font(scale.font(10, weight: .bold)).monospacedDigit()
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .foregroundStyle(active ? selectedInk : muted)
                                .background(active ? selection : inset, in: Capsule())
                        }
                    }
                    .font(scale.font(12, weight: .semibold))
                    .padding(.horizontal, 10).frame(minWidth: 30, minHeight: scale.controlHeight(30))
                    .background {
                        if active {
                            Capsule().fill(isGlass ? Color.white.opacity(0.14) : neutral.backgroundColor)
                                .overlay { Capsule().strokeBorder(neutral.borderColor) }
                                .matchedGeometryEffect(id: "activeVariant", in: variantSwitchNS)
                        }
                    }
                    .contentShape(Capsule())
                }
                .accessibilityLabel("\(key) \(label), \(count) comentários")
                .accessibilityAddTraits(active ? .isSelected : [])
                .help("\(key) · \(label)")
            }
        }
        .padding(3).background(canvasColor, in: Capsule()).fixedSize()
    }

    private var controls: some View {
        HStack(spacing: 6) {
            if canCompare && !isViewer {
                let active = comparison != nil
                Button {
                    editing = nil
                    withAnimation(motion) {
                        isComparing = !active
                        showAll = !active
                    }
                } label: {
                    Label(comparison.map { "Comparar \(letter(selected.id)) × \(letter($0.id))" } ?? "Comparar", systemImage: "rectangle.split.2x1")
                        .padding(.horizontal, 10).frame(minHeight: scale.controlHeight(30))
                        .foregroundStyle(active ? selectedInk : neutral.foregroundColor)
                        .background(active ? selection : inset, in: Capsule())
                        .overlay { Capsule().strokeBorder(active ? positive.borderColor : neutral.borderColor) }
                }
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            if mock.allowPins {
                HStack(spacing: 0) {
                    tool("Comentar", "bubble.left.and.text.bubble.right", active: commenting) { commenting = true }
                    tool("Rolar", "hand.raised", active: !commenting) { commenting = false }
                }
                .background(canvasColor, in: Capsule())
            }
            if let zoom {
                zoomControls(zoom)
            } else {
                HStack(spacing: 0) {
                    tool("Ajustar", "arrow.down.right.and.arrow.up.left", active: fit) { fit = true }
                    Button("100%") { fit = false }
                        .padding(.horizontal, 7).frame(minHeight: scale.controlHeight(30))
                        .foregroundStyle(fit ? neutral.foregroundColor : selectedInk)
                        .background(fit ? Color.clear : selection, in: Capsule())
                        .accessibilityAddTraits(fit ? [] : .isSelected)
                }
                .background(canvasColor, in: Capsule())
            }
            if let onCloseViewer {
                tool("Fechar", "xmark", shortcut: "Esc", action: onCloseViewer)
            }
            if let onToggleTheater {
                tool("Alternar tela cheia", "arrow.up.left.and.arrow.down.right", action: onToggleTheater)
            }
        }
        .font(scale.font(11.5, weight: .semibold)).fixedSize()
    }

    private func tool(_ title: String, _ symbol: String, active: Bool = false, shortcut: String? = nil,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(scale.font(13, weight: .medium))
                .frame(width: scale.controlHeight(34), height: scale.controlHeight(30))
                .foregroundStyle(active ? selectedInk : neutral.foregroundColor)
                .background(active ? selection : Color.clear, in: Capsule())
                .miniBoxFocusRing(cornerRadius: scale.controlHeight(15))
                .contentShape(Capsule())
        }
        .miniBoxIconLabel(name: title, shortcut: shortcut, side: .bottom).accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: - Large viewer

    /// − 100% + and Ajustar: the percent opens 100%, Ajustar fits the screen again.
    private func zoomControls(_ zoom: MiniBoxVisualZoomModel) -> some View {
        let motion = self.motion
        return HStack(spacing: 0) {
            tool("Diminuir", "minus.magnifyingglass", shortcut: "⌘−") { withAnimation(motion) { zoom.zoomOut() } }
                .disabled(!zoom.canZoomOut)
            Button { withAnimation(motion) { zoom.set(1) } } label: {
                Text(zoom.percentLabel).monospacedDigit()
                    .frame(minWidth: scale.controlHeight(52), minHeight: scale.controlHeight(30))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .miniBoxIconLabel(name: "Tamanho real (100%)", shortcut: "duplo clique", side: .bottom)
            .accessibilityLabel("Zoom \(zoom.percentLabel)")
            tool("Aumentar", "plus.magnifyingglass", shortcut: "⌘+") { withAnimation(motion) { zoom.zoomIn() } }
                .disabled(!zoom.canZoomIn)
            tool("Ajustar à tela", "arrow.down.right.and.arrow.up.left", active: zoom.isFit, shortcut: "⌘0") {
                withAnimation(motion) { zoom.fit() }
            }
        }
        .background(canvasColor, in: Capsule())
    }

    /// On the visual, at its top right corner: opens the large viewer on the screen this window is on.
    private var expandButton: some View {
        Button(action: openViewer) {
            Image(systemName: "arrow.up.backward.and.arrow.down.forward").font(scale.iconFont(13, weight: .semibold))
                .frame(width: scale.controlHeight(30), height: scale.controlHeight(30))
                .foregroundStyle(neutral.foregroundColor)
                .background(panel.opacity(0.92), in: Circle())
                .overlay { Circle().strokeBorder(neutral.borderColor) }
                .miniBoxFocusRing(cornerRadius: scale.controlHeight(15))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: "Expandir", shortcut: "duplo clique", side: .bottom)
        .accessibilityLabel("Expandir o visual em tela cheia")
    }

    private func openViewer() {
        guard allowsViewer, !isViewer else { return }
        editing = nil
        MiniBoxVisualViewer.shared.present(mock: mock, selectedVariantID: $selectedVariantID, pins: $pins,
                                           scale: scale, from: hostWindow.window)
    }

    /// The viewer's canvas: the option at the model's scale, centered and moved by its pan, clipped to the screen.
    private func zoomWorkspace(available: CGSize, zoom: MiniBoxVisualZoomModel) -> some View {
        let effective = zoom.effectiveScale
        let size = CGSize(width: viewport.width * effective, height: viewport.height * effective)
        let origin = MiniBoxVisualZoomMath.origin(content: viewport, scale: effective, pan: zoom.pan, container: available)
        return ZStack(alignment: .topLeading) {
            Color.clear
            frame(selected, size: size, zoom: effective)
                .offset(x: origin.x, y: origin.y)
        }
        .frame(width: available.width, height: available.height, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .coordinateSpace(.named(Self.workspaceSpace))
        .simultaneousGesture(DragGesture(minimumDistance: 4)
            .onChanged { zoom.dragChanged($0.translation) }
            .onEnded { _ in zoom.dragEnded() })
        .onTapGesture(count: 2, coordinateSpace: .local) { location in
            guard !(mock.allowPins && commenting) else { return }
            withAnimation(motion) { zoom.toggleActualSize(anchor: location) }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { zoom.workspaceFrame = $0 }
        .onChange(of: available, initial: true) { _, newSize in zoom.layout(container: newSize, content: viewport) }
    }

    static let workspaceSpace = "minibox.visual.workspace"

    /// A double click on the visual: opens the viewer from a card, toggles 100% / fit inside the viewer.
    /// `location` is in the viewer's workspace coordinates.
    private func doubleClick(at location: CGPoint) {
        if let zoom {
            withAnimation(motion) { zoom.toggleActualSize(anchor: location) }
        } else {
            openViewer()
        }
    }

    @ViewBuilder private var subtitle: some View {
        if let other = comparison {
            HStack(spacing: 12) {
                frameTitle(selected)
                HStack(spacing: 6) {
                    frameTitle(other)
                    ForEach(mock.variants) { variant in
                        let active = other.id == variant.id
                        Button {
                            if variant.id == selected.id {
                                select(other.id)
                            } else {
                                forward = letter(variant.id) > letter(other.id)
                                editing = nil
                                withAnimation(motion) { compareVariantID = variant.id }
                            }
                        } label: {
                            Text(letter(variant.id)).bold().frame(minWidth: 28, minHeight: 28)
                                .foregroundStyle(active ? positive.foregroundColor : neutral.foregroundColor)
                                .background(active ? positive.backgroundColor : inset, in: Circle())
                        }
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .help(variant.id == selected.id ? "Trocar lados" : "Comparar com \(variant.label)")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.trailing, 12).padding(.vertical, 5)
        } else if let notes = selected.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
            Label(notes, systemImage: "text.alignleft")
                .font(scale.font(.callout)).foregroundStyle(muted).lineLimit(2).help(notes)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }

    private func frameTitle(_ variant: MiniBoxVisualMockVariant) -> some View {
        HStack(spacing: 8) {
            Text(letter(variant.id)).bold().foregroundStyle(positive.foregroundColor)
            Text(variant.label).fontWeight(.semibold)
            if let notes = variant.notes, !notes.isEmpty {
                Text(notes).foregroundStyle(muted).help(notes)
            }
        }
        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
    }

    private func select(_ id: String) {
        guard id != selected.id else { return }
        forward = letter(id) > letter(selected.id)
        editing = nil
        hoveredPinID = nil
        withAnimation(motion) {
            if id == comparison?.id { compareVariantID = selected.id }
            selectedVariantID = id
        }
    }

    // MARK: - Prototype frames

    private func workspace(available: CGSize) -> some View {
        let other = comparison
        let gap: CGFloat = 12
        let width = max(1, other == nil ? available.width : (available.width - gap) / 2)
        let rawFit = min((width - 24) / viewport.width, (available.height - 24) / viewport.height)
        let zoom = fit ? max(rawFit, other == nil && !(isGlass && !isStageMode) ? (viewport.width > 960 ? 0.55 : 0.45) : 0.05) : 1
        let size = CGSize(width: viewport.width * zoom, height: viewport.height * zoom)
        return ScrollViewReader { scroll in
            ScrollView([.horizontal, .vertical]) {
                if let other {
                    PairedFrames(width: width, gap: gap, contentWidth: size.width) {
                        frame(selected, size: size, zoom: zoom)
                    } right: {
                        frame(other, size: size, zoom: zoom)
                    }
                    .frame(minHeight: available.height)
                } else {
                    frame(selected, size: size, zoom: zoom)
                        .frame(minWidth: available.width, minHeight: available.height)
                }
            }
            .onChange(of: editing?.id) {
                if let editing {
                    let x: CGFloat = other == nil ? 0.5 : (editing.variantID == selected.id ? 0.25 : 0.75)
                    scroll.scrollTo(editing.id, anchor: UnitPoint(x: x, y: 0.5))
                }
            }
        }
        .id(mock.revision)
    }

    private func frame(_ variant: MiniBoxVisualMockVariant, size: CGSize, zoom: CGFloat) -> some View {
        let dx: CGFloat = forward ? 16 : -16
        return ZStack {
            Group {
                switch variant.kind {
                case .html, .svg:
                    MiniBoxOfflineMockWebView(markup: variant.content ?? "", kind: variant.kind, zoom: zoom)
                        .frame(width: size.width, height: size.height)
                        .allowsHitTesting(!mock.allowPins || !commenting)
                        .overlay { annotations(variant.id, size: size) }
                case .imageBase64, .imageFile:
                    MockImage(variant: variant, size: size) { rendered in
                        annotations(variant.id, size: rendered)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(neutral.borderColor).allowsHitTesting(false) }
            .id(variant.id)
            .transition(reduceMotion ? .identity : .asymmetric(
                insertion: .opacity.combined(with: .offset(x: dx)),
                removal: .opacity.combined(with: .offset(x: -dx))
            ))
        }
        .frame(width: size.width, height: size.height)
    }

    private func annotations(_ variantID: String, size: CGSize) -> some View {
        var markers = pins.filter { $0.variantID == variantID }
        if let editing, editing.variantID == variantID, !markers.contains(where: { $0.id == editing.id }) {
            markers.append(editing)
        }
        return ZStack(alignment: .topLeading) {
            if mock.allowPins && commenting {
                // A double click opens the viewer (or toggles 100% inside it); a single click fixes a pin.
                let space: CoordinateSpace = isViewer ? .named(Self.workspaceSpace) : .local
                Color.clear.contentShape(Rectangle()).gesture(
                    SpatialTapGesture(count: 2, coordinateSpace: space).onEnded { doubleClick(at: $0.location) }
                        .exclusively(before: SpatialTapGesture().onEnded { value in
                            guard zoom?.suppressesTap != true else { return }
                            if let pin = MiniBoxVisualPinGeometry.makePin(
                                number: (pins.map(\.number).max() ?? 0) + 1, variantID: variantID, location: value.location,
                                renderedRect: CGRect(origin: .zero, size: size), viewport: viewport
                            ) { edit(pin) }
                        })
                )
            } else if allowsViewer && !isViewer, mock.variants.first(where: { $0.id == variantID })?.kind.isImage == true {
                // In Rolar a web page keeps its clicks; an image has none, so a double click still opens the viewer.
                Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) { openViewer() }
            }
            let positions = Self.resolvedPinCenters(markers, in: size)
            ForEach(markers) { pin in
                badge(pin, size: size, center: positions[pin.id])
            }
        }
        .frame(width: size.width, height: size.height)
    }

    /// Deterministically separates colliding pin badges so overlapping pins retain distinct >= 28pt hit targets,
    /// including coincident pins clamped near canvas corners.
    static func resolvedPinCenters(_ markers: [MiniBoxVisualPin], in size: CGSize) -> [String: CGPoint] {
        guard size.width > 0, size.height > 0 else { return [:] }
        // Leave the active ring and the shadow inside the clipped preview.
        let margin: CGFloat = 24
        let minDistance: CGFloat = 32
        let clampX: (CGFloat) -> CGFloat = { max(margin, min(max(margin, size.width - margin), $0)) }
        let clampY: (CGFloat) -> CGFloat = { max(margin, min(max(margin, size.height - margin), $0)) }

        var centers: [(id: String, point: CGPoint)] = markers.enumerated().map { idx, pin in
            let rawX = clampX(CGFloat(pin.xPct) * size.width / 100)
            let rawY = clampY(CGFloat(pin.yPct) * size.height / 100)
            // Deterministic micro-seed breaks exact coincidence toward the interior so corner clusters fan out cleanly.
            let inwardX: CGFloat = rawX < size.width / 2 ? 1 : -1
            let inwardY: CGFloat = rawY < size.height / 2 ? 1 : -1
            let seed = CGFloat(idx) * 0.25
            return (pin.id, CGPoint(x: clampX(rawX + inwardX * seed), y: clampY(rawY + inwardY * seed * 0.6)))
        }
        for _ in 0..<12 {
            var moved = false
            for i in 0..<centers.count {
                for j in (i + 1)..<centers.count {
                    let dx = centers[j].point.x - centers[i].point.x
                    let dy = centers[j].point.y - centers[i].point.y
                    let dist = hypot(dx, dy)
                    if dist < minDistance {
                        moved = true
                        let push = (minDistance - dist) / 2 + 1.0
                        let ux: CGFloat
                        let uy: CGFloat
                        if dist > 0.01 {
                            ux = dx / dist
                            uy = dy / dist
                        } else {
                            let angle = CGFloat((i + j) % 6) * (.pi / 3)
                            ux = cos(angle)
                            uy = sin(angle)
                        }
                        let nextIX = clampX(centers[i].point.x - ux * push)
                        let nextIY = clampY(centers[i].point.y - uy * push)
                        let nextJX = clampX(centers[j].point.x + ux * push)
                        let nextJY = clampY(centers[j].point.y + uy * push)
                        // If one pin is pinned against an edge/corner, transfer remaining push to the freer pin.
                        let blockedIX = abs((centers[i].point.x - ux * push) - nextIX) > 0.5
                        let blockedIY = abs((centers[i].point.y - uy * push) - nextIY) > 0.5
                        let blockedJX = abs((centers[j].point.x + ux * push) - nextJX) > 0.5
                        let blockedJY = abs((centers[j].point.y + uy * push) - nextJY) > 0.5
                        centers[i].point = CGPoint(x: nextIX, y: nextIY)
                        centers[j].point = CGPoint(
                            x: clampX(nextJX + (blockedIX ? (nextJX < size.width / 2 ? push : -push) : 0)),
                            y: clampY(nextJY + (blockedIY ? (nextJY < size.height / 2 ? push : -push) : 0))
                        )
                        if blockedJX || blockedJY {
                            let inwardX: CGFloat = centers[i].point.x < size.width / 2 ? 1 : -1
                            let inwardY: CGFloat = centers[i].point.y < size.height / 2 ? 1 : -1
                            centers[i].point = CGPoint(
                                x: clampX(centers[i].point.x + (blockedJX ? inwardX * push : 0)),
                                y: clampY(centers[i].point.y + (blockedJY ? inwardY * push : 0))
                            )
                        }
                    }
                }
            }
            if !moved { break }
        }
        return Dictionary(uniqueKeysWithValues: centers.map { ($0.id, $0.point) })
    }

    private func highlighted(_ pin: MiniBoxVisualPin) -> Bool {
        (editing?.id ?? hoveredPinID ?? focusedCard ?? focusedBadge) == pin.id
    }

    private func hover(_ pin: MiniBoxVisualPin, _ inside: Bool) {
        if inside { hoveredPinID = pin.id }
        else if hoveredPinID == pin.id { hoveredPinID = nil }
    }

    private func number(_ pin: MiniBoxVisualPin, active: Bool) -> some View {
        Text("#\(pin.number)").font(scale.font(11, weight: .bold)).monospacedDigit()
            .padding(.horizontal, 5).frame(minWidth: 28, minHeight: 28)
            .foregroundStyle(active ? mint.foregroundColor : coral.backgroundColor)
            .background(active ? mint.backgroundColor : coral.foregroundColor, in: Capsule())
    }

    private func badge(_ pin: MiniBoxVisualPin, size: CGSize, center: CGPoint?) -> some View {
        let active = highlighted(pin)
        let anchorX = max(14, min(size.width - 14, CGFloat(pin.xPct) * size.width / 100))
        let anchorY = max(14, min(size.height - 14, CGFloat(pin.yPct) * size.height / 100))
        let resolved = center ?? CGPoint(x: anchorX, y: anchorY)
        return ZStack {
            if hypot(resolved.x - anchorX, resolved.y - anchorY) > 4 {
                Circle().fill(active ? mint.backgroundColor : coral.foregroundColor)
                    .frame(width: 6, height: 6)
                    .position(x: anchorX, y: anchorY)
                    .allowsHitTesting(false)
            }
            Button { edit(pin) } label: {
                number(pin, active: active)
                    .overlay { Capsule().stroke(panel, lineWidth: 1.5) }
                    .overlay { Capsule().stroke(mint.backgroundColor, lineWidth: active ? 2 : 0).padding(-3) }
                    .shadow(color: .black.opacity(0.32), radius: 4, y: 2)
                    .animation(reduceMotion ? nil : MiniBoxTheme.hoverAnimation, value: active)
            }
            .miniBoxIconLabel(name: "Editar comentário \(pin.number)").accessibilityValue(pin.note)
            .focused($focusedBadge, equals: pin.id)
            .onHover { hover(pin, $0) }
            .popover(isPresented: Binding(
                get: { editing?.id == pin.id },
                set: { isPresented in
                    if !isPresented && editing?.id == pin.id {
                        let draftBody = Self.parseCategoryTag(from: note).body.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !draftBody.isEmpty {
                            save(pin)
                        } else {
                            editing = nil
                        }
                    }
                }
            )) { composer(pin).miniBoxPopoverGlass() }
            .id(pin.id)
            .position(resolved)
        }
        .zIndex(active ? 2 : 1)
    }

    // MARK: - Comments

    private var commentRail: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Comentários · \(comments.count)").font(scale.font(.headline))
            if canCompare {
                HStack(spacing: 2) {
                    ForEach([false, true], id: \.self) { all in
                        Button {
                            withAnimation(motion) { showAll = all }
                        } label: {
                            Text(all ? "Todas" : "Desta opção").font(scale.font(11, weight: .semibold))
                                .padding(.horizontal, 10).frame(minHeight: scale.controlHeight(28))
                                .foregroundStyle(all == showAll ? neutral.foregroundColor : muted)
                                .background(all == showAll ? neutral.backgroundColor : Color.clear, in: Capsule())
                        }
                        .accessibilityAddTraits(all == showAll ? .isSelected : [])
                    }
                }
                .padding(3).background(canvasColor, in: Capsule())
            }
            if comments.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "plus.bubble").font(scale.font(22)).foregroundStyle(positive.foregroundColor)
                    Text("Clique em qualquer ponto do protótipo para fixar um comentário #1")
                        .foregroundStyle(muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                commentList
            }
        }
        .padding(14)
    }

    private var commentList: some View {
        let layout = rail ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return ScrollViewReader { scroll in
            ScrollView(rail ? .vertical : .horizontal, showsIndicators: rail) {
                layout {
                    ForEach(comments) { pin in comment(pin).id(pin.id) }
                }
                .padding(rail ? 0 : 10)
            }
            .onChange(of: focusedBadge) { _, id in
                if let id { withAnimation(motion) { scroll.scrollTo(id) } }
            }
        }
    }

    private func comment(_ pin: MiniBoxVisualPin) -> some View {
        let parsed = Self.parseCategoryTag(from: pin.note)
        let active = highlighted(pin)
        let shape = RoundedRectangle(cornerRadius: rail ? 16 : 22)
        return Button { edit(pin) } label: {
            let layout = rail ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                HStack(spacing: 7) {
                    number(pin, active: active)
                    if rail || comparison != nil {
                        Text(letter(pin.variantID)).font(scale.font(11, weight: .bold)).foregroundStyle(muted)
                    }
                    if let tag = parsed.category {
                        Text(rail ? tag : "[\(tag)]").font(scale.font(10.5, weight: .semibold)).foregroundStyle(positive.foregroundColor)
                            .padding(.horizontal, 7).padding(.vertical, 3).background(positive.backgroundColor, in: Capsule())
                    }
                }
                Text(parsed.body).font(scale.font(12.5)).multilineTextAlignment(.leading)
                    .lineLimit(rail ? 2 : 1).frame(maxWidth: rail ? .infinity : 210, alignment: .leading)
            }
            .padding(rail ? 10 : 5).padding(.trailing, rail ? 0 : 8)
            .contentShape(Rectangle())
        }
        .focused($focusedCard, equals: pin.id)
        .help(pin.note)
        .overlay(alignment: .topTrailing) {
            if rail { deleteButton(pin).padding(8) }
        }
        .background(active ? positive.backgroundColor : inset, in: shape)
        .overlay { shape.strokeBorder(active ? mint.backgroundColor : MiniBoxTheme.hairline).allowsHitTesting(false) }
        .onHover { hover(pin, $0) }
        .animation(reduceMotion ? nil : MiniBoxTheme.hoverAnimation, value: active)
    }

    private func deleteButton(_ pin: MiniBoxVisualPin) -> some View {
        Button { delete(pin) } label: {
            Image(systemName: "trash").frame(width: 28, height: 28)
                .foregroundStyle(coral.foregroundColor).contentShape(Rectangle())
        }
        .miniBoxIconLabel(name: "Excluir comentário \(pin.number)")
    }

    private func composer(_ pin: MiniBoxVisualPin) -> some View {
        let parsed = Self.parseCategoryTag(from: note)
        let empty = parsed.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                number(pin, active: true)
                Text("(\(pin.xPct, specifier: "%.1f")%, \(pin.yPct, specifier: "%.1f")%)")
                    .font(scale.font(.mono)).foregroundStyle(muted)
                    .padding(.horizontal, 8).padding(.vertical, 4).background(inset, in: Capsule())
                Spacer()
                deleteButton(pin)
            }
            HStack(spacing: 5) {
                ForEach(Self.categories, id: \.self) { tag in
                    let active = parsed.category == tag
                    Button {
                        note = (active ? "" : "[\(tag)] ") + parsed.body
                        focused = true
                    } label: {
                        Text(tag).font(scale.font(11, weight: .semibold))
                            .padding(.horizontal, 9).frame(minHeight: scale.controlHeight(28))
                            .foregroundStyle(active ? positive.foregroundColor : neutral.foregroundColor)
                            .background(active ? positive.backgroundColor : inset, in: Capsule())
                    }
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            TextField("O que ajustar aqui?", text: $note)
                .textFieldStyle(.plain).font(scale.font(.body)).focused($focused)
                .padding(10).background(canvasColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(focused ? positive.borderColor : neutral.borderColor) }
                .onSubmit { save(pin) }
            HStack(spacing: 12) {
                Spacer()
                Button("Cancelar") { editing = nil }.keyboardShortcut(.cancelAction)
                Button { save(pin) } label: {
                    Label("Salvar", systemImage: "return").font(scale.font(12, weight: .semibold))
                        .padding(.horizontal, 12).frame(minHeight: scale.controlHeight(30))
                        .foregroundStyle(empty ? muted : mint.foregroundColor)
                        .background(empty ? inset : mint.backgroundColor, in: Capsule())
                }
                .disabled(empty).keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(16).frame(width: 344 * scale.text).background(panel)
        .foregroundStyle(neutral.foregroundColor).buttonStyle(.plain)
        .environment(\.colorScheme, .dark)
        .onAppear { focused = true }
        .onExitCommand { editing = nil }
    }

    private func edit(_ pin: MiniBoxVisualPin) {
        guard mock.allowPins else { return }
        if pin.variantID != selected.id && pin.variantID != comparison?.id { select(pin.variantID) }
        note = pin.note
        editing = pin
    }

    private func save(_ pin: MiniBoxVisualPin) {
        let parsed = Self.parseCategoryTag(from: note)
        let body = parsed.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        let text = (parsed.category.map { "[\($0)] " } ?? "") + body
        let saved = MiniBoxVisualPin(id: pin.id, number: pin.number, variantID: pin.variantID,
                                     xPct: pin.xPct, yPct: pin.yPct, viewportX: pin.viewportX, viewportY: pin.viewportY, note: text)
        if let index = pins.firstIndex(where: { $0.id == pin.id }) {
            pins[index] = saved
        } else {
            pins.append(saved)
        }
        editing = nil
    }

    private func delete(_ pin: MiniBoxVisualPin) {
        editing = nil
        hoveredPinID = nil
        pins.removeAll { $0.id == pin.id }
    }
}

// Each frame owns its own decoded image. Letterboxing stays outside the annotation surface.
private struct MockImage<Annotations: View>: View {
    let variant: MiniBoxVisualMockVariant
    let size: CGSize
    @ViewBuilder let annotations: (CGSize) -> Annotations
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                let ratio = min(size.width / image.size.width, size.height / image.size.height)
                let rendered = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
                Image(nsImage: image).resizable()
                    .frame(width: rendered.width, height: rendered.height)
                    .overlay { annotations(rendered) }
            } else if failed {
                Text("Imagem indisponível")
            } else {
                Color.clear
            }
        }
        .task(id: variant) {
            image = nil
            failed = false
            let data = await variant.imageData()
            guard !Task.isCancelled else { return }
            if let data, let decoded = NSImage(data: data), decoded.size.width > 0, decoded.size.height > 0 {
                image = decoded
            } else {
                failed = true
            }
        }
    }
}

/// One scroll surface keeps both viewports aligned. At 100%, pan the same slice inside each column.
private struct PairedFrames<Left: View, Right: View>: View {
    let width: CGFloat
    let gap: CGFloat
    let contentWidth: CGFloat
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right
    @State private var pan: CGFloat = 0

    var body: some View {
        let overflow = max(0, contentWidth - width)
        HStack(spacing: gap) {
            column(left)
            column(right)
        }
        .offset(x: pan)
        .frame(width: 2 * width + gap + overflow, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            min(overflow, max(0, -proxy.frame(in: .scrollView).minX))
        } action: { pan = $0 }
    }

    private func column(_ content: some View) -> some View {
        content.offset(x: -pan)
            .frame(width: width, alignment: contentWidth > width ? .leading : .center)
            .clipped().contentShape(Rectangle())
    }
}
