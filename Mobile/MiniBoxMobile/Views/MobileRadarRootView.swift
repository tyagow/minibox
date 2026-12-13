import MiniBoxSharedCore
import SwiftUI

// Adaptive shell (plan §1 Z0/Z1, §6 iPad):
// - iPhone (compact width): Z0 status bar, one card per page, thumb dock in the bottom safe area.
// - iPad (regular width): NavigationSplitView queue + detail, and a 1-tap Teatro that hides the queue
//   and gives ~65% to the canvas and ~35% to the verbatim proof rail with a welded decision footer.
// No auto-advance during review. The current selection is preserved while new data arrives.

struct MobileRadarRootView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(MobileRadarStore.self) private var store
    @State private var brief = MobileAudioBriefPlayer()

    var body: some View {
        Group {
            if sizeClass == .regular {
                MobilePadRadarView(brief: brief)
            } else {
                MobilePhoneRadarView(brief: brief)
            }
        }
        .overlay(alignment: .top) { MobileBanner() }
        .onChange(of: store.selectedID) { _, _ in brief.stop() }
    }
}

// MARK: - Shared presentation state

/// Sheets that both shells can open.
private struct MobileSheets: ViewModifier {
    @Binding var proof: MobileProofFocus?
    @Binding var chatCard: MobileRadarCard?
    @Binding var decisionCard: MobileRadarCard?
    @Binding var showQueue: Bool
    @Binding var showSettings: Bool
    @Environment(MobileRadarStore.self) private var store

    func body(content: Content) -> some View {
        content
            .sheet(item: $proof) { focus in
                if let card = store.board.active.first(where: { $0.id == focus.cardID }) {
                    MobileProofSheet(card: card, spans: focus.spans)
                }
            }
            .sheet(item: $chatCard) { card in MobileQuickChatSheet(card: card) }
            .sheet(item: $decisionCard) { card in MobileDecisionSheetContainer(card: card) }
            .sheet(isPresented: $showQueue) { MobileQueueSheet() }
            .sheet(isPresented: $showSettings) { MobileSettingsSheet() }
    }
}

// MARK: - iPhone

struct MobilePhoneRadarView: View {
    let brief: MobileAudioBriefPlayer
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var scrolledID: UUID?
    @State private var proof: MobileProofFocus?
    @State private var chatCard: MobileRadarCard?
    @State private var decisionCard: MobileRadarCard?
    @State private var showQueue = false
    @State private var showSettings = false

