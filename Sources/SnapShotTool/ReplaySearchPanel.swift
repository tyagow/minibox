import ImageIO
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Model

/// The open Replay search: what was typed, the moments found, and the row the arrows chose.
@MainActor @Observable
final class ReplaySearchModel {
    static let debounce: Duration = .milliseconds(120)

    var query = "" { didSet { if query != oldValue { schedule() } } }
    private(set) var results: [ReplaySearchResult] = []
    private(set) var total = 0
    private(set) var isSearching = false
    /// The query the results belong to.
    private(set) var answered = ""
    /// How long the last search took inside the index, in milliseconds.
    private(set) var lastMilliseconds: Double?
    private(set) var thumbnails: [String: CGImage] = [:]
    var selectedID: String?
    var focusTrigger = 0

    @ObservationIgnored let library: ReplaySearchLibrary
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let live: @MainActor () async -> Set<UUID>?
    @ObservationIgnored private let semantic: ReplaySemanticModel?
    @ObservationIgnored private let pendingCount: @MainActor () -> Int
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init(library: ReplaySearchLibrary, semantic: ReplaySemanticModel? = nil,
         now: @escaping @MainActor () -> Date = Date.init,
         live: @escaping @MainActor () async -> Set<UUID>? = { nil },
         pending: @escaping @MainActor () -> Int = { 0 }) {
        self.library = library
        self.semantic = semantic
        self.now = now
        self.live = live
        self.pendingCount = pending
    }

    convenience init(coordinator: ReplayCoordinator) {
        self.init(library: coordinator.search.library, semantic: ReplayNaturalLanguageModel.shared,
                  live: { Set(await coordinator.allSegments().map(\.id)) },
                  pending: { coordinator.search.pending })
        Task.detached(priority: .utility) { ReplayNaturalLanguageModel.shared.warm() }
    }

    var isEmptyQuery: Bool { query.trimmingCharacters(in: .whitespaces).isEmpty }
    var selected: ReplaySearchResult? { results.first { $0.id == selectedID } ?? results.first }
    var pending: Int { pendingCount() }

    /// The state in words, under the field.
    var summary: String {
        let reading = pending > 0 ? " · lendo \(pending) \(pending == 1 ? "trecho" : "trechos")…" : ""
        if isEmptyQuery { return "Tudo fica neste Mac" + reading }
        if isSearching && answered != query { return "Buscando…" }
        switch total {
        case 0: return "Nada encontrado" + reading
        case 1: return "1 momento" + reading
        default: return "\(total) momentos" + reading
        }
    }

    func reset() {
        task?.cancel()
        query = ""
        results = []
        total = 0
        answered = ""
        isSearching = false
        selectedID = nil
        focusTrigger += 1
    }

    func move(_ step: Int) {
        let ids = results.map(\.id)
        guard !ids.isEmpty else { return }
        let index = selectedID.flatMap(ids.firstIndex) ?? (step > 0 ? -1 : 0)
        selectedID = ids[min(max(index + step, 0), ids.count - 1)]
    }

    /// Waits for a short pause in typing, then searches on the index's executor. A newer query drops an older answer.
    func schedule(now immediate: Bool = false) {
        task?.cancel()
        generation += 1
        let mark = generation
        let wanted = query
        guard !isEmptyQuery else {
            results = []
            total = 0
            answered = wanted
            isSearching = false
            selectedID = nil
            return
        }
        isSearching = true
        let library = library, semantic = semantic, instant = now()
        task = Task { [weak self] in
            if !immediate { try? await Task.sleep(for: Self.debounce) }
            guard !Task.isCancelled, let self else { return }
            let live = await self.live()
            guard !Task.isCancelled else { return }
            let began = DispatchTime.now().uptimeNanoseconds
            let outcome = await library.search(wanted, now: instant, live: live, semantic: semantic)
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000
            guard !Task.isCancelled, self.generation == mark else { return }
            self.lastMilliseconds = elapsed
            self.apply(outcome, for: wanted)
        }
    }

    /// The index changed under an open panel: search the same words again, without the pause.
    func refresh() { if !isEmptyQuery { schedule(now: true) } }

    /// Waits for the search in flight. Tests use it.
    func settle() async { await task?.value }

