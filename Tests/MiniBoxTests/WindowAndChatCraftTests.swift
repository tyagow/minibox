import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool

@MainActor
@Suite("Craft Pass C1 & C5 — Obsidian Window Rail & Calm Chat Composer")
struct WindowAndChatCraftTests {
    @Test("C1 rail palette matches unified Obsidian hex values")
    func railPaletteHexTokens() {
        #expect(MainRailPalette.voidSRGB.hex == "#07080B")
        #expect(MainRailPalette.raisedSRGB.hex == "#191D26")
        #expect(MainRailPalette.darkInkSRGB.hex == "#071013")
    }

    @Test("C1 unread and alert rail badges strictly pass R18 WCAG contrast with darkInk")
    func railBadgeContrastPassesR18() {
        let coralRatio = MiniBoxTheme.wcagContrastRatio(MainRailPalette.darkInkSRGB, MainRailPalette.badgeCoralSRGB)
        let amberRatio = MiniBoxTheme.wcagContrastRatio(MainRailPalette.darkInkSRGB, MainRailPalette.badgeAmberSRGB)
        #expect(coralRatio >= 5.3)
        #expect(amberRatio >= 5.3)
    }

    @Test("C5 chat palette matches unified Obsidian surfaces and passes WCAG contrast")
    func chatPaletteAndContrast() {
        #expect(ChatStyle.voidSRGB.hex == "#07080B")
        #expect(ChatStyle.canvasSRGB.hex == "#0B0D12")
        #expect(ChatStyle.elevatedSRGB.hex == "#12151C")
        #expect(ChatStyle.raisedSRGB.hex == "#191D26")
        #expect(ChatStyle.inkSRGB.hex == "#EDF1F7")
        #expect(ChatStyle.mutedSRGB.hex == "#B6BECB")
        #expect(ChatStyle.faintSRGB.hex == "#9AA3B2")
        #expect(ChatStyle.darkInkSRGB.hex == "#071013")

        #expect(MiniBoxTheme.wcagContrastRatio(ChatStyle.inkSRGB, ChatStyle.elevatedSRGB) >= 10.0)
        #expect(MiniBoxTheme.wcagContrastRatio(ChatStyle.inkSRGB, ChatStyle.raisedSRGB) >= 10.0)
        #expect(MiniBoxTheme.wcagContrastRatio(ChatStyle.mutedSRGB, ChatStyle.canvasSRGB) >= 8.0)
        #expect(MiniBoxTheme.wcagContrastRatio(ChatStyle.faintSRGB, ChatStyle.canvasSRGB) >= 6.0)
    }

    @Test("C5 active send button accent colors strictly pass R18 WCAG contrast with darkInk")
    func sendButtonModeContrastPassesR18() {
        let modeSRGBs: [(PrismChatMode, MiniBoxTheme.SRGB)] = [
            (.fast, .init(r: 1.0, g: 0.80, b: 0.38)),
            (.web, .init(r: 0.46, g: 0.77, b: 1.0)),
            (.visual, .init(r: 0.82, g: 0.66, b: 1.0)),
            (.deep, .init(r: 0.42, g: 0.88, b: 0.74))
        ]
        for (mode, bg) in modeSRGBs {
            let ratio = MiniBoxTheme.wcagContrastRatio(ChatStyle.darkInkSRGB, bg)
            #expect(ratio >= 5.3, "Mode \(mode.rawValue) send button contrast \(ratio) below R18")
        }
    }

    @Test("C5 composer action groups keep every control visible, tooltipped, and free of duplicate fast chip")
    func composerActionGroupsContract() {
        let coordinator = ChatCoordinator()
        let view = ChatView(chat: coordinator, window: coordinator.main)
        let groups = view.composerActionGroups

        #expect(groups.count == 3)
        #expect(groups[0].map(\.id) == ["mode.fast", "mode.web", "mode.visual", "mode.deep"])
        #expect(groups[1].map(\.id) == ["folder", "skills", "memory", "instructions"])
        #expect(groups[2].map(\.id).prefix(3) == ["clipboard", "file", "shortcuts"])

        // Default fast mode stays calm (no duplicate amber chip beside the unified model/tier pill).
        let fastItem = groups[0].first { $0.id == "mode.fast" }
        #expect(fastItem?.isOn == true)
        #expect(fastItem?.calmWhenOn == true)

        // Every control has a non-empty tooltip & accessibility title.
        for item in groups.joined() {
            #expect(!item.title.isEmpty)
            #expect(!item.helpText.isEmpty)
        }
    }

    @Test("C5 ephemeral chat hides persistent memory and screen capture controls")
    func ephemeralComposerActionGroups() {
        let coordinator = ChatCoordinator()
        coordinator.openAnonymous(in: coordinator.main)
        let view = ChatView(chat: coordinator, window: coordinator.main)
        let ids = Set(view.composerActionGroups.joined().map(\.id))

        #expect(!ids.contains("memory"))
        #expect(!ids.contains("capture"))
        #expect(ids.contains("folder"))
        #expect(ids.contains("clipboard"))
        #expect(ids.contains("file"))
    }
}
