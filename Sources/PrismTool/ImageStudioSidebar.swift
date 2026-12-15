import AppKit
import MiniBoxCore
import SwiftUI
import UniformTypeIdentifiers

/// The Biblioteca: every picture of the Estúdio by day, with search, filters, multi-select, drag in and drag out.
struct ImageStudioSidebar: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var state: ChatImageStudioState
    @Bindable var library: ImageStudioLibrary
    var now: Date = Date()
    var onRename: (ImageStudioLibraryItem) -> Void = { _ in }
    @State private var isDropTargeted = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        let visible = ImageStudioLibrary.filter(library.items, query: state.libraryQuery, filter: state.libraryFilter)
        let sections = ImageStudioLibrary.sections(visible, now: now)
        let ordered = sections.flatMap { $0.items.map(\.id) }
        VStack(alignment: .leading, spacing: 12) {
            header
            search
            filters
            if !library.isLoaded && library.items.isEmpty {
                loading
            } else if library.items.isEmpty {
                empty
            } else if visible.isEmpty {
                nothingFound
            } else {
                grid(sections, ordered: ordered)
            }
            if state.librarySelection.isMultiple { selectionBar.transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .top)
        .studioPanel()
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: StudioDusk.panelRadius, style: .continuous)
                    .strokeBorder(StudioDusk.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    .overlay(Label("Soltar para importar", systemImage: "square.and.arrow.down")
                        .font(metrics.font(13, weight: .semibold)).foregroundStyle(StudioDusk.ink)
                        .padding(.horizontal, 14).frame(height: 34).studioGlass(Capsule(style: .circular)))
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
            ImageStudioDrop.accept(providers, state: state)
        }
        .animation(StudioDusk.spring(reduceMotion), value: state.librarySelection.isMultiple)
        .animation(StudioDusk.spring(reduceMotion, response: 0.24), value: isDropTargeted)
        .onAppear { library.loadIfNeeded() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Biblioteca")
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 8) {
            Text("Biblioteca").font(metrics.font(17, weight: .semibold)).foregroundStyle(StudioDusk.ink).lineLimit(1)
            Text("\(library.items.count)").font(metrics.font(11.5, weight: .semibold)).monospacedDigit()
                .foregroundStyle(StudioDusk.muted)
                .padding(.horizontal, 8).frame(minHeight: 22)
                .background(Capsule(style: .circular).fill(StudioDusk.ghost))
                .accessibilityLabel("\(library.items.count) imagens")
            Spacer(minLength: 4)
            StudioToolButton(symbol: "plus", name: "Importar imagens", tooltipSide: .bottom, size: 32) { importPanel() }
        }
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(StudioDusk.faint)
            TextField("", text: $state.libraryQuery, prompt: Text("Buscar imagens").foregroundColor(StudioDusk.faint))
                .textFieldStyle(.plain).font(metrics.font(12.5)).foregroundStyle(StudioDusk.ink)
                .focused($searchFocused)
                .accessibilityLabel("Buscar imagens")
            if !state.libraryQuery.isEmpty {
                Button { state.libraryQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(StudioDusk.faint)
                        .frame(width: 24, height: 24).contentShape(Circle())
                }
                .buttonStyle(.plain).miniBoxIconLabel(name: "Limpar a busca", side: .bottom)
            }
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .frame(height: 36)
        .background(Capsule(style: .circular).fill(StudioDusk.inset))
        .overlay(Capsule(style: .circular).strokeBorder(searchFocused ? StudioDusk.accent.opacity(0.6) : StudioDusk.hairline, lineWidth: 0.75))
    }

    private var filters: some View {
        HStack(spacing: 6) {
            ForEach(ImageStudioLibraryFilter.allCases) { filter in
                StudioChip(title: filter.title, isOn: state.libraryFilter == filter) {
                    withAnimation(StudioDusk.spring(reduceMotion)) { state.libraryFilter = filter }
                }
                .accessibilityLabel(filter.title)
            }
        }
    }

    private func grid(_ sections: [ImageStudioLibrarySection], ordered: [UUID]) -> some View {
        ScrollViewReader { reader in
            ScrollView(.vertical) {
                // Day names scroll with the grid: a pinned header needs a band behind it, and a band reads as a gray box.
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(sections) { section in
                        Section {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72, maximum: 160), spacing: 8)], spacing: 8) {
                                ForEach(section.items) { item in
                                    LibraryThumb(item: item, library: library,
                                                 isOpen: item.id == state.selectedVersion?.id,
                                                 isSelected: state.librarySelection.ids.contains(item.id) && state.librarySelection.isMultiple,
                                                 onClick: { click(item, ordered: ordered) },
                                                 menu: { menu(item) })
                                        .id(item.id)
                                }
                            }
                        } header: {
                            Text(section.title).font(metrics.font(12.5, weight: .semibold)).foregroundStyle(StudioDusk.muted)
                                .lineLimit(1)
                                .padding(.horizontal, 4).padding(.top, 2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.bottom, 6)
            }
            .scrollIndicators(.automatic)
            // The last row fades out at the bottom edge instead of being cut.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
                }
            }
            .onChange(of: state.selectedVersionID) { _, id in
                guard let id, ordered.contains(id) else { return }
                withAnimation(StudioDusk.spring(reduceMotion)) { reader.scrollTo(id) }
            }
        }
    }

    private var selectionBar: some View {
        let ids = Array(state.librarySelection.ids)
        return HStack(spacing: 8) {
            Text("\(ids.count) selecionadas").font(metrics.font(12.5, weight: .semibold)).foregroundStyle(StudioDusk.ink).lineLimit(1)
            Spacer(minLength: 4)
            StudioToolButton(symbol: "square.and.arrow.up", name: "Exportar as selecionadas", tooltipSide: .top, size: 32) {
                state.export(ids)
            }
            StudioToolButton(symbol: "trash", name: "Apagar as selecionadas", tooltipSide: .top, tint: StudioDusk.danger, size: 32) {
                state.delete(ids)
            }
            StudioToolButton(symbol: "xmark", name: "Desmarcar", tooltipSide: .top, size: 32) {
                state.librarySelection = ImageStudioLibrarySelection()
            }
        }
        .padding(.leading, 14).padding(.trailing, 6).frame(height: 46)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(StudioDusk.inset))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(StudioDusk.rim, lineWidth: 0.75))
    }

    private var loading: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small).tint(StudioDusk.accent)
            Text("Abrindo a biblioteca…").font(metrics.font(12.5)).foregroundStyle(StudioDusk.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.stack").font(.system(size: 30, weight: .light)).foregroundStyle(StudioDusk.accent)
                .frame(width: 64, height: 64).background(Circle().fill(StudioDusk.ghost))
            Text("Nenhuma imagem ainda").font(metrics.font(14, weight: .semibold)).foregroundStyle(StudioDusk.ink)
            Text("Crie uma ou solte arquivos aqui.").font(metrics.font(12)).foregroundStyle(StudioDusk.muted)
                .multilineTextAlignment(.center)
            Button("Importar", action: importPanel).buttonStyle(.miniBoxSecondary).controlSize(.large).padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var nothingFound: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 22, weight: .light)).foregroundStyle(StudioDusk.faint)
            Text("Nada encontrado").font(metrics.font(13.5, weight: .semibold)).foregroundStyle(StudioDusk.ink)
            Button("Mostrar todas") {
                state.libraryQuery = ""
                state.libraryFilter = .all
            }
            .buttonStyle(.miniBoxSecondary).controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Actions

    private func click(_ item: ImageStudioLibraryItem, ordered: [UUID]) {
        let flags = NSEvent.modifierFlags
        let modifier: ImageStudioLibrarySelection.Modifier = flags.contains(.command) ? .command : flags.contains(.shift) ? .shift : .none
        if modifier != .none, state.librarySelection.ids.isEmpty, let open = state.selectedVersion?.id, ordered.contains(open) {
            state.librarySelection = ImageStudioLibrarySelection(ids: [open], anchor: open)
        }
        let opens = state.librarySelection.click(item.id, modifier: modifier, ordered: ordered)
        if opens { withAnimation(StudioDusk.spring(reduceMotion)) { _ = state.open(item) } }
    }

    @ViewBuilder private func menu(_ item: ImageStudioLibraryItem) -> some View {
        Button("Abrir") { state.open(item) }
        Button(item.favorite ? "Tirar das favoritas" : "Favoritar") { library.setFavorite(item.id, !item.favorite) }
        Button("Renomear") {
            state.open(item)
            onRename(item)
        }
        Button("Duplicar como nova versão") {
            state.open(item)
            Task { await state.applyLocalEdit(.duplicate) }
        }
        Divider()
        Button("Exportar \(state.exportFormat.title)") { state.export([item.id]) }
        Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([library.imageURL(item)]) }
        Divider()
        Button("Apagar", role: .destructive) { state.delete([item.id]) }
    }

    private func importPanel() { ImageStudioDrop.importPanel(state: state) }
}

