import MiniBoxSharedCore
import SwiftUI

// Adaptive shell (plan §1 Z0/Z1, §6 iPad):
// - iPhone (compact width): Radar list, focus and card review.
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
        .safeAreaInset(edge: .top) { MobileBanner() }
        .onChange(of: store.selectedID) { _, _ in brief.stop() }
    }
}

// MARK: - Shared presentation state

/// Sheets that both shells can open.
struct MobileSheets: ViewModifier {
    @Binding var proof: MobileProofFocus?
    @Binding var chatCard: MobileRadarCard?
    @Binding var decisionCard: MobileRadarCard?
    @Binding var showQueue: Bool
    @Binding var showSettings: Bool
    @Binding var comment: MobileCommentTarget?
    var choice: MobileRadarAction? = nil
    @Environment(MobileRadarStore.self) private var store

    func body(content: Content) -> some View {
        content
            .sheet(item: $proof) { focus in
                if let card = store.board.active.first(where: { $0.id == focus.cardID }) {
                    MobileProofSheet(card: card, spans: focus.spans, reading: focus.reading)
                }
            }
            .sheet(item: $chatCard) { card in MobileQuickChatSheet(card: card) }
            .sheet(item: $decisionCard) { card in MobileDecisionSheetContainer(card: card, choice: choice) }
            .sheet(item: $comment) { target in
                let card = store.board.active.first { $0.id == target.card.id } ?? target.card
                MobileCommentComposer(card: card, action: target.action)
            }
            .sheet(isPresented: $showQueue) { MobileQueueSheet() }
            .sheet(isPresented: $showSettings) { MobileSettingsSheet() }
    }
}

struct MobileFreshnessPill: View {
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        let label = status
        HStack(spacing: 6) {
            Circle().fill(store.connection == .live && store.snapshotIssue == nil ? Veto.mint : Veto.amber)
                .frame(width: 6, height: 6)
            ViewThatFits(in: .horizontal) {
                Text(label).fixedSize()
                Text(compact).lineLimit(1).minimumScaleFactor(0.75)
            }
            .font(.caption.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Veto.band, in: Capsule())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Conexão, \(label)")
        .accessibilityValue(age)
    }

    private var status: String {
        if store.snapshotIssue != nil && store.connection == .live { return "Mac conectado" }
        if store.connection == .reconnecting(attempt: 0) && store.lastAppliedAt == nil { return "Conectando…" }
        return store.connection.label
    }

    private var compact: String {
        if case .offline = store.connection { return "Sem conexão" }
        return status
    }

    private var age: String {
        guard store.connection != .live, let date = store.lastAppliedAt else { return "" }
        return Self.updated(date, now: .now)
    }

    static func updated(_ date: Date, now: Date) -> String {
        let value = MobileStatusLine.age(from: date, now: now)
        return value == "agora" ? "Atualizado agora" : "Atualizado há \(value)"
    }
}

struct MobileConnectionNotice: View {
    @Environment(MobileRadarStore.self) private var store

    private var isOffline: Bool {
        if case .offline = store.connection { return true }
        return false
    }

