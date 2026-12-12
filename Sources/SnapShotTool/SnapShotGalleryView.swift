import AppKit
import MiniBoxCore
import SwiftUI

public struct SnapShotGalleryView: View {
    @Bindable var storage: SnapShotStorage
    let embedded: Bool
    let onNewCapture: () -> Void
    let onReannotate: (SavedScreenshot) -> Void

    @State private var searchText = ""
    @State private var selectedItem: SavedScreenshot?
    @State private var hoveredItemID: String?
    @State private var thumbnails: [String: NSImage] = [:]
    @State private var inspectorPreviews: [String: NSImage] = [:]
    @FocusState private var isSearchFocused: Bool

    private var filteredItems: [SavedScreenshot] {
        SnapShotStorage.filterItems(storage.items, query: searchText)
    }

    private var activeItem: SavedScreenshot? {
        SnapShotStorage.resolvedSelection(current: selectedItem, in: filteredItems)
    }

    private let columns = [
        GridItem(.adaptive(minimum: 170, maximum: 220), spacing: 12)
    ]

    public init(
        storage: SnapShotStorage = .shared,
        embedded: Bool = false,
        onNewCapture: @escaping () -> Void,
        onReannotate: @escaping (SavedScreenshot) -> Void
    ) {
        self.storage = storage
        self.embedded = embedded
        self.onNewCapture = onNewCapture
        self.onReannotate = onReannotate
    }

    public var body: some View {
        MiniAppStageContainer(
            title: "Screenshots",
            subtitle: "\(storage.items.count) capture\(storage.items.count == 1 ? "" : "s") saved locally",
            accent: MiniBoxTheme.vermilion,
            density: embedded ? .regular : .compact,
            scrollable: false,
            showsHeaderDivider: true
        ) {
            headerActions
        } content: {
            if storage.items.isEmpty {
                emptyState
            } else if filteredItems.isEmpty {
                emptyFilterState
            } else {
                HSplitView {
                    gridPane
                        .frame(minWidth: 320, idealWidth: 440)

                    if let selected = activeItem {
                        inspectorPane(for: selected)
                            .frame(minWidth: 260, idealWidth: 300, maxWidth: 380)
                    }
                }
            }
        } footer: {
            footerBar
        }
        .frame(minWidth: embedded ? 520 : 780, minHeight: embedded ? 460 : 520)
        .onAppear {
            storage.reload()
            if selectedItem == nil {
                selectedItem = storage.items.first
            }
        }
        .onChange(of: storage.items) { _, newItems in
            inspectorPreviews = inspectorPreviews.filter { key, _ in
                newItems.contains(where: { $0.id == key })
            }
            selectedItem = SnapShotStorage.resolvedSelection(
                current: selectedItem,
                in: SnapShotStorage.filterItems(newItems, query: searchText)
            )
        }
        .onChange(of: searchText) { _, newValue in
            selectedItem = SnapShotStorage.resolvedSelection(
                current: selectedItem,
                in: SnapShotStorage.filterItems(storage.items, query: newValue)
            )
        }
    }

    // MARK: - Header Actions

