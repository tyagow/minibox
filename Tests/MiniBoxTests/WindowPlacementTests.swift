import CoreGraphics
import Foundation
import Testing
@testable import MiniBoxCore

/// Tiago's desk in AppKit coordinates (origin: bottom-left of the notebook, the monitor with the menu bar).
/// Values are visible frames: the menu bar and the Dock are cut away, as `NSScreen.visibleFrame` gives them.
enum TiagoDesk {
    /// Screen 0, the notebook: frame 1512 × 982 at (0, 0); a 33 pt menu bar on top.
    static let notebook = CGRect(x: 0, y: 0, width: 1512, height: 949)
    /// Screen 1, the ultrawide stacked ABOVE the notebook: frame 2560 × 1080 at (-524, 982); a 25 pt menu bar.
    static let ultrawide = CGRect(x: -524, y: 982, width: 2560, height: 1055)
    /// Screen 2, the vertical monitor at x = 2036: frame 1080 × 1920 at (2036, -67); the Dock (45 pt) at its bottom
    /// and a 25 pt menu bar on top.
    static let vertical = CGRect(x: 2036, y: -22, width: 1080, height: 1850)
    static let screens = [notebook, ultrawide, vertical]
    static let screenFrames = [CGRect(x: 0, y: 0, width: 1512, height: 982),
                               CGRect(x: -524, y: 982, width: 2560, height: 1080),
                               CGRect(x: 2036, y: -67, width: 1080, height: 1920)]
}

@Suite("Window placement: every Veto window opens whole on a monitor that exists now")
struct WindowPlacementTests {
    typealias Rule = MiniBoxWindowPlacement
    let screens = TiagoDesk.screens

    func isWhole(_ frame: CGRect, on screen: CGRect) -> Bool { screen.contains(frame) }

    @Test("Tiago's bug: a window half past the top-right corner of the ultrawide comes back whole, same size")
    func halfOffTopRightOfUltrawide() {
        // 536 of 1072 pt past the ultrawide's right edge (x 2036) and above its top (y 2037): the place Tiago saw.
        let saved = CGRect(x: 1500, y: 1500, width: 1072, height: 600)
        #expect(Rule.overlap(saved, on: TiagoDesk.ultrawide) >= Rule.minimumOverlap)
        let placed = Rule.fit(saved, screens: screens)
        #expect(isWhole(placed, on: TiagoDesk.ultrawide))
        #expect(placed.size == saved.size)
        #expect(placed.maxX == TiagoDesk.ultrawide.maxX)
        #expect(placed.maxY == TiagoDesk.ultrawide.maxY)
    }

    @Test("Less than 40 % on any monitor is a lost place: it opens centered on the pointer's monitor")
    func lostPlaceGoesToThePointer() {
        let mostlyOff = CGRect(x: 1700, y: 1800, width: 1072, height: 720)
        #expect(screens.allSatisfy { Rule.overlap(mostlyOff, on: $0) < Rule.minimumOverlap })
        let placed = Rule.fit(mostlyOff, screens: screens, preferred: TiagoDesk.vertical)
        #expect(isWhole(placed, on: TiagoDesk.vertical))
        #expect(abs(placed.midX - TiagoDesk.vertical.midX) <= 1 && abs(placed.midY - TiagoDesk.vertical.midY) <= 1)
        #expect(placed.size == mostlyOff.size)
    }

    @Test("A place on an unplugged monitor opens centered on the pointer's monitor, else on the main one")
    func unpluggedMonitor() {
        // Saved on a fourth monitor right of the vertical one that is no longer connected.
        let saved = CGRect(x: 3400, y: 300, width: 900, height: 640)
        let onPointer = Rule.fit(saved, screens: screens, preferred: TiagoDesk.ultrawide)
        #expect(isWhole(onPointer, on: TiagoDesk.ultrawide))
        #expect(onPointer.size == saved.size)
        let onMain = Rule.fit(saved, screens: screens)
        #expect(isWhole(onMain, on: TiagoDesk.notebook))
        #expect(onMain == CGRect(x: 306, y: 155, width: 900, height: 640))
        // The vertical monitor unplugged too: a window that lived there comes back on the notebook.
        let onVertical = CGRect(x: 2100, y: 400, width: 900, height: 1200)
        let back = Rule.fit(onVertical, screens: [TiagoDesk.notebook, TiagoDesk.ultrawide])
        #expect(isWhole(back, on: TiagoDesk.notebook))
        #expect(back.width == 900 && back.height == TiagoDesk.notebook.height)
    }

