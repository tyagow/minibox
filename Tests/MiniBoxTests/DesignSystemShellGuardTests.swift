import Foundation
import Testing

/// docs/DESIGN_SYSTEM.md §6.4 and §7: every window, panel, desk card and popover wears the one shared glass, and no
/// file grows a new copy of a color, a radius or a spring. The lists below are the only exceptions, each with its reason.
/// The literal counts are a ratchet taken on 2026-12-14: a file that loses a literal must lower its number here, so the
/// lists only shrink. A new color, radius or spring goes in `MiniBoxTheme` (MiniBoxTheme.swift, MiniBoxDesignTokens.swift
/// or MiniBoxWindowShell.swift) and is used by name.
@Suite("Design system: one window glass, no new literals")
struct DesignSystemShellGuardTests {
    // MARK: Windows and popovers

    /// A file that makes a window must dress it with one of these.
    static let shellHelpers = ["miniBoxWindowShell(", "MiniBoxWindowShellHost.prepare(", "MiniBoxDesktopCard", "miniAppFloatingCard("]

    /// Files that make a window without the shared shell, and why.
    static let windowExceptions: [String: String] = [
        "Sources/MiniBoxApp/MainWindow.swift": "The main window is the reference glass the shell copies (MainWindowView paints it).",
        "Sources/MiniBoxCore/MiniBoxTooltip.swift": "A tooltip is a small label panel with its own owner and tests (MiniBoxTooltipTests).",
        "Sources/SnapShotTool/CaptureOverlayWindow.swift": "The capture overlay covers the whole screen and must stay see-through, not glass.",
        "Sources/MiniBoxCore/MiniBoxCenterWindow.swift": "The Center is a round dot and bloom, not a rectangle; its colors are tokens (MiniBoxCenter.swift).",
    ]

    /// Popovers and sheets per file, and where their glass comes from. A new popover needs a line here.
    static let popovers: [String: (count: Int, glass: String)] = [
        "Sources/PrismTool/ChatImageStudioView.swift": (9, "Estúdio keeps its StudioDusk theme (docs/DESIGN_SYSTEM.md §8, item 5)."),
        "Sources/PrismTool/ChatComposer.swift": (3, "panelContent: MiniBoxPopoverShell, MiniBoxContextPanel or .miniBoxPopoverGlass() in ChatPanels."),
        "Sources/MiniBoxApp/MobileSettingsView.swift": (1, ".miniBoxPopoverGlass() on the sheet."),
        "Sources/TickerTool/TickerSourceRules.swift": (1, "TickerSourceEditor ends in .miniBoxPopoverGlass()."),
        "Sources/TickerTool/TickerAIChannelFilter.swift": (1, "filterPopover ends in .miniBoxPopoverGlass()."),
        "Sources/TickerTool/TickerSurfaceView.swift": (3, "archiveDrawer: MiniBoxPopoverShell; sources: .miniBoxPopoverGlass(); TickerRadarOptions: MiniBoxPopoverShell."),
        "Sources/TickerTool/TickerContextPicker.swift": (2, ".miniBoxPopoverGlass() on both."),
        "Sources/SnapShotTool/PinnedImageWindow.swift": (1, ".miniBoxPopoverGlass() on the sheet."),
        "Sources/MiniBoxCore/MiniBoxContextViews.swift": (2, "MiniBoxContextPanel(inPopover: true) is a MiniBoxPopoverShell."),
        "Sources/MiniBoxCore/MiniBoxScaleControls.swift": (1, "controls is a MiniBoxPopoverShell."),
        "Sources/MiniBoxCore/MiniBoxVisualMockSandbox.swift": (1, "composer(pin).miniBoxPopoverGlass()."),
    ]

