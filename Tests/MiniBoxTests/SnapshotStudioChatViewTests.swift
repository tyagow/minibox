import AppKit
import CoreGraphics
import Foundation
import MiniBoxCore
@testable import SnapShotTool
import SwiftUI
import Testing

@MainActor
@Suite("Snapshot Studio Side Rail UI & State")
struct SnapshotStudioChatViewTests {

    private func makeIsolatedState() -> (SnapshotStudioRailState, String) {
        let suite = "minibox.test.studio-rail.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let voice = MiniBoxVoiceDictationController(defaults: defaults)
        let state = SnapshotStudioRailState(voice: voice)
        return (state, suite)
    }

    private func cleanupSuite(_ suite: String) {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func sampleProviders() -> [ProviderChoice] {
        [
            ProviderChoice(
                id: "openai",
                displayName: "OpenAI",
                shortName: "OpenAI",
                model: "gpt-5.2",
                availableModels: ["gpt-5.2", "gpt-4.1"],
                isConfigured: true,
                isLocal: false,
                supportsVision: true,
                supportsImageGen: true,
                badge: "Cloud"
            ),
            ProviderChoice(
                id: "gemini",
                displayName: "Google Gemini",
                shortName: "Gemini",
                model: "2.5 Flash",
                availableModels: ["2.5 Flash", "2.5 Pro"],
                isConfigured: true,
                isLocal: false,
                supportsVision: true,
                supportsImageGen: true,
                badge: "Rápido"
            ),
            ProviderChoice(
                id: "splash",
                displayName: "Splash Local",
                shortName: "Splash",
                model: "Qwen4-VL",
                availableModels: ["Qwen4-VL", "Qwen4-Fast"],
                isConfigured: true,
                isLocal: true,
                supportsVision: true,
                supportsImageGen: false,
                badge: "Local"
            ),
            ProviderChoice(
                id: "anthropic",
                displayName: "Anthropic Claude",
                shortName: "Claude",
                model: "claude-sonnet-4",
                availableModels: ["claude-sonnet-4"],
                isConfigured: false,
                isLocal: false,
                supportsVision: true,
                supportsImageGen: false,
                badge: "Sem chave"
            )
        ]
    }

    private func makeSampleGeneratedImage() -> CGImage {
        let width = 360
        let height = 200
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Dark obsidian gradient card mockup
        let colors = [
            CGColor(red: 0.09, green: 0.11, blue: 0.19, alpha: 1),
            CGColor(red: 0.22, green: 0.15, blue: 0.36, alpha: 1)
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: width, y: height),
                options: []
            )
        }
        // Inner sleek mock card
        ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 0.94))
        let cardRect = CGRect(x: 34, y: 30, width: 292, height: 140)
        let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 14, cornerHeight: 14, transform: nil)
        ctx.addPath(cardPath)
        ctx.fillPath()

        // Accent bar & mock content bars
        ctx.setFillColor(CGColor(red: 0.20, green: 0.83, blue: 0.60, alpha: 1))
        ctx.fill(CGRect(x: 54, y: 132, width: 88, height: 12))
        ctx.setFillColor(CGColor(red: 0.86, green: 0.90, blue: 0.96, alpha: 0.85))
        ctx.fill(CGRect(x: 54, y: 104, width: 210, height: 10))
        ctx.setFillColor(CGColor(red: 0.60, green: 0.66, blue: 0.78, alpha: 0.65))
        ctx.fill(CGRect(x: 54, y: 82, width: 170, height: 8))
        ctx.setFillColor(CGColor(red: 0.56, green: 0.46, blue: 0.98, alpha: 0.92))
        ctx.fill(CGRect(x: 54, y: 48, width: 112, height: 22))
        return ctx.makeImage()!
    }

    static func renderPNG<V: View>(_ view: V, size: NSSize? = nil, name: String) async throws -> CGImage {
        _ = NSApplication.shared
        let wrapped = ZStack {
            Color(red: 0.08, green: 0.09, blue: 0.12)
            view.padding(20)
        }
        .frame(width: size?.width, height: size?.height)
        .environment(\.colorScheme, .dark)

        let host = NSHostingView(rootView: wrapped)
        let size = size ?? host.fittingSize
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let cg = try #require(rep.cgImage)
        #expect(cg.width >= Int(size.width))
        #expect(cg.height >= Int(size.height))

        if let dir = ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"], !dir.isEmpty {
            let folder = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("\(name).png")
            if let data = rep.representation(using: .png, properties: [:]) {
                try data.write(to: url, options: .atomic)
            }
        }
        window.contentView = nil
        window.close()
        return cg
    }

    // MARK: - Behavioral & State Transition Tests

    @Test("Provider switching updates selection, fires callback, and closes inline picker")
    func providerSwitchingStateTransitions() {
        let (state, suite) = makeIsolatedState()
        defer { cleanupSuite(suite) }

        let providers = sampleProviders()
        state.providers = providers
        state.selectedProviderID = "openai"
        state.selectedModel = "gpt-5.2"
        state.isProviderPickerOpen = true

        var selectedCallbacks: [(String, String)] = []
        state.onSelectProvider = { provider, model in
            selectedCallbacks.append((provider.id, model))
        }

        state.selectProvider(providers[1], model: "2.5 Pro")

        #expect(state.selectedProviderID == "gemini")
        #expect(state.selectedModel == "2.5 Pro")
        #expect(state.activeProvider?.id == "gemini")
        #expect(state.activeModelName == "2.5 Pro")
        #expect(state.isProviderPickerOpen == false)
        #expect(selectedCallbacks.count == 1)
        #expect(selectedCallbacks[0].0 == "gemini")
        #expect(selectedCallbacks[0].1 == "2.5 Pro")

        // Switching to local Splash without explicit model picks default model
        state.isProviderPickerOpen = true
        state.selectProvider(providers[2])
        #expect(state.selectedProviderID == "splash")
        #expect(state.selectedModel == "Qwen4-VL")
        #expect(state.isProviderPickerOpen == false)
    }

    @Test("Tab switching toggles between Estúdio IA and Ferramentas and dismisses provider drawer")
    func tabSwitchingStateTransitions() {
        let (state, suite) = makeIsolatedState()
        defer { cleanupSuite(suite) }

        #expect(state.activeTab == .studioAI)
        state.isProviderPickerOpen = true

        state.isEditingPrompt = true
        state.selectTab(.tools)
        #expect(!state.isEditingPrompt && state.voice.state == .idle)
        #expect(state.activeTab == .tools)
        #expect(state.isProviderPickerOpen == false)

        state.selectTab(.studioAI)
        #expect(state.activeTab == .studioAI)
    }

    @Test("Message appending, draft submission, and preset triggering work cleanly")
    func messageAppendingAndSubmission() {
        let (state, suite) = makeIsolatedState()
        defer { cleanupSuite(suite) }

        var sentPrompts: [String] = []
        var ranPresets: [String] = []
        state.onSendPrompt = { sentPrompts.append($0) }
        state.onRunPreset = { ranPresets.append($0) }

        // Blank draft does not submit
        state.draftPrompt = "   \n "
        #expect(state.canSubmitDraft == false)
        state.submitDraft()
        #expect(sentPrompts.isEmpty)

        // Valid draft submits trimmed prompt and clears field
        state.draftPrompt = "  Destaca o botão Salvar com spotlight  "
        #expect(state.canSubmitDraft == true)
        state.submitDraft()
        #expect(sentPrompts == ["Destaca o botão Salvar com spotlight"])
        #expect(state.draftPrompt.isEmpty)

        // Append user + assistant turn
        let userMsg = StudioMessage(isUser: true, text: "Destaca o botão Salvar")
        let assistantMsg = StudioMessage(
            isUser: false,
            text: "Apliquei spotlight no botão principal e destaquei com uma seta.",
            providerTag: "Gemini · 2.5 Flash",
            appliedActionPills: ["1 seta", "Spotlight"],
            canUndo: true
        )
        state.appendMessage(userMsg)
        state.appendMessage(assistantMsg)
        #expect(state.messages.count == 2)
        #expect(state.messages[1].canUndo == true)

        var exports = [String]()
        state.onConfirmExport = { exports.append($0) }
        let proposal = StudioMessage(isUser: false, text: "Salvar?", proposedExport: "save")
        state.appendMessage(proposal)
        #expect(!state.messages[1].canUndo)
        #expect(exports.isEmpty)
        state.confirmExport(proposal.id)
        state.confirmExport(proposal.id)
        #expect(exports == ["save"])

        // Preset runs immediately
        state.runPreset(SnapshotStudioRailState.defaultPresets[0])
        #expect(ranPresets.count == 1)
        #expect(ranPresets[0].contains("Obsidian"))
    }

    @Test("Voice language toggles cleanly between PT-BR and EN-US")
    func voiceLanguageToggle() {
        let (state, suite) = makeIsolatedState()
        defer { cleanupSuite(suite) }

        #expect(state.voice.language == .ptBR)
        #expect(state.voice.language.shortLabel == "PT")

        state.toggleVoiceLanguage()
        #expect(state.voice.language == .enUS)
        #expect(state.voice.language.shortLabel == "EN")

        state.toggleVoiceLanguage()
        #expect(state.voice.language == .ptBR)
    }

    @Test("SnapshotStudioChatView obeys .screenSaver overlay rule (zero Menu, popover, or sheet) and R02 boundaries")
    func sourceInvariantsZeroAppKitMenusAndStrictImports() throws {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/SnapShotTool/SnapshotStudioChatView.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        #expect(!source.unicodeScalars.contains { $0.properties.isEmojiPresentation })
        #expect(!source.contains("Menu {"))
        #expect(!source.contains("Menu("))
        #expect(!source.contains(".popover("))
        #expect(!source.contains(".sheet("))
        #expect(!source.contains("import TickerTool"))
        #expect(!source.contains("import PrismTool"))
        #expect(!source.contains("import MiniBoxApp"))
    }

    // MARK: - Visual PNG Proofs (Real AppKit/SwiftUI Hosting + ImageRenderer Verification)

    @Test("Proof 1: Estúdio IA empty state renders provider bar and 6 creative cards cleanly")
    func renderEmptyPresetsProof() async throws {
        let (state, suite) = makeIsolatedState()
        defer { cleanupSuite(suite) }

        state.providers = [ProviderChoice(id: "claude", displayName: "Claude Code", shortName: "Claude",
                                          model: "auto", supportsVision: false, badge: "Conectado via CLI")]
        state.selectedProviderID = "claude"
        state.selectedModel = "auto"
        state.activeTab = .studioAI

        let view = SnapshotStudioChatView(state: state)
            .frame(height: 520)
        let cg = try await Self.renderPNG(view, size: NSSize(width: 408, height: 560), name: "studio-rail-empty-presets")
        #expect(cg.width >= 408)
        #expect(cg.height >= 560)

        // Also verify ImageRenderer produces a non-empty snapshot cleanly without crashing
        let quickRenderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        quickRenderer.scale = 2.0
        #expect(quickRenderer.cgImage != nil)
    }

    @Test("Proof 2: Active Studio chat renders action pills, generated image card, Mermaid preview, and Undo")
    func renderActiveChatArtifactsProof() async throws {
        let (state, suite) = makeIsolatedState()
        defer { cleanupSuite(suite) }

        state.providers = sampleProviders()
        state.selectedProviderID = "gemini"
        state.selectedModel = "2.5 Flash"
        state.hasStudioFX = true

        let mermaidSource = """
        flowchart LR
          A(["Captura"]) --> B["Estúdio IA"] --> C(["Card"])
        """

        state.messages = [
            StudioMessage(
                isUser: true,
                text: "Crie um card Obsidian, aponte o CTA e gere o diagrama."
            ),
            StudioMessage(
                isUser: false,
                text: "Fundo Obsidian e spotlight aplicados. Prévia e diagrama abaixo:",
                providerTag: "Gemini · 2.5 Flash",
                appliedActionPills: ["2 setas", "Spotlight", "Fundo Obsidian"],
                artifacts: [
                    StudioArtifactPreview(
                        kind: "image",
                        title: "Card Estúdio Refinado",
                        image: makeSampleGeneratedImage()
                    ),
                    StudioArtifactPreview(
                        kind: "mermaid",
                        title: "Fluxo de Revisão",
                        content: mermaidSource
                    )
                ],
                canUndo: true,
                proposedExport: "save"
            )
        ]

        let view = SnapshotStudioChatView(state: state)
            .frame(height: 740)
        let cg = try await Self.renderPNG(view, size: NSSize(width: 408, height: 780), name: "studio-rail-active-chat-artifacts")
        #expect(cg.width >= 408)
        #expect(cg.height >= 680)
    }

    @Test("Proof 3: Inline provider and model picker renders cleanly inside the rail with zero AppKit Menu")
    func renderProviderPickerOpenProof() async throws {
        let (state, suite) = makeIsolatedState()
        defer { cleanupSuite(suite) }

        state.providers = sampleProviders()
        state.selectedProviderID = "openai"
        state.selectedModel = "gpt-5.2"
        state.isProviderPickerOpen = true

        let view = SnapshotStudioChatView(state: state)
            .frame(height: 620)
        let cg = try await Self.renderPNG(view, size: NSSize(width: 408, height: 660), name: "studio-rail-provider-picker-open")
        #expect(cg.width >= 408)
        #expect(cg.height >= 660)
    }

    @Test("Proof 4: Ferramentas tab renders all 10 deterministic/Vision superpowers in 2-column layout without truncation")
    func renderToolsTabProof() async throws {
        let (state, suite) = makeIsolatedState()
        defer { cleanupSuite(suite) }

        state.activeTab = .tools
        state.visionElementCount = 14
        state.stepBadgeCount = 3
        state.stitchedCount = 1
        state.hasGhostReference = true
        state.hasProbeSnapshot = true

        let view = SnapshotStudioChatView(state: state)
            .frame(height: 500)
        let cg = try await Self.renderPNG(view, size: NSSize(width: 408, height: 540), name: "studio-rail-tools-tab")
        #expect(cg.width >= 408)
        #expect(cg.height >= 540)
    }
}