    var body: some View {
        if store.connection != .live && (store.lastAppliedAt != nil || isOffline) {
            VStack(alignment: .leading, spacing: 6) {
                if let date = store.lastAppliedAt {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(MobileFreshnessPill.updated(date, now: context.date))
                            .font(.caption.weight(.semibold)).foregroundStyle(Veto.amber)
                    }
                }
                if case .offline(let error) = store.connection {
                    Text(error.connectionHint).font(.subheadline).foregroundStyle(Veto.pearl)
                    Button("Tentar de novo") { store.activate() }
                        .buttonStyle(VetoButtonStyle(compact: true))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .vetoGlass()
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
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
        VStack(spacing: Veto.Spacing.xs) {
            if card.isAnswerable(at: .now) {
                Button(action: onDecide) {
                    Label(card.decisionSheet.map { "Decidir \($0.items.count) itens" } ?? "Revisar e decidir",
                          systemImage: "hand.raised.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MobileActionButtonStyle(.primaryMint, fillWidth: true))
            }
            HStack(spacing: Veto.Spacing.xs) {
                dockButton("Prova", "doc.text.magnifyingglass", action: onProof)
                dockButton(brief.speakingCardID == card.id ? "Parar" : "Ouvir",
                           brief.speakingCardID == card.id ? "stop.fill" : "speaker.wave.2") {
                    brief.toggle(card: card, spec: store.scenes[card.id]?.current.spec)
                }
                dockButton("Perguntar", "bubble.left.and.text.bubble.right", action: onAsk)
                // Always here: when the Mac would refuse, the undo bar says why.
                dockButton("Arquivar", "archivebox.fill") { store.archive(card) }
                    .accessibilityHint(MobileThumbActions.archiveHint(for: card))
            }
        }
        .padding(.horizontal, Veto.Spacing.md)
        .padding(.top, Veto.Spacing.sm)
        .padding(.bottom, Veto.Spacing.xs)
        .background(Veto.canvas.opacity(0.96))
        .overlay(alignment: .top) { Rectangle().fill(Veto.divider).frame(height: 1) }
    }

    private func dockButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.body.weight(.semibold))
                Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .foregroundStyle(Veto.ink)
        .background(Veto.inset, in: RoundedRectangle(cornerRadius: Veto.Radius.sm, style: .continuous))
    }
}

struct MobileEmptyRadar: View {
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        if store.connection == .live && store.snapshotIssue == nil {
            ContentUnavailableView {
                Label("Nada precisa de você agora", systemImage: "checkmark.circle")
            } description: {
                Text("O Radar avisa quando algo mudar.")
            } actions: {
                Button("Atualizar") { store.requestRefresh() }
                    .buttonStyle(VetoButtonStyle())
            }
        } else {
            Spacer()
        }
    }
}

/// Decision input for the phone CTA: the Decision Sheet or the Hub's authorized actions.
struct MobileDecisionSheetContainer: View {
    let card: MobileRadarCard
    var choice: MobileRadarAction? = nil
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if card.decisionSheet == nil {
            MobileDecisionChoiceSheet(card: card, choice: choice)
        } else {
            fullSheet
        }
    }

