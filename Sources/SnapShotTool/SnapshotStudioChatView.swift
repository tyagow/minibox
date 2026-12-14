import AppKit
import CoreGraphics
import Foundation
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Studio Rail State & Lightweight Display Models

public typealias ProviderChoice = SnapshotStudioRailState.ProviderChoice
public typealias StudioArtifactPreview = SnapshotStudioRailState.StudioArtifactPreview
public typealias StudioMessage = SnapshotStudioRailState.StudioMessage

@MainActor
@Observable
public final class SnapshotStudioRailState {
    public enum Tab: String, CaseIterable, Identifiable, Sendable {
        case studioAI
        case tools

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .studioAI: return "Estúdio IA"
            case .tools: return "Ferramentas"
            }
        }

        public var symbolName: String {
            switch self {
            case .studioAI: return "sparkles"
            case .tools: return "wrench.and.screwdriver"
            }
        }
    }

    public struct ProviderChoice: Identifiable, Equatable, Hashable, Sendable {
        public let id: String
        public let displayName: String
        public let shortName: String
        public let model: String
        public let availableModels: [String]
        public let isConfigured: Bool
        public let isLocal: Bool
        public let supportsVision: Bool
        public let supportsImageGen: Bool
        public let badge: String

        public init(
            id: String,
            displayName: String,
            shortName: String,
            model: String,
            availableModels: [String] = [],
            isConfigured: Bool = true,
            isLocal: Bool = false,
            supportsVision: Bool = true,
            supportsImageGen: Bool = false,
            badge: String = ""
        ) {
            self.id = id
            self.displayName = displayName
            self.shortName = shortName
            self.model = model
            self.availableModels = availableModels.isEmpty ? [model] : availableModels
            self.isConfigured = isConfigured
            self.isLocal = isLocal
            self.supportsVision = supportsVision
            self.supportsImageGen = supportsImageGen
            self.badge = badge
        }
    }

    public struct StudioArtifactPreview: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let kind: String
        public let title: String
        public let content: String
        public let image: CGImage?
        public let isFramePreview: Bool

        public init(
            id: UUID = UUID(),
            kind: String,
            title: String,
            content: String = "",
            image: CGImage? = nil,
            isFramePreview: Bool = false
        ) {
            self.id = id
            self.kind = kind
            self.title = title
            self.content = content
            self.isFramePreview = isFramePreview
            self.image = isFramePreview ? image.flatMap(Self.thumbnail) : image
        }

        private static func thumbnail(_ image: CGImage) -> CGImage? {
            let edge = max(image.width, image.height)
            guard edge > 720 else { return image }
            let w = max(1, image.width * 720 / edge)
            let h = max(1, image.height * 720 / edge)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage()
        }

        public static func == (lhs: StudioArtifactPreview, rhs: StudioArtifactPreview) -> Bool {
            lhs.id == rhs.id
                && lhs.kind == rhs.kind
                && lhs.title == rhs.title
                && lhs.content == rhs.content
                && lhs.isFramePreview == rhs.isFramePreview
                && lhs.image === rhs.image
        }
    }

    public struct StudioMessage: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let isUser: Bool
        public let text: String
        public let providerTag: String?
        public let appliedActionPills: [String]
        public let artifacts: [StudioArtifactPreview]
        public var canUndo: Bool
        public var proposedExport: String?
        public let timestamp: Date

        public init(
            id: UUID = UUID(),
            isUser: Bool,
            text: String,
            providerTag: String? = nil,
            appliedActionPills: [String] = [],
            artifacts: [StudioArtifactPreview] = [],
            canUndo: Bool = false,
            proposedExport: String? = nil,
            timestamp: Date = Date()
        ) {
            self.id = id
            self.isUser = isUser
            self.text = text
            self.providerTag = providerTag
            self.appliedActionPills = appliedActionPills.map { label in
                String(label.filter { !$0.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F } })
                    .trimmingCharacters(in: .whitespaces)
            }
            self.artifacts = artifacts
            self.canUndo = canUndo
            self.proposedExport = proposedExport
            self.timestamp = timestamp
        }
    }

    public struct CreativePreset: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let subtitle: String
        public let symbolName: String
        public let prompt: String

        public init(
            id: String,
            title: String,
            subtitle: String,
            symbolName: String,
            prompt: String
        ) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.symbolName = symbolName
            self.prompt = prompt
        }
    }

    public static let defaultPresets: [CreativePreset] = [
        CreativePreset(
            id: "studio_card",
            title: "Card Estúdio",
            subtitle: "Fundo Obsidian + sombra",
            symbolName: "sparkles.rectangle.stack",
            prompt: "Aplique um fundo Obsidian elegante, bordas arredondadas e sombra de estúdio nesta captura."
        ),
        CreativePreset(
            id: "spotlight_focus",
            title: "Spotlight no foco",
            subtitle: "Destaca área principal",
            symbolName: "flashlight.on.fill",
            prompt: "Aplique spotlight escurecendo o entorno e destacando o elemento principal da imagem."
        ),
        CreativePreset(
            id: "annotate_arrows",
            title: "Apontar e anotar",
            subtitle: "Setas e rótulos claros",
            symbolName: "arrow.up.right.circle",
            prompt: "Adicione setas e rótulos curtos destacando os pontos mais importantes desta tela."
        ),
        CreativePreset(
            id: "generate_edit_image",
            title: "Gerar / Editar imagem",
            subtitle: "Transformação visual IA",
            symbolName: "wand.and.stars",
            prompt: "Edite esta imagem para criar uma versão refinada e limpa mantendo o contexto principal."
        ),
        CreativePreset(
            id: "turn_into_diagram",
            title: "Virar Diagrama",
            subtitle: "Fluxograma Mermaid",
            symbolName: "point.3.connected.trianglepath.dotted",
            prompt: "Transforme o conteúdo desta captura em um diagrama Mermaid claro e objetivo."
        ),
        CreativePreset(
            id: "redesign_ui",
            title: "Redesenhar UI",
            subtitle: "Proposta de interface",
            symbolName: "macwindow.badge.plus",
            prompt: "Proponha um redesign limpo e moderno desta interface com melhorias práticas de hierarquia."
        )
    ]

    // MARK: - Observable UI State

    public var activeTab: Tab = .studioAI
    public var providers: [ProviderChoice] = []
    public var selectedProviderID: String = ""
    public var selectedModel: String = ""
    public var isProviderPickerOpen: Bool = false
    public var messages: [StudioMessage] = []
    public var draftPrompt: String = ""
    public var isThinking: Bool = false
    public var thinkingStatus: String = ""
    public var isEditingPrompt: Bool = false
    public let voice: MiniBoxVoiceDictationController

    // Live status flags for Tools tab & active FX strip
    public var visionElementCount: Int = 0
    public var stepBadgeCount: Int = 0
    public var stitchedCount: Int = 0
    public var relocationCount: Int = 0
    public var ghostActive: Bool = false
    public var hasGhostReference: Bool = false
    public var isWatchingRegion: Bool = false
    public var isRelocateMode: Bool = false
    public var hasProbeSnapshot: Bool = false
    public var hasStudioFX: Bool = false
    public var hasGeneratedOverride: Bool = false

    // MARK: - Studio Callbacks

    @ObservationIgnored public var onSendPrompt: (@MainActor (String) -> Void)?
    @ObservationIgnored public var onSelectProvider: (@MainActor (ProviderChoice, String) -> Void)?
    @ObservationIgnored var onConfirmExport: (@MainActor (String) -> Void)?
    @ObservationIgnored public var onUndoTurn: (@MainActor (UUID) -> Void)?
    @ObservationIgnored public var onApplyGeneratedImage: (@MainActor (CGImage) -> Void)?
    @ObservationIgnored public var onCopyArtifact: (@MainActor (StudioArtifactPreview) -> Void)?
    @ObservationIgnored public var onPinGeneratedImage: (@MainActor (CGImage) -> Void)?
    @ObservationIgnored public var onRunPreset: (@MainActor (String) -> Void)?
    @ObservationIgnored public var onResetStudioFX: (@MainActor () -> Void)?
    @ObservationIgnored public var onClose: (@MainActor () -> Void)?
    @ObservationIgnored public var onHoverTooltip: (@MainActor (CaptureHoverTooltip?) -> Void)?

    // MARK: - Tools Tab Callbacks

    @ObservationIgnored public var onExtractStructured: (@MainActor (SnapshotExtractMode) -> Void)?
    @ObservationIgnored public var onCopyStepReview: (@MainActor () -> Void)?
    @ObservationIgnored public var onAutoFrame: (@MainActor () -> Void)?
    @ObservationIgnored public var onStitchAdd: (@MainActor () -> Void)?
    @ObservationIgnored public var onStitchClear: (@MainActor () -> Void)?
    @ObservationIgnored public var onToggleGhost: (@MainActor () -> Void)?
    @ObservationIgnored public var onStartWatch: (@MainActor () -> Void)?
    @ObservationIgnored public var onStopWatch: (@MainActor () -> Void)?
    @ObservationIgnored public var onProbeElement: (@MainActor () -> Void)?
    @ObservationIgnored public var onCopyProbeReport: (@MainActor () -> Void)?
    @ObservationIgnored public var onToggleRelocateMode: (@MainActor () -> Void)?
    @ObservationIgnored public var onClearRelocations: (@MainActor () -> Void)?
    @ObservationIgnored public var onSendToRadar: (@MainActor () -> Void)?
    @ObservationIgnored public var onOpenFullChat: (@MainActor () -> Void)?

    @ObservationIgnored private var voiceDraftPrefix: String = ""

    public init(voice: MiniBoxVoiceDictationController = MiniBoxVoiceDictationController()) {
        self.voice = voice
        wireVoiceTranscript()
    }

    // MARK: - Computed Helpers & State Transitions

    public var activeProvider: ProviderChoice? {
        if let exact = providers.first(where: { $0.id == selectedProviderID }) {
            return exact
        }
        return providers.first
    }

    public var activeModelName: String {
        if !selectedModel.isEmpty {
            return selectedModel
        }
        return activeProvider?.model ?? ""
    }

    public var hasActiveVisualEffects: Bool {
        hasStudioFX || hasGeneratedOverride
    }

    public var canSubmitDraft: Bool {
        !draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isThinking
    }

    public func selectTab(_ tab: Tab) {
        activeTab = tab
        if tab != .studioAI {
            voice.stopListening(commitFinal: false)
            isEditingPrompt = false
            isProviderPickerOpen = false
        }
    }

    public func selectProvider(_ provider: ProviderChoice, model: String? = nil) {
        let resolvedModel: String
        if let model, !model.isEmpty {
            resolvedModel = model
        } else if provider.id == selectedProviderID,
                  !selectedModel.isEmpty,
                  provider.availableModels.contains(selectedModel) {
            resolvedModel = selectedModel
        } else {
            resolvedModel = provider.model
        }
        selectedProviderID = provider.id
        selectedModel = resolvedModel
        isProviderPickerOpen = false
        onSelectProvider?(provider, resolvedModel)
    }

    func invalidateTurnActions() {
        for index in messages.indices where messages[index].canUndo || messages[index].proposedExport != nil {
            messages[index].canUndo = false
            messages[index].proposedExport = nil
        }
    }

    func confirmExport(_ id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }),
              let target = messages[index].proposedExport else { return }
        messages[index].proposedExport = nil
        onConfirmExport?(target)
    }

    public func appendMessage(_ message: StudioMessage) {
        if message.canUndo || message.proposedExport != nil { invalidateTurnActions() }
        messages.append(message)
    }

    public func submitDraft() {
        let trimmed = draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isThinking else { return }
        if voice.state.isListening || voice.state == .requestingPermission {
            voice.stopListening(commitFinal: false)
        }
        voiceDraftPrefix = ""
        draftPrompt = ""
        isProviderPickerOpen = false
        onSendPrompt?(trimmed)
    }

    public func runPreset(_ preset: CreativePreset) {
        guard !isThinking else { return }
        isProviderPickerOpen = false
        if let onRunPreset {
            onRunPreset(preset.prompt)
        } else {
            onSendPrompt?(preset.prompt)
        }
    }

    public func toggleVoiceDictation() {
        if voice.state.isListening || voice.state == .requestingPermission {
            voice.stopListening(commitFinal: true)
        } else {
            voice.clearError()
            voiceDraftPrefix = draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            voice.startListening()
        }
    }

    public func toggleVoiceLanguage() {
        voice.toggleLanguage()
    }

    public func wireVoiceTranscript() {
        voice.onTranscript = { [weak self] transcript, isFinal in
            guard let self else { return }
            let clean = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            if self.voiceDraftPrefix.isEmpty {
                self.draftPrompt = clean
            } else {
                self.draftPrompt = "\(self.voiceDraftPrefix) \(clean)"
            }
            if isFinal {
                self.voiceDraftPrefix = ""
            }
        }
    }
}