/// The library as a slim strip of thumbnails, for a narrow window: the picture keeps the room,
/// and the whole library, with search and days, is one click away over the canvas.
struct ImageStudioSlimLibrary: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var state: ChatImageStudioState
    @Bindable var library: ImageStudioLibrary
    var isPeeking = false
    var onExpand: () -> Void
    @State private var isDropTargeted = false

    var body: some View {
        let visible = ImageStudioLibrary.filter(library.items, query: state.libraryQuery, filter: state.libraryFilter)
        VStack(spacing: 8) {
            StudioToolButton(symbol: isPeeking ? "xmark" : "square.grid.2x2", name: isPeeking ? "Fechar a biblioteca" : "Abrir a biblioteca",
                             tooltipSide: .trailing, isOn: isPeeking, size: 40, action: onExpand)
            StudioToolButton(symbol: "plus", name: "Importar imagens", tooltipSide: .trailing, size: 40) {
                ImageStudioDrop.importPanel(state: state)
            }
            if !library.items.isEmpty {
            Capsule(style: .circular).fill(StudioDusk.hairline).frame(width: 26, height: 1).padding(.vertical, 2)
            thumbnailStrip(visible)
            if state.librarySelection.isMultiple { selectionActions.transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
        }
        .animation(StudioDusk.spring(reduceMotion), value: state.librarySelection.isMultiple)
        .padding(.vertical, 10)
        // With no pictures the strip hugs its two buttons instead of standing as an empty glass column.
        .frame(maxWidth: .infinity, maxHeight: library.items.isEmpty ? nil : .infinity, alignment: .top)
        .studioPanel()
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: StudioDusk.panelRadius, style: .continuous)
                    .strokeBorder(StudioDusk.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
            ImageStudioDrop.accept(providers, state: state)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { library.loadIfNeeded() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Biblioteca, \(library.items.count) imagens")
    }

    /// The scrolling thumbnails. Its own builder, so Swift 6.1 type-checks `body` in time. The rows and each
    /// thumbnail are separate builders too: Swift 6.1 reported `ScrollView(.vertical)` as ambiguous when the whole
    /// strip was one closure.
    private func thumbnailStrip(_ visible: [ImageStudioLibraryItem]) -> some View {
        ScrollViewReader { (reader: ScrollViewProxy) in
            ScrollView(.vertical) { thumbnailRows(visible) }
                .scrollIndicators(.never)
                // Both ends fade, so a thumbnail is never cut square at the edge.
                .mask { thumbnailFadeMask }
                .onChange(of: state.selectedVersionID) { _, id in
                    guard let id, visible.contains(where: { $0.id == id }) else { return }
                    withAnimation(StudioDusk.spring(reduceMotion)) { reader.scrollTo(id) }
                }
        }
    }

    private func thumbnailRows(_ visible: [ImageStudioLibraryItem]) -> some View {
        LazyVStack(spacing: 8) {
            ForEach(visible) { (item: ImageStudioLibraryItem) in
                stripThumb(item)
            }
        }
        .padding(.vertical, 6)
    }

    private func stripThumb(_ item: ImageStudioLibraryItem) -> some View {
        // A selection made in the floating library stays visible on the strip.
        let isOpen = item.id == state.selectedVersion?.id
        let isSelected = state.librarySelection.isMultiple && state.librarySelection.ids.contains(item.id)
        return LibraryThumb(item: item, library: library, isOpen: isOpen, isSelected: isSelected, compact: true,
                            onClick: { withAnimation(StudioDusk.spring(reduceMotion)) { _ = state.open(item) } },
                            menu: { stripThumbMenu(item) })
            .frame(width: 44, height: 44)
            .id(item.id)
    }

    @ViewBuilder
    private func stripThumbMenu(_ item: ImageStudioLibraryItem) -> some View {
        Button("Abrir") { state.open(item) }
        Button(item.favorite ? "Tirar das favoritas" : "Favoritar") { library.setFavorite(item.id, !item.favorite) }
        Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([library.imageURL(item)]) }
        Divider()
        Button("Apagar", role: .destructive) { state.delete([item.id]) }
    }

    private var thumbnailFadeMask: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 10)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
        }
    }

    /// The selection bar of the full library, stacked: how many, export, delete, deselect.
    private var selectionActions: some View {
        let ids = Array(state.librarySelection.ids)
        return VStack(spacing: 6) {
            Capsule(style: .circular).fill(StudioDusk.hairline).frame(width: 26, height: 1).padding(.bottom, 2)
            Text("\(ids.count)").font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(StudioDusk.pearlInk)
                .frame(minWidth: 26, minHeight: 22).padding(.horizontal, 4)
                .background(Capsule(style: .circular).fill(StudioDusk.accent))
                .accessibilityLabel("\(ids.count) selecionadas")
            StudioToolButton(symbol: "square.and.arrow.up", name: "Exportar as selecionadas", tooltipSide: .trailing, size: 36) {
                state.export(ids)
            }
            StudioToolButton(symbol: "trash", name: "Apagar as selecionadas", tooltipSide: .trailing, tint: StudioDusk.danger, size: 36) {
                state.delete(ids)
            }
            StudioToolButton(symbol: "xmark", name: "Desmarcar", tooltipSide: .trailing, size: 36) {
                state.librarySelection = ImageStudioLibrarySelection()
            }
        }
    }
}

