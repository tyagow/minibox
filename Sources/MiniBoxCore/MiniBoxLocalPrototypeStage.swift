import Combine
import Foundation
import SwiftUI
import WebKit

public struct MiniBoxLocalPrototypeLink: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { url.absoluteString }
    public let label: String
    public let url: URL
    public let originKey: String
}

public enum MiniBoxLocalPrototypeDetector {
    public static func isAllowedLoopbackPrototypeURL(_ url: URL, excludedPorts: Set<Int> = [4789]) -> Bool {
        validated(url, excluding: excludedPorts) != nil
    }

    public static func isSameLoopbackOrigin(_ targetURL: URL, allowedOrigin: String) -> Bool {
        validated(targetURL, excluding: [])?.origin == allowedOrigin
    }

    // Compare the encoded authority before normalizing. Foundation's decoded host can hide escapes.
    private static func validated(_ url: URL, excluding ports: Set<Int>) -> (url: URL, origin: String)? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.percentEncodedHost?.lowercased(),
              ["127.0.0.1", "localhost", "[::1]"].contains(host),
              parts.user == nil, parts.password == nil,
              let port = parts.port, (1024...65535).contains(port), port != 4789, !ports.contains(port)
        else { return nil }

        parts.scheme = scheme
        parts.host = host
        parts.port = port
        if parts.path.isEmpty { parts.path = "/" }
        guard let canonical = parts.url else { return nil }
        return (canonical, "\(scheme)://\(host):\(port)")
    }

    public static func extractLinks(
        urlString: String?, details: String?, fullContent: String?, excludedPorts: Set<Int> = [4789]
    ) -> [MiniBoxLocalPrototypeLink] {
        let pattern = #/(?i)(?:\[([^\]\n]+)\]\()?\b(https?://[^\s<>"'`\)]+)/#
        var found: [(url: URL, origin: String, label: String?)] = []
        for text in [urlString, details, fullContent].compactMap({ $0 }) {
            for line in text.split(whereSeparator: \.isNewline) {
                for match in line.matches(of: pattern) {
                    let raw = match.2.trimmingCharacters(in: CharacterSet(charactersIn: ".,;!"))
                    guard let url = URL(string: raw, encodingInvalidCharacters: false),
                          let entry = validated(url, excluding: excludedPorts) else { continue }
                    let prefix = line[..<match.range.lowerBound].trimmingCharacters(in: .whitespaces)
                    let preceding = prefix.hasSuffix(":") && !prefix.contains("://") ? String(prefix.dropLast()) : ""
                    let title = cleanLabel(match.1.map(String.init) ?? preceding)
                    if let index = found.firstIndex(where: { $0.url == entry.url }) {
                        // A primary URL often reappears with a label in the decision text.
                        if found[index].label == nil { found[index].label = title }
                    } else {
                        found.append((entry.url, entry.origin, title))
                        if found.count == 8 { return makeLinks(found) }
                    }
                }
            }
        }
        return makeLinks(found)
    }

    private static func cleanLabel(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: " *#-`•/\t"))
        guard !trimmed.isEmpty, trimmed.count <= 48, !trimmed.contains("://"),
              !["abra", "abrir", "acesse", "link", "url", "index"].contains(trimmed.lowercased())
        else { return nil }
        return trimmed
    }

    private static func makeLinks(_ entries: [(url: URL, origin: String, label: String?)]) -> [MiniBoxLocalPrototypeLink] {
        entries.enumerated().map { index, entry in
            let fallback = entries.count == 1 ? "Protótipo" : "Protótipo \(index + 1)"
            let path = entry.url.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
            return MiniBoxLocalPrototypeLink(label: entry.label ?? cleanLabel(path) ?? fallback,
                                             url: entry.url, originKey: entry.origin)
        }
    }
}

// MARK: - Prototype stage