    /// Several decisions in one card keep the full screen: one item at a time, then the list.
    private var fullSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Veto.Spacing.md) {
                    VStack(alignment: .leading, spacing: 8) {
                        MobileCardOverview(card: card)
                    }
                    .padding(14).vetoGlass(urgent: card.isPendingDecision)
                    if let sheet = card.decisionSheet {
                        MobileDecisionSheetSection(card: card, sheet: sheet)
                    } else {
                        MobileDecisionPanel(choice: choice, card: card)
                    }
                }
                .padding(Veto.Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(VetoStage())
            .navigationTitle("Decidir")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
        }
        .presentationDetents([.large])
        .presentationBackground { VetoStage() }
        .tint(.white)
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
                                                onProof: { proof = $0 })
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
                .background(Veto.canvas)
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
        .tint(Veto.mint)
        .onChange(of: store.selectedID) { _, _ in railFocus = [] }
        .modifier(MobileSheets(proof: $proof, chatCard: $chatCard, decisionCard: $decisionCard,
                               showQueue: $showQueue, showSettings: $showSettings, comment: .constant(nil)))
        .modifier(MobileArchiveConfirmation { card in store.archive(card, confirmed: true) })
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
                                    onProof: { railFocus = $0.spans })
            }
            .frame(width: size.width * 0.65)
            Rectangle().fill(Veto.divider).frame(width: 1)
            MobileProofRail(card: card, focus: railFocus)
                .frame(width: size.width * 0.35 - 1)
        }
        .safeAreaInset(edge: .bottom) {
            if card.isAnswerable(at: .now), card.decisionSheet == nil {
                MobileDecisionPanel(card: card)
                    .padding(Veto.Spacing.md)
                    .background(Veto.card)
                    .overlay(alignment: .top) { Rectangle().fill(Veto.hairline).frame(height: 1) }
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
                VStack(alignment: .leading, spacing: Veto.Spacing.sm) {
                    Text("Prova")
                        .font(.headline)
                        .foregroundStyle(Veto.ink)
                    if let evidence = store.evidence[card.id] {
                        let document = IndexedSourceDocument(text: evidence.body)
                        ForEach(Array(focus.enumerated()), id: \.offset) { _, span in
                            VStack(alignment: .leading, spacing: Veto.Spacing.xxs) {
                                Text(document.slice(for: span).map { "“\($0)”" } ?? "Trecho ausente nesta revisão.")
                                    .foregroundStyle(Veto.ink)
                                    .textSelection(.enabled)
                                HStack {
                                    MobilePill(EpistemicTag.observed.label, role: EpistemicTag.observed.role)
                                    Text(span.lineLabel).font(.caption).foregroundStyle(Veto.mist)
                                }
                            }
                            .padding(Veto.Spacing.sm)
                            .mobileCardSurface()
                        }
                        Text("\(evidence.sourceLabel) · rev \(evidence.revision)")
                            .font(.caption)
                            .foregroundStyle(Veto.mist)
                        let focusedLines = Set(focus.flatMap { Array($0.startLine...max($0.startLine, $0.endLine)) })
                        ForEach(Array((document.messages.first?.lines ?? []).enumerated()), id: \.offset) { offset, line in
                            HStack(alignment: .firstTextBaseline, spacing: Veto.Spacing.xs) {
                                Text("\(offset + 1)").font(.caption2.monospacedDigit()).foregroundStyle(Veto.mist)
                                    .frame(minWidth: 26, alignment: .trailing)
                                Text(line.isEmpty ? " " : line)
                                    .font(.footnote.monospaced())
                                    .foregroundStyle(Veto.ink)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .background(focusedLines.contains(offset + 1) ? Veto.ActionRole.warning.surface : .clear)
                            .id(offset + 1)
                        }
                    } else {
                        Text(store.evidenceErrors[card.id] ?? "Lendo a prova…")
                            .foregroundStyle(Veto.mist)
                    }
                }
                .padding(Veto.Spacing.md)
            }
            .onChange(of: focus) { _, spans in
                if let line = spans.first?.startLine { withAnimation { proxy.scrollTo(line, anchor: .center) } }
            }
        }
        .background(Veto.canvas)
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
        .background(VetoStage())
        .refreshable { if store.connection == .live { store.requestRefresh() } else { store.activate() } }
    }

    private func row(_ card: MobileRadarCard) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Veto.Spacing.xs) {
                if card.isPendingDecision {
                    Image(systemName: "hand.raised.fill").foregroundStyle(Veto.amber).accessibilityLabel("Decisão")
                }
                Text(card.source).font(.caption.weight(.semibold)).foregroundStyle(Veto.mist)
                Spacer()
                Text(MobileStatusLine.age(from: card.updatedAt, now: .now)).font(.caption).foregroundStyle(Veto.mist)
            }
            Text(MobileCardReading(card: card).headline).font(.subheadline).foregroundStyle(Veto.ink).lineLimit(2)
        }
        .frame(minHeight: Veto.minTouch)
        .listRowBackground(Veto.card)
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
        .presentationBackground { VetoStage() }
        .tint(.white)
    }
}

// MARK: - Settings

struct MobileSettingsSheet: View {
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    static func permission(_ scope: String) -> String {
        switch MobileScope(rawValue: scope) {
        case .radarRead: "ler o Radar"
        case .archiveWrite: "arquivar"
        case .decisionRespond: "responder"
        case .previewRead: "ver prévias"
        case .conversationSync: "sincronizar conversas"
        case .wakeRegister: "receber avisos"
        case nil: scope
        }
    }

