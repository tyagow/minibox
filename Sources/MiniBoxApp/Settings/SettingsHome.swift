import AppKit
import MiniBoxCore
import SwiftUI

/// All settings in one place: nine panes, one search, one reset.
/// It fills the space it gets. It has no window buttons and no title bar, so any window can hold it.
struct SettingsHome: View {
    @Bindable var navigation: SettingsNavigationModel
    @Environment(\.miniboxScale) private var scale
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.miniboxIsGlassShell) private var isGlass
    @FocusState private var isSearching: Bool

    private var context: SettingsContext { navigation.context }
    private var query: String { navigation.query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let entries = navigation.entries
        let results = query.isEmpty ? nil : navigation.results(query)
        VStack(spacing: 0) {
            header(entries, results)
            Rectangle().fill(isGlass ? MiniBoxTheme.GlassShell.hairline : SettingsLook.line).frame(height: 1)
            HStack(spacing: 0) {
                paneList(entries, results)
                Rectangle().fill(isGlass ? MiniBoxTheme.GlassShell.columnLine : SettingsLook.line).frame(width: 1)
                content(results ?? entries.filter { $0.pane == navigation.pane && !$0.livesElsewhere }, isSearch: results != nil)
            }
        }
        .background(MiniBoxGlassAwareFill(solid: SettingsLook.canvas))
        .foregroundStyle(SettingsLook.ink)
        .environment(\.colorScheme, .dark)
        .overlay(alignment: .bottom) { undoOffer }
        .background { findShortcut }
        .task { await context.refresh() }
        .onAppear { context.undo.manager = undoManager }
        .onChange(of: undoManager) { context.undo.manager = undoManager }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            context.permissions.refresh()
            context.agents.refresh()
            context.touch()
        }
    }

    private var findShortcut: some View {
        Button("") { isSearching = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true)
    }

    // MARK: Header

    private func header(_ entries: [SettingEntry], _ results: [SettingEntry]?) -> some View {
        HStack(spacing: scale.space(10)) {
            Image(systemName: results == nil ? navigation.pane.symbol : "magnifyingglass")
                .font(scale.font(15, weight: .medium))
                .foregroundStyle(results == nil ? navigation.pane.color : SettingsLook.muted)
                .frame(width: 22 * scale.text)
            Text(results == nil ? navigation.pane.title : "Ajustes").font(scale.font(15, weight: .semibold)).lineLimit(1).miniBoxGlassLabel()
            if let line = Self.headline(results) {
                Text(line).font(scale.font(.body)).foregroundStyle(SettingsLook.muted).lineLimit(1)
            }
            Spacer(minLength: scale.space(10))
            searchField
        }
        .padding(.horizontal, scale.space(16))
        .frame(height: scale.controlHeight(isGlass ? MiniBoxPlaceBar<EmptyView>.glassHeight : MiniBoxPlaceBar<EmptyView>.height))
        .miniBoxWindowDragHandle(zoomOnDoubleClick: true)
    }

    /// The pane's status already shows in its sidebar row, so the header repeats nothing while browsing.
    /// It speaks only while searching.
    static func headline(_ results: [SettingEntry]?) -> String? {
        guard let results else { return nil }
        return results.isEmpty ? "Nenhum resultado" : "\(results.count == 1 ? "1 resultado" : "\(results.count) resultados"). Mude aqui mesmo."
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(SettingsLook.muted)
            TextField("", text: $navigation.query, prompt: Text("Buscar ajuste").foregroundStyle(SettingsLook.muted))
                .textFieldStyle(.plain).font(scale.font(.body))
                .frame(height: max(24, 25 * scale.text))
                .focused($isSearching)
                .onExitCommand { navigation.query = ""; isSearching = false }
                .accessibilityLabel("Buscar ajuste")
            if !navigation.query.isEmpty {
                Button { navigation.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(SettingsLook.muted).miniBoxIconLabel(name: "Limpar a busca", side: .bottom)
                .padding(.trailing, -6)
            }
        }
        .font(scale.font(.body))
        .padding(.horizontal, 10)
        .frame(width: 200 * min(scale.text, 1.3), height: max(28, 28 * scale.text))
        .background(SettingsGlass.card, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control).strokeBorder(isSearching ? SettingsLook.ink.opacity(0.5) : SettingsLook.edge))
    }

    // MARK: Panes

    private var listWidth: CGFloat { 180 * scale.text + scale.space(40) }

    private func paneList(_ entries: [SettingEntry], _ results: [SettingEntry]?) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        paneGroup("Veto", SettingsPane.veto, entries, results)
                        paneGroup("Ferramentas", SettingsPane.miniBox, entries, results).padding(.top, scale.space(10))
                    }
                    .padding(scale.space(8))
                }
                .scrollIndicators(.never)
                .onChange(of: navigation.pane, initial: true) { _, pane in
                    Task { @MainActor in reader.scrollTo(pane) }
                }
            }
            problemBanner(entries.filter(\.isProblem).count)
        }
        .frame(width: listWidth)
        .background(MiniBoxGlassAwareFill(solid: SettingsLook.card.opacity(0.55), glass: MiniBoxTheme.GlassShell.column))
    }

    private func paneGroup(_ title: String, _ panes: [SettingsPane], _ entries: [SettingEntry], _ results: [SettingEntry]?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(scale.font(.caption)).foregroundStyle(SettingsLook.muted)
                .padding(.leading, scale.space(10)).padding(.vertical, scale.space(4))
            ForEach(panes) { pane in
                PaneRow(pane: pane, state: context.summary(pane, entries), isSelected: results == nil && navigation.pane == pane) {
                    navigation.query = ""
                    navigation.pane = pane
                    navigation.target = nil
                }
                .id(pane)
                .opacity(results.map { found in found.contains { $0.pane == pane } ? 1 : 0.4 } ?? 1)
            }
        }
    }

    @ViewBuilder private func problemBanner(_ count: Int) -> some View {
        if count > 0 {
            let token = MiniBoxTheme.actionToken(for: .warning)
            HStack(spacing: 6) {
                Text(count == 1 ? "Falta 1 coisa" : "Faltam \(count) coisas")
                    .font(scale.font(12.5, weight: .medium)).foregroundStyle(token.foregroundColor)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Button("Resolver") { navigation.openNextProblem() }
                    .buttonStyle(SettingsButtonStyle(kind: .fix))
                    .help("Vai para a próxima coisa que falta")
            }
            .padding(.leading, scale.space(10)).padding(scale.space(6))
            .background(token.backgroundColor, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
            .padding(scale.space(8))
        }
    }

    // MARK: Content

    private func content(_ entries: [SettingEntry], isSearch: Bool) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: scale.space(22)) {
                    ForEach(SettingGroup.of(entries)) { group in
                        SettingGroupView(group: group, navigation: navigation, isSearch: isSearch)
                    }
                    if isSearch, entries.isEmpty { noResults }
                }
                .frame(maxWidth: 860 * scale.text, alignment: .leading)
                .padding(.horizontal, scale.space(22)).padding(.vertical, scale.space(18))
                .frame(maxWidth: .infinity)
                .padding(.bottom, 48)
            }
            .id(isSearch ? "search" : navigation.pane.rawValue)
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("minibox.imageStudio.openSettings"))) { _ in
                navigation.open(.ai, entry: SettingEntry.imageStudioID)
                scroll(reader)
            }
            .onChange(of: navigation.target) { scroll(reader) }
            .onChange(of: navigation.pane) { scroll(reader) }
            .onAppear { scroll(reader) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func scroll(_ reader: ScrollViewProxy) {
        guard let target = navigation.target else { return }
        // The rows of a new pane exist only on the next pass.
        Task { @MainActor in
            withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) {
                reader.scrollTo(target, anchor: [SettingEntry.imageStudioID, "ai-mcp"].contains(target) ? .top : .center)
            }
        }
    }

    private var noResults: some View {
        VStack(spacing: 6) {
            Text("Nada com “\(query)”").font(scale.font(.headline))
            Text("Tente outra palavra, como som, chave ou atalho.").font(scale.font(.body)).foregroundStyle(SettingsLook.muted)
        }
        .frame(maxWidth: .infinity).padding(.top, scale.space(70))
    }

    // MARK: Undo

    private var undoOffer: some View {
        let offered = context.undo.offered
        return ZStack {
            if let offered {
                HStack(spacing: 10) {
                    Text("\(offered.title): mudou").font(scale.font(.body)).lineLimit(1)
                    Button { context.undo.undoOffered() } label: { Text("Desfazer  ⌘Z") }
                        .buttonStyle(SettingsButtonStyle(kind: .normal))
                }
                .padding(.leading, 14).padding(6)
                .background(SettingsLook.raised, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
                .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).strokeBorder(SettingsLook.edge))
                .shadow(color: .black.opacity(0.4), radius: 14, y: 5)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(ObjectIdentifier(offered))
            }
        }
        .padding(.bottom, 14)
        .padding(.leading, listWidth)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: offered.map(ObjectIdentifier.init))
    }
}

