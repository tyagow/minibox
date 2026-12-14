import MiniBoxCore
import SwiftUI

/// The rows of the list by day. Anonymous conversations never come here.
struct ChatGroup: Identifiable {
    struct Row: Identifiable, Equatable {
        let id: UUID
        let title: String
        let detail: String
        var isPinned = false
        var isDraft = false
    }

    let title: String
    let rows: [Row]
    var id: String { title }

    static func make(_ items: [PrismSessionSummary], drafts: [Row] = [], now: Date = .now, calendar: Calendar = .current) -> [ChatGroup] {
        func row(_ item: PrismSessionSummary) -> Row {
            Row(id: item.id, title: PrismCardSession.displayTitle(item.title), detail: item.detail(now: now, calendar: calendar),
                isPinned: item.isPinned)
        }
        let newest = items.sorted { $0.updatedAt > $1.updatedAt }
        let others = newest.filter { !$0.isPinned }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let today = others.filter { calendar.isDate($0.updatedAt, inSameDayAs: now) || $0.updatedAt > now }
        let before = others.filter { calendar.isDate($0.updatedAt, inSameDayAs: yesterday) }
        let recent = Set((today + before).map(\.id))
        return [
            ChatGroup(title: "Fixadas", rows: newest.filter(\.isPinned).map(row)),
            ChatGroup(title: "Hoje", rows: drafts + today.map(row)),
            ChatGroup(title: "Ontem", rows: before.map(row)),
            ChatGroup(title: "Anteriores", rows: others.filter { !recent.contains($0.id) }.map(row))
        ].filter { !$0.rows.isEmpty }
    }

    @MainActor static func make(from chat: ChatCoordinator, window: ChatWindowState) -> [ChatGroup] {
        let items = PrismSessionStore.shared.filteredIndex(query: window.query, filter: window.filter)
        let isFiltered = !window.query.isEmpty || window.filter != .all
        let drafts = isFiltered ? [] : chat.drafts(besides: window.session).map {
            Row(id: $0.sessionID, title: $0.commandText.trimmingCharacters(in: .whitespacesAndNewlines), detail: "Rascunho", isDraft: true)
        }
        return make(items, drafts: drafts)
    }
}

private extension PrismSessionSummary {
    func detail(now: Date, calendar: Calendar) -> String {
        let isPlain = isChat || sourceAppName.isEmpty
        return [Self.age(of: updatedAt, now: now, calendar: calendar), isPlain ? nil : sourceAppName, hasVisual ? "Diagrama" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    static func age(of date: Date, now: Date, calendar: Calendar) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return "agora" }
        if minutes < 60 { return "há \(minutes) min" }
        if calendar.isDate(date, inSameDayAs: now) { return "há \(minutes / 60) h" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 1 { return date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "pt_BR"))) }
        if days < 7 { return "há \(days) dias" }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "pt_BR")))
    }
}

extension PrismCardSession {
    nonisolated static func displayTitle(_ title: String) -> String {
        ["", "Quick Chat", "New Scratchpad"].contains(title) ? "Conversa nova" : title
    }
    var displayTitle: String { Self.displayTitle(title) }
}

// MARK: - List