    var body: some View {
        let cards = store.visibleCards
        VStack(spacing: 0) {
            MobileZ0Bar(showQueue: $showQueue, showSettings: $showSettings, onJumpToNew: jumpToNewest)
            if cards.isEmpty {
                MobileEmptyRadar()
            } else if dynamicTypeSize.isAccessibilitySize {
                // One scrolling column at accessibility sizes: no nested vertical pagers.
                ScrollView {
                    LazyVStack(spacing: MobileObsidian.Spacing.lg) {
                        ForEach(cards) { card in stage(card).mobileCardSurface() }
                    }
                    .padding(MobileObsidian.Spacing.sm)
                }
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(cards) { card in
                            ScrollView { stage(card) }
                                .scrollBounceBehavior(.basedOnSize)
                                .containerRelativeFrame(.vertical)
                                .id(card.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $scrolledID)
                .scrollIndicators(.hidden)
            }
        }
        .background(MobileObsidian.canvas.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if let card = store.selectedCard {
                MobileThumbDock(card: card, brief: brief,
                                onProof: { proof = MobileProofFocus(cardID: card.id, spans: firstSpans(card)) },
                                onAsk: { chatCard = card },
                                onDecide: { decisionCard = card })
            }
        }
        .onChange(of: scrolledID) { _, id in
            store.selectedID = id
            store.clearNewCount()
            store.prefetchAround(id)
        }
        .onAppear { scrolledID = store.selectedID ?? cards.first?.id }
        .modifier(MobileSheets(proof: $proof, chatCard: $chatCard, decisionCard: $decisionCard,
                               showQueue: $showQueue, showSettings: $showSettings))
        .onChange(of: store.selectedID) { _, id in
            if id != scrolledID { withAnimation(.snappy) { scrolledID = id } }
        }
    }

    private func stage(_ card: MobileRadarCard) -> some View {
        MobileCardStageView(card: card, layout: .phone,
                            onProof: { proof = $0 },
                            onDecide: { decisionCard = card })
    }

    private func jumpToNewest() {
        scrolledID = store.visibleCards.first?.id
        store.clearNewCount()
    }

    private func firstSpans(_ card: MobileRadarCard) -> [SpanRef] {
        guard let spec = store.scenes[card.id]?.current.spec else { return [] }
        if let contradiction = spec.contradictions.first { return [contradiction.span] }
        for block in spec.blocks {
            switch block.kind {
            case .evidenceClaims(let claims): if let claim = claims.claims.first { return [claim.span] }
            case .deltaStrip(let delta): if let tile = delta.tiles.first { return [tile.baseline.span, tile.now.span] }
            case .exceptionMatrix(let matrix): if let row = matrix.exceptions.first ?? matrix.rows.first { return [row.span] }
            case .magnitudeBars(let bars): if let bar = bars.bars.first { return [bar.span] }
            case .stageSpine(let spine): if let stage = spine.stages.first { return [stage.span] }
            case .quadrant2D(let quad): if let point = quad.points.first { return [point.x.span, point.y.span] }
            case .flowGraph(let flow): if let edge = flow.edges.first { return [edge.span] }
            }
        }
        return []
    }
}

/// Z0: "1 decisão · 6 ativos", freshness, the "N novas" affordance, queue jump and settings.
struct MobileZ0Bar: View {
    @Binding var showQueue: Bool
    @Binding var showSettings: Bool
    let onJumpToNew: () -> Void
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        HStack(spacing: MobileObsidian.Spacing.sm) {
            Button { showQueue = true } label: {
                HStack(spacing: MobileObsidian.Spacing.xs) {
                    Image(systemName: "list.bullet.rectangle")
                    Text(store.statusLine)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .foregroundStyle(store.pendingDecisionCount() > 0 ? MobileObsidian.amber : MobileObsidian.ink)
                .frame(minHeight: MobileObsidian.minTouch)
            }
            .accessibilityHint("Abre a fila para pular direto a um item")
            Spacer(minLength: 0)
            if store.newSinceSelection > 0 {
                Button(action: onJumpToNew) {
                    MobilePill("\(store.newSinceSelection) novas", systemImage: "arrow.up", role: .positive)
                        .frame(minHeight: MobileObsidian.minTouch)
                }
                .buttonStyle(.plain)
            }
            MobileFreshnessPill()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape")
                    .frame(width: MobileObsidian.minTouch, height: MobileObsidian.minTouch)
            }
            .foregroundStyle(MobileObsidian.ink)
            .accessibilityLabel("Ajustes")
        }
        .padding(.horizontal, MobileObsidian.Spacing.md)
        .background(MobileObsidian.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(MobileObsidian.divider).frame(height: 1) }
    }
}

struct MobileFreshnessPill: View {
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let age = store.lastAppliedAt.map { MobileStatusLine.age(from: $0, now: context.date) } ?? "sem leitura"
            switch store.connection {
            case .live:
                MobilePill("Ao vivo · \(age)", systemImage: "dot.radiowaves.left.and.right", role: .positive)
            case .reconnecting:
                MobilePill("Reconectando", systemImage: "arrow.triangle.2.circlepath", role: .warning)
            case .offline:
                MobilePill("Offline · \(age)", systemImage: "wifi.slash", role: .warning)
            case .unauthorized, .unpaired:
                MobilePill("Sem acesso", systemImage: "lock", role: .destructive)
            }
        }
        .accessibilityLabel("Conexão")
    }
}

