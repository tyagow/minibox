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
        window.prepareForCurrentSpace()
        #expect(window.collectionBehavior.contains([.moveToActiveSpace, .fullScreenAuxiliary]))
        #expect(!window.collectionBehavior.contains(.fullScreenPrimary))

        let everywhere = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        defer { everywhere.close() }
        everywhere.collectionBehavior = [.canJoinAllSpaces]
        everywhere.prepareForCurrentSpace()
        // AppKit raises an exception when a window has both.
        #expect(!everywhere.collectionBehavior.contains(.moveToActiveSpace))
    }

    @Test("Only showHere makes MiniBox the active app")
    func oneWayToTheFront() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = FileManager.default.enumerator(at: root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil)
        let allowed = ["MiniBoxWindowFront.swift"]
        var found: [String] = []
        while let file = files?.nextObject() as? URL {
            guard file.pathExtension == "swift", !allowed.contains(file.lastPathComponent) else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains("NSApp.activate(") || text.contains("NSApp?.activate(") { found.append(file.lastPathComponent) }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test("Passive Radar paths never claim keys, and tests never present windows or bind app ports")
    func quietDesktop() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let keys = /\.(?:makeKey(?:Window|AndOrderFront)?|makeMain(?:Window)?|becomeKey(?:Window)?|makeFirstResponder|becomeFirstResponder|activate|showHere|runModal)\s*\(/
        let paths = ["TickerMiniApp", "TickerHUDWindow", "TickerRadarQueue", "TickerFluidCoordinator", "TickerSurfaceView", "TickerDock"]
        for path in paths.map({ "TickerTool/" + $0 }) + ["MiniBoxCore/ToastHUD", "MiniBoxCore/FluidPanelHost", "MiniBoxCore/MiniBoxCenterWindow"] {
            var source = try String(contentsOf: root.appendingPathComponent("Sources/\(path).swift"), encoding: .utf8)
            // Quick Post and the two explicit reply buttons are user commands. Draft restoration is automatic.
            if path.hasSuffix("/MiniBoxCenterWindow") { source = source.components(separatedBy: "func open(atPointer")[0] }
            if path.hasSuffix("/TickerHUDWindow") {
                source = source.components(separatedBy: "public func presentQuickPost(")[0]
                // orderFront(nil) shows nothing while MiniBox is inactive, so a click on the floating button opened nothing.
                #expect(!source.contains(".orderFront(nil)"))
            }
            if path.hasSuffix("/TickerDock") { source = try #require(source.components(separatedBy: "struct TickerDraftFocus:").last) }
            if path.hasSuffix("/TickerMiniApp") { #expect(source.contains("startServerAutomatically: Bool = false")) }
            #expect(source.firstMatch(of: keys) == nil, "\(path)")
        }
        let ticker = root.appendingPathComponent("Sources/TickerTool")
        let mobile = try String(contentsOf: ticker.appendingPathComponent("TickerMobileOperatorServer.swift"), encoding: .utf8)
        #expect(!mobile.contains("func start(port: Int ="))
        let listener = try String(contentsOf: ticker.appendingPathComponent("TickerListener.swift"), encoding: .utf8)
        #expect(listener.contains("!TickerInteractionRuntime.isRunningTests || raw >= 49152"))
        let files = FileManager.default.enumerator(at: root.appendingPathComponent("Tests"), includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            guard file.pathExtension == "swift", file.lastPathComponent != "WindowFrontTests.swift" else { continue }
            let source = try String(contentsOf: file, encoding: .utf8)
            #expect(source.firstMatch(of: keys) == nil, "\(file.lastPathComponent)")
            #expect(source.firstMatch(of: /\.(?:orderWindow|orderFront(?:Regardless)?)\s*\(|startServerAutomatically:\s*true|(?:start\(port:|hostPort\(.*port:|NWListener\(.*on:)\s*(?:4789|4790|TickerConfigStore\.defaultPort)/) == nil, "\(file.lastPathComponent)")
        }
    }
}