    private func apply(_ outcome: ReplaySearchOutcome, for wanted: String) {
        let keep = selectedID
        results = outcome.results
        total = outcome.total
        answered = wanted
        isSearching = false
        var images: [String: CGImage] = [:]
        for result in outcome.results {
            if let cached = thumbnails[result.id] { images[result.id] = cached; continue }
            if let data = result.thumbnail, let source = CGImageSourceCreateWithData(data as CFData, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                images[result.id] = image
            }
        }
        thumbnails = images
        selectedID = keep.flatMap { id in results.contains { $0.id == id } ? id : nil } ?? results.first?.id
    }

    /// Shows invented results, for renders of the panel.
    func show(_ results: [ReplaySearchResult], total: Int? = nil, for query: String) {
        task?.cancel()
        self.query = query
        task?.cancel()
        apply(ReplaySearchOutcome(results: results, total: total ?? results.count), for: query)
    }

    nonisolated static let examples = ["erro vermelho no terminal", "há 2 minutos no Chrome", "planilha com orçamento", "o preço que vi no site"]
}

// MARK: - Anchor

/// Where the search opens from: the magnifier of the Replay top bar.
struct ReplaySearchAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}

/// The frame the search opened, with the found words outlined.
struct ReplaySearchMark: Equatable, Sendable {
    let displayID: CGDirectDisplayID
    let time: Date
    let box: CGRect?
}

// MARK: - Panel

