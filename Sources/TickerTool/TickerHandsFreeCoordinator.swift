import Foundation
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Public Placement Bridge

/// Public Radar placement classification used by hands-free Z0 slot reconciliation.
/// Mirrors `TickerReader`'s internal `TickerPlacement` without modifying existing `TickerReader.swift`.
public enum TickerReaderPlacement: Int, Equatable, Hashable, Sendable {
    case needsYou
    case goodToKnow
    case filtered

    init(_ placement: TickerPlacement) {
        switch placement {
        case .needsYou: self = .needsYou
        case .goodToKnow: self = .goodToKnow
        case .filtered: self = .filtered
        }
    }
}

// MARK: - Voice-to-Lens Presentation Mapping

/// Concrete Radar/Veto presentation lens mapped from `VisualLensPerspective`.
public enum TickerLensPresentationTarget: String, Equatable, Codable, CaseIterable, Sendable {
    case bars
    case table
    case diff
    case compare
    case diagram
    case timeline
    case sentences
    case risks
    case theater
    case original

    public init(perspective: VisualLensPerspective) {
        switch perspective {
        case .bars: self = .bars
        case .table: self = .table
        case .diff: self = .diff
        case .compare: self = .compare
        case .diagram: self = .diagram
        case .timeline: self = .timeline
        case .sentences: self = .sentences
        case .risks: self = .risks
        case .theater: self = .theater
        case .original: self = .original
        }
    }

    /// Maps the requested visual lens to its nearest `VetoPresentation.Kind`, or `nil` for window/raw modes.
    public var vetoPresentationKind: VetoPresentation.Kind? {
        switch self {
        case .bars: return .metric
        case .table, .compare: return .compare
        case .diff, .diagram, .sentences: return .brief
        case .timeline: return .timeline
        case .risks: return .decision
        case .theater, .original: return nil
        }
    }

    public var displayLabel: String {
        switch self {
        case .bars: return "Métricas"
        case .table: return "Tabela"
        case .diff: return "Só o que mudou"
        case .compare: return "Comparação"
        case .diagram: return "Diagrama"
        case .timeline: return "Linha do tempo"
        case .sentences: return "Resumo curto"
        case .risks: return "Riscos"
        case .theater: return "Teatro"
        case .original: return "Original"
        }
    }

    public var symbolName: String {
        switch self {
        case .bars: return "chart.bar.fill"
        case .table: return "tablecells"
        case .diff: return "arrow.left.arrow.right"
        case .compare: return "rectangle.split.2x1"
        case .diagram: return "point.3.connected.trianglepath.dotted"
        case .timeline: return "list.number"
        case .sentences: return "text.alignleft"
        case .risks: return "exclamationmark.triangle"
        case .theater: return "arrow.up.left.and.arrow.down.right"
        case .original: return "doc.plaintext"
        }
    }
}

/// Resolved result of a voice-to-lens command bound to a specific `TickerItem`.
public struct VoiceLensResolution: Equatable, Sendable {
    public let perspective: VisualLensPerspective
    public let target: TickerLensPresentationTarget
    public let vetoKind: VetoPresentation.Kind?
    public let didRemember: Bool
    public let preferenceKey: PerspectivePreferenceKey
    public let displayLabel: String
    public let symbolName: String

    public init(
        perspective: VisualLensPerspective,
        didRemember: Bool,
        preferenceKey: PerspectivePreferenceKey
    ) {
        let target = TickerLensPresentationTarget(perspective: perspective)
        self.perspective = perspective
        self.target = target
        self.vetoKind = target.vetoPresentationKind
        self.didRemember = didRemember
        self.preferenceKey = preferenceKey
        self.displayLabel = target.displayLabel
        self.symbolName = target.symbolName
    }
}

// MARK: - Ticker Hands-Free Coordinator

/// Runtime coordinator for Q-05 Hands-Free Mastery in `TickerTool`:
/// - Persistent Z0 `Faixa` spatial slots (`FaixaSlotLedger`) so alerts never jump under the eye
/// - Voice-to-Lens reframing + `UserDefaults`-persisted preferred perspectives per `(source, reportKind)`
/// - Opt-in 6-second offline AudioBrief Whisper (`⌘⇧A`) with instant interruption
@MainActor
@Observable
public final class TickerHandsFreeCoordinator {
    /// Scoped preference key (Rule R06) for persisted per-agent visual perspectives.
    public static let preferredPerspectivesDefaultsKey = "minibox.ticker.preferredPerspectives"

