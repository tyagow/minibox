import AppKit
@testable import MiniBoxCore
@testable import PrismTool
import Testing

@MainActor
struct MiniBoxWindowDragTests {
    @Test func installationDoesNotKeepTheWindow() {
        _ = NSApplication.shared
        weak var released: NSPanel?
        autoreleasepool {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            released = panel
            panel.isReleasedWhenClosed = false
            panel.isMovable = false
            MiniBoxWindowDragInstaller.install(on: panel)
            MiniBoxWindowDragInstaller.install(on: panel)
            #expect(panel.isMovable)
            #expect(panel.styleMask.contains(.nonactivatingPanel))
            #expect(MiniBoxWindowDrag.shared.hasPolicy(panel))
            panel.close()
        }
        #expect(released == nil)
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
}