// MARK: - Main Obsidian Snapshot Studio Side Rail View

public struct SnapshotStudioChatView: View {
    public static let railWidth: CGFloat = 368
    public static let minRailHeight: CGFloat = 420
    public static let maxRailHeight: CGFloat = 740

    @Bindable var state: SnapshotStudioRailState
    @FocusState private var isPromptFocused: Bool

    public init(state: SnapshotStudioRailState) {
        self.state = state
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar

            Rectangle()
                .fill(MiniBoxTheme.Obsidian.line)
                .frame(height: 1)

            switch state.activeTab {
            case .studioAI:
                studioAIContent
            case .tools:
                toolsContent
            }
        }
        .frame(width: Self.railWidth)
        .frame(minHeight: Self.minRailHeight, maxHeight: Self.maxRailHeight)
        .background(obsidianCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusLG, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusLG, style: .continuous)
                .strokeBorder(Color.white.opacity(0.15), lineWidth: 0.9)
        )
        .shadow(color: Color.black.opacity(0.52), radius: 22, y: 10)
        .environment(\.colorScheme, .dark)
        .onChange(of: isPromptFocused) { _, focused in
            state.isEditingPrompt = focused
        }
        .onDisappear {
            if state.voice.state.isListening || state.voice.state == .requestingPermission {
                state.voice.stopListening(commitFinal: false)
            }
            state.onHoverTooltip?(nil)
        }
    }

    // MARK: - Obsidian Floating Surface

    private var obsidianCardBackground: some View {
        ZStack {
            VisualEffectBlur(
                material: .hudWindow,
                blendingMode: .behindWindow,
                state: .active
            )
            StudioPalette.canvas.opacity(0.97)
        }
    }

    // MARK: - Header Bar (Segmented Tab Switch + Close)

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                ForEach(SnapshotStudioRailState.Tab.allCases) { tab in
                    StudioSegmentedTabButton(
                        tab: tab,
                        isSelected: state.activeTab == tab
                    ) {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                            state.selectTab(tab)
                        }
                    }
                }
            }
            .padding(3)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
            )

            Spacer(minLength: 4)

            StudioIconButton(
                symbol: "xmark",
                tint: MiniBoxTheme.Obsidian.muted,
                hoverTint: MiniBoxTheme.actionToken(for: .destructive).foregroundColor,
                size: 28,
                tooltip: CaptureHoverTooltip("Fechar Estúdio", keycap: "Esc"),
                onHoverTooltip: { state.onHoverTooltip?($0) }
            ) {
                state.onClose?()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - Studio IA Tab

    private var studioAIContent: some View {
        VStack(spacing: 0) {
            providerSelectorSection
                .padding(.horizontal, 12)
                .padding(.top, 9)
                .padding(.bottom, 8)

            Rectangle()
                .fill(MiniBoxTheme.Obsidian.line)
                .frame(height: 1)

            chatStreamArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if state.hasActiveVisualEffects {
                activeEffectsBar
            }

            Rectangle()
                .fill(MiniBoxTheme.Obsidian.line)
                .frame(height: 1)

            composerArea
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
        }
    }

    // MARK: - Inline Provider & Model Picker (Zero AppKit Menu / Popover)

    private var providerSelectorSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                    state.isProviderPickerOpen.toggle()
                }
            } label: {
                HStack(spacing: 7) {
                    Circle()
                        .fill(providerDotColor(for: state.activeProvider))
                        .frame(width: 7.5, height: 7.5)
                        .shadow(color: providerDotColor(for: state.activeProvider).opacity(0.65), radius: 3)

                    Text(activeProviderHeaderLabel)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if let provider = state.activeProvider {
                        HStack(spacing: 4) {
                            if provider.supportsVision {
                                capabilityIcon("eye", "Analisa imagens")
                            }
                            if provider.supportsImageGen {
                                capabilityIcon("photo", "Gera e edita imagens sob pedido")
                            }
                        }
                    }

                    Image(systemName: state.isProviderPickerOpen ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(state.isProviderPickerOpen ? MiniBoxTheme.Obsidian.inset : MiniBoxTheme.Obsidian.card)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(
                            state.isProviderPickerOpen
                                ? StudioPalette.violet.opacity(0.62)
                                : Color.white.opacity(0.11),
                            lineWidth: 0.85
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                state.onHoverTooltip?(
                    hovering
                        ? CaptureHoverTooltip(
                            "Provedor e Modelo IA",
                            detail: "Troca instantânea inline sobre a captura"
                        )
                        : nil
                )
            }
            .accessibilityLabel("Selecionar provedor e modelo IA")

            if state.isProviderPickerOpen {
                inlineProviderDrawer
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var activeProviderHeaderLabel: String {
        guard let provider = state.activeProvider else {
            return "Nenhum provedor configurado"
        }
        if provider.badge == "Conectado via CLI" { return "Usando \(provider.shortName) via CLI" }
        let model = state.activeModelName
        if model.isEmpty {
            return provider.shortName
        }
        return "\(provider.shortName) · \(model)"
    }

    private var inlineProviderDrawer: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 6) {
                if state.providers.isEmpty {
                    Text("Conecte uma conta em Ajustes → IA ou ative a IA deste Mac.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8)
                } else {
                    ForEach(state.providers) { provider in
                        providerDrawerCard(provider)
                    }
                }
            }
            .padding(6)
        }
        .frame(maxHeight: 280)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(MiniBoxTheme.Obsidian.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(StudioPalette.violet.opacity(0.36), lineWidth: 0.9)
        )
    }

    private func providerDrawerCard(_ provider: ProviderChoice) -> some View {
        let isSelectedProvider = state.activeProvider?.id == provider.id
        let dot = providerDotColor(for: provider)

        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    state.selectProvider(provider)
                }
            } label: {
                HStack(spacing: 7) {
                    Circle()
                        .fill(dot)
                        .frame(width: 7, height: 7)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(provider.displayName)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                                .lineLimit(1)

                            if !provider.badge.isEmpty {
                                Text(provider.badge)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(provider.isConfigured ? MiniBoxTheme.Obsidian.muted : StudioPalette.warningToken.foregroundColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(provider.isConfigured ? Color.white.opacity(0.08) : StudioPalette.warningToken.backgroundColor)
                                    )
                            }
                        }

                        if provider.availableModels.count <= 1 {
                            Text(provider.model)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 3.5) {
                        if provider.supportsVision {
                            capabilityIcon("eye", "Analisa imagens")
                        }
                        if provider.supportsImageGen {
                            capabilityIcon("photo", "Gera e edita imagens sob pedido")
                        }
                    }

                    if isSelectedProvider {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MiniBoxTheme.signalGreen)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if provider.availableModels.count > 1 {
                StudioFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                    ForEach(provider.availableModels, id: \.self) { model in
                        let isActiveModel = isSelectedProvider && state.activeModelName == model
                        Button {
                            withAnimation(.easeOut(duration: 0.14)) {
                                state.selectProvider(provider, model: model)
                            }
                        } label: {
                            HStack(spacing: 3.5) {
                                if isActiveModel {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                }
                                Text(model)
                                    .font(.system(size: 10, weight: isActiveModel ? .bold : .medium, design: .monospaced))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(isActiveModel ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.muted)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isActiveModel ? StudioPalette.violet.opacity(0.16) : MiniBoxTheme.Obsidian.inset)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(
                                        isActiveModel ? Color.white.opacity(0.28) : Color.white.opacity(0.09),
                                        lineWidth: 0.75
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 14)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelectedProvider ? Color.white.opacity(0.075) : Color.white.opacity(0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isSelectedProvider ? StudioPalette.violet.opacity(0.50) : Color.white.opacity(0.07),
                    lineWidth: 0.75
                )
        )
    }

    private func providerDotColor(for provider: ProviderChoice?) -> Color {
        guard let provider else { return MiniBoxTheme.signalAmber }
        if !provider.isConfigured { return MiniBoxTheme.signalAmber }
        return provider.isLocal ? MiniBoxTheme.signalGreen : StudioPalette.violet
    }

    private func capabilityIcon(_ symbol: String, _ label: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(MiniBoxTheme.Obsidian.faint)
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
            .onHover { hovering in state.onHoverTooltip?(hovering ? CaptureHoverTooltip(label) : nil) }
            .accessibilityLabel(label)
    }

    // MARK: - Chat Stream / Empty Creative Presets

    @ViewBuilder
    private var chatStreamArea: some View {
        if state.messages.isEmpty && !state.isThinking {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 9) {
                        ZStack {
                            Circle()
                                .fill(StudioPalette.raised)
                                .frame(width: 28, height: 28)
                            Circle()
                                .strokeBorder(StudioPalette.violet.opacity(0.48), lineWidth: 0.85)
                                .frame(width: 28, height: 28)
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color(red: 0.82, green: 0.77, blue: 1.0))
                        }

                        Text("Fale ou digite o que criar ou editar nesta imagem.")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 2)

                    if state.activeProvider?.badge == "Conectado via CLI" {
                        Label("A IA recebe o texto e o mapa dos elementos da captura.", systemImage: "text.viewfinder")
                            .font(.system(size: 12)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if state.providers.isEmpty {
                        Button("Conectar uma IA") { MiniBoxImageStudioBus.openImageSettings() }
                            .buttonStyle(.plain).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                            .padding(.horizontal, 12).frame(minHeight: 32).background(StudioPalette.raised, in: Capsule())
                    }
                    Text("AÇÕES RÁPIDAS DO ESTÚDIO")
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.7)
                        .foregroundStyle(MiniBoxTheme.Obsidian.faint)

                    let columns = [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ]
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(SnapshotStudioRailState.defaultPresets) { preset in
                            StudioPresetCard(
                                preset: preset,
                                onHoverTooltip: { state.onHoverTooltip?($0) }
                            ) {
                                state.runPreset(preset)
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(state.messages) { message in
                            if message.isUser {
                                userMessageBubble(message)
                                    .id(message.id)
                            } else {
                                assistantMessageCard(message)
                                    .id(message.id)
                            }
                        }

                        if state.isThinking {
                            thinkingRow
                                .id("studio-thinking-row")
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
                .onChange(of: state.messages.count) { _, _ in
                    scrollToBottom(proxy)
                }
                .onChange(of: state.isThinking) { _, _ in
                    scrollToBottom(proxy)
                }
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.18)) {
            if state.isThinking {
                proxy.scrollTo("studio-thinking-row", anchor: .bottom)
            } else if let lastID = state.messages.last?.id {
                proxy.scrollTo(lastID, anchor: .bottom)
            }
        }
    }

    // MARK: - Conversation Message Cards

    private func userMessageBubble(_ message: StudioMessage) -> some View {
        HStack {
            Spacer(minLength: 42)
            Text(message.text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(StudioPalette.raised)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8)
                )
        }
    }

    private func assistantMessageCard(_ message: StudioMessage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if message.providerTag != nil || message.canUndo {
                HStack(spacing: 6) {
                    if let tag = message.providerTag, !tag.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(StudioPalette.violet)
                            Text(tag)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    if message.canUndo {
                        Button {
                            state.onUndoTurn?(message.id)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.system(size: 9.5, weight: .bold))
                                Text("Desfazer")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                        }
                        .buttonStyle(StudioGhostButtonStyle(cornerRadius: 999))
                        .onHover { hovering in
                            state.onHoverTooltip?(
                                hovering
                                    ? CaptureHoverTooltip("Desfazer alterações deste turno", detail: "Restaura anotações e efeitos anteriores")
                                    : nil
                            )
                        }
                    }
                }
            }

            if !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(message.text)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            if !message.appliedActionPills.isEmpty {
                StudioFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                    ForEach(Array(message.appliedActionPills.enumerated()), id: \.offset) { _, pill in
                        actionPillBadge(pill)
                    }
                }
            }

            if let target = message.proposedExport {
                let label = ["copy": "Copiar captura", "save": "Salvar captura",
                             "radar": "Enviar ao Radar", "chat": "Enviar ao Chat"][target] ?? "Exportar"
                Button { state.confirmExport(message.id) } label: {
                    Label(label, systemImage: "square.and.arrow.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(StudioPalette.secondaryToken.foregroundColor)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(StudioPalette.secondaryToken.backgroundColor, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if !message.artifacts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(message.artifacts) { artifact in
                        artifactCard(artifact)
                    }
                }
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Color.white.opacity(0.09).frame(height: 0.5) }
    }

    private func actionPillBadge(_ label: String) -> some View {
        Label(label, systemImage: "checkmark")
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(MiniBoxTheme.Obsidian.muted)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.06), in: Capsule())
    }

    // MARK: - Inline Artifact Cards (Image / Mermaid / Code / HTML / Markdown)

    @ViewBuilder
    private func artifactCard(_ artifact: StudioArtifactPreview) -> some View {
        let kind = artifact.kind.lowercased()
        if kind == "image", let cgImage = artifact.image {
            imageArtifactCard(artifact, cgImage: cgImage)
        } else if kind == "mermaid" {
            mermaidArtifactCard(artifact)
        } else if kind == "markdown" {
            markdownArtifactCard(artifact)
        } else {
            codeArtifactCard(artifact)
        }
    }

    private func imageArtifactCard(_ artifact: StudioArtifactPreview, cgImage: CGImage) -> some View {
        let secondary = StudioPalette.secondaryToken

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(StudioPalette.violet)
                Text(artifact.title.isEmpty ? "Imagem gerada" : artifact.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(cgImage.width)×\(cgImage.height)")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(MiniBoxTheme.Obsidian.faint)
            }

            Image(decorative: cgImage, scale: 2.0)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 114)
                .background(MiniBoxTheme.Obsidian.canvas)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                )

            HStack(spacing: 6) {
                if !artifact.isFramePreview {
                    Button {
                        state.onApplyGeneratedImage?(cgImage)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 10.5, weight: .bold))
                            Text("Aplicar na captura")
                                .font(.system(size: 10.5, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(secondary.foregroundColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5.5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(StudioPalette.violet.opacity(0.16))
                        )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    state.onCopyArtifact?(artifact)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Copiar")
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(secondary.foregroundColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(secondary.backgroundColor)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(secondary.borderColor, lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)

                Button {
                    state.onPinGeneratedImage?(cgImage)
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Fixar")
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(secondary.foregroundColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(secondary.backgroundColor)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(secondary.borderColor, lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(MiniBoxTheme.Obsidian.inset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
        )
    }

    private func mermaidArtifactCard(_ artifact: StudioArtifactPreview) -> some View {
        let parsed = MiniBoxDiagram(mermaid: artifact.content)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.43, green: 0.91, blue: 0.72))
                Text(artifact.title.isEmpty ? "Diagrama Mermaid" : artifact.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                artifactCopyButton("Copiar diagrama", artifact: artifact)
            }

            if let diagram = parsed {
                MiniBoxDiagramView(
                    diagram,
                    source: artifact.content,
                    accent: Color(red: 0.43, green: 0.91, blue: 0.72)
                )
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(MiniBoxTheme.Obsidian.canvas)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75)
                )
            } else {
                monospacedSnippetBox(artifact.content)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(MiniBoxTheme.Obsidian.inset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
        )
    }

    private func markdownArtifactCard(_ artifact: StudioArtifactPreview) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "doc.richtext")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(StudioPalette.cyan)
                Text(artifact.title.isEmpty ? "Markdown" : artifact.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                artifactCopyButton("Copiar", artifact: artifact)
            }

            MiniBoxMarkdownView(markdown: artifact.content, accent: StudioPalette.cyan)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(MiniBoxTheme.Obsidian.canvas)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75)
                )
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(MiniBoxTheme.Obsidian.inset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
        )
    }

    private func codeArtifactCard(_ artifact: StudioArtifactPreview) -> some View {
        let kindTag = artifact.kind.uppercased()
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: kindTag == "HTML" ? "globe" : "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(StudioPalette.cyan)
                Text(artifact.title.isEmpty ? kindTag : artifact.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                artifactCopyButton("Copiar", artifact: artifact)
            }

            monospacedSnippetBox(artifact.content)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(MiniBoxTheme.Obsidian.inset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
        )
    }

    private func monospacedSnippetBox(_ text: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(text)
                .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                .foregroundStyle(MiniBoxTheme.Obsidian.ink.opacity(0.92))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(MiniBoxTheme.Obsidian.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7)
        )
    }

    private func artifactCopyButton(_ label: String, artifact: StudioArtifactPreview) -> some View {
        let secondary = StudioPalette.secondaryToken
        return Button {
            state.onCopyArtifact?(artifact)
        } label: {
            HStack(spacing: 3.5) {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(secondary.foregroundColor)
            .padding(.horizontal, 7.5)
            .padding(.vertical, 3.5)
            .background(
                Capsule(style: .continuous)
                    .fill(secondary.backgroundColor)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(secondary.borderColor, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private var thinkingRow: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.8)
            Text(state.thinkingStatus.isEmpty ? "Processando no Estúdio IA…" : state.thinkingStatus)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(MiniBoxTheme.Obsidian.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(StudioPalette.violet.opacity(0.32), lineWidth: 0.8)
        )
    }

    // MARK: - Active FX Strip

    private var activeEffectsBar: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(MiniBoxTheme.signalGreen)
                .frame(width: 6, height: 6)
            Text(state.hasGeneratedOverride && !state.hasStudioFX ? "Imagem gerada ativa" : "Efeitos ativos")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
            Text("·")
                .foregroundStyle(MiniBoxTheme.Obsidian.faint)
            Button {
                state.onResetStudioFX?()
            } label: {
                Text("Resetar")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                    .frame(height: 24)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.035))
    }

    // MARK: - Bottom Composer (Voice + Text)

    private var composerArea: some View {
        VStack(alignment: .leading, spacing: 6) {
            if state.voice.state.isListening {
                HStack(spacing: 7) {
                    Circle()
                        .fill(MiniBoxTheme.signalRed)
                        .frame(width: 7, height: 7)
                    Text("Ouvindo (\(state.voice.language.shortLabel))…")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.10))
                            Capsule(style: .continuous)
                                .fill(MiniBoxTheme.signalGreen)
                                .frame(width: max(6, geo.size.width * CGFloat(state.voice.audioLevel)))
                        }
                    }
                    .frame(height: 4)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(StudioPalette.positiveToken.backgroundColor)
                )
            } else if let voiceError = state.voice.state.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(StudioPalette.warningToken.foregroundColor)
                    Text(voiceError)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(StudioPalette.warningToken.foregroundColor)
                        .lineLimit(2)
                    Spacer(minLength: 2)
                    Button {
                        state.voice.clearError()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(StudioPalette.warningToken.foregroundColor)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fechar aviso de voz")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(StudioPalette.warningToken.backgroundColor)
                )
            }

            HStack(spacing: 6) {
                TextField("Fale ou peça qualquer edição…", text: $state.draftPrompt)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .focused($isPromptFocused)
                    .onSubmit {
                        state.submitDraft()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(MiniBoxTheme.Obsidian.inset)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isPromptFocused
                                    ? StudioPalette.violet.opacity(0.75)
                                    : Color.white.opacity(0.12),
                                lineWidth: 0.9
                            )
                    )

                // Voice language toggle (PT / EN)
                Button {
                    state.toggleVoiceLanguage()
                } label: {
                    Text(state.voice.language.shortLabel)
                        .font(.system(size: 10.5, weight: .semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(StudioGhostButtonStyle(cornerRadius: 7))
                .onHover { hovering in
                    state.onHoverTooltip?(
                        hovering
                            ? CaptureHoverTooltip(
                                "Idioma da voz: \(state.voice.language.displayName)",
                                detail: "Clique para alternar entre PT e EN"
                            )
                            : nil
                    )
                }
                .accessibilityLabel("Alternar idioma da voz")

                // Voice dictation mic button
                let isListening = state.voice.state.isListening
                Button {
                    state.toggleVoiceDictation()
                } label: {
                    Image(systemName: isListening ? "stop.fill" : "mic.fill")
                        .font(.system(size: isListening ? 11 : 12.5, weight: .semibold))
                        .foregroundStyle(isListening ? StudioPalette.destructiveSolidToken.foregroundColor : MiniBoxTheme.Obsidian.ink)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isListening ? StudioPalette.destructiveSolidToken.backgroundColor : MiniBoxTheme.Obsidian.inset)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(
                                    isListening ? Color(red: 1.0, green: 0.54, blue: 0.58) : Color.white.opacity(0.13),
                                    lineWidth: isListening ? 1.1 : 0.75
                                )
                        )
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    state.onHoverTooltip?(
                        hovering
                            ? CaptureHoverTooltip(
                                isListening ? "Parar ditado por voz" : "Ditar por voz (\(state.voice.language.shortLabel))",
                                detail: "Transcreve ao vivo direto no campo de prompt"
                            )
                            : nil
                    )
                }
                .accessibilityLabel(isListening ? "Parar ditado por voz" : "Iniciar ditado por voz")

                // Send prompt button
                Button {
                    state.submitDraft()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(
                            state.canSubmitDraft
                                ? StudioPalette.violet
                                : MiniBoxTheme.Obsidian.faint.opacity(0.45)
                        )
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .disabled(!state.canSubmitDraft)
                .onHover { hovering in
                    state.onHoverTooltip?(
                        hovering
                            ? CaptureHoverTooltip("Enviar ao Estúdio IA", keycap: "Enter")
                            : nil
                    )
                }
                .accessibilityLabel("Enviar instrução ao Estúdio IA")
            }
        }
    }

    // MARK: - Tools Tab (All 10 Deterministic / Vision Superpowers)

    private var toolsContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 13) {
                // 1. Structured Extract (Texto / Tabela MD / Código)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        toolsSectionLabel("EXTRAIR (VISION LOCAL)")
                        Spacer()
                        if state.visionElementCount > 0 {
                            Text("\(state.visionElementCount) elementos")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                        }
                    }

                    HStack(spacing: 6) {
                        extractTile(mode: .text, shortTitle: "Texto")
                        extractTile(mode: .tableMarkdown, shortTitle: "Tabela MD")
                        extractTile(mode: .codeBlock, shortTitle: "Código")
                    }
                }

                // 2. Superpoderes (Clean 2-column layout, zero truncation)
                VStack(alignment: .leading, spacing: 6) {
                    toolsSectionLabel("SUPERPODERES DE CAPTURA")

                    let columns = [
                        GridItem(.flexible(), spacing: 7),
                        GridItem(.flexible(), spacing: 7)
                    ]
                    LazyVGrid(columns: columns, spacing: 7) {
                        StudioToolTile(
                            title: state.stepBadgeCount > 0 ? "Legenda (\(state.stepBadgeCount))" : "Legenda 1,2,3",
                            symbol: "list.number",
                            keycap: "N",
                            isActive: state.stepBadgeCount > 0,
                            tooltip: CaptureHoverTooltip("Legenda automática 1, 2, 3", keycap: "N", detail: "Lê o texto sob cada pino numerado e copia bullets"),
                            onHoverTooltip: { state.onHoverTooltip?($0) }
                        ) {
                            state.onCopyStepReview?()
                        }

                        StudioToolTile(
                            title: "Auto-Enquadrar",
                            symbol: "viewfinder.rectangular",
                            keycap: "F",
                            isActive: false,
                            tooltip: CaptureHoverTooltip("Auto-Enquadrar", keycap: "F", detail: "Ajusta o recorte ao card principal com margem simétrica"),
                            onHoverTooltip: { state.onHoverTooltip?($0) }
                        ) {
                            state.onAutoFrame?()
                        }

                        StudioToolTile(
                            title: state.stitchedCount > 0 ? "Costura (\(state.stitchedCount + 1))" : "Costura",
                            symbol: "rectangle.stack.badge.plus",
                            keycap: "⌘",
                            isActive: state.stitchedCount > 0,
                            tooltip: CaptureHoverTooltip("Costura Multi-Monitor", keycap: "⌘", detail: "Guarda e une até 4 recortes em uma única imagem"),
                            onHoverTooltip: { state.onHoverTooltip?($0) }
                        ) {
                            state.onStitchAdd?()
                        }

                        StudioToolTile(
                            title: state.ghostActive ? "Fantasma ON" : "Fantasma",
                            symbol: "square.on.square.intersection.dashed",
                            keycap: "D",
                            isActive: state.ghostActive,
                            disabled: !state.hasGhostReference && !state.ghostActive,
                            tooltip: CaptureHoverTooltip(
                                "Fantasma · Antes/Depois",
                                keycap: "D",
                                detail: state.hasGhostReference
                                    ? "Sobrepõe o último print com cortina e diff"
                                    : "Copie ou fixe (⌘P) um print antes para habilitar"
                            ),
                            onHoverTooltip: { state.onHoverTooltip?($0) }
                        ) {
                            state.onToggleGhost?()
                        }

                        StudioToolTile(
                            title: state.isWatchingRegion ? "Parar Vigia" : "Vigia → Radar",
                            symbol: state.isWatchingRegion ? "eye.slash" : "eye.trianglebadge.exclamationmark",
                            keycap: "W",
                            isActive: state.isWatchingRegion,
                            tooltip: CaptureHoverTooltip("Vigia de Região", keycap: "W", detail: "Monitora mudanças visuais e alerta o Radar"),
                            onHoverTooltip: { state.onHoverTooltip?($0) }
                        ) {
                            if state.isWatchingRegion {
                                state.onStopWatch?()
                            } else {
                                state.onStartWatch?()
                            }
                        }

                        StudioToolTile(
                            title: "Raio-X AX",
                            symbol: "scope",
                            keycap: "X",
                            isActive: state.hasProbeSnapshot,
                            tooltip: CaptureHoverTooltip("Raio-X do Elemento", keycap: "X", detail: "Inspeciona Accessibility API + OCR visível"),
                            onHoverTooltip: { state.onHoverTooltip?($0) }
                        ) {
                            state.onProbeElement?()
                        }

                        StudioToolTile(
                            title: state.relocationCount > 0 ? "Mover (\(state.relocationCount))" : "Arraste Correção",
                            symbol: "arrow.up.and.down.and.arrow.left.and.right",
                            keycap: "⌘⇧",
                            isActive: state.isRelocateMode || state.relocationCount > 0,
                            tooltip: CaptureHoverTooltip("Arraste a Correção", keycap: "⌘⇧", detail: "Move o elemento fotografado e mede Δx / Δy em pt"),
                            onHoverTooltip: { state.onHoverTooltip?($0) }
                        ) {
                            state.onToggleRelocateMode?()
                        }
                    }

                    if state.stitchedCount > 0 || state.relocationCount > 0 || state.hasProbeSnapshot {
                        StudioFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                            if state.stitchedCount > 0 {
                                microUtilityPill("Limpar costura (\(state.stitchedCount))", token: StudioPalette.warningToken) {
                                    state.onStitchClear?()
                                }
                            }
                            if state.relocationCount > 0 {
                                microUtilityPill("Limpar mover (\(state.relocationCount))", token: StudioPalette.warningToken) {
                                    state.onClearRelocations?()
                                }
                            }
                            if state.hasProbeSnapshot {
                                microUtilityPill("Copiar ficha Raio-X", token: StudioPalette.secondaryToken) {
                                    state.onCopyProbeReport?()
                                }
                            }
                        }
                        .padding(.top, 2)
                    }
                }

                // 3. Handoff Destinations
                VStack(alignment: .leading, spacing: 6) {
                    toolsSectionLabel("ENVIAR E CONTINUAR")

                    HStack(spacing: 7) {
                        Button {
                            state.onOpenFullChat?()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.82, green: 0.76, blue: 1.0))
                                Text("Chat completo")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                keycapBadge("⌘I")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(StudioPalette.raised)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(StudioPalette.violet.opacity(0.55), lineWidth: 0.85)
                            )
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            state.onHoverTooltip?(
                                hovering
                                    ? CaptureHoverTooltip("Abrir no Chat completo", keycap: "⌘I", detail: "Leva imagem + anotações para a janela de Chat")
                                    : nil
                            )
                        }

                        Button {
                            state.onSendToRadar?()
                        } label: {
                            let radar = StudioPalette.secondaryToken
                            HStack(spacing: 5) {
                                Image(systemName: "dot.radiowaves.left.and.right")
                                    .font(.system(size: 11, weight: .bold))
                                Text("Mandar ao Radar")
                                    .font(.system(size: 11, weight: .bold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(radar.foregroundColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(radar.backgroundColor)
                            )
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            state.onHoverTooltip?(
                                hovering
                                    ? CaptureHoverTooltip("Mandar ao Radar", detail: "Abre o resumo estruturado para o Veto Radar")
                                    : nil
                            )
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    private func extractTile(mode: SnapshotExtractMode, shortTitle: String) -> some View {
        StudioToolTile(
            title: shortTitle,
            symbol: mode.symbolName,
            keycap: nil,
            isActive: false,
            tooltip: CaptureHoverTooltip("Extrair \(mode.title)", detail: "Reconhece via Apple Vision e copia limpo"),
            onHoverTooltip: { state.onHoverTooltip?($0) }
        ) {
            state.onExtractStructured?(mode)
        }
    }

    private func toolsSectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .tracking(0.7)
            .foregroundStyle(MiniBoxTheme.Obsidian.faint)
    }

    private func microUtilityPill(
        _ title: String,
        token: MiniBoxTheme.ActionToken,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(token.foregroundColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(token.backgroundColor)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(token.borderColor, lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
    }

    private func keycapBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .foregroundStyle(MiniBoxTheme.Obsidian.muted)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 1.5)
            .background(
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .fill(Color.white.opacity(0.11))
            )
    }
}

// MARK: - Studio Obsidian Palette Tokens

enum StudioPalette {
    static let canvas = Color(red: 15/255, green: 17/255, blue: 23/255)
    static let panel = Color(red: 18/255, green: 21/255, blue: 28/255)
    static let raised = Color(red: 25/255, green: 29/255, blue: 38/255)
    static let violet = Color(red: 187/255, green: 170/255, blue: 1)
    static let cyan = Color(red: 0.44, green: 0.86, blue: 1.0)

    static var positiveToken: MiniBoxTheme.ActionToken { MiniBoxTheme.actionToken(for: .positive) }
    static var secondaryToken: MiniBoxTheme.ActionToken { MiniBoxTheme.actionToken(for: .secondary) }
    static var warningToken: MiniBoxTheme.ActionToken { MiniBoxTheme.actionToken(for: .warning) }
    static var destructiveSolidToken: MiniBoxTheme.ActionToken { MiniBoxTheme.actionToken(for: .destructiveSolid) }
}

// MARK: - Subcomponents

private struct StudioSegmentedTabButton: View {
    let tab: SnapshotStudioRailState.Tab
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: tab.symbolName)
                    .foregroundStyle(tab == .studioAI ? StudioPalette.violet : MiniBoxTheme.Obsidian.muted)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(tab.title)
                    .font(.system(size: 11.5, weight: isSelected ? .bold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(
                isSelected
                    ? MiniBoxTheme.Obsidian.ink
                    : (isHovering ? MiniBoxTheme.Obsidian.ink.opacity(0.92) : MiniBoxTheme.Obsidian.muted)
            )
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isSelected
                            ? StudioPalette.raised
                            : (isHovering ? Color.white.opacity(0.06) : Color.clear)
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.white.opacity(0.10) : Color.clear,
                        lineWidth: 0.75
                    )
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
        }
    }
}