    @Test("Every window, panel and desk card is made through the shared shell")
    func windowsUseTheShell() {
        let window = Self.regex(#"\b(?:NSWindow|NSPanel|\#(Self.windowSubclasses.joined(separator: "|")))\((?:\s*contentRect:|\s*$|\))"#)
        let makers = Self.sources.filter { Self.count(window, in: $0.value) > 0 }.map(\.key)
        #expect(makers.count >= 10, "the window search found too few files: \(makers.sorted())")
        for file in makers.sorted() where Self.windowExceptions[file] == nil {
            let dressed = Self.sources[file]!.contains { line in Self.shellHelpers.contains { line.contains($0) } }
            #expect(dressed, "\(file) makes a window without .miniBoxWindowShell(), MiniBoxWindowShellHost.prepare() or MiniBoxDesktopCard")
        }
        for file in Self.windowExceptions.keys {
            #expect(makers.contains(file), "\(file) makes no window any more: remove it from windowExceptions")
        }
    }

    @Test("Every popover and sheet is listed with the glass it wears")
    func popoversWearTheGlass() {
        let popover = Self.regex(#"\.(?:popover|sheet)\("#)
        var found: [String: Int] = [:]
        for (file, lines) in Self.sources {
            let n = Self.count(popover, in: lines)
            if n > 0 { found[file] = n }
        }
        for (file, n) in found.sorted(by: { $0.key < $1.key }) {
            #expect(Self.popovers[file]?.count == n,
                    "\(file) has \(n) popovers or sheets; dress new ones with MiniBoxPopoverShell or .miniBoxPopoverGlass() and update DesignSystemShellGuardTests.popovers")
        }
        for file in Self.popovers.keys where found[file] == nil {
            Issue.record("\(file) has no popover any more: remove it from DesignSystemShellGuardTests.popovers")
        }
    }

    // MARK: One transparency (Ajustes › Estilo e tema)

    /// Files that may draw a desktop blur themselves, and why. Everything else uses `MiniBoxGlassBackdrop`.
    static let materialFiles: [String: String] = [
        "Sources/MiniBoxCore/MiniBoxAppearance.swift": "MiniBoxGlassBackdrop: the one backdrop, it reads MiniBoxAppearance.",
        "Sources/MiniBoxCore/MiniBoxTheme.swift": "VisualEffectBlur itself, and the .glass tier of obsidianSurface, a card inside a window.",
        "Sources/MiniBoxApp/MainWindowView.swift": "GlassVibrancy, drawn only by MainGlassBackdrop, which reads MiniBoxAppearance.",
    ]

    /// Files that may set a window's own opacity or color, and why. Everything else calls MiniBoxWindowShellHost.prepare.
    static let windowOpacityFiles: [String: String] = [
        "Sources/MiniBoxCore/MiniBoxWindowShell.swift": "MiniBoxWindowShellHost.prepare: the one place that clears a window.",
        "Sources/MiniBoxCore/MiniBoxWindowPolicy.swift": "install gives a titled window the stage color under the system title bar.",
        "Sources/MiniBoxApp/MainWindow.swift": "The main window is clear; MainGlassBackdrop reads MiniBoxAppearance.",
        "Sources/SnapShotTool/CaptureOverlayWindow.swift": "The capture overlay covers the screen; it is not a glass surface.",
        "Sources/MiniBoxCore/MiniBoxTooltip.swift": "The tooltip label panel, 97% solid at every step (MiniBoxTooltipTests).",
    ]

    /// Files that may paint the window, popover or stage colors directly, and why.
    static let paintFiles: [String: String] = [
        "Sources/MiniBoxCore/MiniBoxAppearance.swift": "MiniBoxGlassBackdrop lays the veil and the fill for the chosen level.",
        "Sources/MiniBoxApp/MainWindowView.swift": "MainGlassBackdrop lays the stage veil for the chosen level.",
    ]

    static let materialPattern = #"VisualEffectBlur\(|NSVisualEffectView\(\)"#
    static let windowOpacityPattern = #"\b(?:panel|window|win|tip|hudPanel)\.(?:isOpaque|backgroundColor)\s*="#
    static let paintPattern = #"\b(?:VetoGlass|RadarGlass)\.(?:pane|popover)\b|TheaterGlass\.stage\b"#

    @Test("No surface draws its own desktop blur: every window, panel, popover and HUD uses MiniBoxGlassBackdrop")
    func materialsComeFromTheBackdrop() { Self.only(Self.materialPattern, in: Self.materialFiles, "a desktop blur") }

    @Test("No surface sets its own window opacity: windows go through MiniBoxWindowShellHost.prepare")
    func windowOpacityComesFromTheHost() { Self.only(Self.windowOpacityPattern, in: Self.windowOpacityFiles, "a window opacity") }

    @Test("No surface paints the pane, popover or stage colors itself: it reads the transparency through the backdrop")
    func fillsComeFromTheBackdrop() { Self.only(Self.paintPattern, in: Self.paintFiles, "a glass fill") }

    static func only(_ pattern: String, in allowed: [String: String], _ what: String) {
        let regex = Self.regex(pattern)
        let found = Set(sources.filter { count(regex, in: $0.value) > 0 }.map(\.key))
        for file in found.subtracting(allowed.keys).sorted() {
            Issue.record("\(file) sets \(what) of its own: use MiniBoxGlassBackdrop, .miniBoxWindowShell() or MiniBoxWindowShellHost.prepare")
        }
        for file in Set(allowed.keys).subtracting(found).sorted() {
            Issue.record("\(file) no longer sets \(what): remove it from the list in DesignSystemShellGuardTests")
        }
    }

    // MARK: Literals

    static let tokenFiles: Set<String> = [
        "Sources/MiniBoxCore/MiniBoxTheme.swift",
        "Sources/MiniBoxCore/MiniBoxDesignTokens.swift",
        "Sources/MiniBoxCore/MiniBoxWindowShell.swift",
        "Sources/MiniBoxCore/MiniBoxAppearance.swift",
    ]

    static let colorPattern = #"\b(?:NS)?Color\((?:red|white|hue|calibratedRed|calibratedWhite|srgbRed|deviceRed|displayP3Red|hex):|\bColor\(\.sRGB,|\bSRGB\(r:"#
    static let radiusPattern = #"cornerRadius:\s*[0-9]"#
    static let springPattern = #"\.(?:spring|interpolatingSpring|bouncy|snappy)\b(?:\(|\s|,|\)|$)"#
    /// A font with a fixed point size ignores the text size Tiago picks in Ajustes ("Vale para todo o Veto").
    static let fontSizePattern = #"\.system\(size:"#
    /// `MiniBoxScaleMetrics.font(_:)` and `iconFont(_:)` are where a point size becomes a font, so they may say it.
    static let fontTokenFiles: Set<String> = tokenFiles.union(["Sources/MiniBoxSharedCore/MiniBoxDisplayScale.swift"])

    @Test("No file gains a raw color literal outside the token files")
    func colorLiterals() { Self.ratchet(Self.colorPattern, Self.colorLiterals, "color literal", use: "MiniBoxTheme.Obsidian, VetoGlass, GlassShell or PlaceAccent") }

    @Test("No file gains a raw corner radius outside the token files")
    func radiusLiterals() { Self.ratchet(Self.radiusPattern, Self.radiusLiterals, "radius literal", use: "MiniBoxTheme.Radius") }

    @Test("No file gains a raw spring outside the token files")
    func springLiterals() { Self.ratchet(Self.springPattern, Self.springLiterals, "spring", use: "MiniBoxTheme.Motion") }

    @Test("No file gains a fixed font size: text goes through metrics.font, glyphs through metrics.iconFont")
    func fontSizeLiterals() {
        Self.ratchet(Self.fontSizePattern, Self.fontSizeLiterals, "fixed font size",
                     use: "metrics.font(_:weight:design:) or metrics.iconFont(_:weight:design:)", skipping: Self.fontTokenFiles)
    }

    /// AppKit control styles that keep the system size whatever the text size (W15Y probe on macOS 26: push buttons stay
    /// 24 pt, pop-ups, segments and switch knobs keep theirs, the borderless menu draws its title at 13 pt). Use
    /// `.miniBoxSecondary` / `.miniBoxPrimary`, `.miniBoxField`, `.miniBoxSwitch`, `MiniBoxMenuPicker`,
    /// `MiniBoxSegmentedPicker` or `.miniBoxDrawnMenu()` (MiniBoxScaledControls.swift).
    static let nativeControlPattern = #"\.buttonStyle\(\.(?:bordered|borderedProminent|automatic|borderless|link)\)|\.toggleStyle\(\.(?:switch|checkbox)\)|\.textFieldStyle\(\.roundedBorder\)|\.pickerStyle\(\.(?:menu|segmented)\)|\bStepper\(|\.menuStyle\(\.borderlessButton\)"#
    /// `Button("…")` with words, as the start of a statement whose modifier chain sets no `.buttonStyle(`.
    static let textButtonPattern = #"(?<![A-Za-z_.])Button\("[^"]"#

    @Test("No file gains a native control that keeps the system size: controls grow with the text")
    func nativeControlStyles() {
        Self.ratchet(Self.nativeControlPattern, Self.nativeControls, "native control style",
                     use: ".buttonStyle(.miniBoxSecondary), .textFieldStyle(.miniBoxField), .toggleStyle(.miniBoxSwitch), MiniBoxMenuPicker or MiniBoxSegmentedPicker",
                     skipping: [])
    }

    /// An unstyled text button is an AppKit push button unless a parent sets a style. A file that inherits `.plain` from a
    /// parent still counts here; giving the button its own style lowers the count. Menu and context-menu items count too.
    @Test("No file gains an unstyled text button: say its style where it is made")
    func unstyledTextButtons() {
        var found: [String: Int] = [:]
        for (file, lines) in Self.sources {
            let n = Self.unstyledTextButtons(in: lines)
            if n > 0 { found[file] = n }
        }
        for (file, n) in found.sorted(by: { $0.key < $1.key }) {
            let limit = Self.unstyledButtons[file] ?? 0
            #expect(n <= limit, "\(file) has \(n) unstyled text buttons, allowed \(limit): add .buttonStyle(.miniBoxSecondary), .miniBoxPrimary or .plain")
            #expect(n >= limit, "\(file) dropped to \(n) unstyled text buttons: lower its number in DesignSystemShellGuardTests to \(n)")
        }
        for file in Self.unstyledButtons.keys where found[file] == nil {
            Issue.record("\(file) has no unstyled text button any more: remove it from DesignSystemShellGuardTests.unstyledButtons")
        }
    }

    /// Counts `Button("…")` statements whose own modifier chain (the lines that follow and start with `.` or `}.`, after the
    /// closure closes) has no `.buttonStyle(`.
    static func unstyledTextButtons(in lines: [String]) -> Int {
        let regex = Self.regex(Self.textButtonPattern)
        func braces(_ line: String) -> Int { line.filter { $0 == "{" }.count - line.filter { $0 == "}" }.count }
        var total = 0
        for (index, line) in lines.enumerated() {
            for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                guard let range = Range(match.range, in: line) else { continue }
                let rest = String(line[range.lowerBound...])
                var depth = braces(rest)
                var styled = rest.contains(".buttonStyle(")
                var next = index + 1
                while !styled, next < lines.count {
                    let following = lines[next]
                    if depth > 0 {
                        depth += braces(following)
                        if depth <= 0, following.contains(".buttonStyle(") { styled = true }
                    } else if following.hasPrefix(".") || following.hasPrefix("}.") {
                        styled = following.contains(".buttonStyle(")
                        depth += braces(following)
                    } else {
                        break
                    }
                    next += 1
                }
                if !styled { total += 1 }
            }
        }
        return total
    }