    @Test("A window larger than its monitor shrinks to the visible frame")
    func largerThanTheScreen() {
        let huge = CGRect(x: -700, y: 950, width: 3000, height: 1400)
        let placed = Rule.fit(huge, screens: screens)
        #expect(placed == TiagoDesk.ultrawide)
        // On a lost place too: centered and shrunk on the notebook.
        let lost = Rule.fit(CGRect(x: 9000, y: 9000, width: 3000, height: 1400), screens: screens)
        #expect(lost == TiagoDesk.notebook)
    }

    @Test("A window on the vertical monitor stays there, whole, below its menu bar")
    func verticalMonitor() {
        let saved = CGRect(x: 2100, y: 1500, width: 900, height: 600)
        let placed = Rule.fit(saved, screens: screens)
        #expect(isWhole(placed, on: TiagoDesk.vertical))
        #expect(placed == CGRect(x: 2100, y: 1228, width: 900, height: 600))
        // Taller than the monitor's free height: the user's width is kept, the height shrinks.
        let tall = CGRect(x: 2200, y: -100, width: 700, height: 2100)
        let fitted = Rule.fit(tall, screens: screens)
        #expect(isWhole(fitted, on: TiagoDesk.vertical) && fitted.width == 700 && fitted.height == 1850)
    }

    @Test("The menu bar and the Dock count as outside: frames use visibleFrame, not frame")
    func menuBarAndDock() {
        // Under the notebook's menu bar (y 949…982): the title bar would be hidden.
        let underMenuBar = CGRect(x: 100, y: 300, width: 800, height: 682)
        #expect(TiagoDesk.screenFrames[0].contains(underMenuBar))
        let lowered = Rule.fit(underMenuBar, screens: screens)
        #expect(lowered == CGRect(x: 100, y: 267, width: 800, height: 682))
        // In the vertical monitor's Dock (y -67…-22).
        let inDock = CGRect(x: 2100, y: -67, width: 800, height: 400)
        let raised = Rule.fit(inDock, screens: screens)
        #expect(raised == CGRect(x: 2100, y: -22, width: 800, height: 400))
    }

    @Test("A whole window never moves: user positions are kept (R11)")
    func wholeWindowStays() {
        let frames = [CGRect(x: 40, y: 60, width: 900, height: 700), CGRect(x: -500, y: 1000, width: 2000, height: 1000),
                      CGRect(x: 2036, y: -22, width: 1080, height: 1850), CGRect(x: 2500, y: 900, width: 400, height: 300)]
        for frame in frames {
            #expect(Rule.fit(frame, screens: screens, preferred: TiagoDesk.ultrawide) == frame)
        }
    }

    @Test("Minimum, maximum and margin are honored, and the minimum never exceeds the monitor")
    func sizeLimits() {
        let tiny = Rule.fit(CGRect(x: 10, y: 10, width: 100, height: 80), screens: screens, minimum: CGSize(width: 640, height: 480))
        // It grows from its top edge (y 90) and is pushed up just enough to stay above the bottom.
        #expect(tiny == CGRect(x: 10, y: 0, width: 640, height: 480))
        let capped = Rule.fit(CGRect(x: 10, y: 10, width: 1400, height: 900), screens: screens, maximum: CGSize(width: 1000, height: 600))
        #expect(capped.size == CGSize(width: 1000, height: 600) && capped.maxY == 910)
        let giantMinimum = Rule.fit(CGRect(x: 10, y: 10, width: 100, height: 80), screens: [TiagoDesk.notebook],
                                    minimum: CGSize(width: 4000, height: 4000))
        #expect(giantMinimum == TiagoDesk.notebook)
        let margined = Rule.fit(CGRect(x: 1200, y: 700, width: 400, height: 300), screens: screens, margin: 8)
        #expect(margined == CGRect(x: 1104, y: 641, width: 400, height: 300))
    }