/// Thumb controls in the bottom safe area: Prova, Ouvir, Perguntar, Arquivar and the decision CTA.
struct MobileThumbDock: View {
    let card: MobileRadarCard
    let brief: MobileAudioBriefPlayer
    let onProof: () -> Void
    let onAsk: () -> Void
    let onDecide: () -> Void
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        VStack(spacing: MobileObsidian.Spacing.xs) {
            if card.isAnswerable(at: .now) {
                Button(action: onDecide) {
                    Label(card.decisionSheet.map { "Decidir \($0.items.count) itens" } ?? "Revisar e decidir",
                          systemImage: "hand.raised.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MobileActionButtonStyle(.primaryMint, fillWidth: true))
            }
            HStack(spacing: MobileObsidian.Spacing.xs) {
                dockButton("Prova", "doc.text.magnifyingglass", action: onProof)
                dockButton(brief.speakingCardID == card.id ? "Parar" : "Ouvir",
                           brief.speakingCardID == card.id ? "stop.fill" : "speaker.wave.2") {
                    brief.toggle(card: card, spec: store.scenes[card.id]?.current.spec)
                }
                dockButton("Perguntar", "bubble.left.and.text.bubble.right", action: onAsk)
                if card.canArchive && !card.isPendingDecision {
                    dockButton(store.pendingArchive.contains(card.id) ? "Arquivando" : "Arquivar", "archivebox") {
                        Task { await store.setArchived(true, card: card) }
                    }
                    .disabled(!store.writesEnabled || store.pendingArchive.contains(card.id))
                }
            }
        }
        .padding(.horizontal, MobileObsidian.Spacing.md)
        .padding(.top, MobileObsidian.Spacing.sm)
        .padding(.bottom, MobileObsidian.Spacing.xs)
        .background(MobileObsidian.canvas.opacity(0.96))
        .overlay(alignment: .top) { Rectangle().fill(MobileObsidian.divider).frame(height: 1) }
    }

    private func dockButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.body.weight(.semibold))
                Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .foregroundStyle(MobileObsidian.ink)
        .background(MobileObsidian.inset, in: RoundedRectangle(cornerRadius: MobileObsidian.Radius.sm, style: .continuous))
    }
}

struct MobileEmptyRadar: View {
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        ContentUnavailableView {
            Label("Nada precisa de você agora", systemImage: "checkmark.circle")
        } description: {
            Text(store.connection == .live ? "O Radar avisa quando algo mudar."
                                           : "Sem conexão com o Mac. Mostrando a última leitura salva.")
        } actions: {
            Button("Atualizar") { store.requestRefresh() }
                .buttonStyle(MobileActionButtonStyle(.secondary))
        }
        .foregroundStyle(MobileObsidian.ink)
        .frame(maxHeight: .infinity)
    }
}

/// Decision input for the phone CTA: the Decision Sheet or the Hub's authorized actions.
struct MobileDecisionSheetContainer: View {
    let card: MobileRadarCard
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: MobileObsidian.Spacing.md) {
                    Text(card.title).font(.headline).foregroundStyle(MobileObsidian.ink)
                    Text(card.source).font(.subheadline).foregroundStyle(MobileObsidian.muted)
                    if let sheet = card.decisionSheet {
                        MobileDecisionSheetSection(card: card, sheet: sheet)
                    } else {
                        MobileDecisionPanel(card: card)
                    }
                }
                .padding(MobileObsidian.Spacing.lg)
            }
            .background(MobileObsidian.canvas)
            .navigationTitle("Decidir")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
        }
        .presentationDetents([.large])
        .presentationBackground(MobileObsidian.canvas)
        .task { await store.loadEvidence(for: card) }
    }
}

// MARK: - iPad

struct MobilePadRadarView: View {
    let brief: MobileAudioBriefPlayer
    @Environment(MobileRadarStore.self) private var store

    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var proof: MobileProofFocus?
    @State private var chatCard: MobileRadarCard?
    @State private var decisionCard: MobileRadarCard?
    @State private var showQueue = false
    @State private var showSettings = false
    @State private var railFocus: [SpanRef] = []