    public let whisperPlayer: TickerAudioBriefWhisperPlayer
    public private(set) var faixaSnapshot: FaixaSlotSnapshot
    public private(set) var slotItemsByID: [String: TickerItem] = [:]
    public private(set) var slotPlacementsByID: [String: TickerReaderPlacement] = [:]
    public private(set) var activePerspectives: [UUID: VisualLensPerspective] = [:]
    public private(set) var lastVoiceResolution: VoiceLensResolution?

    @ObservationIgnored private var ledger: FaixaSlotLedger
    @ObservationIgnored private var perspectiveStore: PerspectiveMemoryStore
    @ObservationIgnored private let defaults: UserDefaults

    public init(
        defaults: UserDefaults = .standard,
        whisperPlayer: TickerAudioBriefWhisperPlayer = TickerAudioBriefWhisperPlayer(),
        maxSlots: Int = 5,
        cooldownSeconds: TimeInterval = 8.0
    ) {
        self.defaults = defaults
        self.whisperPlayer = whisperPlayer
        var initialLedger = FaixaSlotLedger(maxSlots: maxSlots, cooldownSeconds: cooldownSeconds)
        self.faixaSnapshot = initialLedger.update([], now: .distantPast)
        self.ledger = initialLedger
        self.perspectiveStore = (try? PerspectiveMemoryStore.load(
            from: defaults,
            key: Self.preferredPerspectivesDefaultsKey
        )) ?? PerspectiveMemoryStore()
    }

    // MARK: - Persistent Z0 Spatial Slots

    /// Reconciles active `TickerItem`s into fixed spatial addresses (`0..<maxSlots`) with `8.0s` tombstone cooldown
    /// and urgent `.needsYou` reclaim. Filtered items are excluded from Z0 slots.
    @discardableResult
    public func reconcileFaixaSlots(
        items: [TickerItem],
        placement: (TickerItem) -> TickerReaderPlacement,
        now: Date = Date()
    ) -> FaixaSlotSnapshot {
        var entries: [FaixaSlotEntry] = []
        var itemsByID: [String: TickerItem] = [:]
        var placementsByID: [String: TickerReaderPlacement] = [:]
        entries.reserveCapacity(items.count)

        for item in items {
            let resolvedPlacement = placement(item)
            guard resolvedPlacement != .filtered else { continue }
            let key = item.id.uuidString
            itemsByID[key] = item
            placementsByID[key] = resolvedPlacement
            entries.append(
                FaixaSlotEntry(
                    itemID: key,
                    priority: resolvedPlacement == .needsYou ? .needsYou : .update,
                    createdAt: item.createdAt
                )
            )
        }

        let snapshot = ledger.update(entries, now: now)
        faixaSnapshot = snapshot
        slotItemsByID = itemsByID
        slotPlacementsByID = placementsByID
        return snapshot
    }

    /// Internal convenience overload for `TickerFluidStripView` / `TickerReader` callers.
    @discardableResult
    func reconcileFaixaSlots(
        items: [TickerItem],
        reader: TickerReader,
        now: Date = Date()
    ) -> FaixaSlotSnapshot {
        reconcileFaixaSlots(items: items, placement: { TickerReaderPlacement(reader.placement($0)) }, now: now)
    }

    /// Returns the fixed spatial slot index (`0..<maxSlots`) currently occupied by `itemID`, if any.
    public func slotIndex(for itemID: UUID) -> Int? {
        let key = itemID.uuidString
        return faixaSnapshot.slots.firstIndex { $0?.itemID == key }
    }

    /// Returns the `TickerItem` currently occupying `slotIndex`, or `nil` for empty / tombstone slots.
    public func item(atSlot index: Int) -> TickerItem? {
        guard faixaSnapshot.slots.indices.contains(index),
              let entry = faixaSnapshot.slots[index] else {
            return nil
        }
        return slotItemsByID[entry.itemID]
    }

    // MARK: - Voice-to-Lens & Preferred Perspective Memory

