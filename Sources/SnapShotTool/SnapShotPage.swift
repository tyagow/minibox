import AppKit
import MiniBoxCore
import SwiftUI

/// The captures of the user: take one, find one, use one.
struct SnapShotPage: View {
    static let color = Color(red: 0.45, green: 0.80, blue: 0.91)

    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Inside the main window Replay is its own top pill, so the page drops its own Replay toggle.
    @Environment(\.miniboxIsGlassShell) private var isGlass
    @Bindable var storage: SnapShotStorage
    let shortcut: String
    let onCapture: () -> Void
    var onCaptureWindow: () -> Void = {}
    let onCaptureScreen: () -> Void
    let onAnnotate: (SavedScreenshot) -> Void
    var onCropReplayFrame: (CGImage) -> Void = { _ in }
    var onOpenReplayInStudio: (CGImage, String) -> Void = { _, _ in }
    var canSeeScreen: @MainActor () -> Bool = { Permissions.hasScreenRecordingPermission }

    @State var selectedID: String?
    @State var openedID: String?
    @State private var showReplay = false
    @State private var captureMode = SnapShotCaptureMode.loadSaved()
    @State private var query = ""
    @State private var hoveredID: String?
    @State private var hoveredTool: String?
    @State private var isAllowed = true
    @State private var width: CGFloat = 900
    @FocusState private var focus: Field?

    private enum Field { case search, grid }
    private typealias Ink = MiniBoxTheme.Obsidian

