import MiniBoxCore
import SwiftUI

/// Seamless, single-canvas "Saúde do Mac" built natively in Veto Glass with progressive disclosure:
/// - Level 0 (0 clicks): One quiet bar, plain-Portuguese diagnosis, and a 4-metric editorial hairline strip.
/// - Level 1 (Immediate relief): Only surfaced when actionable (booted simulators, safe caches ready to sweep).
/// - Level 2 (Progressive disclosure): Calm glass sections (Disco, Processos e Builds, Automação, Histórico)
///   that summarize themselves in one line while collapsed and expand smoothly on click.
public struct DiskSweepMainView: View {
    @Bindable var store: DiskSweepStore
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private typealias Glass = MiniBoxTheme.VetoGlass

    @State private var openSections: Set<DisclosureSection> = [.disk]
    @State private var expandedTargetIDs: Set<String> = []
    @State private var showInspectOnly = false
    @State private var confirmingClean = false
    @State private var confirmingKillBuildPID: Int32?
    @State private var sortProcessesByCPU = true
    @State private var hoveredRowID: String?

    private enum DisclosureSection: String, Hashable {
        case disk
        case processes
        case automation
        case history
    }

    public init(store: DiskSweepStore = .shared) {
        self.store = store
    }

    private var motion: Animation? {
        reduceMotion ? nil : MiniBoxTheme.Motion.settle
    }