struct ChatList: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chat: ChatCoordinator
    @Bindable var window: ChatWindowState
    let isSearchFocused: FocusState<Bool>.Binding
    /// The floating window has these tools in its header.
    let showsTools: Bool
    let onToggleList: () -> Void
    let onMove: (() -> Void)?
    let onNew: () -> Void
    let onAnonymous: () -> Void

    private var isFiltering: Bool { isSearchFocused.wrappedValue || !window.query.isEmpty || window.filter != .all }

    var body: some View {
        let groups = ChatGroup.make(from: chat, window: window)
        VStack(spacing: metrics.space(8)) {
            if showsTools { tools }
            search
            if isFiltering { filters }
            rows(groups)
        }
        .padding(.top, metrics.space(12))
        .overlay(alignment: .bottom) { undoBar }
        .background(showsTools ? AnyShapeStyle(ChatStyle.column) : AnyShapeStyle(Color.black.opacity(0.22)))
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85), value: chat.removed?.id)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85), value: groups.flatMap(\.rows).map(\.id))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isFiltering)
    }

    private var tools: some View {
        HStack(spacing: metrics.space(4)) {
            Button(action: onNew) {
                Label("Nova", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(ChatPrimaryButton()).help("Nova conversa (⌘N)")
            ChatIconButton("theatermasks", "Conversa anônima", shortcut: "⌘⇧N", color: PrismChatMode.web.color, isOn: chat.anonymous != nil, action: onAnonymous)
            if let onMove { ChatIconButton("pip.exit", "Abrir em janela flutuante", action: onMove) }
            ChatIconButton("sidebar.left", "Esconder a lista", shortcut: "⌃⌘S", action: onToggleList)
        }
        .padding(.horizontal, metrics.space(10))
    }

    private var search: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        return HStack(spacing: metrics.space(7)) {
            Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.55))
            TextField("Buscar conversas", text: $window.query).textFieldStyle(.plain).foregroundStyle(.white)
                .focused(isSearchFocused)
            if !window.query.isEmpty {
                Button { window.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.6))
                        .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28)).contentShape(Rectangle())
                }.buttonStyle(.plain).miniBoxIconLabel(name: "Limpar a busca", shortcut: "Esc", side: .bottom)
            }
        }
        .font(metrics.font(.callout))
        .padding(.leading, metrics.space(10)).padding(.trailing, metrics.space(2))
        .frame(height: metrics.controlHeight(32))
        .background(.white.opacity(0.055), in: shape)
        // Clean inset fill at rest; the accent stroke shows only while the field has focus.
        .overlay(shape.strokeBorder(isSearchFocused.wrappedValue ? prismAccent.opacity(0.55) : .clear))
        .padding(.horizontal, metrics.space(10))
    }

    /// Kinds of conversation. They show only during a search.
    private var filters: some View {
        HStack(spacing: metrics.space(2)) {
            ForEach(PrismSessionFilter.allCases) { option in
                ChatIconButton(option.symbolName, option.title, isOn: window.filter == option) {
                    window.filter = window.filter == option ? .all : option
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, metrics.space(10)).transition(.opacity)
    }

    private func rows(_ groups: [ChatGroup]) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: metrics.space(2)) {
                    if let anonymous = chat.anonymous { anonymousRow(anonymous) }
                    ForEach(groups) { group in
                        Text(group.title).font(metrics.font(.caption).weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                            .padding(.leading, metrics.space(10)).padding(.top, metrics.space(10)).padding(.bottom, metrics.space(3))
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.rows) { row in
                            ChatRowView(row: row, session: chat.live[row.id], isSelected: row.id == window.session.sessionID, isHighlighted: row.id == window.highlighted,
                                        onOpen: { chat.open(row.id, in: window) }, onPin: { chat.togglePin(row.id) },
                                        onDelete: { chat.delete(row.id) })
                        }
                    }
                    if groups.isEmpty, chat.anonymous == nil { empty }
                }
                .padding(.horizontal, metrics.space(8))
                .padding(.bottom, metrics.space(chat.removed == nil ? 12 : 64))
            }
            .onChange(of: window.highlighted) { _, id in if let id { reader.scrollTo(id) } }
        }
    }

    private var empty: some View {
        let isSearch = !window.query.isEmpty || window.filter != .all
        return VStack(spacing: metrics.space(8)) {
            Image(systemName: isSearch ? "magnifyingglass" : "bubble.left").font(.system(size: metrics.icon(20))).foregroundStyle(prismAccent.opacity(0.7))
            Text(isSearch ? "Nada encontrado" : "Suas conversas aparecem aqui").multilineTextAlignment(.center)
            if isSearch {
                Button("Mostrar tudo") { window.query = ""; window.filter = .all }.buttonStyle(ChatActionButton())
            }
        }
        .font(metrics.font(.callout)).foregroundStyle(.white.opacity(0.66))
        .frame(maxWidth: .infinity).padding(.vertical, metrics.space(32))
    }

    private func anonymousRow(_ session: PrismCardSession) -> some View {
        let color = PrismChatMode.web.color
        let shape = RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous)
        let isSelected = window.session === session
        return HStack(spacing: metrics.space(4)) {
            Button(action: onAnonymous) {
                HStack(spacing: metrics.space(8)) {
                    Image(systemName: "theatermasks.fill").foregroundStyle(color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Anônima").font(metrics.font(.body).weight(.semibold)).foregroundStyle(.white)
                        Text(session.isRunning ? "Respondendo…" : "Só na memória").font(metrics.font(.caption)).foregroundStyle(.white.opacity(0.66))
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            ChatIconButton("trash", "Encerrar e apagar", color: MiniBoxTheme.actionToken(for: .destructive).foregroundColor, action: chat.endAnonymous)
        }
        .padding(.leading, metrics.space(10)).padding(.trailing, metrics.space(6)).padding(.vertical, metrics.space(7))
        .background(color.opacity(isSelected ? 0.14 : 0.05), in: shape)
        .overlay(shape.strokeBorder(color.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    @ViewBuilder private var undoBar: some View {
        if let removed = chat.removed {
            let shape = RoundedRectangle(cornerRadius: metrics.corner(12), style: .continuous)
            HStack(spacing: metrics.space(8)) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Apagada").foregroundStyle(.white)
                    Text(PrismCardSession.displayTitle(removed.title)).font(metrics.font(.caption)).foregroundStyle(.white.opacity(0.72))
                }.lineLimit(1)
                Spacer(minLength: 0)
                Button("Desfazer", action: chat.undoDelete).buttonStyle(ChatActionButton(role: .warning)).fixedSize().help("Desfazer (⌘Z)")
            }
            .font(metrics.font(.callout))
            .padding(.leading, metrics.space(12)).padding(.trailing, metrics.space(7)).padding(.vertical, metrics.space(7))
            .background(ChatStyle.control, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.14)))
            .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
            .padding(metrics.space(8))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

struct ChatRowView: View {
    @Environment(\.miniboxScale) private var metrics
    let row: ChatGroup.Row
    /// The live conversation. Only this row reads it, so a running answer does not draw the whole list again.
    let session: PrismCardSession?
    let isSelected: Bool
    let isHighlighted: Bool
    let onOpen: () -> Void
    let onPin: () -> Void
    let onDelete: () -> Void
    @State private var isHovering = false

    private var showsTools: Bool { (isHovering || isHighlighted) && !row.isDraft }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(10), style: .continuous)
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: metrics.space(2)) {
                Text(row.title).font(metrics.font(.body).weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(isSelected ? 1 : 0.88))
                detail
            }
            .lineLimit(1)
            .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(7))
            .padding(.trailing, showsTools ? metrics.controlHeight(30) * 2 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? prismAccent.opacity(0.2) : .white.opacity(isHovering ? 0.065 : 0), in: shape)
            .overlay(shape.strokeBorder(prismAccent.opacity(isHighlighted ? 0.8 : isSelected ? 0.4 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if showsTools {
                HStack(spacing: 0) {
                    ChatIconButton(row.isPinned ? "pin.slash" : "pin", row.isPinned ? "Soltar" : "Fixar no topo", action: onPin)
                    ChatIconButton("trash", "Apagar", shortcut: "⌘⌫", color: MiniBoxTheme.actionToken(for: .destructive).foregroundColor, action: onDelete)
                }
                .padding(.trailing, metrics.space(5)).transition(.opacity)
            }
        }
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: row.isPinned ? "Soltar" : "Fixar", onPin)
        .accessibilityAction(named: "Apagar", onDelete)
        .id(row.id)
    }

    private var detail: some View {
        let isAnswering = session?.isRunning == true
        let hasFailed = !isAnswering && session?.turns.last.map { $0.error != nil && !$0.isInterrupted } == true
        return HStack(spacing: metrics.space(5)) {
            if isAnswering { ProgressView().controlSize(.mini) }
            else if hasFailed { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(MiniBoxTheme.signalAmber) }
            else if row.isDraft { Image(systemName: "pencil").foregroundStyle(prismAccent) }
            else if row.isPinned { Image(systemName: "pin.fill").foregroundStyle(MiniBoxTheme.signalAmber) }
            Text(isAnswering ? "Respondendo…" : hasFailed ? "Sem resposta" : row.detail)
                .foregroundStyle(isAnswering ? prismAccent : .white.opacity(0.62))
        }
        .font(metrics.font(.caption)).imageScale(.small)
    }
}

/// The list as four icons, for a narrow window or when the user hides it.
struct ChatRail: View {
    @Environment(\.miniboxScale) private var metrics
    let chat: ChatCoordinator
    let window: ChatWindowState
    let onToggleList: () -> Void
    let onMove: (() -> Void)?
    let onNew: () -> Void
    let onAnonymous: () -> Void

    var body: some View {
        VStack(spacing: metrics.space(4)) {
            ChatIconButton("sidebar.left", "Mostrar as conversas", shortcut: "⌃⌘S", isOn: window.isDrawerOpen, action: onToggleList)
            ChatIconButton("plus", "Nova conversa", shortcut: "⌘N", action: onNew)
            ChatIconButton("theatermasks", "Conversa anônima", shortcut: "⌘⇧N", color: PrismChatMode.web.color, isOn: chat.anonymous != nil, action: onAnonymous)
            if let onMove { ChatIconButton("pip.exit", "Abrir em janela flutuante", action: onMove) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, metrics.space(7)).padding(.top, metrics.space(12))
        .frame(maxHeight: .infinity)
        .background(ChatStyle.column)
    }
}