    @Test("The owner is the monitor that shows most of a frame; ties keep the first")
    func ownerChoice() {
        // Straddles the ultrawide (49.6 %) and the vertical monitor (47 %).
        let straddle = CGRect(x: 1500, y: 1100, width: 1080, height: 800)
        #expect(Rule.owner(of: straddle, screens: screens) == TiagoDesk.ultrawide)
        #expect(Rule.owner(of: CGRect(x: 5000, y: 0, width: 10, height: 10), screens: screens) == nil)
        #expect(Rule.home(for: CGRect(x: 5000, y: 0, width: 10, height: 10), screens: screens, preferred: TiagoDesk.vertical) == TiagoDesk.vertical)
        #expect(Rule.home(for: CGRect(x: 5000, y: 0, width: 10, height: 10), screens: screens) == TiagoDesk.notebook)
        #expect(Rule.overlap(.zero, on: TiagoDesk.notebook) == 0)
        #expect(Rule.fit(CGRect(x: 1, y: 2, width: 3, height: 4), screens: []) == CGRect(x: 1, y: 2, width: 3, height: 4))
    }

    @Test("A chosen monitor keeps a place mostly on it and centers one that is not")
    func onChosenMonitor() {
        let mostlyOnNotebook = CGRect(x: 1000, y: 100, width: 800, height: 600)
        #expect(Rule.fit(mostlyOnNotebook, on: TiagoDesk.notebook) == CGRect(x: 712, y: 100, width: 800, height: 600))
        let onUltrawide = Rule.fit(mostlyOnNotebook, on: TiagoDesk.ultrawide)
        #expect(onUltrawide == CGRect(x: 356, y: 1210, width: 800, height: 600))
    }

    @Test("AppKit's constrain may not split a window across the stacked monitors")
    func constrainedFrame() {
        let whole = CGRect(x: 100, y: 1100, width: 900, height: 700)
        let pulledDown = CGRect(x: 100, y: 700, width: 900, height: 700)
        // AppKit's answer straddles the notebook and the ultrawide: the whole proposed frame wins.
        #expect(Rule.constrained(whole, system: pulledDown, screens: screens, preferred: nil) == whole)
        // A broken proposal with a whole AppKit answer takes AppKit's.
        let broken = CGRect(x: 1700, y: 1700, width: 900, height: 700)
        let system = CGRect(x: 1100, y: 1300, width: 900, height: 700)
        #expect(Rule.constrained(broken, system: system, screens: screens, preferred: nil) == system)
        // Both broken: the shared rule decides.
        let decided = Rule.constrained(broken, system: broken, screens: screens, preferred: TiagoDesk.notebook)
        #expect(screens.contains { $0.contains(decided) })
    }

    @Test("MiniBoxWindowLayout.recovered follows the same rule, with the pointer's monitor as fallback")
    func recoveredUsesTheRule() {
        let lost = CGRect(x: 3400, y: 300, width: 900, height: 640)
        let recovered = MiniBoxWindowLayout.recovered(lost, screens: screens, minimum: CGSize(width: 640, height: 480),
                                                      fallback: TiagoDesk.vertical)
        #expect(isWhole(recovered, on: TiagoDesk.vertical))
        let half = CGRect(x: 1500, y: 1500, width: 1072, height: 600)
        #expect(MiniBoxWindowLayout.recovered(half, screens: screens, minimum: .zero) == Rule.fit(half, screens: screens))
        #expect(MiniBoxWindowPolicy.isWhole(Rule.fit(half, screens: screens), on: screens))
    }
}

/// Every window-opening site goes through MiniBoxWindowPolicy or MiniBoxWindowPlacement.
@Suite("Window placement: every window-opening site uses the shared rule")
struct WindowPlacementSourceScanTests {
    typealias Guard = DesignSystemShellGuardTests

    /// Passive overlays that keep their own anchor, each with its reason (they carry `minibox-audit:ignore APPKIT-004`).
    static let overlays: [String: String] = [
        "Sources/MiniBoxCore/ToastHUD.swift": "A click-through toast at the bottom of the pointer's monitor.",
        "Sources/MiniBoxCore/MiniBoxTooltip.swift": "A click-through tooltip placed next to its anchor view.",
        "Sources/MiniBoxCore/MiniBoxCenterWindow.swift": "The Center dot and bloom move by their own gesture and clamp to the pointer's monitor.",
    ]