    private var popMotion: Animation? {
        reduceMotion ? nil : MiniBoxTheme.Motion.pop
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar

            ScrollView {
                VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s5)) {
                    heroOverview
                    actionableNowStrip
                    disclosureStack
                }
                .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s5))
                .padding(.top, metrics.space(MiniBoxTheme.Space.s4))
                .padding(.bottom, metrics.space(MiniBoxTheme.Space.s6))
            }
            .scrollIndicators(.hidden)
        }
        .frame(minWidth: 680, minHeight: 520)
        .foregroundStyle(Glass.primary)
        .environment(\.colorScheme, .dark)
        .onAppear {
            syncInitialSection()
            store.refreshVolume()
            store.refreshPulse()
            if store.results.isEmpty && !store.isScanning {
                store.scan()
            }
        }
        .onChange(of: store.activeTab) { _, tab in
            withAnimation(motion) {
                if tab == .system {
                    openSections.insert(.processes)
                } else {
                    openSections.insert(.disk)
                }
            }
        }
        .onExitCommand {
            if confirmingClean { confirmingClean = false }
            if confirmingKillBuildPID != nil { confirmingKillBuildPID = nil }
        }
    }

    private func syncInitialSection() {
        if store.activeTab == .system {
            openSections = [.processes]
        } else {
            openSections = [.disk]
        }
    }

    // MARK: - Single Top Bar (STYLE_GUIDE §6.2: one bar above the content, visible icon tools with hover)

    private var topBar: some View {
        MiniBoxPlaceBar(
            symbol: "internaldrive",
            name: "Saúde do Mac",
            phrase: "atualizado \(DiskSweepFormatter.relativeDate(store.systemPulse.capturedAt))",
            color: statusAccent
        ) {
            HStack(spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                MiniBoxBarButton(
                    icon: "doc.on.doc",
                    "Copiar relatório em Markdown",
                    color: Glass.secondary
                ) {
                    store.copyMarkdownReport()
                }

                MiniBoxBarButton(
                    icon: "dot.radiowaves.left.and.right",
                    "Enviar diagnóstico no Veto Radar",
                    color: MiniBoxTheme.PlaceAccent.radar.color
                ) {
                    store.sendReportToRadar()
                }

                MiniBoxBarButton(
                    icon: "arrow.clockwise",
                    store.isScanning || store.isRefreshingPulse ? "Atualizando…" : "Atualizar agora",
                    keycap: "⌘R",
                    color: Glass.secondary
                ) {
                    store.refreshPulse()
                    store.scan()
                }
                .disabled(store.isScanning || store.isRefreshingPulse || store.isCleaning)
                .keyboardShortcut("r", modifiers: .command)
            }
        }
    }

    // MARK: - Level 0: Editorial Hero + Seamless 4-Metric Hairline Strip (zero box-inside-box)

    private var heroOverview: some View {
        VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s4)) {
            VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                    statusChip(store.topBarBadge.health)
                    if store.isScanning {
                        HStack(spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                            ProgressView().controlSize(.mini)
                            Text("Escaneando \(store.scannedCount)/\(store.totalTargetCount)…")
                                .font(metrics.font(.caption))
                                .foregroundStyle(Glass.tertiary)
                        }
                    } else if store.isCleaning {
                        HStack(spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                            ProgressView().controlSize(.mini)
                            Text("Limpando disco…")
                                .font(metrics.font(.caption))
                                .foregroundStyle(Glass.amber)
                        }
                    }
                }

                Text(heroSentence)
                    .font(metrics.font(18, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(Glass.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            editorialMetricStrip
            diskHairlineGauge
        }
        .padding(metrics.space(MiniBoxTheme.Space.s4))
        .background(glassCardSurface)
    }

    private var heroSentence: String {
        let pulse = store.systemPulse
        let free = DiskSweepFormatter.bytes(store.volume.availableBytes)
        var issues: [String] = []
        if store.health != .healthy {
            issues.append("apenas \(free) livres")
        }
        if !pulse.bootedSimulators.isEmpty {
            let n = pulse.bootedSimulators.count
            issues.append(n == 1 ? "1 simulador ligado" : "\(n) simuladores ligados")
        }
        if pulse.swapUsedGB >= 8 {
            issues.append("\(DiskSweepFormatter.bytes(pulse.swapUsedBytes)) em swap")
        }
        if store.safeReclaimableBytes >= 200 * 1024 * 1024 {
            issues.append("\(DiskSweepFormatter.bytes(store.safeReclaimableBytes)) seguros para limpar")
        }
        if issues.isEmpty {
            return "M4 tranquilo — \(free) livres no SSD, zero simuladores sobrando e caches sob controle."
        }
        return "Atenção no M4: " + issues.joined(separator: ", ") + "."
    }

    /// Veto editorial metric strip (mirrors `TickerMetricHighlights`): crisp numerals + 0.5pt vertical hairlines.
    private var editorialMetricStrip: some View {
        let pulse = store.systemPulse
        return HStack(spacing: metrics.space(MiniBoxTheme.Space.s4)) {
            editorialMetric(
                value: DiskSweepFormatter.bytes(store.volume.availableBytes),
                label: "livres de \(DiskSweepFormatter.bytes(store.volume.totalBytes))",
                color: store.health == .healthy ? Glass.metric : (store.health == .attention ? Glass.amber : MiniBoxTheme.signalRed)
            )

            hairlineDivider

            editorialMetric(
                value: DiskSweepFormatter.bytes(pulse.swapUsedBytes),
                label: "swap · \(pulse.memoryFreePercent)% RAM livre",
                color: pulse.swapUsedGB >= 14 ? MiniBoxTheme.signalRed : (pulse.swapUsedGB >= 8 ? Glass.amber : Glass.metric)
            )

            hairlineDivider

            editorialMetric(
                value: String(format: "%.0f", pulse.load1m),
                label: "load · \(pulse.cpuCoreCount) cores · \(pulse.thermal.label)",
                color: pulse.loadRatio >= 4 ? MiniBoxTheme.signalRed : (pulse.loadRatio >= 2 ? Glass.amber : Glass.primary)
            )

            hairlineDivider

            editorialMetric(
                value: "\(pulse.bootedSimulators.count)",
                label: pulse.bootedSimulators.count == 1 ? "simulador · \(pulse.totalProcessCount) procs" : "simuladores · \(pulse.totalProcessCount) procs",
                color: pulse.bootedSimulators.count >= 2 ? Glass.amber : Glass.metric
            )
        }
    }

    private func editorialMetric(value: String, label: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(metrics.font(24, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .contentTransition(.numericText())
            Text(label)
                .font(metrics.font(.caption))
                .foregroundStyle(Glass.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(Glass.hairline)
            .frame(width: 0.5, height: metrics.space(36))
    }

    /// Razor-thin 5pt storage ribbon underneath the metrics (solid used + mint reclaimable + remaining free).
    private var diskHairlineGauge: some View {
        let total = max(1, Double(store.volume.totalBytes))
        let usedRatio = min(1, max(0, Double(store.volume.usedBytes) / total))
        let reclaimableRatio = min(usedRatio, max(0, Double(store.safeReclaimableBytes) / total))
        let solidUsedRatio = max(0, usedRatio - reclaimableRatio)
        let pct = Int((usedRatio * 100).rounded())

        return VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s1)) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    HStack(spacing: 1) {
                        Capsule()
                            .fill(store.health == .critical ? MiniBoxTheme.signalRed : (store.health == .attention ? Glass.amber : Glass.secondary.opacity(0.75)))
                            .frame(width: max(4, width * solidUsedRatio))
                        if reclaimableRatio > 0 {
                            Capsule()
                                .fill(Glass.metric)
                                .frame(width: max(6, width * reclaimableRatio))
                        }
                    }
                }
            }
            .frame(height: 5)

            HStack(spacing: metrics.space(MiniBoxTheme.Space.s3)) {
                Text("\(pct)% do SSD ocupado")
                    .font(metrics.font(.caption))
                    .foregroundStyle(Glass.tertiary)
                if store.safeReclaimableBytes > 0 {
                    Text("· \(DiskSweepFormatter.bytes(store.safeReclaimableBytes)) recuperáveis com segurança")
                        .font(metrics.font(11, weight: .medium))
                        .foregroundStyle(Glass.metric)
                }
                Spacer()
                if store.totalReclaimedEverBytes > 0 {
                    Text("Já liberados \(DiskSweepFormatter.bytes(store.totalReclaimedEverBytes))")
                        .font(metrics.font(.caption))
                        .foregroundStyle(Glass.tertiary)
                }
            }
        }
    }

    // MARK: - Level 1: "Precisa de você agora" (Only shown when real 1-click actions exist)

    @ViewBuilder
    private var actionableNowStrip: some View {
        let sims = store.systemPulse.bootedSimulators
        let hasCleanable = store.safeReclaimableBytes >= 20 * 1024 * 1024
        let hasActions = !sims.isEmpty || hasCleanable

        if hasActions {
            VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                Text("AÇÕES RÁPIDAS")
                    .font(metrics.font(10, weight: .semibold))
                    .tracking(0.9)
                    .foregroundStyle(Glass.amber)
                    .padding(.leading, metrics.space(MiniBoxTheme.Space.s1))

                VStack(spacing: 0) {
                    if !sims.isEmpty {
                        quickActionRow(
                            edgeColor: Glass.edge,
                            symbol: "apps.iphone",
                            title: sims.count == 1
                                ? "1 simulador ligado (\(sims[0].name))"
                                : "\(sims.count) simuladores ligados consumindo RAM e swap",
                            subtitle: sims.map(\.name).joined(separator: " · "),
                            primaryTitle: store.isShuttingDownAllSimulators ? "Desligando…" : (sims.count == 1 ? "Desligar" : "Desligar todos"),
                            primaryDisabled: store.isShuttingDownAllSimulators
                        ) {
                            store.shutdownAllSimulators()
                        }
                    }

                    if !sims.isEmpty && hasCleanable {
                        Rectangle().fill(Glass.hairline.opacity(0.45)).frame(height: 1)
                    }

                    if hasCleanable {
                        if confirmingClean {
                            confirmCleanRow
                        } else {
                            quickActionRow(
                                edgeColor: Glass.metric,
                                symbol: "sparkles",
                                title: "\(DiskSweepFormatter.bytes(store.safeReclaimableBytes)) em caches e builds inativos prontos para limpar",
                                subtitle: "Apenas caches regeneráveis e builds parados há 2h+ (protege worktrees ativas)",
                                primaryTitle: store.isCleaning ? "Limpando…" : "Limpar seguros",
                                primaryDisabled: store.isCleaning
                            ) {
                                withAnimation(popMotion) { confirmingClean = true }
                            }
                        }
                    }
                }
                .background(glassCardSurface)
            }
        }
    }

    private func quickActionRow(
        edgeColor: Color,
        symbol: String,
        title: String,
        subtitle: String,
        primaryTitle: String,
        primaryDisabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: metrics.space(MiniBoxTheme.Space.s3)) {
            RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small), style: .continuous)
                .fill(edgeColor)
                .frame(width: 2.5, height: metrics.space(28))

            Image(systemName: symbol)
                .font(.system(size: metrics.icon(15), weight: .semibold))
                .foregroundStyle(edgeColor)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(metrics.font(13.5, weight: .semibold))
                    .foregroundStyle(Glass.primary)
                Text(subtitle)
                    .font(metrics.font(.caption))
                    .foregroundStyle(Glass.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: metrics.space(MiniBoxTheme.Space.s3))

            vetoCapsuleButton(primaryTitle, isPrimary: true, disabled: primaryDisabled, action: action)
        }
        .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s4))
        .padding(.vertical, metrics.space(MiniBoxTheme.Space.s3))
    }

    private var confirmCleanRow: some View {
        HStack(spacing: metrics.space(MiniBoxTheme.Space.s3)) {
            RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small), style: .continuous)
                .fill(Glass.amber)
                .frame(width: 2.5, height: metrics.space(28))

            VStack(alignment: .leading, spacing: 2) {
                Text("Confirmar limpeza de \(DiskSweepFormatter.bytes(store.selectedBytes > 0 ? store.selectedBytes : store.safeReclaimableBytes))?")
                    .font(metrics.font(13.5, weight: .semibold))
                    .foregroundStyle(Glass.amber)
                Text("Remove apenas os itens selecionados. Downloads antigos vão para o Lixo.")
                    .font(metrics.font(.caption))
                    .foregroundStyle(Glass.tertiary)
            }

            Spacer()

            vetoCapsuleButton("Cancelar", isPrimary: false) {
                withAnimation(popMotion) { confirmingClean = false }
            }
            vetoCapsuleButton("Confirmar", isPrimary: true, isDestructive: true) {
                confirmingClean = false
                if store.selectedBytes > 0 {
                    store.cleanSelected()
                } else {
                    store.cleanSafeNow(mode: .manual)
                }
            }
        }
        .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s4))
        .padding(.vertical, metrics.space(MiniBoxTheme.Space.s3))
    }

    // MARK: - Level 2: Progressive Disclosure Stack

    private var disclosureStack: some View {
        VStack(spacing: metrics.space(MiniBoxTheme.Space.s3)) {
            disclosureSection(
                id: .disk,
                symbol: "internaldrive",
                title: "Armazenamento e limpeza",
                summary: diskSectionSummary,
                accent: Glass.metric
            ) {
                diskSectionContent
            }

            disclosureSection(
                id: .processes,
                symbol: "cpu",
                title: "Processos, simuladores e builds do M4",
                summary: processesSectionSummary,
                accent: store.systemPulse.health == .healthy ? Glass.secondary : Glass.amber
            ) {
                processesSectionContent
            }

            disclosureSection(
                id: .automation,
                symbol: "shield.checkered",
                title: "Automação e Veto Radar",
                summary: automationSectionSummary,
                accent: store.autoCleanEnabled ? MiniBoxTheme.signalGreen : Glass.tertiary,
                trailingAccessory: {
                    Toggle("", isOn: $store.autoCleanEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .accessibilityLabel("Ativar limpeza automática")
                }
            ) {
                automationSectionContent
            }

            if !store.history.isEmpty {
                disclosureSection(
                    id: .history,
                    symbol: "clock.arrow.circlepath",
                    title: "Histórico de limpezas",
                    summary: "\(store.history.count) execuções · \(DiskSweepFormatter.bytes(store.totalReclaimedEverBytes)) liberados no total",
                    accent: Glass.tertiary
                ) {
                    historySectionContent
                }
            }
        }
    }

    private func disclosureSection<Content: View, Trailing: View>(
        id: DisclosureSection,
        symbol: String,
        title: String,
        summary: String,
        accent: Color,
        @ViewBuilder trailingAccessory: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let isOpen = openSections.contains(id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: metrics.space(MiniBoxTheme.Space.s3)) {
                Button {
                    withAnimation(motion) {
                        if isOpen { openSections.remove(id) } else { openSections.insert(id) }
                    }
                } label: {
                    HStack(spacing: metrics.space(MiniBoxTheme.Space.s3)) {
                        Image(systemName: symbol)
                            .font(.system(size: metrics.icon(14), weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(title)
                                .font(metrics.font(14, weight: .semibold))
                                .foregroundStyle(Glass.primary)
                            Text(summary)
                                .font(metrics.font(.caption))
                                .foregroundStyle(Glass.tertiary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: metrics.space(MiniBoxTheme.Space.s2))

                        Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                            .font(.system(size: metrics.icon(11), weight: .semibold))
                            .foregroundStyle(Glass.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                trailingAccessory()
            }
            .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s4))
            .padding(.vertical, metrics.space(MiniBoxTheme.Space.s3))

            if isOpen {
                Rectangle()
                    .fill(Glass.hairline.opacity(0.45))
                    .frame(height: 1)
                    .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s4))

                content()
                    .padding(metrics.space(MiniBoxTheme.Space.s4))
                    .transition(.opacity)
            }
        }
        .background(glassCardSurface)
    }

    private func disclosureSection<Content: View>(
        id: DisclosureSection,
        symbol: String,
        title: String,
        summary: String,
        accent: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        disclosureSection(
            id: id,
            symbol: symbol,
            title: title,
            summary: summary,
            accent: accent,
            trailingAccessory: { EmptyView() },
            content: content
        )
    }

    // MARK: - Section Summaries

    private var diskSectionSummary: String {
        let safe = DiskSweepFormatter.bytes(store.safeReclaimableBytes)
        let reviewTotal = store.reviewResults.reduce(Int64(0)) { $0 + $1.totalBytes }
        let inspectTotal = store.inspectResults.reduce(Int64(0)) { $0 + $1.totalBytes }
        return "\(safe) seguros · \(DiskSweepFormatter.bytes(reviewTotal)) p/ revisar · \(DiskSweepFormatter.bytes(inspectTotal)) só leitura"
    }

    private var processesSectionSummary: String {
        let pulse = store.systemPulse
        var parts: [String] = []
        if let top = pulse.topByCPU.first {
            parts.append("\(top.count)× \(top.name) (\(String(format: "%.0f%%", top.totalCPUPercent)))")
        }
        if !pulse.activeBuilds.isEmpty {
            parts.append(pulse.activeBuilds.count == 1 ? "1 build Swift" : "\(pulse.activeBuilds.count) builds Swift")
        }
        parts.append("\(pulse.totalProcessCount) processos")
        return parts.joined(separator: " · ")
    }

    private var automationSectionSummary: String {
        let auto = store.autoCleanEnabled ? "Auto-limpeza \(store.schedule.title)" : "Auto-limpeza desligada"
        let radar = store.radarReportsEnabled ? "Radar ativo" : "Radar desligado"
        return "\(auto) · \(radar) · gatilho < \(store.lowDiskThresholdGB) GB"
    }

    // MARK: - Section 1 Content: Disk (Progressive Disclosure)

    private var diskSectionContent: some View {
        let safeItems = store.safeResults
        let reviewItems = store.reviewResults
        let inspectItems = store.inspectResults

        return VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s4)) {
            if safeItems.isEmpty && store.isScanning {
                HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                    ProgressView().controlSize(.small)
                    Text("Escaneando categorias de disco em paralelo…")
                        .font(metrics.font(.callout))
                        .foregroundStyle(Glass.secondary)
                }
            } else {
                // Safe & review cleanable rows
                VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                    HStack {
                        Text("SEGUROS PARA LIMPAR")
                            .font(metrics.font(10, weight: .semibold))
                            .tracking(0.8)
                            .foregroundStyle(Glass.metric)
                        Spacer()
                        if store.selectedBytes > 0 {
                            Button {
                                withAnimation(popMotion) { confirmingClean = true }
                            } label: {
                                Text("Limpar selecionados (\(DiskSweepFormatter.bytes(store.selectedBytes)))")
                                    .font(metrics.font(11.5, weight: .semibold))
                                    .foregroundStyle(Glass.metric)
                            }
                            .buttonStyle(.plain)
                            .disabled(store.isCleaning)
                        }
                    }
                    .padding(.bottom, metrics.space(MiniBoxTheme.Space.s1))

                    ForEach(safeItems) { result in
                        diskTargetRow(result)
                    }
                }

                if !reviewItems.isEmpty {
                    VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                        Text("REVISAR ANTES DE LIMPAR")
                            .font(metrics.font(10, weight: .semibold))
                            .tracking(0.8)
                            .foregroundStyle(Glass.amber)
                            .padding(.bottom, metrics.space(MiniBoxTheme.Space.s1))

                        ForEach(reviewItems) { result in
                            diskTargetRow(result)
                        }
                    }
                }

                // Read-only hogs tucked cleanly behind a progressive toggle unless opened
                if !inspectItems.isEmpty {
                    let inspectTotal = inspectItems.reduce(Int64(0)) { $0 + $1.totalBytes }
                    VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                        Button {
                            withAnimation(motion) { showInspectOnly.toggle() }
                        } label: {
                            HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                                Image(systemName: showInspectOnly ? "chevron.down" : "chevron.right")
                                    .font(.system(size: metrics.icon(10), weight: .semibold))
                                    .foregroundStyle(Glass.tertiary)
                                Text("ONDE ESTÁ O RESTO (SÓ LEITURA) · \(DiskSweepFormatter.bytes(inspectTotal))")
                                    .font(metrics.font(10, weight: .semibold))
                                    .tracking(0.8)
                                    .foregroundStyle(Glass.tertiary)
                                Spacer()
                                Text(showInspectOnly ? "Ocultar" : "Mostrar \(inspectItems.count) pastas")
                                    .font(metrics.font(.caption))
                                    .foregroundStyle(Glass.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if showInspectOnly {
                            ForEach(inspectItems) { result in
                                diskTargetRow(result)
                            }
                            .transition(.opacity)
                        }
                    }
                }
            }
        }
    }

    private func diskTargetRow(_ result: DiskSweepTargetResult) -> some View {
        let isInspect = result.target.safety == .inspectOnly
        let isSelected = !isInspect && store.selectedTargetIDs.contains(result.id)
        let isExpanded = expandedTargetIDs.contains(result.id)
        let isHovering = hoveredRowID == result.id
        let rowRadius = metrics.corner(MiniBoxTheme.Radius.control)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                if !isInspect {
                    Button {
                        withAnimation(popMotion) { store.toggleSelection(result.id) }
                    } label: {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: metrics.icon(15), weight: .medium))
                            .foregroundStyle(isSelected ? Glass.metric : Glass.tertiary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .miniBoxIconLabel(name: isSelected ? "Desmarcar \(result.target.title)" : "Marcar \(result.target.title)", side: .bottom)
                } else {
                    Image(systemName: result.target.symbolName)
                        .font(.system(size: metrics.icon(13), weight: .medium))
                        .foregroundStyle(Glass.tertiary)
                        .frame(width: 24, height: 24)
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                        Text(result.target.title)
                            .font(metrics.font(13, weight: .medium))
                            .foregroundStyle(result.totalBytes > 0 ? Glass.primary : Glass.tertiary)
                        if result.target.deletionMode == .trash {
                            Text("Lixo")
                                .font(metrics.font(10, weight: .semibold))
                                .foregroundStyle(Glass.amber)
                        }
                    }
                    if isHovering || isExpanded || result.warning != nil {
                        Text(result.warning ?? result.target.detail)
                            .font(metrics.font(.caption))
                            .foregroundStyle(result.warning != nil ? Glass.amber : Glass.tertiary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: metrics.space(MiniBoxTheme.Space.s2))

                if let firstPath = result.items.first?.path, (isHovering || isInspect) {
                    Button {
                        store.revealInFinder(path: firstPath)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: metrics.icon(12), weight: .medium))
                            .foregroundStyle(Glass.secondary)
                            .frame(width: 26, height: 26)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .miniBoxIconLabel(name: "Abrir no Finder", side: .bottom)
                }

                Text(DiskSweepFormatter.bytes(result.totalBytes))
                    .font(metrics.font(12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(result.totalBytes > 0 ? (isInspect ? Glass.secondary : Glass.metric) : Glass.tertiary)
                    .frame(minWidth: 68, alignment: .trailing)

                if !result.items.isEmpty {
                    Button {
                        withAnimation(motion) {
                            if isExpanded { expandedTargetIDs.remove(result.id) } else { expandedTargetIDs.insert(result.id) }
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: metrics.icon(10), weight: .semibold))
                            .foregroundStyle(Glass.tertiary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .miniBoxIconLabel(name: isExpanded ? "Recolher detalhes" : "Ver pastas encontradas", side: .bottom)
                }
            }
            .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s2))
            .padding(.vertical, metrics.space(6))
            .background(
                RoundedRectangle(cornerRadius: rowRadius, style: .continuous)
                    .fill(isHovering ? Color.white.opacity(0.06) : Color.clear)
            )
            .onHover { inside in
                withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.hover) {
                    hoveredRowID = inside ? result.id : (hoveredRowID == result.id ? nil : hoveredRowID)
                }
            }

            if isExpanded && !result.items.isEmpty {
                VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                    ForEach(result.items.prefix(8)) { item in
                        HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                            Text(item.displayName)
                                .font(metrics.font(11, design: .monospaced))
                                .foregroundStyle(Glass.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(DiskSweepFormatter.bytes(item.bytes))
                                .font(metrics.font(11, weight: .medium, design: .monospaced))
                                .foregroundStyle(Glass.tertiary)
                            Button {
                                store.revealInFinder(path: item.path)
                            } label: {
                                Text("Finder")
                                    .font(metrics.font(11, weight: .medium))
                                    .foregroundStyle(Glass.metric)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if result.items.count > 8 {
                        Text("+ \(result.items.count - 8) itens adicionais")
                            .font(metrics.font(.caption))
                            .foregroundStyle(Glass.tertiary)
                    }
                }
                .padding(.leading, metrics.space(MiniBoxTheme.Space.s5))
                .padding(.trailing, metrics.space(MiniBoxTheme.Space.s3))
                .padding(.vertical, metrics.space(MiniBoxTheme.Space.s2))
            }
        }
    }

    // MARK: - Section 2 Content: M4 Processes, Simulators & Active Builds

    private var processesSectionContent: some View {
        let pulse = store.systemPulse
        let groups = sortProcessesByCPU ? pulse.topByCPU : pulse.topByMemory

        return VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s4)) {
            if !pulse.bootedSimulators.isEmpty {
                VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                    HStack {
                        Text("SIMULADORES LIGADOS (\(pulse.bootedSimulators.count))")
                            .font(metrics.font(10, weight: .semibold))
                            .tracking(0.8)
                            .foregroundStyle(Glass.amber)
                        Spacer()
                        vetoCapsuleButton(
                            store.isShuttingDownAllSimulators ? "Desligando…" : "Desligar todos",
                            isPrimary: false,
                            isDestructive: true,
                            disabled: store.isShuttingDownAllSimulators
                        ) {
                            store.shutdownAllSimulators()
                        }
                    }

                    ForEach(pulse.bootedSimulators) { sim in
                        HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                            Image(systemName: "iphone")
                                .font(.system(size: metrics.icon(13), weight: .medium))
                                .foregroundStyle(Glass.amber)
                            Text(sim.name)
                                .font(metrics.font(13, weight: .medium))
                                .foregroundStyle(Glass.primary)
                            Text("· \(sim.runtime)")
                                .font(metrics.font(.caption))
                                .foregroundStyle(Glass.tertiary)
                            Spacer()
                            vetoCapsuleButton(
                                store.busySimulatorUDIDs.contains(sim.udid) ? "Desligando…" : "Desligar",
                                isPrimary: false,
                                disabled: store.busySimulatorUDIDs.contains(sim.udid)
                            ) {
                                store.shutdownSimulator(sim)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            if !pulse.activeBuilds.isEmpty {
                VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                    Text("BUILDS SWIFT ATIVOS (\(pulse.activeBuilds.count))")
                        .font(metrics.font(10, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(Glass.metric)

                    ForEach(pulse.activeBuilds) { build in
                        HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                            Image(systemName: "hammer")
                                .font(.system(size: metrics.icon(12), weight: .semibold))
                                .foregroundStyle(Glass.metric)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(build.tool) · \(build.workspaceLabel)")
                                    .font(metrics.font(12.5, weight: .medium))
                                    .foregroundStyle(Glass.primary)
                                    .lineLimit(1)
                                Text("PID \(build.pid) · rodando há \(build.elapsed)")
                                    .font(metrics.font(11, design: .monospaced))
                                    .foregroundStyle(Glass.tertiary)
                            }
                            Spacer()
                            if confirmingKillBuildPID == build.pid {
                                vetoCapsuleButton("Cancelar", isPrimary: false) {
                                    confirmingKillBuildPID = nil
                                }
                                vetoCapsuleButton("Encerrar", isPrimary: true, isDestructive: true) {
                                    confirmingKillBuildPID = nil
                                    store.terminateBuild(build)
                                }
                            } else {
                                vetoCapsuleButton("Encerrar", isPrimary: false) {
                                    confirmingKillBuildPID = build.pid
                                }
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                HStack {
                    Text("MAIORES CONSUMIDORES")
                        .font(metrics.font(10, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(Glass.tertiary)
                    Spacer()
                    glassSegmentPicker(
                        options: [("CPU", true), ("RAM", false)],
                        selection: sortProcessesByCPU
                    ) { choice in
                        withAnimation(popMotion) { sortProcessesByCPU = choice }
                    }
                }

                ForEach(groups.prefix(6)) { group in
                    HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                        Text("\(group.count)×")
                            .font(metrics.font(11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Glass.tertiary)
                            .frame(width: 36, alignment: .trailing)
                        Text(group.name)
                            .font(metrics.font(13, weight: .medium))
                            .foregroundStyle(Glass.primary)
                            .lineLimit(1)
                        Spacer()
                        Text(String(format: "%.0f%% CPU", group.totalCPUPercent))
                            .font(metrics.font(12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(group.totalCPUPercent >= 100 ? Glass.amber : Glass.secondary)
                            .frame(width: 82, alignment: .trailing)
                        Text(DiskSweepFormatter.bytes(group.totalMemoryBytes))
                            .font(metrics.font(12, weight: .medium, design: .monospaced))
                            .foregroundStyle(Glass.metric)
                            .frame(width: 72, alignment: .trailing)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    // MARK: - Section 3 Content: Automation & Veto Radar

    private var automationSectionContent: some View {
        VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s3)) {
            HStack(spacing: metrics.space(MiniBoxTheme.Space.s3)) {
                VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                    Text("Frequência da limpeza segura")
                        .font(metrics.font(.caption))
                        .foregroundStyle(Glass.tertiary)
                    glassSegmentPicker(
                        options: DiskSweepSchedule.allCases.map { ($0.title, $0) },
                        selection: store.schedule
                    ) { choice in
                        withAnimation(popMotion) { store.schedule = choice }
                    }
                }

                Spacer()

                VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s1)) {
                    Text("Alertar / limpar abaixo de")
                        .font(metrics.font(.caption))
                        .foregroundStyle(Glass.tertiary)
                    glassSegmentPicker(
                        options: [(title: "30 GB", value: 30), (title: "50 GB", value: 50), (title: "80 GB", value: 80)].map { ($0.title, $0.value) },
                        selection: store.lowDiskThresholdGB
                    ) { choice in
                        withAnimation(popMotion) { store.lowDiskThresholdGB = choice }
                    }
                }
            }

            Rectangle().fill(Glass.hairline.opacity(0.45)).frame(height: 1)

            HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: metrics.icon(13), weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.PlaceAccent.radar.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Relatórios e alertas no Veto Radar")
                        .font(metrics.font(13, weight: .medium))
                        .foregroundStyle(Glass.primary)
                    Text("Posta recibo de limpeza automática e alerta quando disco, swap ou simuladores apertarem (cooldown 2h).")
                        .font(metrics.font(.caption))
                        .foregroundStyle(Glass.tertiary)
                }
                Spacer()
                Toggle("", isOn: $store.radarReportsEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
        }
    }

    // MARK: - Section 4 Content: Recent History

    private var historySectionContent: some View {
        VStack(alignment: .leading, spacing: metrics.space(MiniBoxTheme.Space.s2)) {
            ForEach(store.history.prefix(6)) { entry in
                HStack(spacing: metrics.space(MiniBoxTheme.Space.s2)) {
                    Text(entry.mode == .automatic ? "Automática" : "Manual")
                        .font(metrics.font(11, weight: .semibold))
                        .foregroundStyle(entry.mode == .automatic ? Glass.metric : Glass.secondary)
                    Text(DiskSweepFormatter.relativeDate(entry.timestamp))
                        .font(metrics.font(.caption))
                        .foregroundStyle(Glass.tertiary)
                    Text("· \(entry.targetTitles.joined(separator: ", "))")
                        .font(metrics.font(.caption))
                        .foregroundStyle(Glass.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text("+\(DiskSweepFormatter.bytes(entry.bytesFreed))")
                        .font(metrics.font(11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Glass.metric)
                }
            }
        }
    }

    // MARK: - Reusable Veto Glass Primitives

    private var statusAccent: Color {
        switch store.topBarBadge.health {
        case .healthy: Glass.metric
        case .attention: Glass.amber
        case .critical: MiniBoxTheme.signalRed
        }
    }

    private func statusChip(_ health: DiskVolumeSnapshot.Health) -> some View {
        let role: MiniBoxTheme.ActionRole = switch health {
        case .healthy: .positive
        case .attention: .warning
        case .critical: .destructive
        }
        let token = MiniBoxTheme.actionToken(for: role)
        return Text(health.label)
            .font(metrics.font(10.5, weight: .semibold))
            .foregroundStyle(token.foregroundColor)
            .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s2))
            .padding(.vertical, 3)
            .background(token.backgroundColor, in: Capsule())
            .overlay(Capsule().strokeBorder(token.borderColor, lineWidth: 0.75))
    }

    private var glassCardSurface: some View {
        let radius = metrics.corner(MiniBoxTheme.Radius.card)
        return RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Glass.surface)
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75)
            )
    }

    private func vetoCapsuleButton(
        _ title: String,
        isPrimary: Bool,
        isDestructive: Bool = false,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let destructiveToken = MiniBoxTheme.actionToken(for: .destructiveSolid)
        let primaryToken = MiniBoxTheme.actionToken(for: .primaryMint)

        return Button(action: action) {
            Text(title)
                .font(metrics.font(12, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(
                    isDestructive
                        ? destructiveToken.foregroundColor
                        : (isPrimary ? primaryToken.foregroundColor : Glass.primary)
                )
                .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s3))
                .frame(minHeight: metrics.controlHeight(28))
                .background {
                    if isDestructive {
                        Capsule().fill(destructiveToken.backgroundColor)
                    } else if isPrimary {
                        Capsule().fill(primaryToken.backgroundColor)
                    } else {
                        Capsule()
                            .fill(Glass.smoke)
                            .overlay(Capsule().strokeBorder(Glass.hairline.opacity(0.6), lineWidth: 0.6))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }

    /// Veto-style smoke capsule segmented picker (exact pattern from `TickerReadingLayers.modes`).
    private func glassSegmentPicker<T: Equatable>(
        options: [(String, T)],
        selection: T,
        onSelect: @escaping (T) -> Void
    ) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let selected = option.1 == selection
                Button { onSelect(option.1) } label: {
                    Text(option.0)
                        .font(metrics.font(11, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Glass.metric : Glass.secondary)
                        .padding(.horizontal, metrics.space(MiniBoxTheme.Space.s2))
                        .frame(minHeight: metrics.controlHeight(26))
                        .background(Color.white.opacity(selected ? 0.14 : 0), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Glass.smoke, in: Capsule())
        .overlay(Capsule().strokeBorder(Glass.hairline.opacity(0.55), lineWidth: 0.5))
    }
}