    var body: some View {
        @Bindable var store = store
        NavigationSplitView(columnVisibility: $columns) {
            MobileQueueList(selection: $store.selectedID)
                .navigationTitle(store.statusLine)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showSettings = true } label: { Image(systemName: "gearshape") }
                            .accessibilityLabel("Ajustes")
                    }
                }
        } detail: {
            if let card = store.selectedCard {
                GeometryReader { proxy in
                    // Split View / Stage Manager: collapse the theater back to sheets when narrow.
                    if store.theaterMode && proxy.size.width >= 700 {
                        MobileTheaterView(card: card, size: proxy.size, railFocus: $railFocus, brief: brief)
                    } else {
                        ScrollView {
                            MobileCardStageView(card: card, layout: .pad,
                                                onProof: { proof = $0 },
                                                onDecide: { decisionCard = card })
                                .frame(maxWidth: .infinity)
                        }
                        .safeAreaInset(edge: .bottom) {
                            MobileThumbDock(card: card, brief: brief,
                                            onProof: { proof = MobileProofFocus(cardID: card.id, spans: []) },
                                            onAsk: { chatCard = card },
                                            onDecide: { decisionCard = card })
                                .frame(maxWidth: 700)
                        }
                    }
                }
                .background(MobileObsidian.canvas)
                .toolbar {
                    ToolbarItem(placement: .principal) { MobileFreshnessPill() }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            store.theaterMode.toggle()
                            columns = store.theaterMode ? .detailOnly : .all
                        } label: {
                            Label(store.theaterMode ? "Sair do Teatro" : "Teatro",
                                  systemImage: store.theaterMode ? "sidebar.left" : "rectangle.split.2x1")
                        }
                        .keyboardShortcut("t", modifiers: [.command, .shift])
                    }
                }
            } else {
                MobileEmptyRadar()
            }
        }
        .navigationSplitViewStyle(.balanced)
        .tint(MobileObsidian.emerald)
        .onChange(of: store.selectedID) { _, _ in railFocus = [] }
        .modifier(MobileSheets(proof: $proof, chatCard: $chatCard, decisionCard: $decisionCard,
                               showQueue: $showQueue, showSettings: $showSettings))
    }
}

/// Teatro Adaptativo: 65% canvas / decision sheet / mock compare, 35% verbatim proof rail,
/// and a decision footer welded to the bottom.
struct MobileTheaterView: View {
    let card: MobileRadarCard
    let size: CGSize
    @Binding var railFocus: [SpanRef]
    let brief: MobileAudioBriefPlayer
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                MobileCardStageView(card: card, layout: .pad,
                                    onProof: { railFocus = $0.spans },
                                    onDecide: {})
            }
            .frame(width: size.width * 0.65)
            Rectangle().fill(MobileObsidian.divider).frame(width: 1)
            MobileProofRail(card: card, focus: railFocus)
                .frame(width: size.width * 0.35 - 1)
        }
        .safeAreaInset(edge: .bottom) {
            if card.isAnswerable(at: .now), card.decisionSheet == nil {
                MobileDecisionPanel(card: card)
                    .padding(MobileObsidian.Spacing.md)
                    .background(MobileObsidian.card)
                    .overlay(alignment: .top) { Rectangle().fill(MobileObsidian.hairline).frame(height: 1) }
            }
        }
    }
}

/// The 35% rail: the literal lines of the focused span(s), then the selectable dossier.
struct MobileProofRail: View {
    let card: MobileRadarCard
    let focus: [SpanRef]
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: MobileObsidian.Spacing.sm) {
                    Text("Prova")
                        .font(.headline)
                        .foregroundStyle(MobileObsidian.ink)
                    if let evidence = store.evidence[card.id] {
                        let document = IndexedSourceDocument(text: evidence.body)
                        ForEach(Array(focus.enumerated()), id: \.offset) { _, span in
                            VStack(alignment: .leading, spacing: MobileObsidian.Spacing.xxs) {
                                Text(document.slice(for: span).map { "“\($0)”" } ?? "Trecho ausente nesta revisão.")
                                    .foregroundStyle(MobileObsidian.ink)
                                    .textSelection(.enabled)
                                HStack {
                                    MobilePill(EpistemicTag.observed.label, role: EpistemicTag.observed.role)
                                    Text(span.lineLabel).font(.caption).foregroundStyle(MobileObsidian.muted)
                                }
                            }
                            .padding(MobileObsidian.Spacing.sm)
                            .mobileCardSurface()
                        }
                        Text("\(evidence.sourceLabel) · rev \(evidence.revision)")
                            .font(.caption)
                            .foregroundStyle(MobileObsidian.muted)
                        let focusedLines = Set(focus.flatMap { Array($0.startLine...max($0.startLine, $0.endLine)) })
                        ForEach(Array((document.messages.first?.lines ?? []).enumerated()), id: \.offset) { offset, line in
                            HStack(alignment: .firstTextBaseline, spacing: MobileObsidian.Spacing.xs) {
                                Text("\(offset + 1)").font(.caption2.monospacedDigit()).foregroundStyle(MobileObsidian.muted)
                                    .frame(minWidth: 26, alignment: .trailing)
                                Text(line.isEmpty ? " " : line)
                                    .font(.footnote.monospaced())
                                    .foregroundStyle(MobileObsidian.ink)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .background(focusedLines.contains(offset + 1) ? MobileObsidian.ActionRole.warning.surface : .clear)
                            .id(offset + 1)
                        }
                    } else {
                        Text(store.evidenceErrors[card.id] ?? "Lendo a prova…")
                            .foregroundStyle(MobileObsidian.muted)
                    }
                }
                .padding(MobileObsidian.Spacing.md)
            }
            .onChange(of: focus) { _, spans in
                if let line = spans.first?.startLine { withAnimation { proxy.scrollTo(line, anchor: .center) } }
            }
        }
        .background(MobileObsidian.canvas)
    }
}