    /// Borderless panels: AppKit never constrains them, and their owner clamps them with MiniBoxWindowPlacement.
    static let borderless: Set<String> = ["TickerHUDPanel", "FluidPanel", "CenterPanel"]

    static var sources: [String: [String]] { Guard.sources.filter { !$0.key.hasPrefix("Sources/SnapShotTool/") } }

    @Test("Every file that makes a window places it with MiniBoxWindowPolicy or MiniBoxWindowPlacement")
    func makersUseTheRule() {
        let names = (Guard.windowSubclasses + ["MiniBoxPlacedWindow"]).joined(separator: "|")
        // `NSPanel(` alone on a line is a call whose `contentRect:` follows on the next line.
        let maker = Guard.regex(#"\b(?:NSWindow|NSPanel|\#(names))\((?:\s*contentRect:|\s*$|\))|\bFluidPanel\.make\("#)
        let makers = Self.sources.filter { Guard.count(maker, in: $0.value) > 0 }.map(\.key).sorted()
        #expect(makers.count >= 10, "the window search found too few files: \(makers)")
        for file in makers where Self.overlays[file] == nil {
            let placed = Self.sources[file]!.contains {
                $0.contains("MiniBoxWindowPolicy.shared.install(") || $0.contains("MiniBoxWindowPlacement.")
            }
            #expect(placed, "\(file) makes a window without MiniBoxWindowPolicy.shared.install or MiniBoxWindowPlacement")
        }
        for file in Self.overlays.keys {
            #expect(makers.contains(file), "\(file) makes no window any more: remove it from the overlays list")
        }
    }

    @Test("No titled window is a bare NSWindow: AppKit's constrain goes through MiniBoxWindowPlacement")
    func titledWindowsAreConstrained() {
        let bare = Guard.regex(#"\bNSWindow\((?:\s*contentRect:|\s*$)"#)
        for (file, lines) in Self.sources.sorted(by: { $0.key < $1.key }) {
            #expect(Guard.count(bare, in: lines) == 0, "\(file) makes a bare NSWindow: use MiniBoxPlacedWindow")
        }
        let declaration = Guard.regex(#"\bclass\s+(\w+)\s*:\s*(?:NSPanel|NSWindow)\b"#)
        for (file, lines) in Self.sources.sorted(by: { $0.key < $1.key }) {
            var classes = 0
            for line in lines {
                for match in declaration.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    guard let name = Range(match.range(at: 1), in: line), !Self.borderless.contains(String(line[name])),
                          String(line[name]) != "MiniBoxPlacedWindow" else { continue }
                    classes += 1
                }
            }
            guard classes > 0 else { continue }
            let overrides = lines.filter { $0.contains("MiniBoxWindowPlacement.constrain(") }.count
            #expect(overrides >= classes, "\(file) has \(classes) titled window classes and \(overrides) MiniBoxWindowPlacement.constrain overrides")
        }
    }

    @Test("No window uses AppKit's own placement: center(), cascade or frame autosave")
    func noAppKitPlacement() {
        let forbidden = Guard.regex(#"\.center\(\)|cascadeTopLeft\(|setFrameAutosaveName\(|setFrameUsingName\(|saveFrame\(usingName"#)
        for (file, lines) in Self.sources.sorted(by: { $0.key < $1.key }) {
            #expect(Guard.count(forbidden, in: lines) == 0, "\(file) places a window with AppKit's own rule: use MiniBoxWindowPlacement")
        }
    }

    @Test("Screen-change recovery stays wired and spares a window in the user's hand")
    func screenChangeIsWired() {
        let policy = Self.sources["Sources/MiniBoxCore/MiniBoxWindowPolicy.swift"] ?? []
        #expect(policy.contains { $0.contains("NSApplication.didChangeScreenParametersNotification") })
        #expect(policy.contains { $0.contains("guard !Self.isInHand(window) else { continue }") })
        #expect(!Self.sources.values.joined().contains { $0.contains("isMovable = false") })
    }
}