@MainActor
public struct MiniBoxLocalPrototypeStageView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.miniboxScale) private var scale
    @Environment(\.openURL) private var openURL
    @State private var browser: PrototypeBrowser?
    @State private var hasActivated: Bool
    private let links: [MiniBoxLocalPrototypeLink]
    private let onOpenExternal: ((URL) -> Void)?
    private let onToggleTheater: (() -> Void)?
    private let neutral = MiniBoxTheme.actionToken(for: .secondary)
    private let mint = MiniBoxTheme.actionToken(for: .primaryMint)

    public init(
        links: [MiniBoxLocalPrototypeLink], initialURL: URL? = nil,
        autoLoad: Bool = false,
        onOpenExternal: ((URL) -> Void)? = nil, onToggleTheater: (() -> Void)? = nil
    ) {
        self.links = links
        self.onOpenExternal = onOpenExternal
        self.onToggleTheater = onToggleTheater
        let selected = links.first { $0.url == initialURL } ?? links.first
        _browser = State(initialValue: selected.map(PrototypeBrowser.init))
        _hasActivated = State(initialValue: autoLoad)
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let browser {
                toolbar(browser)
                ZStack {
                    if hasActivated {
                        MiniBoxLocalPrototypeWebView(browser: browser)
                            .id(ObjectIdentifier(browser))
                        if browser.phase == .failed {
                            MiniBoxTheme.hudFill
                            VStack(spacing: scale.space(10)) {
                                Image(systemName: "network.slash").font(scale.font(.title))
                                Text("Protótipo indisponível").font(scale.font(.headline))
                                Text("Confira o endereço e se o servidor local está ativo.").font(scale.font(.body))
                                MiniAppActionButton("Tentar novamente", symbolName: "arrow.clockwise") {
                                    self.browser = PrototypeBrowser(browser.link)
                                }
                            }
                            .multilineTextAlignment(.center)
                            .padding(scale.space(22))
                            .background(neutral.backgroundColor, in: RoundedRectangle(cornerRadius: scale.corner(14)))
                        } else if browser.phase == .loading && !browser.hasLoadedOnce {
                            MiniBoxTheme.hudFill
                            ProgressView("Carregando protótipo…").tint(mint.backgroundColor)
                        }
                    } else {
                        clickToLoadPlaceholder(browser)
                    }
                }
                .frame(minHeight: 280)
            } else {
                Text("Nenhum protótipo local disponível.").frame(minHeight: 280)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(neutral.foregroundColor)
        .background(MiniBoxTheme.hudFill)
        .environment(\.colorScheme, .dark)
        .onChange(of: links) { _, updated in
            if !updated.contains(where: { $0.id == browser?.link.id }) {
                browser = updated.first.map(PrototypeBrowser.init)
            }
        }
    }

    private func clickToLoadPlaceholder(_ active: PrototypeBrowser) -> some View {
        ZStack {
            MiniBoxTheme.hudFill
            VStack(spacing: scale.space(12)) {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.system(size: scale.icon(28), weight: .semibold))
                    .foregroundStyle(mint.backgroundColor)
                Text(active.link.label)
                    .font(scale.font(.headline))
                    .foregroundStyle(neutral.foregroundColor)
                Text(active.link.url.absoluteString)
                    .font(scale.font(.mono))
                    .foregroundStyle(neutral.foregroundColor.opacity(0.68))
                    .lineLimit(2)
                    .truncationMode(.middle)
                Button {
                    withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) {
                        hasActivated = true
                    }
                } label: {
                    Label("Abrir protótipo ao vivo", systemImage: "play.fill")
                        .font(scale.font(13, weight: .semibold))
                        .foregroundStyle(mint.foregroundColor)
                        .padding(.horizontal, scale.space(16))
                        .frame(height: scale.controlHeight(34))
                        .background(mint.backgroundColor, in: Capsule())
                }
                .buttonStyle(.plain)
                Text("Carrega somente ao clicar · loopback isolado")
                    .font(scale.font(.caption))
                    .foregroundStyle(neutral.foregroundColor.opacity(0.68))
            }
            .multilineTextAlignment(.center)
            .padding(scale.space(24))
            .frame(maxWidth: 420)
            .background(neutral.backgroundColor, in: RoundedRectangle(cornerRadius: scale.corner(14)))
        }
    }

    private func toolbar(_ active: PrototypeBrowser) -> some View {
        VStack(spacing: scale.space(6)) {
            HStack(spacing: scale.space(4)) {
                MiniAppIconButton(symbolName: "chevron.left", help: "Voltar", isDisabled: !active.canGoBack) {
                    active.webView?.goBack()
                }
                MiniAppIconButton(symbolName: "chevron.right", help: "Avançar", isDisabled: !active.canGoForward) {
                    active.webView?.goForward()
                }
                MiniAppIconButton(symbolName: "arrow.clockwise", help: "Recarregar") {
                    if !hasActivated {
                        hasActivated = true
                    } else if active.phase == .failed {
                        browser = PrototypeBrowser(active.link)
                    } else {
                        active.webView?.reload()
                    }
                }
                Text(active.link.originKey.components(separatedBy: "://").last ?? "")
                    .font(scale.font(.mono)).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, scale.space(10)).frame(height: scale.controlHeight(28))
                    .background(neutral.backgroundColor, in: Capsule())
                if hasActivated && active.phase == .loading && active.hasLoadedOnce {
                    ProgressView().controlSize(.small).tint(mint.backgroundColor)
                }
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    actions(active).fixedSize()
                    actions(active, iconsOnly: true)
                }
            }
            if links.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: scale.space(6)) {
                        ForEach(links) { link in
                            let selected = active.link.id == link.id
                            let token = selected ? mint : neutral
                            Button {
                                if !hasActivated {
                                    withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) {
                                        if !selected { browser = PrototypeBrowser(link) }
                                        hasActivated = true
                                    }
                                    return
                                }
                                guard !selected else { return }
                                withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) {
                                    browser = PrototypeBrowser(link)
                                }
                            } label: {
                                Text(link.label).font(scale.font(12, weight: .medium))
                                    .foregroundStyle(token.foregroundColor)
                                    .padding(.horizontal, scale.space(10)).frame(height: scale.controlHeight(28))
                                    .background(token.backgroundColor, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .help(link.url.absoluteString)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, scale.space(10)).padding(.vertical, scale.space(6))
        .miniBoxWindowDragHandle()
    }

    private func actions(_ active: PrototypeBrowser, iconsOnly: Bool = false) -> some View {
        HStack(spacing: scale.space(6)) {
            let open: @MainActor () -> Void = {
                let url = active.currentURL
                if let onOpenExternal { onOpenExternal(url) } else { openURL(url) }
            }
            if iconsOnly {
                MiniAppIconButton(symbolName: "safari", help: "Abrir no navegador", action: open)
                if let onToggleTheater {
                    MiniAppIconButton(symbolName: MiniBoxTheaterEntry.symbol, help: MiniBoxTheaterEntry.title) { onToggleTheater() }
                }
            } else {
                MiniAppActionButton("Abrir no navegador", symbolName: "safari", size: .compact, action: open)
                if let onToggleTheater {
                    MiniAppActionButton(MiniBoxTheaterEntry.title, symbolName: MiniBoxTheaterEntry.symbol, size: .compact) { onToggleTheater() }
                }
            }
        }
    }
}