private struct PaneRow: View {
    let pane: SettingsPane
    let state: SettingState
    let isSelected: Bool
    let select: () -> Void
    @Environment(\.miniboxScale) private var scale
    @State private var isHovering = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: scale.space(10)) {
                Image(systemName: pane.symbol).font(scale.font(14, weight: .medium)).foregroundStyle(pane.color)
                    .frame(width: 20 * scale.text)
                VStack(alignment: .leading, spacing: 1) {
                    Text(pane.title).font(scale.font(13, weight: .semibold)).foregroundStyle(SettingsLook.ink)
                    Text(state.text).font(scale.font(11.5)).foregroundStyle(state.kind == .problem ? SettingsLook.warning : SettingsLook.muted)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, scale.space(10)).padding(.vertical, scale.space(6))
            .background(fill, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
            .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(state.text)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var fill: MiniBoxGlassAwareFill {
        if isSelected { return MiniBoxGlassAwareFill(solid: SettingsLook.selected, glass: MiniBoxTheme.GlassShell.selected) }
        let hover = isHovering ? 0.45 : 0
        return MiniBoxGlassAwareFill(solid: SettingsLook.selected.opacity(hover), glass: Color.white.opacity(hover * 0.12))
    }
}

private struct SettingGroupView: View {
    let group: SettingGroup
    @Bindable var navigation: SettingsNavigationModel
    let isSearch: Bool
    @Environment(\.miniboxScale) private var scale
    private var context: SettingsContext { navigation.context }
    @State private var advanced = false

    var body: some View {
        if group.entries.first?.id.hasPrefix("ai-cli-") == true {
            VStack(alignment: .leading, spacing: scale.space(10)) {
                let clis = group.entries.compactMap { MiniBoxCLI(rawValue: String($0.id.dropFirst(7))) }
                let missing = clis.filter { context.jobs.connections[$0]?.state == .missing }
                if missing.count < clis.count || context.jobs.connected.isEmpty {
                    // Both sit straight on the glass: each wears the label plate, like every other group title (R18, W15K).
                    HStack {
                        Text(group.title).font(scale.font(15, weight: .semibold)).miniBoxGlassLabel()
                        Spacer()
                        if group.title == "Conectados" || context.jobs.connected.isEmpty {
                            Button("Atualizar") { Task { await context.jobs.refresh() } }.buttonStyle(SettingsButtonStyle(kind: .quiet))
                                .miniBoxGlassLabel()
                        }
                    }
                }
                cards(clis.filter { !missing.contains($0) })
                if !missing.isEmpty {
                    DisclosureGroup("Outros CLIs (não instalados)", isExpanded: $advanced) {
                        cards(missing)
                    }
                    .disclosureGroupStyle(SettingsGlassDisclosure())
                    .font(scale.font(.body))
                    .onChange(of: navigation.target, initial: true) {
                        if missing.contains(where: { navigation.target == "ai-cli-" + $0.id }) { advanced = true }
                    }
                }
            }
        } else if group.entries.first?.id.hasPrefix("key-") == true {
            DisclosureGroup("Avançado · Chaves de API", isExpanded: $advanced) { rows }
                .disclosureGroupStyle(SettingsGlassDisclosure())
                .onChange(of: navigation.target, initial: true) { if navigation.target?.hasPrefix("key-") == true { advanced = true } }
        } else {
            rows
        }
    }

    private func cards(_ clis: [MiniBoxCLI]) -> some View {
        ForEach(clis) { cli in
            AIProviderCard(context: context, cli: cli)
                .background(SettingsGlass.card, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
                .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).strokeBorder(SettingsGlass.rim)).id("ai-cli-" + cli.id)
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: scale.space(8)) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Text(group.title).font(scale.font(14, weight: .semibold))
                    if isSearch { Text("em \(group.pane.title)").font(scale.font(13)).foregroundStyle(SettingsLook.muted) }
                }
                .miniBoxGlassLabel()
                Spacer(minLength: 8)
                if !isSearch { groupButton }
            }
            .frame(minHeight: max(28, 28 * scale.text))
            .padding(.leading, 2)
            VStack(spacing: 0) {
                ForEach(group.entries) { entry in
                    if entry.id != group.entries.first?.id {
                        Rectangle().fill(SettingsLook.line).frame(height: 1).padding(.leading, scale.space(16))
                    }
                    if entry.id == "ai-mcp" {
                        MCPSettings(context: context).id(entry.id)
                    } else if entry.id == SettingEntry.imageStudioID {
                        ImageStudioSettingsView(context: context).id(entry.id)
                    } else if entry.id == SettingEntry.replay.id {
                        ReplaySettingsView().id(entry.id)
                    } else if entry.id == SettingEntry.styleID {
                        StyleSettingsView(context: context).id(entry.id)
                    } else {
                        SettingRow(entry: entry, navigation: navigation).id(entry.id)
                    }
                }
            }
            .background(SettingsGlass.card, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).strokeBorder(SettingsGlass.rim))
            .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
        }
    }

    @ViewBuilder private var groupButton: some View {
        switch group.entries.first?.id {
        case "ai-reader":
            let isTesting = context.jobs.isTesting
            Button(isTesting ? "Testando…" : "Testar todas") { Task { await context.jobs.testAll() } }
                .buttonStyle(SettingsButtonStyle(kind: .quiet)).disabled(isTesting)
                .help("Manda uma pergunta curta para cada IA escolhida")
        case "agents-receive":
            let isTesting = context.agents.roundTrip == .running
            Button(isTesting ? "Testando…" : "Testar ida e volta") { Task { await context.agents.testRoundTrip() } }
                .buttonStyle(SettingsButtonStyle(kind: .normal)).disabled(isTesting)
        default: EmptyView()
        }
    }
}