/// One thumbnail of the grid: hover lifts it, the open picture glows, a multi-selection shows a check.
private struct LibraryThumb<Menu: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: ImageStudioLibraryItem
    let library: ImageStudioLibrary
    let isOpen: Bool
    let isSelected: Bool
    /// The slim strip's 44 pt thumbnails: a smaller star, no lift.
    var compact = false
    let onClick: () -> Void
    @ViewBuilder let menu: () -> Menu
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: StudioDusk.thumbRadius, style: .continuous)
        let lit = isOpen || isSelected
        Button(action: onClick) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay(StudioThumbnail(source: .library(library, item), cache: library.thumbnails))
                .clipShape(shape)
                .overlay(shape.strokeBorder(lit ? StudioDusk.accent : Color.white.opacity(isHovering ? 0.32 : 0.12), lineWidth: lit ? 2 : 0.75))
                .overlay(alignment: .topTrailing) {
                    if item.favorite {
                        Image(systemName: "star.fill").font(.system(size: compact ? 7.5 : 9.5, weight: .bold)).foregroundStyle(StudioDusk.star)
                            .frame(width: compact ? 15 : 20, height: compact ? 15 : 20).background(Circle().fill(Color.black.opacity(0.55)))
                            .padding(compact ? 3 : 5)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if isSelected {
                        Image(systemName: "checkmark").font(.system(size: compact ? 7 : 9, weight: .heavy)).foregroundStyle(StudioDusk.pearlInk)
                            .frame(width: compact ? 15 : 20, height: compact ? 15 : 20).background(Circle().fill(StudioDusk.accent))
                            .padding(compact ? 3 : 5)
                    }
                }
                .shadow(color: lit ? StudioDusk.accent.opacity(0.55) : .black.opacity(isHovering ? 0.45 : 0.22),
                        radius: compact ? (lit ? 5 : 3) : lit ? 10 : isHovering ? 10 : 4, y: compact ? 1 : isHovering ? 6 : 2)
                .scaleEffect(isHovering && !reduceMotion && !compact ? 1.04 : 1)
                .offset(y: isHovering && !reduceMotion && !compact ? -2 : 0)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(StudioDusk.spring(reduceMotion, response: 0.26), value: isHovering)
        .animation(StudioDusk.spring(reduceMotion), value: lit)
        .onDrag { NSItemProvider(contentsOf: library.imageURL(item)) ?? NSItemProvider() }
        .contextMenu { menu() }
        .miniBoxIconLabel(name: item.title, side: .trailing)
        .accessibilityValue(item.label)
        .accessibilityAddTraits(lit ? .isSelected : [])
    }
}

/// Files and pictures dropped on the Estúdio become library pictures.
@MainActor
enum ImageStudioDrop {
    static func importPanel(state: ChatImageStudioState) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Importar"
        if panel.runModal() == .OK { state.importImages(panel.urls) }
    }

    static func accept(_ providers: [NSItemProvider], state: ChatImageStudioState) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        let images = providers.filter { !$0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            && $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        guard !files.isEmpty || !images.isEmpty else { return false }
        for provider in files {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in state.importImages([url]) }
            }
        }
        for provider in images {
            let name = provider.suggestedName
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data else { return }
                Task { @MainActor in state.importImageData(data, name: name) }
            }
        }
        return true
    }
}