    private var headerActions: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 11, weight: .medium))
                TextField("Filter…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .frame(width: 132)
                    .focused($isSearchFocused)
                    .onExitCommand {
                        searchText = ""
                        isSearchFocused = false
                    }
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                    .fill(MiniBoxTheme.subtleFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                    .strokeBorder(
                        searchText.isEmpty ? MiniBoxTheme.hairline : MiniBoxTheme.hairlineStrong,
                        lineWidth: 0.8
                    )
            )

            MiniAppIconButton(
                symbolName: "arrow.clockwise",
                help: "Refresh folder",
                size: 26
            ) {
                storage.reload()
                thumbnails.removeAll()
                inspectorPreviews.removeAll()
            }

            hiddenShortcutButtons

            MiniAppActionButton(
                "Capture",
                symbolName: "viewfinder",
                variant: .primary,
                size: .compact
            ) {
                onNewCapture()
            }
        }
    }

    // MARK: - Hidden Keyboard Shortcuts

    /// Zero-size buttons that register ⌘F (focus filter) and ⌘C (copy active screenshot).
    /// ⌘C is only registered while the filter field is unfocused so normal text copy keeps working.
    private var hiddenShortcutButtons: some View {
        Group {
            Button("Focus Filter") { isSearchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
            if !isSearchFocused {
                Button("Copy Screenshot") { copyActiveItem() }
                    .keyboardShortcut("c", modifiers: .command)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
    }

    // MARK: - Empty States

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                    .fill(MiniBoxTheme.subtleFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                            .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.8)
                    )
                    .frame(width: 56, height: 56)
                Image(systemName: "photo.stack")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(.secondary)
            }
            Text("No screenshots yet")
                .font(.system(size: 15, weight: .semibold))
            Text("Every capture you copy or pin is automatically saved to your library.")
                .font(MiniBoxTheme.fontStageSubtitle)
                .foregroundStyle(.secondary)
            MiniAppActionButton(
                "Take First Screenshot",
                symbolName: "viewfinder",
                variant: .primary
            ) {
                onNewCapture()
            }
            .padding(.top, 4)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyFilterState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "magnifyingglass")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.secondary)
            Text("No matches for “\(searchText)”")
                .font(.system(size: 14, weight: .semibold))
            MiniAppActionButton("Clear Filter", variant: .secondary, size: .compact) {
                searchText = ""
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Grid & Thumbnail Cards

    private var gridPane: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(filteredItems) { item in
                    thumbnailCard(item)
                }
            }
            .padding(16)
        }
    }

    private func thumbnailCard(_ item: SavedScreenshot) -> some View {
        let isSelected = activeItem?.id == item.id
        let isHovering = hoveredItemID == item.id

        return MiniAppSurface(
            cornerRadius: MiniBoxTheme.radiusMD - 1,
            padding: 7,
            elevated: isHovering || isSelected,
            highlighted: isSelected
        ) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                        .fill(Color.black.opacity(0.22))

                    if let thumb = thumbnail(for: item) {
                        Image(nsImage: thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous))
                            .padding(4)
                    } else {
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(height: 110)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.filename)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack {
                        Text(item.dimensionsLabel)
                            .font(MiniBoxTheme.fontMonoCaption)
                        Spacer()
                        Text(item.createdAt, style: .relative)
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 3)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD - 1, style: .continuous))
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                hoveredItemID = hovering ? item.id : (hoveredItemID == item.id ? nil : hoveredItemID)
            }
        }
        .onTapGesture(count: 2) {
            copyItem(item)
        }
        .onTapGesture(count: 1) {
            withAnimation(MiniBoxTheme.hoverAnimation) {
                selectedItem = item
            }
        }
        .contextMenu {
            Button("Copy to Clipboard") { copyItem(item) }
            Button("Perguntar ao Chat") { askPrismItem(item) }
            Button("Annotate Again") { onReannotate(item) }
            Button("Pin to Screen") { pinItem(item) }
            Divider()
            Button("Reveal in Finder") { storage.revealInFinder(item) }
            Button("Move to Trash", role: .destructive) { storage.delete(item) }
        }
    }

    // MARK: - Inspector Pane

    private func inspectorPane(for item: SavedScreenshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD - 1, style: .continuous)
                    .fill(Color.black.opacity(0.24))
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD - 1, style: .continuous)
                            .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.8)
                    )

                if let preview = inspectorPreviews[item.id] ?? thumbnails[item.id] {
                    Image(nsImage: preview)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
                        .padding(8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: 260)
            .task(id: item.id) {
                guard inspectorPreviews[item.id] == nil else { return }
                if let preview = storage.loadThumbnail(for: item, maxPixelSize: 1200) {
                    inspectorPreviews[item.id] = preview
                }
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusSM + 1, padding: 11) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.filename)
                        .font(MiniBoxTheme.fontRowTitle)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 7) {
                        Text(item.dimensionsLabel)
                        Text("·")
                        Text(item.fileSizeLabel)
                    }
                    .font(MiniBoxTheme.fontMonoMeta)
                    .foregroundStyle(.secondary)
                    Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(MiniBoxTheme.fontRowSubtitle)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(spacing: 8) {
                MiniAppActionButton(
                    "Copy to Clipboard",
                    symbolName: "doc.on.doc.fill",
                    variant: .primary,
                    fullWidth: true
                ) {
                    copyItem(item)
                }

                HStack(spacing: 8) {
                    MiniAppActionButton(
                        "Perguntar ao Chat",
                        symbolName: "sparkles",
                        variant: .secondary,
                        size: .compact,
                        fullWidth: true
                    ) {
                        askPrismItem(item)
                    }

                    MiniAppEntityShareMenu(
                        kind: .image,
                        excludingAppID: "snapshot",
                        compact: true
                    ) {
                        guard let cg = storage.loadCGImage(for: item),
                              let png = AnnotationRenderer.pngData(from: cg) else {
                            return nil
                        }
                        return MiniBoxEntity.image(
                            pngData: png,
                            pixelWidth: cg.width,
                            pixelHeight: cg.height,
                            filePath: item.url.path,
                            title: item.filename,
                            sourceAppID: "snapshot",
                            sourceName: "SnapShot"
                        )
                    }
                }

                HStack(spacing: 8) {
                    MiniAppActionButton(
                        "Annotate",
                        symbolName: "pencil",
                        variant: .secondary,
                        size: .compact,
                        fullWidth: true
                    ) {
                        onReannotate(item)
                    }
                    MiniAppActionButton(
                        "Pin",
                        symbolName: "pin",
                        variant: .secondary,
                        size: .compact,
                        fullWidth: true
                    ) {
                        pinItem(item)
                    }
                }

                HStack(spacing: 8) {
                    MiniAppActionButton(
                        "Finder",
                        symbolName: "folder",
                        variant: .secondary,
                        size: .compact,
                        fullWidth: true
                    ) {
                        storage.revealInFinder(item)
                    }
                    MiniAppActionButton(
                        "Trash",
                        symbolName: "trash",
                        variant: .destructive,
                        size: .compact,
                        fullWidth: true
                    ) {
                        storage.delete(item)
                    }
                }
            }

            Spacer()
        }
        .padding(16)
        .background(MiniBoxTheme.canvasBackground)
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(abbreviatedHomePath(storage.folderURL.path))
                .font(MiniBoxTheme.fontMonoMeta)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()

            MiniAppActionButton("Change…", variant: .ghost, size: .compact) {
                pickFolder()
            }

            MiniAppActionButton(
                "Open in Finder",
                symbolName: "arrow.up.right",
                variant: .secondary,
                size: .compact
            ) {
                storage.openFolderInFinder()
            }
        }
    }

    // MARK: - Helpers

    private func abbreviatedHomePath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private func thumbnail(for item: SavedScreenshot) -> NSImage? {
        if let cached = thumbnails[item.id] {
            return cached
        }
        if let loaded = storage.loadThumbnail(for: item) {
            Task { @MainActor in
                thumbnails[item.id] = loaded
            }
            return loaded
        }
        return nil
    }

    private func copyActiveItem() {
        guard let item = activeItem else { return }
        copyItem(item)
    }

    private func copyItem(_ item: SavedScreenshot) {
        guard let cg = storage.loadCGImage(for: item) else { return }
        ScreenCaptureService.copyToClipboard(cg)
        ToastHUD.shared.show(
            title: "Copied to Clipboard",
            subtitle: item.filename,
            symbolName: "doc.on.clipboard.fill",
            accent: MiniBoxTheme.signalGreen
        )
    }

    private func pinItem(_ item: SavedScreenshot) {
        guard let cg = storage.loadCGImage(for: item) else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let scale = screen?.backingScaleFactor ?? 2.0
        let w = min(CGFloat(cg.width) / scale, 800)
        let h = min(CGFloat(cg.height) / scale, 600)
        let visible = screen?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1200, height: 800)
        let rect = NSRect(x: visible.midX - w / 2, y: visible.midY - h / 2, width: w, height: h)
        PinnedImageManager.shared.pin(image: cg, initialScreenRect: rect)
    }

    private func askPrismItem(_ item: SavedScreenshot) {
        guard let cg = storage.loadCGImage(for: item),
              let pngData = AnnotationRenderer.pngData(from: cg) else {
            ToastHUD.shared.show(
                title: "Unable to Load Screenshot",
                subtitle: item.filename,
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalAmber,
                duration: 2.5
            )
            return
        }

        let payload = ImageHandoffPayload(
            pngData: pngData,
            pixelWidth: cg.width,
            pixelHeight: cg.height,
            sourceName: "SnapShot"
        )
        let handled = MiniBoxHandoff.shared.sendImageForAnalysis(payload)
        if !handled {
            ToastHUD.shared.show(
                title: "O Chat está desligado",
                subtitle: "Ligue nos ajustes do MiniBox",
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalAmber,
                duration: 2.5
            )
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = storage.folderURL
        if panel.runModal() == .OK, let url = panel.url {
            storage.setFolder(url)
            thumbnails.removeAll()
            inspectorPreviews.removeAll()
        }
    }
}