    @Test("The guard sees literals when they are there")
    func guardSeesLiterals() {
        let sample = ["let a = Color(red: 1, green: 0, blue: 0)", "RoundedRectangle(cornerRadius: 9)",
                      "withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {}", "// Color(red: 1, green: 1, blue: 1)",
                      "Text(a).font(.system(size: 11, weight: .semibold))", "// Text(b).font(.system(size: 12))"]
        let lines = Self.code(sample.joined(separator: "\n"))
        #expect(Self.count(Self.regex(Self.colorPattern), in: lines) == 1)
        #expect(Self.count(Self.regex(Self.radiusPattern), in: lines) == 1)
        #expect(Self.count(Self.regex(Self.springPattern), in: lines) == 1)
        #expect(Self.count(Self.regex(Self.fontSizePattern), in: lines) == 1)
        let controls = Self.code(["Button(\"Enviar\") {}.buttonStyle(.borderedProminent)", "Toggle(\"A\", isOn: $a).toggleStyle(.switch)",
                                  "Button(\"Cancelar\") {", "dismiss()", "}", ".keyboardShortcut(.cancelAction)",
                                  "Button(\"Salvar\") { save() }", ".buttonStyle(.miniBoxPrimary)", "Button(\"\") {}.keyboardShortcut(\"f\")"]
            .joined(separator: "\n"))
        #expect(Self.count(Self.regex(Self.nativeControlPattern), in: controls) == 2)
        #expect(Self.unstyledTextButtons(in: controls) == 1, "only Cancelar has no style in its own chain; the empty shortcut button is skipped")
        #expect(Self.sources.count > 100, "the Sources walk found too few files")
    }