    /// Computes the canonical `(source, reportKind)` key for a `TickerItem`.
    public static func preferenceKey(for item: TickerItem, reportKind: String? = nil) -> PerspectivePreferenceKey {
        let source = item.authenticatedSource ?? item.source
        let kind: String
        if let explicit = reportKind?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            kind = explicit
        } else if let msgType = item.messageType, !msgType.isEmpty {
            kind = msgType
        } else if let templateID = item.interaction?.templateID, !templateID.isEmpty {
            kind = templateID
        } else if let category = item.category, !category.isEmpty {
            kind = category
        } else if item.channel != "general" {
            kind = item.channel
        } else {
            kind = "*"
        }
        return PerspectivePreferenceKey(source: source, reportKind: kind)
    }

    /// Parses a PT-BR or EN voice command for `item`, maps it to a Radar/Veto presentation lens,
    /// and persists it to `UserDefaults` (`minibox.ticker.preferredPerspectives`) when `shouldRemember == true`.
    /// Regular conversational replies (e.g. `"concordo com o deploy"`) cleanly return `nil`.
    /// Pass `requireExplicitIntent: true` from the reply field and dictation, so a bare word such as
    /// `"original"` or `"riscos"` stays a reply and only an explicit lens verb changes the view.
    @discardableResult
    public func handleVoiceCommand(
        _ utterance: String,
        for item: TickerItem,
        reportKind: String? = nil,
        requireExplicitIntent: Bool = false
    ) -> VoiceLensResolution? {
        let parsed = requireExplicitIntent
            ? VoiceLensParser.parseConversational(utterance)
            : Self.parseVoiceLensCommand(utterance)
        guard let command = parsed else {
            return nil
        }

        let key = Self.preferenceKey(for: item, reportKind: reportKind)
        let resolvedPerspective: VisualLensPerspective
        if let requested = command.perspective {
            resolvedPerspective = requested
        } else {
            resolvedPerspective = activePerspectives[item.id]
                ?? perspectiveStore.preferred(for: key)
                ?? .original
        }

        activePerspectives[item.id] = resolvedPerspective

        if command.shouldRemember {
            rememberPerspective(resolvedPerspective, for: item, reportKind: reportKind)
        }

        let resolution = VoiceLensResolution(
            perspective: resolvedPerspective,
            didRemember: command.shouldRemember,
            preferenceKey: key
        )
        lastVoiceResolution = resolution
        return resolution
    }

    /// Persists a preferred visual perspective for `(item.source, reportKind)` in `UserDefaults`.
    public func rememberPerspective(
        _ perspective: VisualLensPerspective,
        for item: TickerItem,
        reportKind: String? = nil
    ) {
        let key = Self.preferenceKey(for: item, reportKind: reportKind)
        perspectiveStore.remember(perspective, for: key)
        activePerspectives[item.id] = perspective
        persistPreferences()
    }

    /// Returns Tiago's remembered visual perspective for `(item.source, reportKind)` (falling back to wildcard `"*"`).
    public func preferredPerspective(
        for item: TickerItem,
        reportKind: String? = nil
    ) -> VisualLensPerspective? {
        let key = Self.preferenceKey(for: item, reportKind: reportKind)
        return perspectiveStore.preferred(for: key)
    }

    /// Clears the live override for `item`, so the remembered preference (or automatic extraction) applies again.
    public func clearActivePerspective(for itemID: UUID) {
        activePerspectives[itemID] = nil
    }

    /// Returns the live override for `item`, or its remembered preferred perspective if none was toggled in this session.
    public func effectivePerspective(
        for item: TickerItem,
        reportKind: String? = nil
    ) -> VisualLensPerspective? {
        activePerspectives[item.id] ?? preferredPerspective(for: item, reportKind: reportKind)
    }

    // MARK: - AudioBrief Whisper Integration

    /// Opt-in `⌘⇧A` whisper toggle for `item`.
    @discardableResult
    public func triggerWhisper(
        for item: TickerItem,
        placement: TickerReaderPlacement? = nil,
        deltaOverride: String? = nil
    ) -> WhisperBriefScript? {
        let resolvedPlacement = placement ?? slotPlacementsByID[item.id.uuidString]
        let needsYou = resolvedPlacement.map { $0 == .needsYou }
        return whisperPlayer.toggleWhisper(for: item, needsYou: needsYou, deltaOverride: deltaOverride)
    }

    /// Cancels active Whisper playback immediately (Esc, keydown, click, or window hide).
    public func cancelWhisper() {
        whisperPlayer.cancelImmediately()
    }

    // MARK: - Private Helpers

    private func persistPreferences() {
        try? perspectiveStore.save(to: defaults, key: Self.preferredPerspectivesDefaultsKey)
    }

    private static let conversationalLensPrefixes: [String] = [
        "abre no ",
        "abra no ",
        "abrir no ",
        "abre em ",
        "abra em ",
        "abrir em ",
        "abre como ",
        "abra como ",
        "abrir como ",
        "ver como ",
        "ver em ",
        "ver no ",
        "muda para ",
        "mude para ",
        "mudar para ",
        "troca para ",
        "troque para ",
        "trocar para ",
        "open in ",
        "open as ",
        "switch to ",
        "view as "
    ]

    /// Delegates strictly to `VoiceLensParser.parse`, with narrow leading-verb normalization
    /// (e.g. `"abre no teatro"`) while preserving full-utterance matching so replies always return `nil`.
    private static func parseVoiceLensCommand(_ utterance: String) -> VoiceLensCommand? {
        if let direct = VoiceLensParser.parse(utterance) {
            return direct
        }

        let punctuation = CharacterSet(charactersIn: " ,.!?:;")
        let normalized = utterance
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: punctuation)

        for prefix in conversationalLensPrefixes where normalized.hasPrefix(prefix) {
            let remainder = String(normalized.dropFirst(prefix.count))
            if let parsed = VoiceLensParser.parse(remainder) {
                return parsed
            }
        }
        return nil
    }
}