/// Search what was on screen. It hangs from the magnifier, as tall as its results and never the whole window.
/// Arrows choose, Return opens the frame with the words outlined, Esc closes.
struct ReplaySearchPanel: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var model: ReplaySearchModel
    let maxHeight: CGFloat
    let onOpen: (ReplaySearchResult) -> Void
    let onClose: () -> Void
    @FocusState private var isFocused: Bool
    @State private var contentHeight: CGFloat = 0

    static let inset: CGFloat = 6
    private let accent = MiniBoxTheme.PlaceAccent.snapshot.color

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous) }

    private var chromeHeight: CGFloat {
        metrics.controlHeight(32) + metrics.controlHeight(28) + metrics.controlHeight(26) + metrics.space(Self.inset) * 2 + metrics.space(12)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            field.padding(metrics.space(Self.inset))
            status
            Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1)
            results
            footer
        }
        .background {
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .withinWindow)
                MiniBoxTheme.Obsidian.elevated.opacity(0.96)
            }
            .clipShape(shape)
        }
        .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 1))
        .clipShape(shape)
        .shadow(color: .black.opacity(0.45), radius: 22, y: 10)
        .environment(\.colorScheme, .dark)
        .onAppear(perform: focus)
        .onChange(of: model.focusTrigger) { focus() }
        // The field editor may take Esc before the key handler: close from the cancel command too.
        .onExitCommand(perform: onClose)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Buscar no Replay")
    }

    private func focus() {
        Task { @MainActor in
            isFocused = false
            await Task.yield()
            isFocused = true
        }
    }

    // MARK: Field

    private var field: some View {
        let field = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        return HStack(spacing: metrics.space(7)) {
            Image(systemName: "magnifyingglass").foregroundStyle(accent)
            TextField("Descreva o momento: “erro vermelho no terminal”", text: $model.query).textFieldStyle(.plain)
                .foregroundStyle(MiniBoxTheme.Obsidian.ink).focused($isFocused)
                .onSubmit { model.selected.map(onOpen) }
                .onKeyPress(.downArrow) { model.move(1); return .handled }
                .onKeyPress(.upArrow) { model.move(-1); return .handled }
                .onKeyPress(.escape) { onClose(); return .handled }
            if model.isSearching { ProgressView().controlSize(.mini) }
            if !model.query.isEmpty {
                Button { model.query = ""; focus() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(MiniBoxTheme.Obsidian.faint)
                        .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).miniBoxIconLabel(name: "Limpar a busca", side: .bottom)
            }
        }
        .font(metrics.font(.callout))
        .padding(.leading, metrics.space(10)).padding(.trailing, metrics.space(2))
        .frame(height: metrics.controlHeight(32))
        .background(Color.white.opacity(0.07), in: field)
        .overlay(field.strokeBorder(accent.opacity(0.55)))
    }

    private var status: some View {
        HStack(spacing: metrics.space(6)) {
            Image(systemName: "lock.fill").font(metrics.font(.micro)).foregroundStyle(MiniBoxTheme.Obsidian.faint)
            Text(model.summary).font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.muted).lineLimit(1)
                .contentTransition(.opacity)
            Spacer(minLength: metrics.space(8))
            if model.pending > 0 { ProgressView().controlSize(.mini) }
        }
        .padding(.horizontal, metrics.space(12)).padding(.bottom, metrics.space(6))
        .frame(height: metrics.controlHeight(28) + metrics.space(6))
    }

    // MARK: Results

    @ViewBuilder private var results: some View {
        let limit = max(metrics.controlHeight(56) * 2, maxHeight - chromeHeight)
        if model.isEmptyQuery {
            examples
        } else if model.results.isEmpty, !model.isSearching || model.answered == model.query {
            if model.isSearching { message("magnifyingglass", "Buscando…", " ") } else { noResults }
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: metrics.space(2)) {
                        ForEach(model.results) { result in
                            ReplaySearchRow(result: result, thumbnail: model.thumbnails[result.id], accent: accent,
                                            isSelected: model.selected?.id == result.id,
                                            onHover: { model.selectedID = result.id }, action: { onOpen(result) })
                                .id(result.id)
                        }
                        if model.total > model.results.count {
                            Text("Mostrando \(model.results.count) de \(model.total). Diga mais um detalhe para afinar.")
                                .font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                                .frame(maxWidth: .infinity).padding(.vertical, metrics.space(10))
                        }
                    }
                    .padding(metrics.space(6))
                    .background(GeometryReader { geo in Color.clear.preference(key: ReplaySearchHeightKey.self, value: ceil(geo.size.height)) })
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(contentHeight > 0 ? contentHeight : limit, limit))
                .onPreferenceChange(ReplaySearchHeightKey.self) { contentHeight = $0 }
                .onChange(of: model.selectedID) { _, id in
                    guard let id else { return }
                    withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.fade) { reader.scrollTo(id) }
                }
            }
        }
    }

    /// Before the first word: what kinds of sentences work.
    private var examples: some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            Text("Diga o que você viu, do jeito que lembrar.")
                .font(metrics.font(.callout)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
            FlowRow(spacing: metrics.space(6)) {
                ForEach(ReplaySearchModel.examples, id: \.self) { example in
                    Button { model.query = example; focus() } label: {
                        Text(example).font(metrics.font(.caption).weight(.medium)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                            .lineLimit(1).fixedSize()
                            .padding(.horizontal, metrics.space(10)).frame(minHeight: metrics.controlHeight(26))
                            .background {
                                let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
                                shape.fill(accent.opacity(0.12)).overlay(shape.strokeBorder(accent.opacity(0.32)))
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }
            Text("Lê o texto das telas neste Mac. Apps privados e campos de senha ficam de fora.")
                .font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.faint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, metrics.space(14)).padding(.vertical, metrics.space(14))
    }

    private var noResults: some View {
        message("text.magnifyingglass", "Nada com “\(model.query)”",
                model.pending > 0 ? "Ainda lendo os últimos trechos. Tente de novo em instantes." : "Tente outra palavra, o app ou quando foi.")
    }

    private func message(_ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: metrics.space(6)) {
            Image(systemName: symbol).font(.system(size: metrics.icon(18))).foregroundStyle(accent.opacity(0.8))
            Text(title).font(metrics.font(.body).weight(.semibold)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
            Text(detail).font(metrics.font(.callout)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity).padding(.vertical, metrics.space(22)).padding(.horizontal, metrics.space(16))
    }

    private var footer: some View {
        HStack(spacing: metrics.space(14)) {
            Text("↑↓ escolher")
            Text("↩ ir ao quadro")
            Spacer(minLength: 0)
            Text("esc fechar")
        }
        .font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.faint).lineLimit(1)
        .padding(.horizontal, metrics.space(12)).frame(height: metrics.controlHeight(26))
        .overlay(alignment: .top) { Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1) }
    }
}

private struct ReplaySearchHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// One moment: its picture, the app and window, when, and the line with the found words.
private struct ReplaySearchRow: View {
    @Environment(\.miniboxScale) private var metrics
    let result: ReplaySearchResult
    let thumbnail: CGImage?
    let accent: Color
    let isSelected: Bool
    let onHover: () -> Void
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        Button(action: action) {
            HStack(alignment: .center, spacing: metrics.space(10)) {
                picture
                VStack(alignment: .leading, spacing: metrics.space(3)) {
                    HStack(spacing: metrics.space(6)) {
                        ReplaySearchRowText.marked(ReplaySearchRowText.place(result), result.titleMarks,
                                                   offset: ReplaySearchRowText.titleOffset(result), accent: accent)
                            .font(metrics.font(.callout).weight(.semibold)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                            .lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: metrics.space(6))
                        Text(ReplaySearchRowText.when(result.time)).font(metrics.font(.caption)).monospacedDigit()
                            .foregroundStyle(MiniBoxTheme.Obsidian.faint).fixedSize()
                    }
                    if !result.excerpt.isEmpty {
                        ReplaySearchRowText.marked(result.excerpt, result.marks, accent: accent)
                            .font(metrics.font(.callout)).foregroundStyle(MiniBoxTheme.Obsidian.muted).lineLimit(2)
                    }
                    Text(result.displayName).font(metrics.font(.micro)).foregroundStyle(MiniBoxTheme.Obsidian.faint).lineLimit(1)
                }
            }
            .padding(.leading, metrics.space(6)).padding(.trailing, metrics.space(28)).padding(.vertical, metrics.space(6))
            .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(56), alignment: .leading)
            .background(isSelected ? accent.opacity(0.15) : .clear, in: shape)
            .overlay(alignment: .trailing) {
                if isSelected {
                    Image(systemName: "return").font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                        .padding(.trailing, metrics.space(8))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onContinuousHover { phase in if case .active = phase, !isSelected { onHover() } }
        .accessibilityLabel("\(ReplaySearchRowText.place(result)), \(ReplaySearchRowText.when(result.time)), \(result.excerpt)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small), style: .continuous)
        let width = metrics.space(84), height = metrics.space(52)
        return ZStack {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: width, height: height).clipped()
                if let box = result.box {
                    // Where the words are on the frame, in the same outline the frame gets after the jump.
                    Rectangle().strokeBorder(accent, lineWidth: 1.5)
                        .frame(width: max(6, box.rect.width * width), height: max(4, box.rect.height * height))
                        .position(x: box.rect.midX * width, y: box.rect.midY * height)
                }
            } else {
                Color.white.opacity(0.05)
                Image(systemName: "display").foregroundStyle(MiniBoxTheme.Obsidian.faint)
            }
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.1)))
    }
}