    @State private var confirmUnpair = false
    @State private var m5Origin = ""
    @State private var m5Model = ""
    @State private var m5Token = ""
    @State private var m5Status: String?
    @State private var liveActivityOn = false
    @State private var hideCounts = false
    @State private var notificationsOn = false
    @State private var notificationsDenied = false
    @Bindable private var glass = VetoGlassSettings.shared

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let pairing = store.pairing {
                        LabeledContent("Nome", value: pairing.hubName)
                        LabeledContent("Endereço", value: pairing.origin.host ?? "")
                        LabeledContent("Permissões", value: pairing.grantedScopes.map(Self.permission).joined(separator: ", "))
                        if let expires = pairing.expiresAt {
                            LabeledContent("Expira", value: expires.formatted(date: .abbreviated, time: .omitted))
                        }
                    }
                    LabeledContent("Assinatura", value: store.biometry.label)
                    if !store.biometry.canSign {
                        Text(MobileBiometryStatus.readOnlyMessage).font(.footnote).foregroundStyle(Veto.amber)
                    }
                } header: {
                    Text("Mac pareado").foregroundStyle(Veto.mist)
                }
                .foregroundStyle(.white, Veto.mist)
                .listRowBackground(Veto.card)
                Section {
                    MobileGlassStepPicker(step: $glass.step)
                        .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                } header: {
                    Text("Aparência").foregroundStyle(Veto.mist)
                } footer: {
                    Text("Vale para todas as telas do iPhone. Avisos e Ilha Dinâmica seguem o iOS.").foregroundStyle(Veto.mist)
                }
                .listRowBackground(Veto.card)
                Section {
                    Toggle("Avisos no iPhone", isOn: $notificationsOn)
                        .onChange(of: notificationsOn) { _, on in
                            guard on != store.notifications.isEnabledByUser else { return }
                            Task {
                                if on {
                                    let granted = await store.notifications.enable()
                                    notificationsDenied = !granted
                                    if !granted { notificationsOn = false }
                                } else {
                                    store.notifications.disable()
                                }
                            }
                        }
                    if notificationsDenied {
                        Text("O iOS bloqueou os avisos. Ligue em Ajustes do iPhone → Notificações → MiniBox.")
                            .font(.footnote).foregroundStyle(Veto.amber)
                    }
                } header: {
                    Text("Avisos").foregroundStyle(Veto.mist)
                } footer: {
                    Text("Avisa quando o app está fechado: título, fonte e um botão para abrir, arquivar ou revisar a decisão. Nada é aprovado pelo aviso.")
                        .foregroundStyle(Veto.mist)
                }
                .listRowBackground(Veto.card)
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
                        Text(reason).font(.footnote).foregroundStyle(Veto.amber)
                    }
                } header: {
                    Text("Atividade ao Vivo").foregroundStyle(Veto.mist)
                } footer: {
                    Text("Mostra só contagens e horário. Nunca títulos, nomes ou links.").foregroundStyle(Veto.mist)
                }
                .listRowBackground(Veto.card)
                Section {
                    DisclosureGroup("Avançado · IA privada") {
                        if let m5 = store.inference {
                            LabeledContent("M5 Max", value: m5.origin.host ?? "")
                            LabeledContent("Modelo", value: m5.modelID)
                        }
                        TextField("https://m5.tailnet.ts.net", text: $m5Origin,
                                  prompt: Text("https://m5.tailnet.ts.net").foregroundColor(Veto.pearl))
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Modelo (ex.: qwen3.8-flash)", text: $m5Model,
                                  prompt: Text("Modelo (ex.: qwen3.8-flash)").foregroundColor(Veto.pearl))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Token só de inferência", text: $m5Token,
                                  prompt: Text("Token só de inferência").foregroundColor(Veto.pearl))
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
                        if let m5Status { Text(m5Status).font(.footnote).foregroundStyle(Veto.mist) }
                        Text("Conexão direta com o M5 Max via Tailscale.").font(.footnote)
                    }
                }
                .listRowBackground(Veto.card)
                Section {
                    Button("Desparear este iPhone", role: .destructive) { confirmUnpair = true }
                        .foregroundStyle(Veto.ActionRole.destructive.ink)
                        .listRowBackground(Veto.ActionRole.destructive.surface)
                } footer: {
                    Text("Remove o acesso ao Mac e apaga as chaves, as provas e os rascunhos deste iPhone.").foregroundStyle(Veto.mist)
                }
                .listRowBackground(Veto.card)
            }
            .scrollContentBackground(.hidden)
            .background(VetoStage())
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
        .presentationBackground { VetoStage() }
        .tint(.white)
        .onAppear {
            liveActivityOn = store.liveActivity.isRunning
            notificationsOn = store.notifications.isEnabledByUser
            hideCounts = store.liveActivity.hideCounts
        }
    }
}

