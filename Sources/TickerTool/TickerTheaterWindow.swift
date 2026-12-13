import AppKit
import MiniBoxCore
import SwiftUI

/// Adaptive Fullscreen / Theater Stage window for Radar items.
/// Expands from a compact card into a genuine widescreen multi-layer stage:
/// - Visual Mock cards → Figma × Linear Prototype Review Studio (`isStageMode: true`) + welded decision footer
/// - Localhost Prototype cards (e.g. `http://127.0.0.1:8794/`) → Hardened Loopback Stage + decision rail
/// - Rich Data / Ops / Prose cards → `MiniBoxVisualCanvasView(isTheaterMode: true)` 65/35 stage + proof rail + welded decision footer
@MainActor
final class TickerTheaterWindowController: NSObject, NSWindowDelegate {
    static let shared = TickerTheaterWindowController()

    private var window: NSWindow?
    private var currentItemID: UUID?
    private var frameBeforeEdgeToEdge: NSRect?

    func open(item: TickerItem, controller: TickerHUDController) {
        guard NSApp != nil else { return }
        currentItemID = item.id
        frameBeforeEdgeToEdge = nil

        let root = TickerTheaterStageView(
            itemID: item.id,
            controller: controller,
            onToggleNativeFullScreen: { [weak self] in
                self?.toggleEdgeToEdgeFill()
            },
            onClose: { [weak self] in
                self?.close()
            }
        )
        .id(item.id)
        .environment(\.miniboxScale, controller.config.displayScale.metrics)
        .environment(\.colorScheme, .dark)

        let pointer = NSEvent.mouseLocation
        let screen = controller.anchorScreen
            ?? NSScreen.screens.first { $0.frame.contains(pointer) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(
            width: min(visible.width - 28, max(980, (visible.width * 0.94).rounded())),
            height: min(visible.height - 24, max(660, (visible.height * 0.92).rounded()))
        )
        let origin = NSPoint(
            x: (visible.midX - size.width / 2).rounded(),
            y: (visible.midY - size.height / 2).rounded()
        )

        if let existing = window {
            existing.title = "Teatro · \(item.source)"
            if existing.styleMask.contains(.fullScreen) {
                existing.toggleFullScreen(nil)
            }
            existing.setFrame(NSRect(origin: origin, size: size), display: false)
            if let host = existing.contentView as? NSHostingView<AnyView> {
                host.rootView = AnyView(root)
            } else {
                let host = NSHostingView(rootView: AnyView(root))
                host.sizingOptions = []
                existing.contentView = host
            }
            // Never create a separate macOS Fullscreen Space that yanks the user to another desktop.
            existing.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            if existing.isMiniaturized { existing.deminiaturize(nil) }
            existing.orderFrontRegardless()
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Teatro · \(item.source)"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = NSColor(MiniBoxTheme.Obsidian.canvas)
        win.minSize = NSSize(width: 900, height: 600)
        // Stay on the current Space (even over other fullscreen apps) and never yank the user between Spaces.
        win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        win.delegate = self
        let host = NSHostingView(rootView: AnyView(root))
        host.sizingOptions = []
        win.contentView = host
        MiniBoxWindowDragInstaller.install(on: win)
        window = win
        win.orderFrontRegardless()
        win.makeKeyAndOrderFront(nil)
    }

    /// Instant edge-to-edge fill on the current monitor & Space (no macOS Fullscreen Space switch!).
    private func toggleEdgeToEdgeFill() {
        guard let win = window else { return }
        if win.styleMask.contains(.fullScreen) {
            win.toggleFullScreen(nil)
            frameBeforeEdgeToEdge = nil
            return
        }
        let screen = win.screen
            ?? NSScreen.screens.first { $0.frame.contains(NSPoint(x: win.frame.midX, y: win.frame.midY)) }
            ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        if let restored = frameBeforeEdgeToEdge {
            frameBeforeEdgeToEdge = nil
            win.setFrame(restored, display: true, animate: true)
        } else {
            frameBeforeEdgeToEdge = win.frame
            win.setFrame(visible, display: true, animate: true)
        }
    }

    func close() {
        guard let win = window else { return }
        frameBeforeEdgeToEdge = nil
        if win.styleMask.contains(.fullScreen) {
            win.toggleFullScreen(nil)
        }
        teardownWindow(win)
    }

    func windowWillClose(_ notification: Notification) {
        if let win = window {
            win.contentView = nil
        }
        frameBeforeEdgeToEdge = nil
        currentItemID = nil
    }

    private func teardownWindow(_ win: NSWindow) {
        win.orderOut(nil)
        win.contentView = nil
        frameBeforeEdgeToEdge = nil
        currentItemID = nil
    }
}

private struct TickerTheaterStageView: View {
    @Environment(\.miniboxScale) private var metrics
    let itemID: UUID
    @Bindable var controller: TickerHUDController
    let onToggleNativeFullScreen: () -> Void
    let onClose: () -> Void

    @State private var sceneHistory: VisualSceneReframeHistory?
    @State private var compiledKey: String = ""
    @State private var showChatRail: Bool = false

    private static let talkEnd = "theater-talk-end"

    private func isChatRailVisible(for item: TickerItem) -> Bool {
        showChatRail
            || !controller.conversation(item).isEmpty
            || controller.engine.thinking.contains(item.id)
    }

    private var palette: TickerHUDPalette { .init(accent: controller.config.accentSwatch.color) }
    private var item: TickerItem? {
        controller.store.items.first { $0.id == itemID }
            ?? controller.store.archivedItems.first { $0.id == itemID }
    }

    var body: some View {
        Group {
            if let item {
                stage(for: item)
            } else {
                VStack(spacing: metrics.space(12)) {
                    Text("Este card foi arquivado ou removido.")
                        .font(metrics.font(.headline))
                        .foregroundStyle(palette.secondaryText)
                    Button("Fechar Teatro", action: onClose)
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MiniBoxTheme.Obsidian.canvas)
            }
        }
        .background(MiniBoxTheme.Obsidian.canvas)
        .onExitCommand(perform: onClose)
    }

    private func stage(for item: TickerItem) -> some View {
        let draft = controller.store.decisions.draft(for: item)
        let localLinks = item.isTrustedForLocalPrototype
            ? MiniBoxLocalPrototypeDetector.extractLinks(
                urlString: item.urlString,
                details: item.details,
                fullContent: item.fullContent
            )
            : []
        let parsedMock = item.visual?.visualMock
        let sandboxMock = parsedMock.flatMap(TickerReadingView.sandboxMock(from:))

        return VStack(spacing: 0) {
            theaterTopBar(for: item)
            Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1)

            Group {
                if let parsedSheet = item.interaction?.decisionSheet {
                    decisionSheetTheaterBody(item: item, parsedSheet: parsedSheet, draft: draft)
                } else if let mock = sandboxMock {
                    visualMockTheaterBody(item: item, mock: mock, draft: draft)
                } else if !localLinks.isEmpty {
                    localPrototypeTheaterBody(item: item, links: localLinks)
                } else {
                    livingCanvasTheaterBody(item: item, draft: draft)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1)
            TickerDock(
                controller: controller,
                palette: palette,
                item: item,
                draft: draft,
                progressiveHoverComposer: false
            )
            .padding(.horizontal, metrics.space(22))
            .padding(.vertical, metrics.space(12))
            .background(palette.card)
        }
        .onAppear {
            controller.talkTarget = .localAI
        }
        .task(id: TickerReader.key(item)) {
            compileSceneIfNeeded(for: item)
        }
    }

    private func theaterTopBar(for item: TickerItem) -> some View {
        HStack(spacing: metrics.space(10)) {
            // Clear space for native macOS traffic lights in fullSizeContentView titlebar.
            Color.clear.frame(width: 66, height: 1)
            Circle()
                .fill(item.hasPendingInteraction ? TickerTheme.radar : MiniBoxTheme.signalGreen)
                .frame(width: 8, height: 8)
            Text("Teatro · \(item.source)")
                .font(metrics.font(13, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
            Text("· " + TickerRelativeAge.format(item.updatedAt))
                .font(metrics.font(12, weight: .medium))
                .foregroundStyle(palette.tertiaryText)
            Spacer(minLength: 0)
            if item.visual?.visualMock != nil {
                let turns = controller.conversation(item).count
                let chatOpen = isChatRailVisible(for: item)
                Button {
                    showChatRail.toggle()
                } label: {
                    HStack(spacing: metrics.space(5)) {
                        Image(systemName: "sparkles")
                            .font(.system(size: metrics.icon(11), weight: .semibold))
                        Text(turns > 0 ? "Chat · \(turns)" : "Chat com IA")
                            .font(metrics.font(12, weight: .semibold))
                    }
                    .foregroundStyle(chatOpen ? MiniBoxTheme.signalGreen : palette.secondaryText)
                    .padding(.horizontal, metrics.space(10))
                    .padding(.vertical, metrics.space(5))
                    .background(chatOpen ? MiniBoxTheme.signalGreen.opacity(0.15) : Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Mostrar ou recolher a conversa com sua IA ao lado do protótipo")
            }
            Button(action: onToggleNativeFullScreen) {
                Label("Tela cheia", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(metrics.font(12, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, metrics.space(10))
                    .padding(.vertical, metrics.space(5))
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("f", modifiers: [.command, .shift])

            if controller.store.items.contains(where: { $0.id == item.id }) {
                Button {
                    controller.archiveItem(item)
                    onClose()
                } label: {
                    Label("Arquivar", systemImage: "archivebox")
                        .font(metrics.font(12, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, metrics.space(10))
                        .padding(.vertical, metrics.space(5))
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Arquivar esta página e fechar Teatro")
            }

            Button(action: onClose) {
                Label("Sair (Esc)", systemImage: "xmark")
                    .font(metrics.font(12, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, metrics.space(10))
                    .padding(.vertical, metrics.space(5))
                    .background(Color.white.opacity(0.11), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, metrics.space(16))
        .frame(height: metrics.controlHeight(44))
        .background(palette.card)
        .miniBoxWindowDragHandle(zoomOnDoubleClick: true)
    }

    private func decisionSheetTheaterBody(
        item: TickerItem,
        parsedSheet: TickerParsedDecisionSheet,
        draft: TickerDecisionSession.Draft
    ) -> some View {
        let sheet = TickerReadingView.decisionSheet(from: parsedSheet)
        let canAnswer = item.isAnswerablePendingInteraction
        return GeometryReader { proxy in
            let wide = proxy.size.width >= 960
            if wide {
                HStack(spacing: 0) {
                    ScrollView {
                        MiniBoxDecisionSheetView(
                            sheet: sheet,
                            answers: TickerReadingView.decisionAnswersBinding(for: draft),
                            isTheaterMode: true,
                            accent: controller.config.accentSwatch.color
                        )
                        .disabled(!canAnswer)
                        .opacity(canAnswer ? 1.0 : 0.85)
                        .padding(metrics.space(22))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(width: 1)

                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: metrics.space(16)) {
                                TickerReadingView(
                                    item: item,
                                    controller: controller,
                                    palette: palette,
                                    suppressDecisionSheet: true,
                                    calmAntiSlop: false
                                )
                                TickerConversationView(controller: controller, palette: palette, item: item)
                                    .id(Self.talkEnd)
                            }
                            .padding(metrics.space(20))
                        }
                        .task(id: controller.talkSize(item)) {
                            guard controller.talkSize(item) > 0 else { return }
                            try? await Task.sleep(for: .milliseconds(70))
                            guard !Task.isCancelled else { return }
                            proxy.scrollTo(Self.talkEnd, anchor: .bottom)
                        }
                    }
                    .frame(width: max(340, (proxy.size.width * 0.35).rounded()))
                    .background(palette.card.opacity(0.65))
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: metrics.space(18)) {
                            MiniBoxDecisionSheetView(
                                sheet: sheet,
                                answers: TickerReadingView.decisionAnswersBinding(for: draft),
                                isTheaterMode: true,
                                accent: controller.config.accentSwatch.color
                            )
                            .disabled(!canAnswer)
                            .opacity(canAnswer ? 1.0 : 0.85)
                            TickerReadingView(
                                item: item,
                                controller: controller,
                                palette: palette,
                                suppressDecisionSheet: true,
                                calmAntiSlop: false
                            )
                            TickerConversationView(controller: controller, palette: palette, item: item)
                                .id(Self.talkEnd)
                        }
                        .padding(metrics.space(20))
                    }
                    .task(id: controller.talkSize(item)) {
                        guard controller.talkSize(item) > 0 else { return }
                        try? await Task.sleep(for: .milliseconds(70))
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(Self.talkEnd, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func visualMockTheaterBody(
        item: TickerItem,
        mock: MiniBoxVisualMock,
        draft: TickerDecisionSession.Draft
    ) -> some View {
        let selectedBinding = Binding<String>(
            get: { draft.selectedVisualVariantID ?? mock.variants.first?.id ?? "" },
            set: { draft.selectedVisualVariantID = $0 }
        )
        let pinsBinding = TickerReadingView.pinsBinding(for: draft, mock: mock)
        let chatVisible = isChatRailVisible(for: item)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: metrics.space(10)) {
                if let details = item.details, !details.isEmpty {
                    Text(details)
                        .font(metrics.font(13, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, metrics.space(22))
                        .padding(.top, metrics.space(12))
                }
                MiniBoxVisualMockReviewView(
                    mock: mock,
                    selectedVariantID: selectedBinding,
                    pins: pinsBinding,
                    isStageMode: true,
                    onToggleTheater: nil
                )
                .padding(.horizontal, metrics.space(18))
                .padding(.bottom, metrics.space(14))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if chatVisible {
                Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(width: 1)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: metrics.space(8)) {
                        Image(systemName: "sparkles")
                            .font(.system(size: metrics.icon(12), weight: .semibold))
                            .foregroundStyle(MiniBoxTheme.signalGreen)
                        Text("Conversa sobre este card")
                            .font(metrics.font(12.5, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                        Spacer(minLength: 0)
                        if controller.conversation(item).isEmpty && !controller.engine.thinking.contains(item.id) {
                            Button {
                                showChatRail = false
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: metrics.icon(11), weight: .semibold))
                                    .foregroundStyle(palette.tertiaryText)
                                    .frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24))
                            }
                            .buttonStyle(.plain)
                            .help("Recolher painel de conversa")
                        }
                    }
                    .padding(.horizontal, metrics.space(16))
                    .frame(height: metrics.controlHeight(38))
                    .background(palette.card)

                    Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1)

                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: metrics.space(14)) {
                                if controller.conversation(item).isEmpty && !controller.engine.thinking.contains(item.id) {
                                    Text("Escreva abaixo para trocar ideia com sua IA enquanto olha o protótipo ao lado.")
                                        .font(metrics.font(.callout))
                                        .foregroundStyle(palette.tertiaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                TickerConversationView(controller: controller, palette: palette, item: item)
                                    .id(Self.talkEnd)
                            }
                            .padding(metrics.space(16))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .task(id: controller.talkSize(item)) {
                            guard controller.talkSize(item) > 0 else { return }
                            try? await Task.sleep(for: .milliseconds(70))
                            guard !Task.isCancelled else { return }
                            proxy.scrollTo(Self.talkEnd, anchor: .bottom)
                        }
                    }
                }
                .frame(width: 360)
                .background(palette.card.opacity(0.70))
            }
        }
    }

    private func localPrototypeTheaterBody(
        item: TickerItem,
        links: [MiniBoxLocalPrototypeLink]
    ) -> some View {
        HStack(spacing: 0) {
            MiniBoxLocalPrototypeStageView(
                links: links,
                onOpenExternal: { NSWorkspace.shared.open($0) },
                onToggleTheater: nil
            )
            .padding(metrics.space(16))
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(width: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: metrics.space(14)) {
                        TickerReadingView(
                            item: item,
                            controller: controller,
                            palette: palette,
                            suppressDetachedLens: .localPrototype,
                            calmAntiSlop: true
                        )
                        TickerConversationView(controller: controller, palette: palette, item: item)
                            .id(Self.talkEnd)
                    }
                    .padding(metrics.space(18))
                }
                .task(id: controller.talkSize(item)) {
                    guard controller.talkSize(item) > 0 else { return }
                    try? await Task.sleep(for: .milliseconds(70))
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(Self.talkEnd, anchor: .bottom)
                }
            }
            .frame(width: 390)
            .background(palette.card.opacity(0.65))
        }
    }

    private func livingCanvasTheaterBody(
        item: TickerItem,
        draft: TickerDecisionSession.Draft
    ) -> some View {
        let current = sceneHistory?.current ?? VisualSceneCompiler.compileTier0(
            title: controller.engine.cleanLayer1Title(for: item, followsThread: false),
            body: combinedBody(for: item)
        )
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: metrics.space(18)) {
                    MiniBoxVisualCanvasView(
                        spec: current.spec,
                        document: current.document,
                        activeLens: current.activeLens,
                        canUndoReframe: sceneHistory?.canUndo == true,
                        isTheaterMode: true,
                        accent: controller.config.accentSwatch.color,
                        onSelectLens: { lens in
                            var history = sceneHistory ?? VisualSceneReframeHistory(current: current)
                            history.selectLens(lens)
                            sceneHistory = history
                        },
                        onUndoReframe: {
                            var history = sceneHistory ?? VisualSceneReframeHistory(current: current)
                            _ = history.undo()
                            sceneHistory = history
                        },
                        onToggleTheater: nil,
                        onAskFollowUp: { excerpt in
                            let prefix = draft.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                            let quote = "Sobre este trecho: \"\(excerpt)\" — "
                            draft.inputText = prefix.isEmpty ? quote : (prefix + "\n" + quote)
                        }
                    )
                    if item.visual != nil || item.interaction?.blocks.contains(where: { !$0.isInput }) == true {
                        TickerDynamicCardView(
                            item: item,
                            style: palette.visualStyle,
                            store: controller.store,
                            section: .evidenceOnly
                        )
                        .padding(.horizontal, metrics.space(6))
                    }
                    if item.interaction?.blocks.contains(where: \.isInput) == true {
                        TickerDynamicCardView(
                            item: item,
                            style: palette.visualStyle,
                            store: controller.store,
                            section: .inputsOnly
                        )
                        .padding(.horizontal, metrics.space(6))
                    }
                    TickerConversationView(controller: controller, palette: palette, item: item)
                        .padding(.horizontal, metrics.space(6))
                        .id(Self.talkEnd)
                }
                .padding(metrics.space(18))
            }
            .task(id: controller.talkSize(item)) {
                guard controller.talkSize(item) > 0 else { return }
                try? await Task.sleep(for: .milliseconds(70))
                guard !Task.isCancelled else { return }
                proxy.scrollTo(Self.talkEnd, anchor: .bottom)
            }
        }
    }

    private func combinedBody(for item: TickerItem) -> String {
        [item.details, item.fullContent]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    private func compileSceneIfNeeded(for item: TickerItem) {
        let key = TickerReader.key(item)
        guard compiledKey != key else { return }
        compiledKey = key
        let title = controller.engine.cleanLayer1Title(for: item, followsThread: false)
        let body = combinedBody(for: item)
        let initial = VisualSceneCompiler.compileTier0(title: title, body: body)
        sceneHistory = VisualSceneReframeHistory(current: initial)
    }
}