enum ReplaySearchRowText {
    /// "Terminal · zsh — build". The app alone when the window has no title.
    static func place(_ result: ReplaySearchResult) -> String {
        let app = result.appName.isEmpty ? "App desconhecido" : result.appName
        return result.windowTitle.isEmpty ? app : app + " · " + result.windowTitle
    }

    /// Where the window title starts inside `place`, so its marks land on the right letters.
    static func titleOffset(_ result: ReplaySearchResult) -> Int {
        result.windowTitle.isEmpty ? 0 : (result.appName.isEmpty ? "App desconhecido" : result.appName).count + 3
    }

    static func when(_ date: Date, now: Date = .now) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        let clock = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second().locale(Locale(identifier: "pt_BR")))
        if seconds < 60 { return "agora · " + clock }
        if seconds < 3600 { return "há \(seconds / 60) min · " + clock }
        return "há \(seconds / 3600) h · " + clock
    }

    /// The text with the found words in bold accent on a soft wash, like the Chat search.
    static func marked(_ text: String, _ marks: [Range<Int>], offset: Int = 0, accent: Color) -> Text {
        var attributed = AttributedString(text)
        let count = text.count
        for raw in marks {
            let mark = (raw.lowerBound + offset)..<(raw.upperBound + offset)
            guard mark.lowerBound >= 0, mark.upperBound <= count else { continue }
            let lower = attributed.index(attributed.startIndex, offsetByCharacters: mark.lowerBound)
            let upper = attributed.index(attributed.startIndex, offsetByCharacters: mark.upperBound)
            attributed[lower..<upper].foregroundColor = accent
            attributed[lower..<upper].backgroundColor = accent.opacity(0.16)
            attributed[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
        }
        return Text(attributed)
    }
}

/// Lays chips in rows that wrap.
private struct FlowRow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { y += row + spacing; x = 0; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(width, widest), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { y += row + spacing; x = bounds.minX; row = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

// MARK: - Jump

extension ReplayScrubberViewModel {
    /// Opens the frame of a search result on its screen, paused there.
    func jump(to result: ReplaySearchResult, displayID: CGDirectDisplayID) {
        stopPlayback()
        selectDisplay(displayID)
        scrub(to: result.time, quality: .fullResolution)
    }
}
