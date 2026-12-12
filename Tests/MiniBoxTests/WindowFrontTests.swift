import AppKit
import Foundation
import Testing
@testable import MiniBoxCore

@MainActor
@Suite("MiniBox never moves the user to another desktop")
struct WindowFrontTests {
    @Test("A window comes to the desktop in use, also over an app in full screen")
    func comesHere() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.collectionBehavior = [.fullScreenPrimary, .managed]
        window.showHere()
        #expect(window.collectionBehavior.contains([.moveToActiveSpace, .fullScreenAuxiliary]))
        #expect(!window.collectionBehavior.contains(.fullScreenPrimary))

        let everywhere = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        defer { everywhere.close() }
        everywhere.collectionBehavior = [.canJoinAllSpaces]
        everywhere.showHere()
        // AppKit raises an exception when a window has both.
        #expect(!everywhere.collectionBehavior.contains(.moveToActiveSpace))
    }

    @Test("Only showHere makes MiniBox the active app")
    func oneWayToTheFront() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = FileManager.default.enumerator(at: root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil)
        let allowed = ["MiniBoxWindowFront.swift", "Permissions.swift"]
        var found: [String] = []
        while let file = files?.nextObject() as? URL {
            guard file.pathExtension == "swift", !allowed.contains(file.lastPathComponent) else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains("NSApp.activate(") || text.contains("NSApp?.activate(") { found.append(file.lastPathComponent) }
        }
        #expect(found.isEmpty, "\(found)")
    }
}