private struct StudioPresetCard: View {
    let preset: SnapshotStudioRailState.CreativePreset
    let onHoverTooltip: (CaptureHoverTooltip?) -> Void
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: preset.symbolName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isHovering ? StudioPalette.violet : MiniBoxTheme.Obsidian.muted)
                    .frame(height: 22)

                Text(preset.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .lineLimit(1)

                Text(preset.subtitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(StudioPalette.raised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isHovering ? StudioPalette.violet.opacity(0.45) : Color.white.opacity(0.07),
                        lineWidth: 0.85
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
            onHoverTooltip(
                hovering
                    ? CaptureHoverTooltip(preset.title, detail: preset.prompt)
                    : nil
            )
        }
        .accessibilityLabel(preset.title)
    }
}

private struct StudioToolTile: View {
    let title: String
    let symbol: String
    let keycap: String?
    let isActive: Bool
    var disabled: Bool = false
    let tooltip: CaptureHoverTooltip
    let onHoverTooltip: (CaptureHoverTooltip?) -> Void
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isHovering && !disabled ? StudioPalette.violet : MiniBoxTheme.Obsidian.muted)
                    .frame(width: 15)

                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(
                        disabled
                            ? MiniBoxTheme.Obsidian.faint.opacity(0.45)
                            : MiniBoxTheme.Obsidian.ink
                    )
                    .lineLimit(1)

                Spacer(minLength: 2)

                if let keycap {
                    Text(keycap)
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(disabled ? MiniBoxTheme.Obsidian.faint.opacity(0.4) : MiniBoxTheme.Obsidian.muted)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .fill(Color.white.opacity(0.10))
                        )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isActive
                            ? Color.white.opacity(0.09)
                            : (isHovering && !disabled ? MiniBoxTheme.Obsidian.inset : MiniBoxTheme.Obsidian.card)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isActive
                            ? Color.white.opacity(0.18)
                            : (isHovering && !disabled ? StudioPalette.violet.opacity(0.45) : Color.white.opacity(0.10)),
                        lineWidth: 0.85
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
            onHoverTooltip(hovering ? tooltip : nil)
        }
        .accessibilityLabel(tooltip.title)
    }
}