/// Settings cards: solid in a window of their own, smoked glass with a top-lit rim on the main window's glass.
/// A disclosure that sits straight on the glass of the main window: its chevron and title share the label plate, so
/// they keep 4.5:1 over a light desktop at Vidro and Fosco (R18). The system style drew both on bare glass (1.3:1, W15K).
struct SettingsGlassDisclosure: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: DisclosureGroupStyleConfiguration
        @Environment(\.miniboxScale) private var scale
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            VStack(alignment: .leading, spacing: scale.space(8)) {
                Button {
                    withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) { configuration.isExpanded.toggle() }
                } label: {
                    HStack(spacing: scale.space(6)) {
                        Image(systemName: "chevron.right").font(scale.font(11, weight: .semibold))
                            .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        configuration.label
                    }
                    .foregroundStyle(SettingsLook.ink)
                    .frame(minHeight: max(28, 28 * scale.text))
                    .contentShape(Rectangle())
                    .miniBoxGlassLabel()
                }
                .buttonStyle(.plain)
                .accessibilityValue(configuration.isExpanded ? "Aberto" : "Fechado")
                if configuration.isExpanded { configuration.content }
            }
        }
    }
}

private enum SettingsGlass {
    static let card = MiniBoxGlassAwareFill(solid: SettingsLook.card, glass: MiniBoxTheme.GlassShell.card)
    static let rim = SettingsGlassRim()
}

private struct SettingsGlassRim: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        environment.miniboxIsGlassShell ? AnyShapeStyle(MiniBoxTheme.GlassShell.cardRim) : AnyShapeStyle(SettingsLook.line)
    }
}
