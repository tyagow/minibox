import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

public enum MiniBoxVisualMockKind: String, Codable, Equatable, Hashable, Sendable {
    case html, svg, imageBase64 = "image_base64", imageFile = "image_file"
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
    @Environment(\.miniboxScale) private var scale
    private let mock: MiniBoxVisualMock
    @Binding private var selectedVariantID: String
    @Binding private var pins: [MiniBoxVisualPin]
    @State private var commenting = true
    @State private var fit = true
    @State private var expanded = true
    @State private var highlighted: String?
    @State private var editing: MiniBoxVisualPin?
    @State private var note = ""
    @State private var image: NSImage?
    @FocusState private var focused: Bool

    private let mint = MiniBoxTheme.actionToken(for: .primaryMint)
    private let coral = MiniBoxTheme.actionToken(for: .destructive)
    private let panel = Color(red: 19/255, green: 22/255, blue: 30/255)
    private let inset = Color(red: 26/255, green: 30/255, blue: 40/255)

    public init(mock: MiniBoxVisualMock, selectedVariantID: Binding<String>, pins: Binding<[MiniBoxVisualPin]>) {
        self.mock = mock
        self._selectedVariantID = selectedVariantID
        self._pins = pins
    }

    private var selected: MiniBoxVisualMockVariant? {
        mock.variants.first { $0.id == selectedVariantID } ?? mock.variants.first
    }

    private var visiblePins: [MiniBoxVisualPin] {
        let id = selected?.id
        return pins.filter { $0.variantID == id }
    }

    private var viewport: CGSize { CGSize(width: mock.viewportWidth, height: mock.viewportHeight) }