// MARK: - Calm Obsidian Z0 Spatial Slots View (40pt, Ghost/Monochrome, Zero Emoji)

/// Calm, fixed-address Z0 spatial slot strip designed to drop directly into `TickerFluidStripView`.
/// Every slot reserves an exact horizontal width (`0..<maxSlots`) so incoming alerts never shift existing pills.
public struct TickerFaixaSpatialSlotsView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public let snapshot: FaixaSlotSnapshot
    public let itemsByID: [String: TickerItem]
    public var selectedItemID: UUID?
    public var whisperActiveItemID: UUID?
    public var slotWidth: CGFloat
    /// Total width the strip can give the slots; each slot shrinks to fit so `+N` never pushes the strip wider.
    public var maxWidth: CGFloat?
    /// Inside the Faixa pill: no second glass background, and empty slots after the last live one are not drawn.
    public var embedded: Bool
    public var isWhisperActive: Bool
    public var onSelect: ((TickerItem) -> Void)?
    public var onToggleWhisper: ((TickerItem) -> Void)?
    public var onOverflowTap: (() -> Void)?

    public init(
        snapshot: FaixaSlotSnapshot,
        itemsByID: [String: TickerItem],
        selectedItemID: UUID? = nil,
        whisperActiveItemID: UUID? = nil,
        isWhisperActive: Bool? = nil,
        slotWidth: CGFloat = Self.compactSlotWidth,
        maxWidth: CGFloat? = nil,
        embedded: Bool = false,
        onSelect: ((TickerItem) -> Void)? = nil,
        onToggleWhisper: ((TickerItem) -> Void)? = nil,
        onOverflowTap: (() -> Void)? = nil
    ) {
        self.snapshot = snapshot
        self.itemsByID = itemsByID
        self.selectedItemID = selectedItemID
        self.whisperActiveItemID = whisperActiveItemID
        self.isWhisperActive = isWhisperActive ?? (whisperActiveItemID != nil)
        self.slotWidth = slotWidth
        self.maxWidth = maxWidth
        self.embedded = embedded
        self.onSelect = onSelect
        self.onToggleWhisper = onToggleWhisper
        self.onOverflowTap = onOverflowTap
    }

    public init(
        coordinator: TickerHandsFreeCoordinator,
        selectedItemID: UUID? = nil,
        slotWidth: CGFloat = Self.compactSlotWidth,
        maxWidth: CGFloat? = nil,
        embedded: Bool = false,
        onSelect: ((TickerItem) -> Void)? = nil,
        onOverflowTap: (() -> Void)? = nil
    ) {
        self.snapshot = coordinator.faixaSnapshot
        self.itemsByID = coordinator.slotItemsByID
        self.selectedItemID = selectedItemID
        self.whisperActiveItemID = coordinator.whisperPlayer.activeItemID
        self.isWhisperActive = coordinator.whisperPlayer.isActive
        self.slotWidth = slotWidth
        self.maxWidth = maxWidth
        self.embedded = embedded
        self.onSelect = onSelect
        self.onToggleWhisper = { item in
            coordinator.triggerWhisper(for: item)
        }
        self.onOverflowTap = onOverflowTap
    }

    /// Compact slot width at 1.0×. It grows with the reading scale and is capped by `maxWidth`.
    public static let compactSlotWidth: CGFloat = 88

    /// Slots to draw: every fixed address up to the last live one, so a later arrival never shifts a neighbor.
    public static func visibleSlots(_ snapshot: FaixaSlotSnapshot, trimTrailingEmpty: Bool) -> [FaixaSlotEntry?] {
        guard trimTrailingEmpty else { return snapshot.slots }
        guard let last = snapshot.slots.lastIndex(where: { $0 != nil }) else { return [] }
        return Array(snapshot.slots.prefix(through: last))
    }

    /// Slot width at the current scale, shrunk so slots + `+N` + the whisper button fit inside `maxWidth`.
    public static func resolvedSlotWidth(
        base: CGFloat, textScale: CGFloat, slotCount: Int, maxWidth: CGFloat?,
        reservedWidth: CGFloat, spacing: CGFloat, minimum: CGFloat = 44
    ) -> CGFloat {
        let scaled = (base * max(1.0, textScale)).rounded()
        guard let maxWidth, slotCount > 0 else { return scaled }
        let room = maxWidth - reservedWidth - spacing * CGFloat(max(0, slotCount - 1))
        return max(minimum, min(scaled, (room / CGFloat(slotCount)).rounded(.down)))
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
        let leadItem = activeLeadItem
        let slots = Self.visibleSlots(snapshot, trimTrailingEmpty: embedded)
        let spacing = metrics.space(5)
        let reserved = (snapshot.overflowCount > 0 ? metrics.controlHeight(34) + metrics.space(6) : 0)
            + (onToggleWhisper != nil && leadItem != nil ? metrics.controlHeight(28) + metrics.space(6) : 0)
            + (embedded ? 0 : metrics.space(20))
        let width = Self.resolvedSlotWidth(
            base: slotWidth, textScale: metrics.text, slotCount: slots.count, maxWidth: maxWidth,
            reservedWidth: reserved, spacing: spacing
        )

        HStack(spacing: metrics.space(6)) {
            HStack(spacing: spacing) {
                ForEach(Array(slots.enumerated()), id: \.offset) { index, entry in
                    slotCell(index: index, entry: entry, width: width)
                }
            }

            if snapshot.overflowCount > 0 {
                overflowPill(count: snapshot.overflowCount)
            }

            if let onToggleWhisper, let leadItem {
                whisperButton(for: leadItem, action: onToggleWhisper)
            }
        }
        .padding(.horizontal, embedded ? 0 : metrics.space(10))
        .frame(height: metrics.controlHeight(embedded ? 32 : 40))
        .background {
            if !embedded {
                shape.fill(MiniBoxTheme.Obsidian.glass.opacity(0.94))
                    .overlay(shape.strokeBorder(MiniBoxTheme.Obsidian.line, lineWidth: 1))
                    .overlay(alignment: .top) { shape.strokeBorder(MiniBoxTheme.Obsidian.rimGradient, lineWidth: 0.75) }
                    .allowsHitTesting(false)
            }
        }
        .environment(\.colorScheme, .dark)
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: snapshot)
    }

    private var activeLeadItem: TickerItem? {
        if let selectedItemID,
           let item = itemsByID[selectedItemID.uuidString] {
            return item
        }
        if let urgentEntry = snapshot.slots.compactMap({ $0 }).first(where: { $0.priority == .needsYou }),
           let item = itemsByID[urgentEntry.itemID] {
            return item
        }
        if let firstEntry = snapshot.slots.compactMap({ $0 }).first,
           let item = itemsByID[firstEntry.itemID] {
            return item
        }
        return nil
    }

    @ViewBuilder
    private func slotCell(index: Int, entry: FaixaSlotEntry?, width: CGFloat) -> some View {
        let cellShape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        let cellHeight = metrics.controlHeight(26)

        if let entry, let item = itemsByID[entry.itemID] {
            let isSelected = selectedItemID == item.id
            let isSpeaking = whisperActiveItemID == item.id
            let isNeedsYou = entry.priority == .needsYou

            Button {
                onSelect?(item)
            } label: {
                HStack(spacing: metrics.space(5)) {
                    Circle()
                        .fill(isNeedsYou ? TickerTheme.radar : MiniBoxTheme.Obsidian.faint)
                        .frame(width: metrics.icon(6), height: metrics.icon(6))

                    Text(item.source)
                        .font(metrics.font(11.5, weight: isNeedsYou || isSelected ? .semibold : .medium))
                        .foregroundStyle(isNeedsYou || isSelected ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    if isSpeaking {
                        Image(systemName: "waveform")
                            .font(.system(size: metrics.icon(10), weight: .semibold))
                            .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    }
                }
                .padding(.horizontal, metrics.space(7))
                .frame(width: width, height: cellHeight, alignment: .leading)
                .background(
                    (isSelected ? MiniBoxTheme.Obsidian.raised : MiniBoxTheme.Obsidian.elevated),
                    in: cellShape
                )
                // Urgency is the crisp radar dot alone; the outline stays neutral.
                .overlay(
                    cellShape.strokeBorder(
                        isSelected ? MiniBoxTheme.Obsidian.lineStrong : MiniBoxTheme.Obsidian.line,
                        lineWidth: 1
                    )
                )
                .contentShape(Rectangle())
            }
            .help("\(item.source): \(item.text)")
            .accessibilityLabel("\(item.source), \(isNeedsYou ? "precisa da sua decisão" : "atualização"), posição \(index + 1)")
        } else {
            // Fixed-width ghost tombstone slot — preserves spatial coordinates for every neighboring pill.
            // A faint outline only: no fill and no dot, so an empty address never reads as a message.
            cellShape
                .strokeBorder(MiniBoxTheme.Obsidian.line.opacity(0.5), lineWidth: 0.75)
                .frame(width: width, height: cellHeight)
                .accessibilityHidden(true)
        }
    }

    private func overflowPill(count: Int) -> some View {
        let pillShape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        return Button {
            onOverflowTap?()
        } label: {
            Text("+\(count)")
                .font(metrics.font(11, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                .padding(.horizontal, metrics.space(8))
                .frame(minWidth: metrics.controlHeight(28), minHeight: metrics.controlHeight(26), maxHeight: metrics.controlHeight(26))
                .background(MiniBoxTheme.Obsidian.raised, in: pillShape)
                .overlay(pillShape.strokeBorder(MiniBoxTheme.Obsidian.lineStrong, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .fixedSize()
        .help("Mais \(count) avisos na fila")
        .accessibilityLabel("Mais \(count) avisos na fila")
    }

    private func whisperButton(for item: TickerItem, action: @escaping (TickerItem) -> Void) -> some View {
        MiniBoxBarButton(
            icon: isWhisperActive ? "stop.circle" : "waveform",
            isWhisperActive ? TickerWhisperChrome.stopTitle : TickerWhisperChrome.playTitle,
            keycap: TickerWhisperChrome.keycap,
            color: TickerTheme.radar,
            isOn: isWhisperActive
        ) {
            action(item)
        }
        .fixedSize()
        .accessibilityLabel(isWhisperActive ? "Parar resumo em voz" : "Ouvir resumo de 6 segundos")
    }
}

// MARK: - Shared Whisper Button Chrome

/// One name, icon and keycap for the `⌘⇧A` AudioBrief Whisper button in the Faixa, the Radar header and Leitura.
enum TickerWhisperChrome {
    static let playTitle = "Ouvir resumo de 6s"
    static let stopTitle = "Parar resumo"
    static let keycap = "⌘⇧A"

    static func symbol(isActive: Bool) -> String { isActive ? "stop.circle" : "waveform" }
    static func title(isActive: Bool) -> String { isActive ? stopTitle : playTitle }
}