// MARK: - Queue

struct MobileQueueList: View {
    @Binding var selection: UUID?
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        let cards = store.visibleCards
        List(selection: $selection) {
            let pending = cards.filter { $0.isPendingDecision }
            if !pending.isEmpty {
                Section("Decisões") {
                    ForEach(pending) { row($0).tag(Optional($0.id)) }
                }
            }
            Section("Atualizações") {
                ForEach(cards.filter { !$0.isPendingDecision }) { row($0).tag(Optional($0.id)) }
            }
            if !store.board.archived.isEmpty {
                Section("Arquivados") {
                    ForEach(store.board.archived.prefix(30)) { card in
                        HStack {
                            row(card)
                            Button("Restaurar") { Task { await store.setArchived(false, card: card) } }
                                .buttonStyle(MobileActionButtonStyle(.secondary))
                                .disabled(!store.writesEnabled)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(MobileObsidian.canvas)
        .refreshable { store.requestRefresh() }
    }

    private func row(_ card: MobileRadarCard) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: MobileObsidian.Spacing.xs) {
                if card.isPendingDecision {
                    Image(systemName: "hand.raised.fill").foregroundStyle(MobileObsidian.amber).accessibilityLabel("Decisão")
                }
                Text(card.source).font(.caption.weight(.semibold)).foregroundStyle(MobileObsidian.muted)
                Spacer()
                Text(MobileStatusLine.age(from: card.updatedAt, now: .now)).font(.caption).foregroundStyle(MobileObsidian.muted)
            }
            Text(card.title).font(.subheadline).foregroundStyle(MobileObsidian.ink).lineLimit(2)
        }
        .frame(minHeight: MobileObsidian.minTouch)
        .listRowBackground(MobileObsidian.card)
    }
}

struct MobileQueueSheet: View {
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            MobileQueueList(selection: $store.selectedID)
                .navigationTitle(store.statusLine)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } } }
                .onChange(of: store.selectedID) { _, _ in dismiss() }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(MobileObsidian.canvas)
    }
}

// MARK: - Settings