    private var items: [SavedScreenshot] { SnapShotStorage.filterItems(storage.items, query: query) }
    private var opened: SavedScreenshot? { items.first { $0.id == openedID } }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84) }

    private var colGap: CGFloat { metrics.space(22) }
    private var rowGap: CGFloat { metrics.space(26) }
    private var columnCount: Int {
        let least = 236 * min(metrics.text, 1.35)
        return max(1, Int((width - colGap) / (least + colGap)))
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            if !isAllowed { permissionNotice }
            ZStack {
                if showReplay && !isGlass {
                    ReplayLiveStageView(
                        onCropFrame: onCropReplayFrame,
                        onOpenInStudio: onOpenReplayInStudio
                    )
                } else {
                    if storage.items.isEmpty { empty }
                    else if items.isEmpty { noMatch }
                    else { grid }
                    if let opened { preview(opened).transition(previewTransition) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) { undoPill }
            .animation(spring, value: openedID)
        }
        .background(.miniboxPageCanvas)
        .environment(\.colorScheme, .dark)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .background { shortcuts }
    }

    private func refresh() {
        storage.reload()
        isAllowed = canSeeScreen()
        if focus == nil { focus = .grid }
    }

    private var previewTransition: AnyTransition { reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity) }

    // MARK: - Bar

    private var bar: some View {
        let count = storage.items.count
        let phrase = count == 0 ? "marque uma área da tela" : count == 1 ? "1 captura" : "\(count) capturas"
        return MiniBoxPlaceBar(symbol: "camera.viewfinder", name: "SnapShot", phrase: phrase, color: Self.color,
                               onBack: showReplay && !isGlass ? { showReplay = false } : (opened == nil ? nil : { openedID = nil })) {
            HStack(spacing: metrics.space(8)) {
                if !(showReplay && !isGlass) && count > 0 { search }
                if !(showReplay && !isGlass) {
                    CaptureModePicker(selection: $captureMode, compact: true)
                        .onChange(of: captureMode) { _, mode in mode.save() }
                }
                if !isGlass {
                    MiniBoxBarButton(
                        showReplay ? "Capturas" : "Replay",
                        symbol: "clock.arrow.circlepath",
                        help: showReplay ? "Voltar para capturas" : "Voltar no tempo nos últimos minutos da tela",
                        color: Self.color,
                        isOn: showReplay || ReplayCoordinator.shared.state == .recording
                    ) {
                        showReplay.toggle()
                    }
                }
                MiniBoxBarButton("Abrir a pasta", symbol: "folder", isIconOnly: true, action: storage.openFolderInFinder)
                MiniBoxBarButton("Capturar", symbol: captureMode.symbolName, keycap: captureMode == .area ? shortcut : "",
                                 help: captureMode.tooltip, color: Self.color, isPrimary: true) {
                    switch captureMode {
                    case .area: onCapture()
                    case .window: onCaptureWindow()
                    case .monitor: onCaptureScreen()
                    }
                }
            }
        }
        .zIndex(1)
    }

    private var search: some View {
        HStack(spacing: metrics.space(6)) {
            Image(systemName: "magnifyingglass").foregroundStyle(Ink.faint)
            TextField("Filtrar", text: $query).textFieldStyle(.plain).focused($focus, equals: .search)
                .foregroundStyle(Ink.ink)
                .onExitCommand { query = ""; focus = .grid }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.faint) }
                    .buttonStyle(.plain).miniBoxIconLabel(name: "Limpar a busca", side: .bottom)
            }
        }
        .font(metrics.font(.callout))
        .padding(.horizontal, metrics.space(10))
        .frame(width: 130 * metrics.text, height: metrics.controlHeight(32))
        .background(MiniBoxGlassAwareFill(solid: Ink.inset, glass: MiniBoxTheme.GlassShell.card),
                    in: RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
            .strokeBorder(focus == .search ? Self.color.opacity(0.7) : isGlass ? MiniBoxTheme.GlassShell.columnLine : .clear))
    }

    private var permissionNotice: some View {
        let token = MiniBoxTheme.actionToken(for: .warning)
        return HStack(spacing: metrics.space(12)) {
            Image(systemName: "eye.trianglebadge.exclamationmark")
            Text("O macOS ainda não deixa o Veto ver a tela.").frame(maxWidth: .infinity, alignment: .leading)
            MiniBoxBarButton("Permitir", symbol: "arrow.up.right", color: token.foregroundColor, isPrimary: true) {
                _ = Permissions.requestScreenRecordingPermission()
                Permissions.openScreenRecordingSettings()
            }
        }
        .font(metrics.font(.body)).foregroundStyle(token.foregroundColor)
        .padding(.horizontal, metrics.space(16)).padding(.vertical, metrics.space(8))
        .background(token.backgroundColor)
    }

    // MARK: - Grid

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: colGap), count: columnCount), spacing: rowGap) {
                    ForEach(items) { item in card(item).id(item.id).zIndex(hoveredID == item.id ? 1 : 0) }
                }
                .padding(.horizontal, colGap)
                .padding(.vertical, metrics.space(20))
            }
            .onChange(of: selectedID) { _, id in if let id { withAnimation(spring) { proxy.scrollTo(id) } } }
        }
        .background { GeometryReader { space in Color.clear.onChange(of: space.size.width, initial: true) { _, new in width = new } } }
        .focusable().focused($focus, equals: .grid).focusEffectDisabled()
        .onMoveCommand(perform: move)
        .onKeyPress(.return) { openSelected() }
        .onKeyPress(.space) { openSelected() }
    }

    private func card(_ item: SavedScreenshot) -> some View {
        let isHot = hoveredID == item.id
        let isSelected = selectedID == item.id
        let shape = RoundedRectangle(cornerRadius: metrics.corner(11), style: .continuous)
        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            SnapShotThumbnail(item: item, pixels: 900)
                .frame(maxWidth: .infinity).aspectRatio(1.6, contentMode: .fit)
                .background(Ink.elevated).clipShape(shape)
                .overlay {
                    if isSelected {
                        shape.stroke(Self.color, lineWidth: 2).padding(-2)
                    } else if isHot {
                        shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    }
                }
                .shadow(color: .black.opacity(isHot ? 0.50 : 0.28), radius: isHot ? 16 : 6, y: isHot ? 8 : 3)
                .offset(y: isHot && !reduceMotion ? -2 : 0)
                .overlay(alignment: .bottom) {
                    if isHot {
                        tools(item, size: 30).padding(.bottom, metrics.space(8))
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
            HStack {
                Text(item.ageLabel).foregroundStyle(Ink.muted)
                Spacer(minLength: 4)
                Text(item.dimensionsLabel).foregroundStyle(Ink.faint).monospacedDigit()
            }
            .font(metrics.font(.caption)).lineLimit(1).padding(.horizontal, metrics.space(3))
        }
        .contentShape(Rectangle())
        .animation(spring, value: isHot)
        .onHover { inside in
            if inside { hoveredID = item.id } else if hoveredID == item.id { hoveredID = nil }
        }
        .onTapGesture {
            selectedID = item.id
            openedID = item.id
        }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .contextMenu { Button("Mostrar no Finder") { storage.revealInFinder(item) } }
        .accessibilityElement(children: .combine).accessibilityLabel(item.momentLabel).accessibilityAddTraits(.isButton)
    }

    private func tools(_ item: SavedScreenshot, size: CGFloat) -> some View {
        let violet = Color(red: 0.73, green: 0.67, blue: 1), coral = Color(red: 1, green: 0.54, blue: 0.39)
        return MiniBoxToolDock(groups: [[
            .init(id: "copy", symbol: "doc.on.doc", title: "Copiar", hint: "⌘C", color: Self.color) { SnapShotActions.copy(item, from: storage) },
            .init(id: "chat", symbol: "bubble.left", title: "Perguntar ao Chat", color: violet) { SnapShotActions.askChat(item, storage) },
            .init(id: "studio", symbol: "wand.and.stars", title: "Abrir no Estúdio", color: violet) { SnapShotActions.openInStudio(item, storage) },
            .init(id: "radar", symbol: "dot.radiowaves.left.and.right", title: "Mandar ao Radar", color: coral) { SnapShotActions.sendToRadar(item) },
            .init(id: "pin", symbol: "pin", title: "Fixar na tela", color: MiniBoxTheme.signalAmber) { SnapShotActions.pin(item, storage) },
            .init(id: "draw", symbol: "pencil.tip", title: "Desenhar em cima", color: MiniBoxTheme.signalGreen) { onAnnotate(item) }
        ], [
            .init(id: "delete", symbol: "trash", title: "Apagar", hint: "⌫", color: MiniBoxTheme.actionToken(for: .destructive).foregroundColor) { remove(item) }
        ]], hovered: $hoveredTool, size: size)
    }

    // MARK: - One capture

    private func preview(_ item: SavedScreenshot) -> some View {
        VStack(spacing: metrics.space(14)) {
            SnapShotThumbnail(item: item, pixels: 2400, fills: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle()).onTapGesture { openedID = nil }
            tools(item, size: 34)
            Text("\(item.momentLabel) · \(item.dimensionsLabel) · \(item.fileSizeLabel)").font(metrics.font(.caption))
                .foregroundStyle(Ink.faint).lineLimit(1).textSelection(.enabled)
        }
        .padding(metrics.space(18))
        // The open capture covers the grid: solid alone, a deep smoked glass inside the shell.
        .background(MiniBoxGlassAwareFill(solid: Ink.canvas, glass: MiniBoxTheme.GlassShell.tintSRGB.color.opacity(0.88)))
        .overlay(alignment: .leading) { step(-1, "chevron.left", "Anterior") }
        .overlay(alignment: .trailing) { step(1, "chevron.right", "Próxima") }
    }

    @ViewBuilder private func step(_ delta: Int, _ symbol: String, _ title: String) -> some View {
        if let index = items.firstIndex(where: { $0.id == openedID }), items.indices.contains(index + delta) {
            MiniBoxBarButton(icon: symbol, title, keycap: delta < 0 ? "←" : "→", tooltipAlignment: .top) { show(items[index + delta]) }.padding(metrics.space(12))
        }
    }

    private func show(_ item: SavedScreenshot) {
        selectedID = item.id
        if openedID != nil { openedID = item.id }
    }

    // MARK: - Keyboard

    private func move(_ direction: MoveCommandDirection) {
        let now = items.firstIndex { $0.id == selectedID }
        let row = openedID == nil ? columnCount : 1
        let steps: [MoveCommandDirection: Int] = [.left: -1, .right: 1, .up: -row, .down: row]
        let next = now.map { $0 + (steps[direction] ?? 0) } ?? 0
        if items.indices.contains(next) { show(items[next]) }
    }

    private func openSelected() -> KeyPress.Result {
        guard let selectedID else { return .ignored }
        openedID = openedID == nil ? selectedID : nil
        return .handled
    }

    private var current: SavedScreenshot? { opened ?? items.first { $0.id == (hoveredID ?? selectedID) } }

    private var shortcuts: some View {
        Group {
            Button("Filtrar") { focus = .search }.keyboardShortcut("f")
            if opened != nil { Button("Voltar") { openedID = nil }.keyboardShortcut(.cancelAction) }
            if storage.canUndoDelete, focus != .search { Button("Desfazer") { storage.undoDelete() }.keyboardShortcut("z") }
            if let current, focus != .search {
                Button("Copiar") { SnapShotActions.copy(current, from: storage) }.keyboardShortcut("c")
                Button("Apagar") { remove(current) }.keyboardShortcut(.delete)
            }
        }
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }

    // MARK: - Delete and undo

    private func remove(_ item: SavedScreenshot) {
        let index = items.firstIndex { $0.id == item.id } ?? 0
        withAnimation(spring) { storage.delete(item) }
        let next = items.indices.contains(index) ? items[index] : items.last
        selectedID = next?.id
        if openedID != nil { openedID = next?.id }
    }

    @ViewBuilder private var undoPill: some View {
        if storage.canUndoDelete {
            HStack(spacing: metrics.space(10)) {
                Text("Captura na lixeira").foregroundStyle(Ink.ink)
                MiniBoxBarButton("Desfazer", symbol: "arrow.uturn.backward", keycap: "⌘Z", color: Self.color, isOn: true) {
                    withAnimation(spring) { storage.undoDelete() }
                }
            }
            .font(metrics.font(.body).weight(.medium))
            .padding(.leading, metrics.space(16)).padding([.vertical, .trailing], metrics.space(7))
            .background(Ink.inset, in: Capsule()).overlay(Capsule().strokeBorder(Ink.line))
            .shadow(color: .black.opacity(0.5), radius: 14, y: 5)
            .padding(.bottom, metrics.space(18))
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .task(id: storage.items.count) {
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { withAnimation(spring) { storage.forgetDeleted() } }
            }
        }
    }

    // MARK: - Nothing to show

    private var empty: some View {
        VStack(spacing: metrics.space(14)) {
            Image(systemName: "camera.viewfinder").font(.system(size: metrics.icon(44), weight: .light)).foregroundStyle(Self.color)
            Text("Suas capturas ficam aqui").font(metrics.font(20, weight: .bold)).foregroundStyle(Ink.ink)
            Text(shortcut.isEmpty ? "Marque uma área da tela." : "Aperte \(shortcut) em qualquer app e marque uma área.")
                .font(metrics.font(.headline).weight(.regular)).foregroundStyle(Ink.muted)
            MiniBoxBarButton("Capturar agora", symbol: "camera.viewfinder", color: Self.color, isPrimary: true, action: onCapture)
                .padding(.top, metrics.space(4))
        }
        .multilineTextAlignment(.center).padding(metrics.space(24))
    }

    private var noMatch: some View {
        VStack(spacing: metrics.space(12)) {
            Text("Nada com “\(query)”").font(metrics.font(18, weight: .bold)).foregroundStyle(Ink.ink)
            MiniBoxBarButton("Limpar o filtro", symbol: "xmark") { query = "" }
        }
    }
}