    static func ratchet(_ pattern: String, _ allowed: [String: Int], _ what: String, use: String,
                        skipping skipped: Set<String> = tokenFiles) {
        let regex = Self.regex(pattern)
        var found: [String: Int] = [:]
        for (file, lines) in sources where !skipped.contains(file) {
            let n = count(regex, in: lines)
            if n > 0 { found[file] = n }
        }
        for (file, n) in found.sorted(by: { $0.key < $1.key }) {
            let limit = allowed[file] ?? 0
            #expect(n <= limit, "\(file) has \(n) × \(what), allowed \(limit): use \(use)")
            #expect(n >= limit, "\(file) dropped to \(n) × \(what): lower its number in DesignSystemShellGuardTests to \(n)")
        }
        for file in allowed.keys where found[file] == nil {
            Issue.record("\(file) has no \(what) any more: remove it from DesignSystemShellGuardTests")
        }
    }

    // MARK: Sources

    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Every Swift file under Sources, as "Sources/…" → its lines without comment lines.
    static let sources: [String: [String]] = {
        let base = root.appendingPathComponent("Sources").standardizedFileURL
        var files: [String: [String]] = [:]
        let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)
        while let url = walker?.nextObject() as? URL {
            guard url.pathExtension == "swift", let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let path = "Sources/" + url.standardizedFileURL.path.dropFirst(base.path.count + 1)
            files[path] = code(text)
        }
        return files
    }()

    /// Window and panel subclasses, so `PinnedPanel(` counts like `NSPanel(`. `MiniBoxPlacedWindow` is a window base too.
    static let windowSubclasses: [String] = {
        let declaration = regex(#"\bclass\s+(\w+)\s*:\s*(?:NSPanel|NSWindow|MiniBoxPlacedWindow)\b"#)
        var names: Set<String> = []
        for line in sources.values.joined() {
            let range = NSRange(line.startIndex..., in: line)
            for match in declaration.matches(in: line, range: range) {
                if let name = Range(match.range(at: 1), in: line) { names.insert(String(line[name])) }
            }
        }
        return names.sorted()
    }()

    /// Lines of code, trimmed, without whole-line comments.
    static func code(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("//") && !$0.hasPrefix("*") && !$0.hasPrefix("/*") }
    }

    static func count(_ regex: NSRegularExpression, in lines: [String]) -> Int {
        lines.reduce(0) { $0 + regex.numberOfMatches(in: $1, range: NSRange($1.startIndex..., in: $1)) }
    }

    static func regex(_ pattern: String) -> NSRegularExpression {
        // A bad pattern is a bug in this file; fail loudly.
        try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
    }

    // MARK: Ratchets (2026-12-14)

    static let colorLiterals: [String: Int] = [
        "Sources/MiniBoxApp/MainWindowView.swift": 2,
        "Sources/MiniBoxApp/Settings/SettingRow.swift": 10,
        "Sources/MiniBoxCatalog/CenterActions.swift": 6,
        "Sources/MiniBoxCore/FluidPanelResizeKit.swift": 1,
        "Sources/MiniBoxCore/MiniBoxDecisionSheetView.swift": 6,
        "Sources/MiniBoxCore/MiniBoxDiagramView.swift": 3,
        "Sources/MiniBoxCore/MiniBoxToolDock.swift": 1,
        "Sources/MiniBoxCore/MiniBoxVisualCanvasView.swift": 20,
        "Sources/MiniBoxCore/MiniBoxVisualMockSandbox.swift": 4,
        "Sources/PrismTool/AudioBriefModels.swift": 2,
        "Sources/PrismTool/ChatImageStudioView.swift": 1,
        "Sources/PrismTool/ChatImports.swift": 1,
        "Sources/PrismTool/ChatStyle.swift": 4,
        "Sources/PrismTool/ImageStudioTheme.swift": 17,
        "Sources/PrismTool/PrismDeSlopView.swift": 5,
        "Sources/PrismTool/PrismMiniApp.swift": 4,
        "Sources/PrismTool/PrismVisualCanvasView.swift": 4,
        "Sources/SnapShotTool/AnnotationModels.swift": 2,
        "Sources/SnapShotTool/CaptureCanvasView.swift": 3,
        "Sources/SnapShotTool/CaptureModePicker.swift": 4,
        "Sources/SnapShotTool/CaptureOverlayWindow.swift": 1,
        "Sources/SnapShotTool/ReplayTimeRibbonView.swift": 5,
        "Sources/SnapShotTool/SnapShotMiniApp.swift": 1,
        "Sources/SnapShotTool/SnapshotStudioChatView.swift": 10,
        "Sources/TickerTool/TickerInteractionModels.swift": 4,
        "Sources/TickerTool/TickerModels.swift": 19,
    ]

    static let radiusLiterals: [String: Int] = [
        "Sources/MiniBoxApp/MobileSettingsView.swift": 6,
        "Sources/MiniBoxApp/Settings/ImageStudioSettingsView.swift": 2,
        "Sources/MiniBoxApp/Settings/ReplaySettingsView.swift": 1,
        "Sources/MiniBoxApp/Settings/SettingDetails.swift": 5,
        "Sources/MiniBoxApp/Settings/SettingRow.swift": 10,
        "Sources/MiniBoxApp/Settings/SettingsHome.swift": 12,
        "Sources/MiniBoxCore/MiniBoxCenter.swift": 2,
        "Sources/MiniBoxCore/MiniBoxContainer.swift": 1,
        "Sources/MiniBoxCore/MiniBoxEntityShareMenu.swift": 2,
        "Sources/MiniBoxCore/MiniBoxVisualMockSandbox.swift": 6,
        "Sources/PrismTool/ChatImageStudioView.swift": 4,
        "Sources/PrismTool/ImageStudioSidebar.swift": 2,
        "Sources/PrismTool/ImageStudioTheme.swift": 1,
        "Sources/PrismTool/PrismDeSlopView.swift": 5,
        "Sources/PrismTool/PrismVisualCanvasView.swift": 2,
        "Sources/SnapShotTool/FloatingToolbarView.swift": 5,
        "Sources/SnapShotTool/ReplayTimeRibbonView.swift": 4,
        "Sources/SnapShotTool/SnapshotStudioChatView.swift": 56,
        "Sources/TickerTool/TickerRadarRow.swift": 1,
        "Sources/TickerTool/TickerRadarViews.swift": 1,
        "Sources/TickerTool/TickerReadingLayers.swift": 12,
        "Sources/TickerTool/TickerSurfaceView.swift": 1,
        "Sources/TickerTool/TickerVisualComponents.swift": 1,
        "Sources/TickerTool/VetoPresentationView.swift": 3,
    ]

    /// The Estúdio and the Radar rail wait on their redesigns (2026-12-15); every other file moves with MiniBoxTheme.Motion.
    static let springLiterals: [String: Int] = [
        "Sources/PrismTool/ChatImageStudioView.swift": 6,
        "Sources/PrismTool/ImageStudioCanvas.swift": 1,
        "Sources/PrismTool/ImageStudioSidebar.swift": 10,
        "Sources/PrismTool/ImageStudioTheme.swift": 4,
        "Sources/TickerTool/TickerSurfaceView.swift": 1,
    ]

    /// Fixed font sizes left on 2026-12-15. Outside the Estúdio and the Radar rail (they wait on their redesigns), each
    /// one is a glyph that fills a control of fixed size, or a mark drawn on a screen picture, with its reason on the line.
    static let fontSizeLiterals: [String: Int] = [
        "Sources/MiniBoxCore/MiniBoxEntityShareMenu.swift": 1,
        "Sources/MiniBoxCore/MiniBoxModelCatalog.swift": 1,
        "Sources/MiniBoxCore/ToastHUD.swift": 1,
        "Sources/PrismTool/AudioBriefPlayerHUD.swift": 3,
        "Sources/PrismTool/ChatImageStudioView.swift": 16,
        "Sources/PrismTool/ImageStudioCanvas.swift": 6,
        "Sources/PrismTool/ImageStudioProViews.swift": 5,
        "Sources/PrismTool/ImageStudioSidebar.swift": 7,
        "Sources/PrismTool/ImageStudioTheme.swift": 6,
        "Sources/SnapShotTool/FloatingToolbarView.swift": 2,
        "Sources/SnapShotTool/PinnedImageWindow.swift": 1,
        "Sources/SnapShotTool/ReplayTimeRibbonView.swift": 1,
        "Sources/SnapShotTool/SnapshotStudioChatView.swift": 6,
        "Sources/TickerTool/TickerHUDWindow.swift": 1,
        "Sources/TickerTool/TickerSurfaceView.swift": 1,
        "Sources/TickerTool/TickerVisualComponents.swift": 1,
    ]

    /// Native control styles left on 2026-12-15 (W15Y), down from 31 in 18 files: Ajustes keeps the macOS Settings
    /// controls, the Disk Sweep is outside the Veto, and `MiniBoxModelPicker` and `MiniAppEntityShareMenu` are shown nowhere.
    static let nativeControls: [String: Int] = [
        "Sources/DiskSweepTool/DiskSweepMainView.swift": 2,
        "Sources/MiniBoxApp/MobileSettingsView.swift": 2,
        "Sources/MiniBoxApp/Settings/ReplaySettingsView.swift": 2,
        "Sources/MiniBoxCore/MiniBoxEntityShareMenu.swift": 1,
        "Sources/MiniBoxCore/MiniBoxModelCatalog.swift": 5,
    ]

    /// Unstyled text buttons left on 2026-12-15 (W15Y), down from 67 in 21 files. Most are menu or context-menu items, hidden
    /// keyboard-shortcut buttons, Ajustes, the Estúdio (waits on its redesign) or buttons under a parent `.plain`.
    static let unstyledButtons: [String: Int] = [
        "Sources/MiniBoxApp/MobileSettingsView.swift": 5,
        "Sources/MiniBoxApp/Settings/AIConnections.swift": 1,
        "Sources/MiniBoxApp/Settings/ImageStudioSettingsView.swift": 2,
        "Sources/MiniBoxApp/Settings/SettingDetails.swift": 1,
        "Sources/MiniBoxCore/MiniBoxContextViews.swift": 6,
        "Sources/MiniBoxCore/MiniBoxScaleControls.swift": 3,
        "Sources/MiniBoxCore/MiniBoxVisualMockSandbox.swift": 2,
        "Sources/PrismTool/ChatComposer.swift": 2,
        "Sources/PrismTool/ChatImageStudioView.swift": 4,
        "Sources/PrismTool/ImageStudioSidebar.swift": 9,
        "Sources/PrismTool/PrismCalmView.swift": 2,
        "Sources/PrismTool/PrismVisualCanvasView.swift": 2,
        "Sources/SnapShotTool/PinnedImageWindow.swift": 5,
        "Sources/SnapShotTool/SnapShotPage.swift": 6,
        "Sources/TickerTool/TickerAgentSpace.swift": 2,
        "Sources/TickerTool/TickerContextPicker.swift": 1,
        "Sources/TickerTool/TickerDock.swift": 1,
        "Sources/TickerTool/TickerRadarRow.swift": 9,
    ]

    // MARK: Motion respects Reduce Motion (2026-12-15)

    /// Files whose raw springs became MiniBoxTheme.Motion tokens. Each reads Reduce Motion, and every line that moves
    /// with `settle` or `pop` asks `reduceMotion` first (nil or `Motion.fade` when it is on). A shared
    /// `var spring: Animation? { reduceMotion ? nil : … }` counts, because the token sits on that line.
    static let motionTokenFiles: [String] = [
        "Sources/MiniBoxApp/MainWindowView.swift",
        "Sources/MiniBoxApp/Settings/SettingRow.swift",
        "Sources/MiniBoxApp/Settings/SettingsHome.swift",
        "Sources/MiniBoxCore/MiniBoxDiagramView.swift",
        "Sources/MiniBoxCore/MiniBoxLocalPrototypeStage.swift",
        "Sources/MiniBoxCore/MiniBoxToolDock.swift",
        "Sources/MiniBoxCore/MiniBoxVisualCanvasView.swift",
        "Sources/MiniBoxCore/MiniBoxVisualMockSandbox.swift",
        "Sources/SnapShotTool/CaptureModePicker.swift",
        "Sources/SnapShotTool/FloatingToolbarView.swift",
        "Sources/SnapShotTool/ReplayTimeRibbonView.swift",
        "Sources/SnapShotTool/SnapShotPage.swift",
        "Sources/SnapShotTool/SnapshotStudioChatView.swift",
        "Sources/TickerTool/TickerAIChannelFilter.swift",
        "Sources/TickerTool/TickerFocusDeck.swift",
        "Sources/TickerTool/TickerPassiveDecisionAdapter.swift",
        "Sources/TickerTool/TickerRadarViews.swift",
        "Sources/TickerTool/TickerReadingLayers.swift",
    ]

    static let movingTokenPattern = #"MiniBoxTheme\.Motion\.(?:settle|pop)\b"#

    /// Lines that move with `settle` or `pop` without asking `reduceMotion` on the same line.
    static func motionIgnoringReduceMotion(_ lines: [String]) -> [String] {
        let moving = regex(movingTokenPattern)
        return lines.filter { count(moving, in: [$0]) > 0 && !$0.contains("reduceMotion") }
    }

    @Test("Every file that moved to MiniBoxTheme.Motion reads Reduce Motion where it animates")
    func motionTokensRespectReduceMotion() {
        for file in Self.motionTokenFiles {
            guard let lines = Self.sources[file] else { Issue.record("\(file) is gone: remove it from motionTokenFiles"); continue }
            #expect(lines.contains { $0.contains("@Environment(\\.accessibilityReduceMotion)") },
                    "\(file) animates but does not read @Environment(\\.accessibilityReduceMotion)")
            #expect(Self.count(Self.regex(Self.movingTokenPattern), in: lines) > 0, "\(file) no longer uses MiniBoxTheme.Motion")
            for line in Self.motionIgnoringReduceMotion(lines) {
                Issue.record("\(file) moves without asking Reduce Motion: \(line)")
            }
        }
    }

    @Test("The Reduce Motion guard sees a line that ignores it")
    func reduceMotionGuardSeesViolations() {
        let lines = Self.code("""
        .animation(MiniBoxTheme.Motion.settle, value: place)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: count)
        withAnimation(MiniBoxTheme.Motion.fade) { shown = true }
        """)
        #expect(Self.motionIgnoringReduceMotion(lines) == [".animation(MiniBoxTheme.Motion.settle, value: place)"])
    }

}