    public var body: some View {
        ScrollViewReader { scroll in
            VStack(spacing: 0) {
                toolbar
                if let variant = selected {
                    let canvasHeight = min(580, max(380, CGFloat(mock.viewportHeight) * 0.85))
                    GeometryReader { proxy in
                        ScrollView([.horizontal, .vertical]) {
                            canvas(variant, available: proxy.size)
                                .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                        }
                    }
                    .frame(minHeight: canvasHeight, idealHeight: canvasHeight)
                    .background(Color(red: 11/255, green: 13/255, blue: 18/255))
                    .task(id: variant) {
                        editing = nil
                        highlighted = nil
                        image = nil
                        if selectedVariantID != variant.id { selectedVariantID = variant.id }
                        if let data = await variant.imageData(), !Task.isCancelled { image = NSImage(data: data) }
                    }
                    .id(mock.revision)
                    if !visiblePins.isEmpty { summary(scroll) }
                }
            }
            .background(panel)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .environment(\.colorScheme, .dark)
            .font(scale.font(.callout))
        }
    }

    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                variants
                Spacer(minLength: 8)
                controls
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 38)

            VStack(alignment: .leading, spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    variants
                }
                HStack(spacing: 8) {
                    controls
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }

    private var variants: some View {
        HStack(spacing: 4) {
            ForEach(Array(mock.variants.enumerated()), id: \.element.id) { index, variant in
                let count = pins.filter { $0.variantID == variant.id }.count
                let active = variant.id == selected?.id
                let letter = ["A", "B", "C", "D"][min(index, 3)]
                let trimmedLabel = variant.label.trimmingCharacters(in: .whitespacesAndNewlines)
                let extraLabel = (trimmedLabel.isEmpty || trimmedLabel.caseInsensitiveCompare(letter) == .orderedSame)
                    ? nil
                    : trimmedLabel
                Button {
                    selectedVariantID = variant.id
                } label: {
                    HStack(spacing: 5) {
                        Text(letter)
                            .font(scale.font(11.5, weight: .bold))
                            .foregroundStyle(active ? mint.backgroundColor : MiniBoxTheme.actionToken(for: .secondary).foregroundColor)
                        if let extraLabel {
                            Text(extraLabel)
                                .font(scale.font(12, weight: .semibold))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: 118, alignment: .leading)
                        }
                        if count > 0 {
                            Text("\(count)").font(scale.font(.micro)).monospacedDigit()
                                .padding(.horizontal, 5).background(active ? panel : inset, in: Capsule())
                        }
                    }
                    .padding(.horizontal, 9).frame(minWidth: 28, minHeight: 28)
                    .foregroundStyle(active ? mint.backgroundColor : MiniBoxTheme.actionToken(for: .secondary).foregroundColor)
                    .background(active ? inset : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(letter) \(variant.label), \(count) comentários")
                .accessibilityAddTraits(active ? .isSelected : [])
                .help("\(letter) · \(variant.label)")
            }
        }
        .fixedSize()
    }

    @ViewBuilder private var controls: some View {
        if mock.allowPins {
            Picker("Modo", selection: $commenting) {
                Text("Comentar").tag(true)
                Text("Rolar").tag(false)
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
        Picker("Zoom", selection: $fit) {
            Text("Ajustar").tag(true)
            Text("100%").tag(false)
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize()
    }

    @ViewBuilder
    private func canvas(_ variant: MiniBoxVisualMockVariant, available: CGSize) -> some View {
        let rawFit = min(available.width / viewport.width, available.height / viewport.height)
        let readableFloor: CGFloat = viewport.width > 960 ? 0.55 : 0.45
        let zoom = fit ? max(rawFit, min(1.0, readableFloor)) : 1.0
        let size = CGSize(width: viewport.width * zoom, height: viewport.height * zoom)
        if zoom > 0 {
            switch variant.kind {
            case .html, .svg:
                MiniBoxOfflineMockWebView(markup: variant.content ?? "", kind: variant.kind, zoom: zoom)
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(!mock.allowPins || !commenting)
                    .overlay { annotations(variant.id, size: size) }
            case .imageBase64, .imageFile:
                if let image, image.size.width > 0, image.size.height > 0 {
                    let ratio = min(size.width / image.size.width, size.height / image.size.height)
                    let rendered = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
                    Image(nsImage: image).resizable()
                        .frame(width: rendered.width, height: rendered.height)
                        .overlay { annotations(variant.id, size: rendered) }
                } else {
                    Text("Imagem indisponível")
                }
            }
        }
    }

    private func annotations(_ variantID: String, size: CGSize) -> some View {
        var markers = visiblePins
        if let editing, !markers.contains(where: { $0.id == editing.id }) { markers.append(editing) }
        let anchor = UnitPoint(x: (editing?.xPct ?? 50) / 100, y: (editing?.yPct ?? 50) / 100)
        return ZStack(alignment: .topLeading) {
            if mock.allowPins && commenting {
                Color.clear.contentShape(Rectangle()).onTapGesture { location in
                    if let pin = MiniBoxVisualPinGeometry.makePin(
                        number: (pins.map(\.number).max() ?? 0) + 1, variantID: variantID, location: location,
                        renderedRect: CGRect(origin: .zero, size: size), viewport: viewport
                    ) { edit(pin) }
                }
            }
            let positions = Self.resolvedPinCenters(markers, in: size)
            ForEach(markers) { pin in
                badge(pin, size: size, center: positions[pin.id])
            }
        }
        .frame(width: size.width, height: size.height)
        .popover(item: $editing, attachmentAnchor: .point(anchor)) { pin in
            HStack {
                Text("#\(pin.number)").bold()
                TextField("O que ajustar aqui?", text: $note)
                    .focused($focused).onSubmit { save(pin) }
                Button("Salvar") { save(pin) }.keyboardShortcut(.defaultAction)
                Button("Excluir", systemImage: "trash") { delete(pin) }
                    .labelStyle(.iconOnly).foregroundStyle(coral.foregroundColor)
            }
            .padding(10).frame(width: 380 * scale.text)
            .onAppear { focused = true }
            .onExitCommand { editing = nil }
        }
    }

    /// Deterministically separates colliding pin badges so overlapping pins retain distinct >= 28pt hit targets,
    /// including coincident pins clamped near canvas corners.
    static func resolvedPinCenters(_ markers: [MiniBoxVisualPin], in size: CGSize) -> [String: CGPoint] {
        guard size.width > 0, size.height > 0 else { return [:] }
        let margin: CGFloat = 14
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

    private func badge(_ pin: MiniBoxVisualPin, size: CGSize, center: CGPoint?) -> some View {
        let active = pin.id == highlighted
        let anchorX = max(14, min(size.width - 14, CGFloat(pin.xPct) * size.width / 100))
        let anchorY = max(14, min(size.height - 14, CGFloat(pin.yPct) * size.height / 100))
        let resolved = center ?? CGPoint(x: anchorX, y: anchorY)
        let nudged = hypot(resolved.x - anchorX, resolved.y - anchorY) > 4
        return ZStack {
            if nudged {
                Circle()
                    .fill(active ? mint.backgroundColor : coral.foregroundColor)
                    .frame(width: 6, height: 6)
                    .position(x: anchorX, y: anchorY)
                    .allowsHitTesting(false)
            }
            Button { edit(pin) } label: {
                Text("#\(pin.number)").font(scale.font(11, weight: .bold))
                    .padding(.horizontal, 5).frame(minWidth: 28, minHeight: 28)
                    .foregroundStyle(active ? mint.foregroundColor : coral.backgroundColor)
                    .background(active ? mint.backgroundColor : coral.foregroundColor, in: Capsule())
            }
            .buttonStyle(.plain).help(pin.note)
            .id(pin.id).zIndex(active ? 2 : 1)
            .position(x: resolved.x, y: resolved.y)
        }
    }

    private func edit(_ pin: MiniBoxVisualPin) {
        highlighted = pin.id
        guard mock.allowPins else { return }
        note = pin.note
        editing = pin
    }

    private func save(_ pin: MiniBoxVisualPin) {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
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
        pins.removeAll { $0.id == pin.id }
        editing = nil
    }

    private func summary(_ scroll: ScrollViewProxy) -> some View {
        DisclosureGroup("Comentários (\(visiblePins.count))", isExpanded: $expanded) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(visiblePins) { pin in
                        HStack {
                            Button {
                                highlighted = pin.id
                                scroll.scrollTo(pin.id, anchor: .center)
                                edit(pin)
                            } label: {
                                Text("#\(pin.number)  \(pin.note)").lineLimit(1)
                                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            if mock.allowPins {
                                Button("Excluir comentário", systemImage: "xmark") { delete(pin) }
                                    .labelStyle(.iconOnly).frame(width: 28, height: 28)
                                    .foregroundStyle(coral.foregroundColor)
                            }
                        }
                        .buttonStyle(.plain)
                        .background(highlighted == pin.id ? inset : Color.clear)
                    }
                }
            }
            .frame(height: CGFloat(min(3, visiblePins.count)) * 28)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }
}