private struct StudioIconButton: View {
    let symbol: String
    let tint: Color
    let hoverTint: Color
    let size: CGFloat
    let tooltip: CaptureHoverTooltip
    let onHoverTooltip: (CaptureHoverTooltip?) -> Void
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isHovering ? hoverTint : tint)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isHovering ? Color.white.opacity(0.12) : Color.white.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isHovering ? Color.white.opacity(0.18) : Color.clear, lineWidth: 0.75)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
            onHoverTooltip(hovering ? tooltip : nil)
        }
        .accessibilityLabel(tooltip.title)
    }
}

// MARK: - Wrapping Flow Layout (macOS 14+ Native Layout)

private struct StudioFlowLayout: Layout {
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat

    init(horizontalSpacing: CGFloat = 6, verticalSpacing: CGFloat = 6) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            currentX += size.width
            totalWidth = max(totalWidth, currentX)
            currentX += horizontalSpacing
        }
        return CGSize(
            width: proposal.width ?? totalWidth,
            height: currentY + rowHeight
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + horizontalSpacing
        }
    }
}

/// Calm ghost control of the Studio rail: no box and no stroke at rest, a soft fill only on hover or press.
struct StudioGhostButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 7

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, cornerRadius: cornerRadius)
    }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let cornerRadius: CGFloat
        @State private var isHovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            configuration.label
                .foregroundStyle(isHovering ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.muted)
                .background(shape.fill(configuration.isPressed ? MiniBoxTheme.Obsidian.pressed
                    : isHovering ? MiniBoxTheme.Obsidian.hover : Color.clear))
                .contentShape(shape)
                .onHover { isHovering = $0 }
        }
    }
}