// MARK: - Banner

struct MobileBanner: View {
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        if let banner = store.banner {
            HStack(alignment: .firstTextBaseline, spacing: Veto.Spacing.sm) {
                Image(systemName: "info.circle.fill").foregroundStyle(Veto.amber)
                Text(banner).font(.subheadline).foregroundStyle(Veto.ink)
                Spacer(minLength: 0)
                Button { store.dismissBanner() } label: {
                    Image(systemName: "xmark").frame(width: Veto.minTouch, height: Veto.minTouch)
                }
                .foregroundStyle(Veto.mist)
                .accessibilityLabel("Fechar aviso")
            }
            .padding(.horizontal, Veto.Spacing.md)
            .background(Veto.ActionRole.warning.surface,
                        in: RoundedRectangle(cornerRadius: Veto.Radius.md, style: .continuous))
            .padding(.horizontal, Veto.Spacing.md)
            .padding(.top, Veto.Spacing.xs)
            .transition(.opacity)
            .accessibilityAddTraits(.isStaticText)
        }
    }
}

// MARK: - Glass step picker

/// Vidro · Fosco · Sólido with a live preview of each step: a small Radar card drawn with that step's glass.
struct MobileGlassStepPicker: View {
    @Binding var step: VetoGlassStep
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            ForEach(VetoGlassStep.allCases) { option in
                Button {
                    withAnimation(Veto.Motion.settle(reduceMotion)) { step = option }
                } label: {
                    VStack(spacing: 8) {
                        preview(option)
                        Text(option.label).font(.footnote.weight(.semibold))
                            .foregroundStyle(step == option ? Veto.darkInk : Veto.ink)
                            .padding(.horizontal, 10).frame(minHeight: 28)
                            .background(step == option ? AnyShapeStyle(Veto.pearlFill) : AnyShapeStyle(Color.clear), in: Capsule())
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.label)
                .accessibilityHint(option.detail)
                .accessibilityAddTraits(step == option ? .isSelected : [])
            }
        }
    }

    /// The stage with a glow behind, and one card on it, so the transparency is visible.
    private func preview(_ option: VetoGlassStep) -> some View {
        ZStack {
            Veto.stage
            Circle().fill(Veto.coral.opacity(0.55)).frame(width: 46).blur(radius: 10).offset(x: 22, y: -16)
            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(Veto.coral).frame(width: 26, height: 4)
                Capsule().fill(Veto.ink).frame(width: 52, height: 5)
                Capsule().fill(Veto.mist).frame(width: 40, height: 4)
                Text("212").font(.caption2.bold()).foregroundStyle(Veto.mint)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .vetoGlass(radius: 10, step: option)
            .padding(8)
        }
        .frame(height: 86)
        .clipShape(RoundedRectangle(cornerRadius: Veto.Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Veto.Radius.md, style: .continuous)
            .strokeBorder(step == option ? Veto.mint : Veto.hairline, lineWidth: step == option ? 2 : 1))
        .accessibilityHidden(true)
    }
}