struct MobileSettingsSheet: View {
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var confirmUnpair = false
    @State private var m5Origin = ""
    @State private var m5Model = ""
    @State private var m5Token = ""
    @State private var m5Status: String?
    @State private var liveActivityOn = false
    @State private var hideCounts = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Mac pareado") {
                    if let pairing = store.pairing {
                        LabeledContent("Hub", value: pairing.hubName)
                        LabeledContent("Endereço", value: pairing.origin.host ?? "")
                        LabeledContent("Permissões", value: pairing.grantedScopes.joined(separator: ", "))
                        if let expires = pairing.expiresAt {
                            LabeledContent("Expira", value: expires.formatted(date: .abbreviated, time: .omitted))
                        }
                    }
                    LabeledContent("Assinatura", value: store.biometry.label)
                    if !store.biometry.canSign {
                        Text(MobileBiometryStatus.readOnlyMessage).font(.footnote).foregroundStyle(MobileObsidian.amber)
                    }
                }
                Section {
                    Toggle("Radar na Ilha Dinâmica", isOn: $liveActivityOn)
                        .onChange(of: liveActivityOn) { _, on in
                            Task {
                                if on {
                                    await store.liveActivity.start(pending: store.pendingDecisionCount(),
                                                                   activeAgents: store.board.activeAgents,
                                                                   nextExpiry: store.board.active.compactMap(\.expiresAt).min())
                                } else {
                                    await store.liveActivity.stopByUser()
                                }
                            }
                        }
                    Toggle("Ocultar números na Tela Bloqueada", isOn: $hideCounts)
                        .onChange(of: hideCounts) { _, hide in store.liveActivity.hideCounts = hide }
                    if let reason = store.liveActivity.unavailableReason {
                        Text(reason).font(.footnote).foregroundStyle(MobileObsidian.amber)
                    }
                } header: {
                    Text("Atividade ao Vivo")
                } footer: {
                    Text("Mostra só contagens e horário. Nunca títulos, nomes ou links.")
                }
                Section {
                    if let m5 = store.inference {
                        LabeledContent("M5 Max", value: m5.origin.host ?? "")
                        LabeledContent("Modelo", value: m5.modelID)
                    }
                    TextField("https://m5.tailnet.ts.net", text: $m5Origin)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Modelo (ex.: qwen3.8-flash)", text: $m5Model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Token só de inferência", text: $m5Token)
                    Button("Parear M5 Max") {
                        Task {
                            do {
                                try await store.pairInference(originText: m5Origin, modelID: m5Model, token: m5Token)
                                m5Status = "Pareado e respondendo."
                                m5Token = ""
                            } catch let error as MobileHubError {
                                m5Status = error.message
                            } catch {
                                m5Status = "Endereço inválido. Use https://…ts.net."
                            }
                        }
                    }
                    .disabled(m5Origin.isEmpty || m5Model.isEmpty || m5Token.isEmpty)
                    if let m5Status { Text(m5Status).font(.footnote).foregroundStyle(MobileObsidian.muted) }
                } header: {
                    Text("Sua IA (M5 Max)")
                } footer: {
                    Text("Conexão direta pela Tailscale. Sem ferramentas, sem nuvem, sem aprovar nada.")
                }
                Section {
                    Button("Desparear este iPhone", role: .destructive) { confirmUnpair = true }
                        .foregroundStyle(MobileObsidian.coral)
                } footer: {
                    Text("Apaga token, chave de assinatura, cache de provas e rascunhos deste aparelho.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(MobileObsidian.canvas)
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } } }
            .confirmationDialog("Desparear este iPhone?", isPresented: $confirmUnpair, titleVisibility: .visible) {
                Button("Desparear", role: .destructive) {
                    Task {
                        await store.unpair()
                        dismiss()
                    }
                }
            } message: {
                Text("Para voltar, gere um novo QR no Mac.")
            }
        }
        .onAppear {
            liveActivityOn = store.liveActivity.isRunning
            hideCounts = store.liveActivity.hideCounts
        }
    }
}

// MARK: - Banner

struct MobileBanner: View {
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        if let banner = store.banner {
            HStack(alignment: .firstTextBaseline, spacing: MobileObsidian.Spacing.sm) {
                Image(systemName: "info.circle.fill").foregroundStyle(MobileObsidian.amber)
                Text(banner).font(.subheadline).foregroundStyle(MobileObsidian.ink)
                Spacer(minLength: 0)
                Button { store.dismissBanner() } label: {
                    Image(systemName: "xmark").frame(width: MobileObsidian.minTouch, height: MobileObsidian.minTouch)
                }
                .foregroundStyle(MobileObsidian.muted)
                .accessibilityLabel("Fechar aviso")
            }
            .padding(.horizontal, MobileObsidian.Spacing.md)
            .background(MobileObsidian.ActionRole.warning.surface,
                        in: RoundedRectangle(cornerRadius: MobileObsidian.Radius.md, style: .continuous))
            .padding(.horizontal, MobileObsidian.Spacing.md)
            .padding(.top, MobileObsidian.Spacing.xs)
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityAddTraits(.isStaticText)
        }
    }
}
