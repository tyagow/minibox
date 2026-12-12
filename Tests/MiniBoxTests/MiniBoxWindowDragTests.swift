import AppKit
@testable import MiniBoxCore
@testable import PrismTool
import Testing

@MainActor
struct MiniBoxWindowDragTests {
    @Test func installationIsIdempotentAndWindowOwned() {
        _ = NSApplication.shared
        weak var released: NSPanel?
        weak var tracker: NSGestureRecognizer?
        autoreleasepool {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            released = panel
            panel.isReleasedWhenClosed = false
            panel.isMovable = false
            MiniBoxWindowDragInstaller.install(on: panel)
            tracker = panel.contentView?.gestureRecognizers.last
            MiniBoxWindowDragInstaller.install(on: panel)
            #expect(panel.isMovable)
            #expect(panel.styleMask.contains(.nonactivatingPanel))
            #expect(tracker != nil && tracker === panel.contentView?.gestureRecognizers.last)
            panel.close()
        }
        #expect(released == nil)
        #expect(tracker == nil)
    }

    @Test func controlsAndResizeEdgesRemainNative() {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
                            styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        let policy = MiniBoxWindowDragPolicy.default
        let header = NSPoint(x: 100, y: 108)
        #expect(policy.allowsDrag(hit: panel.contentView, at: header, in: panel))
        #expect(!policy.allowsDrag(hit: panel.contentView, at: NSPoint(x: 3, y: 75), in: panel))
        for control in [NSButton(), NSTextField(), NSTextView(), NSSlider(), NSScroller()] as [NSView] {
            #expect(!policy.allowsDrag(hit: control, at: header, in: panel))
        }
        let locked = MiniBoxWindowDragPolicy(shouldAllowDrag: { false })
        #expect(!locked.allowsDrag(hit: panel.contentView, at: header, in: panel))
    }

    @Test func orbitRefreshKeepsAnotherDisplaysOriginUntilReset() {
        var overrides = PrismStagePanelOverrides()
        let origin = CGPoint(x: -1320, y: 160)
        overrides.origins[.signal] = origin
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)
        for expanded in [false, true] {
            let orbit = PrismStageGeometryCalculator.layout(mode: .orbit, visibleFrame: screen,
                                                          hasContextSatellite: true, isAssistantExpanded: expanded)
            let slot = orbit.frames[.signal]!
            let frame = overrides.frame(for: .signal, proposed: slot)
            #expect(frame.origin == origin)
            #expect(frame.size == slot.size)
        }
        overrides.reset()
        #expect(overrides.frame(for: .signal, proposed: screen) == screen)
    }
}