/// Reads the picture away from the main thread, so the grid scrolls without a stop.
private struct SnapShotThumbnail: View {
    let item: SavedScreenshot
    let pixels: Int
    var fills = true
    @State private var image: NSImage?

    @MainActor private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 90
        return cache
    }()

    var body: some View {
        Color.clear
            .overlay(alignment: fills ? .topLeading : .center) {
                if let image {
                    Image(nsImage: image).resizable().interpolation(.high)
                        .aspectRatio(contentMode: fills ? .fill : .fit)
                        .frame(maxWidth: fills ? nil : CGFloat(item.pixelWidth) / 1.5, maxHeight: fills ? nil : CGFloat(item.pixelHeight) / 1.5)
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: item.id) {
                let key = "\(item.id) \(pixels)" as NSString, url = item.url, pixels = pixels
                if let saved = Self.cache.object(forKey: key) { image = saved; return }
                let loaded = await Task.detached(priority: .userInitiated) { SnapShotStorage.thumbnail(at: url, maxPixelSize: pixels) }.value
                guard let loaded, !Task.isCancelled else { return }
                let picture = NSImage(cgImage: loaded, size: .zero)
                Self.cache.setObject(picture, forKey: key)
                withAnimation(.easeOut(duration: 0.15)) { image = picture }
            }
    }
}
