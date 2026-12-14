import MiniBoxCore
import SwiftUI

/// Native DiskSweep screen using MiniBox Obsidian & Veto Glass tokens exclusively.
public struct DiskSweepMainView: View {
    @Bindable var store: DiskSweepStore
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.miniboxIsGlassShell) private var isGlass

    @State private var expandedIDs: Set<String> = []
    @State private var confirmingClean = false

    public init(store: DiskSweepStore = .shared) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Rectangle()
                .fill(isGlass ? MiniBoxTheme.GlassShell.hairline : MiniBoxTheme.Obsidian.line)
                .frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s4)) {
                    volumeSummaryCard
                    autoCleanCard

                    if store.isScanning && store.results.isEmpty {
                        scanningPlaceholder
                    } else {
                        targetSection(safety: .safeAuto, results: store.safeResults)
                        targetSection(safety: .manualReview, results: store.reviewResults)
                        targetSection(safety: .inspectOnly, results: store.inspectResults)
                    }

                    if !store.history.isEmpty {
                        historyCard
                    }
                }
                .padding(metrics.space(MiniBoxTheme.Space.s4))
            }

            bottomActionDock
        }
        .frame(minWidth: 640, minHeight: 500)
        .background(.miniboxPageCanvas)
        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
        .environment(\.colorScheme, .dark)
        .onAppear {
            store.refreshVolume()
            if store.results.isEmpty && !store.isScanning {
                store.scan()
            }
        }
    }

    // MARK: - Top Bar

    private var headerBar: some View {
        MiniBoxPlaceBar(
            symbol: "internaldrive",
            name: "Limpar Disco",
            phrase: headerPhrase,
            color: healthAccent
        ) {
            HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                MiniBoxBarButton(
                    store.isScanning ? "Escaneando…" : "Reescanear",
                    symbol: "arrow.clockwise",
                    help: "Recalcular caches e espaço livre"
                ) {
                    store.scan()
                }
                .disabled(store.isScanning || store.isCleaning)
            }
        }
    }

    private var headerPhrase: String {
        let free = DiskSweepFormatter.bytes(store.volume.availableBytes)
        let total = DiskSweepFormatter.bytes(store.volume.totalBytes)
        let pct = Int((store.volume.usedFraction * 100).rounded())
        return "\(free) livres de \(total) · \(pct)% usado"
    }

    private var healthAccent: Color {
        switch store.health {
        case .healthy: MiniBoxTheme.signalGreen
        case .attention: MiniBoxTheme.signalAmber
        case .critical: MiniBoxTheme.signalRed
        }
    }

    // MARK: - Volume Summary Card

    private var volumeSummaryCard: some View {
        let cardRadius = metrics.corner(MiniBoxTheme.Radius.card)
        let badgeToken = healthActionToken

        return VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s3)) {
            HStack(alignment: .center, spacing: metrics.space(MiniBoxTheme.Space.s3)) {
                VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                    HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                        Text(DiskSweepFormatter.bytes(store.volume.availableBytes))
                            .font(metrics.font(24, weight: .bold))
                            .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                            .contentTransition(.numericText())
                        Text("livres")
                            .font(metrics.font(14, weight: .medium))
                            .foregroundStyle(MiniBoxTheme.Obsidian.muted)

                        Text(store.health.label)
                            .font(metrics.font(11, weight: .semibold))
                            .foregroundStyle(badgeToken.foregroundColor)
                            .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s2))
                            .padding(.vertical, metrics.space(MiniBoxTheme.Space.s1))
                            .background(
                                badgeToken.backgroundColor,
                                in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small), style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small), style: .continuous)
                                    .strokeBorder(badgeToken.borderColor, lineWidth: 0.75)
                            )
                    }

                    if let statusMessage = store.statusMessage {
                        Text(statusMessage)
                            .font(metrics.font(.callout))
                            .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                    }
                }

                Spacer(minLength: metrics.space(MiniBoxTheme.Space.s3))

                HStack(spacing: metrics.space(MiniBoxTheme.Space.s4)) {
                    kpiBlock(
                        label: "Seguros",
                        value: DiskSweepFormatter.bytes(store.safeReclaimableBytes),
                        accent: MiniBoxTheme.signalGreen
                    )
                    kpiBlock(
                        label: "Total liberado",
                        value: DiskSweepFormatter.bytes(store.totalReclaimedEverBytes),
                        accent: MiniBoxTheme.PlaceAccent.snapshot.color
                    )
                }
            }

            usageProgressBar
        }
        .padding(metrics.space(MiniBoxTheme.Space.s4))
        .background(
            surfaceFill,
            in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .strokeBorder(MiniBoxTheme.Obsidian.lineStrong, lineWidth: 0.8)
        )
    }

    private var healthActionToken: MiniBoxTheme.ActionToken {
        switch store.health {
        case .healthy: MiniBoxTheme.actionToken(for: .positive)
        case .attention: MiniBoxTheme.actionToken(for: .warning)
        case .critical: MiniBoxTheme.actionToken(for: .destructive)
        }
    }

    private func kpiBlock(label: String, value: String, accent: Color) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(label)
                .font(metrics.font(.caption))
                .foregroundStyle(MiniBoxTheme.Obsidian.faint)
            Text(value)
                .font(metrics.font(14, weight: .semibold, design: .monospaced))
                .foregroundStyle(accent)
                .contentTransition(.numericText())
        }
    }

    private var usageProgressBar: some View {
        let barRadius = metrics.corner(MiniBoxTheme.Radius.small)
        let total = max(1, Double(store.volume.totalBytes))
        let usedRatio = min(1, max(0, Double(store.volume.usedBytes) / total))
        let reclaimableRatio = min(usedRatio, max(0, Double(store.safeReclaimableBytes) / total))
        let solidUsedRatio = max(0, usedRatio - reclaimableRatio)

        return VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s1)) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: barRadius, style: .continuous)
                        .fill(MiniBoxTheme.Obsidian.raised)

                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(healthAccent)
                            .frame(width: width * solidUsedRatio)
                        if reclaimableRatio > 0 {
                            Rectangle()
                                .fill(MiniBoxTheme.PlaceAccent.snapshot.color)
                                .frame(width: max(4, width * reclaimableRatio))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: barRadius, style: .continuous))
                }
            }
            .frame(height: 10)

            HStack(spacing: metrics.space(MiniBoxTheme.Space.s3)) {
                legendDot(color: healthAccent, text: "Usado (\(DiskSweepFormatter.bytes(store.volume.usedBytes)))")
                legendDot(color: MiniBoxTheme.PlaceAccent.snapshot.color, text: "Limpeza segura (\(DiskSweepFormatter.bytes(store.safeReclaimableBytes)))")
                Spacer()
                Text("Total \(DiskSweepFormatter.bytes(store.volume.totalBytes))")
                    .font(metrics.font(.caption))
                    .foregroundStyle(MiniBoxTheme.Obsidian.faint)
            }
        }
    }

    private func legendDot(color: Color, text: String) -> some View {
        HStack(spacing: metrics.space(MiniBoxTheme.Space.s1)) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(text)
                .font(metrics.font(.caption))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
        }
    }

    // MARK: - Auto-Clean Card

    private var autoCleanCard: some View {
        let cardRadius = metrics.corner(MiniBoxTheme.Radius.card)
        let activeToken = MiniBoxTheme.actionToken(for: store.autoCleanEnabled ? .positive : .secondary)

        return VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s3)) {
            HStack(alignment: .center, spacing: metrics.space(MiniBoxTheme.Space.s3)) {
                Image(systemName: "shield.checkered")
                    .font(.system(size: metrics.icon(16), weight: .semibold))
                    .foregroundStyle(store.autoCleanEnabled ? MiniBoxTheme.signalGreen : MiniBoxTheme.Obsidian.muted)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Limpeza automática em segundo plano")
                        .font(metrics.font(.headline))
                        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    Text(autoCleanStatusText)
                        .font(metrics.font(.caption))
                        .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                }

                Spacer(minLength: metrics.space(MiniBoxTheme.Space.s2))

                Toggle("", isOn: $store.autoCleanEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .accessibilityLabel("Ativar limpeza automática")
            }

            HStack(spacing: metrics.space(MiniBoxTheme.Space.s3)) {
                VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                    Text("Frequência")
                        .font(metrics.font(.caption))
                        .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                    HStack(spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                        ForEach(DiskSweepSchedule.allCases) { option in
                            pillButton(
                                title: option.title,
                                isSelected: store.schedule == option
                            ) {
                                withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.pop) {
                                    store.schedule = option
                                }
                            }
                        }
                    }
                }

                Spacer(minLength: metrics.space(MiniBoxTheme.Space.s2))

                VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                    Text("Disparar se livre cair abaixo de")
                        .font(metrics.font(.caption))
                        .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                    HStack(spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                        ForEach([30, 50, 80], id: \.self) { gb in
                            pillButton(
                                title: "\(gb) GB",
                                isSelected: store.lowDiskThresholdGB == gb
                            ) {
                                withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.pop) {
                                    store.lowDiskThresholdGB = gb
                                }
                            }
                        }
                    }
                }
            }

            HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                Text(store.autoCleanEnabled ? "Ativa · limpa somente caches seguros e builds antigos" : "Desligada · ligue acima para manter o disco leve sem lembrar")
                    .font(metrics.font(.caption))
                    .foregroundStyle(activeToken.foregroundColor)
                Spacer()
                if store.molePath != nil {
                    Text("Mole CLI detectado")
                        .font(metrics.font(11, weight: .medium))
                        .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                }
            }
        }
        .padding(metrics.space(MiniBoxTheme.Space.s4))
        .background(
            surfaceFill,
            in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .strokeBorder(
                    store.autoCleanEnabled ? activeToken.borderColor : MiniBoxTheme.Obsidian.line,
                    lineWidth: 0.8
                )
        )
    }

    private var autoCleanStatusText: String {
        if let last = store.lastAutoCleanAt {
            return "Última execução automática \(DiskSweepFormatter.relativeDate(last)) · nunca toca documentos, modelos nem backups."
        }
        return "Quando ativa, limpa automaticamente caches regeneráveis e builds parados há 2+ dias."
    }

    private func pillButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        let token = MiniBoxTheme.actionToken(for: isSelected ? .primaryMint : .secondary)
        let radius = metrics.corner(MiniBoxTheme.Radius.control)

        return Button(action: action) {
            Text(title)
                .font(metrics.font(11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(token.foregroundColor)
                .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s2))
                .frame(minHeight: metrics.controlHeight(28))
                .background(token.backgroundColor, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(token.borderColor, lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Target Sections

    private func targetSection(safety: DiskSweepSafety, results: [DiskSweepTargetResult]) -> some View {
        let totalBytes = results.reduce(Int64(0)) { $0 + $1.totalBytes }
        let cardRadius = metrics.corner(MiniBoxTheme.Radius.card)

        return VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s2)) {
            HStack(alignment: .firstTextBaseline) {
                Text(safety.sectionTitle)
                    .font(metrics.font(.headline))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("· \(DiskSweepFormatter.bytes(totalBytes))")
                    .font(metrics.font(12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                Spacer()
                Text(safety.sectionSubtitle)
                    .font(metrics.font(.caption))
                    .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                    .lineLimit(1)
            }

            VStack(spacing: 0) {
                ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                    targetRow(result)
                    if index < results.count - 1 {
                        Rectangle()
                            .fill(MiniBoxTheme.Obsidian.line)
                            .frame(height: 1)
                    }
                }
            }
            .background(
                surfaceFill,
                in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .strokeBorder(MiniBoxTheme.Obsidian.line, lineWidth: 0.8)
            )
        }
    }

    private func targetRow(_ result: DiskSweepTargetResult) -> some View {
        let isInspect = result.target.safety == .inspectOnly
        let isSelected = !isInspect && store.selectedTargetIDs.contains(result.id)
        let isExpanded = expandedIDs.contains(result.id)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: metrics.space(MiniBoxTheme.Space.s3)) {
                if !isInspect {
                    Button {
                        withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.pop) {
                            store.toggleSelection(result.id)
                        }
                    } label: {
                        Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                            .font(.system(size: metrics.icon(16), weight: .semibold))
                            .foregroundStyle(isSelected ? MiniBoxTheme.signalGreen : MiniBoxTheme.Obsidian.faint)
                            .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .miniBoxIconLabel(name: isSelected ? "Desmarcar \(result.target.title)" : "Marcar \(result.target.title)", side: .bottom)
                } else {
                    Image(systemName: result.target.symbolName)
                        .font(.system(size: metrics.icon(15), weight: .medium))
                        .foregroundStyle(MiniBoxTheme.PlaceAccent.snapshot.color)
                        .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                        Text(result.target.title)
                            .font(metrics.font(13, weight: .semibold))
                            .foregroundStyle(MiniBoxTheme.Obsidian.ink)

                        if result.target.deletionMode == .trash {
                            badgePill("Vai p/ Lixo", role: .warning)
                        } else if isInspect {
                            badgePill("Só leitura", role: .secondary)
                        }
                    }

                    Text(result.warning ?? result.target.detail)
                        .font(metrics.font(.caption))
                        .foregroundStyle(result.warning != nil ? MiniBoxTheme.signalAmber : MiniBoxTheme.Obsidian.faint)
                        .lineLimit(2)
                }

                Spacer(minLength: metrics.space(MiniBoxTheme.Space.s2))

                Text(DiskSweepFormatter.bytes(result.totalBytes))
                    .font(metrics.font(13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(result.totalBytes > 0 ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.faint)

                if let firstPath = result.items.first?.path {
                    Button {
                        store.revealInFinder(path: firstPath)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: metrics.icon(13), weight: .medium))
                            .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                            .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                            .background(
                                MiniBoxTheme.Obsidian.hover,
                                in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .miniBoxIconLabel(name: "Abrir no Finder", side: .bottom)
                }

                if !result.items.isEmpty {
                    Button {
                        withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) {
                            if isExpanded {
                                expandedIDs.remove(result.id)
                            } else {
                                expandedIDs.insert(result.id)
                            }
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: metrics.icon(11), weight: .semibold))
                            .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                            .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .miniBoxIconLabel(name: isExpanded ? "Recolher detalhes" : "Ver pastas encontradas", side: .bottom)
                }
            }
            .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s3))
            .padding(.vertical, metrics.space(MiniBoxTheme.Space.s2))

            if isExpanded && !result.items.isEmpty {
                VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                    ForEach(result.items.prefix(8)) { item in
                        HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                            Text(item.displayName)
                                .font(metrics.font(11, design: .monospaced))
                                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(DiskSweepFormatter.bytes(item.bytes))
                                .font(metrics.font(11, weight: .medium, design: .monospaced))
                                .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                            Button {
                                store.revealInFinder(path: item.path)
                            } label: {
                                Text("Finder")
                                    .font(metrics.font(11, weight: .medium))
                                    .foregroundStyle(MiniBoxTheme.PlaceAccent.snapshot.color)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if result.items.count > 8 {
                        Text("+ \(result.items.count - 8) itens adicionais")
                            .font(metrics.font(.caption))
                            .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                    }
                }
                .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s5))
                .padding(.bottom, metrics.space(MiniBoxTheme.Space.s3))
            }
        }
    }

    private func badgePill(_ text: String, role: MiniBoxTheme.ActionRole) -> some View {
        let token = MiniBoxTheme.actionToken(for: role)
        let radius = metrics.corner(MiniBoxTheme.Radius.small)
        return Text(text)
            .font(metrics.font(10, weight: .semibold))
            .foregroundStyle(token.foregroundColor)
            .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s1))
            .padding(.vertical, 2)
            .background(token.backgroundColor, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    // MARK: - History Card

    private var historyCard: some View {
        let cardRadius = metrics.corner(MiniBoxTheme.Radius.card)
        return VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s2)) {
            Text("Histórico recente")
                .font(metrics.font(.headline))
                .foregroundStyle(MiniBoxTheme.Obsidian.ink)

            VStack(spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                ForEach(store.history.prefix(5)) { entry in
                    historyRow(entry)
                }
            }
            .padding(metrics.space(MiniBoxTheme.Space.s3))
            .background(
                surfaceFill,
                in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .strokeBorder(MiniBoxTheme.Obsidian.line, lineWidth: 0.8)
            )
        }
    }

    // MARK: - Scanning Placeholder

    private func historyRow(_ entry: DiskSweepHistoryEntry) -> some View {
        HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
            Text(entry.mode == .automatic ? "Automática" : "Manual")
                .font(metrics.font(11, weight: .semibold))
                .foregroundStyle(entry.mode == .automatic ? MiniBoxTheme.signalGreen : MiniBoxTheme.PlaceAccent.snapshot.color)
            Text(DiskSweepFormatter.relativeDate(entry.timestamp))
                .font(metrics.font(.caption))
                .foregroundStyle(MiniBoxTheme.Obsidian.faint)
            Text("· \(entry.targetTitles.joined(separator: ", "))")
                .font(metrics.font(.caption))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                .lineLimit(1)
            Spacer()
            Text("+\(DiskSweepFormatter.bytes(entry.bytesFreed))")
                .font(metrics.font(11, weight: .semibold, design: .monospaced))
                .foregroundStyle(MiniBoxTheme.signalGreen)
        }
    }

    private var scanningPlaceholder: some View {
        HStack(spacing: metrics.space(MiniBoxTheme.Space.s3)) {
            ProgressView()
                .controlSize(.small)
            Text("Medindo caches, builds em worktrees, modelos locais e backups…")
                .font(metrics.font(.body))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(metrics.space(MiniBoxTheme.Space.s4))
        .background(
            surfaceFill,
            in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
        )
    }

    // MARK: - Bottom Action Dock (Always Visible)

    private var bottomActionDock: some View {
        let primaryToken = MiniBoxTheme.actionToken(for: .primaryMint)
        let secondaryToken = MiniBoxTheme.actionToken(for: .secondary)
        let destructiveToken = MiniBoxTheme.actionToken(for: .destructiveSolid)
        let btnRadius = metrics.corner(MiniBoxTheme.Radius.control)

        return VStack(spacing: 0) {
            Rectangle()
                .fill(isGlass ? MiniBoxTheme.GlassShell.hairline : MiniBoxTheme.Obsidian.line)
                .frame(height: 1)

            HStack(spacing: metrics.space(MiniBoxTheme.Space.s3)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(confirmingClean ? "Confirmar remoção permanente dos selecionados?" : "Selecionados para limpeza")
                        .font(metrics.font(11, weight: .medium))
                        .foregroundStyle(confirmingClean ? MiniBoxTheme.signalAmber : MiniBoxTheme.Obsidian.faint)
                    Text(DiskSweepFormatter.bytes(store.selectedBytes))
                        .font(metrics.font(15, weight: .bold, design: .monospaced))
                        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                        .contentTransition(.numericText())
                }

                Spacer()

                if confirmingClean {
                    Button {
                        withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.fade) {
                            confirmingClean = false
                        }
                    } label: {
                        Text("Cancelar")
                            .font(metrics.font(13, weight: .semibold))
                            .foregroundStyle(secondaryToken.foregroundColor)
                            .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s3))
                            .frame(minHeight: metrics.controlHeight(32))
                            .background(secondaryToken.backgroundColor, in: RoundedRectangle(cornerRadius: btnRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        confirmingClean = false
                        store.cleanSelected()
                    } label: {
                        HStack(spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                            Image(systemName: "sparkles")
                            Text("Confirmar limpeza (\(DiskSweepFormatter.bytes(store.selectedBytes)))")
                        }
                        .font(metrics.font(13, weight: .semibold))
                        .foregroundStyle(destructiveToken.foregroundColor)
                        .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s4))
                        .frame(minHeight: metrics.controlHeight(32))
                        .background(destructiveToken.backgroundColor, in: RoundedRectangle(cornerRadius: btnRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        store.selectOnlySafe()
                    } label: {
                        Text("Só seguros")
                            .font(metrics.font(13, weight: .medium))
                            .foregroundStyle(secondaryToken.foregroundColor)
                            .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s3))
                            .frame(minHeight: metrics.controlHeight(32))
                            .background(secondaryToken.backgroundColor, in: RoundedRectangle(cornerRadius: btnRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isCleaning)

                    Button {
                        withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.fade) {
                            confirmingClean = true
                        }
                    } label: {
                        HStack(spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                            if store.isCleaning {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "sparkles")
                            }
                            Text(store.isCleaning ? "Limpando…" : "Limpar selecionados")
                        }
                        .font(metrics.font(13, weight: .semibold))
                        .foregroundStyle(primaryToken.foregroundColor)
                        .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s4))
                        .frame(minHeight: metrics.controlHeight(32))
                        .background(primaryToken.backgroundColor, in: RoundedRectangle(cornerRadius: btnRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isCleaning || store.selectedBytes <= 0)
                    .opacity((store.isCleaning || store.selectedBytes <= 0) ? 0.45 : 1)
                }
            }
            .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s4))
            .padding(.vertical, metrics.space(MiniBoxTheme.Space.s3))
        }
        .background(MiniBoxGlassAwareFill(solid: MiniBoxTheme.Obsidian.void, glass: MiniBoxTheme.GlassShell.card))
    }

    private var surfaceFill: MiniBoxGlassAwareFill {
        MiniBoxGlassAwareFill(solid: MiniBoxTheme.Obsidian.elevated, glass: MiniBoxTheme.GlassShell.card)
    }
}