// MARK: - One ephemeral WebKit session per selected variant

@MainActor
private struct MiniBoxLocalPrototypeWebView: NSViewRepresentable {
    let browser: PrototypeBrowser

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = browser
        browser.webView = view
        browser.load(in: view)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}

    static func dismantleNSView(_ view: WKWebView, coordinator: ()) {
        view.stopLoading()
        view.navigationDelegate = nil
    }
}

@MainActor @Observable
private final class PrototypeBrowser: NSObject, WKNavigationDelegate {
    enum Phase { case loading, ready, failed }

    let link: MiniBoxLocalPrototypeLink
    @ObservationIgnored weak var webView: WKWebView?
    @ObservationIgnored private var history: AnyCancellable?
    var phase = Phase.loading
    var hasLoadedOnce = false
    var canGoBack = false
    var canGoForward = false

    init(_ link: MiniBoxLocalPrototypeLink) { self.link = link }

    private func allows(_ url: URL?) -> Bool {
        guard let url else { return false }
        return MiniBoxLocalPrototypeDetector.isSameLoopbackOrigin(url, allowedOrigin: link.originKey)
    }

    var currentURL: URL {
        guard let url = webView?.url, allows(url) else { return link.url }
        return url
    }

    func load(in view: WKWebView) {
        // History API changes do not necessarily finish a document navigation.
        history = view.publisher(for: \.canGoBack).combineLatest(view.publisher(for: \.canGoForward))
            .dropFirst().sink { [weak self] back, forward in
                self?.canGoBack = back
                self?.canGoForward = forward
            }

        // Navigation callbacks alone do not cover network subresources, WebSockets, or every redirect hop.
        let origin = NSRegularExpression.escapedPattern(for: link.originKey)
        let rules = [
            ["trigger": ["url-filter": "^(https?|wss?)://"], "action": ["type": "block"]],
            ["trigger": ["url-filter": "^\(origin)/"], "action": ["type": "ignore-previous-rules"]]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let store = WKContentRuleListStore.default() else {
            phase = .failed
            return
        }
        let key = UUID().uuidString
        store.compileContentRuleList(forIdentifier: key, encodedContentRuleList: String(decoding: data, as: UTF8.self)) {
            [weak self, weak view] list, _ in
            store.removeContentRuleList(forIdentifier: key) { _ in }
            guard let self, let view else { return }
            guard let list, allows(link.url) else { phase = .failed; return }
            view.configuration.userContentController.add(list)
            view.load(URLRequest(url: link.url))
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        let allowed = action.targetFrame != nil && !action.shouldPerformDownload && allows(action.request.url)
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(response.canShowMIMEType && allows(response.response.url) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        if !allows(webView.url) {
            webView.stopLoading()
            phase = webView.backForwardList.currentItem == nil ? .failed : .ready
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        phase = .loading
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        hasLoadedOnce = true
        phase = .ready
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { phase = .failed }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { phase = .failed }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        phase = .failed
    }
}
