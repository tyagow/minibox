import AppKit
import MiniBoxCatalog
import MiniBoxCore

@MainActor
enum SmokeCheck {
    /// Headless pre-deploy binary verification (`dist/MiniBox.app/Contents/MacOS/MiniBox --smoke-check`).
    /// Runs before `NSApplication.shared` (zero windows, zero port binds, zero Carbon hotkeys, isolated defaults)
    /// to prove the compiled & signed binary boots, links cleanly, passes all MiniApp contracts, has zero
    /// hotkey collisions (including system shortcuts), and exposes valid MCP tool schemas & SF Symbols.
    static func run() -> Int32 {
        let start = Date()
        var errors: [String] = []

        let suiteName = "com.tiago.minibox.smoke-check.\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let registry = MiniAppRegistry(defaults: isolatedDefaults, registerSystemHotkeys: false)
        AppCommands().shortcuts.forEach(registry.registerSystemShortcut)
        AppRegistration.registerAll(into: registry)

        if registry.apps.isEmpty {
            errors.append("No mini-apps registered in MiniBoxCatalog.")
        }

        // 1. Validate every registered MiniApp against MiniAppContractValidator
        let violations = MiniAppContractValidator.validate(registry.apps)
        for violation in violations {
            errors.append("Contract violation \(violation.description)")
        }

        // 2. Check cross-collision between system shortcuts and all mini-app hotkeys
        var seenHotkeys: [HotkeyDescriptor: String] = [:]
        for sys in registry.systemShortcuts {
            if NSImage(systemSymbolName: sys.symbolName, accessibilityDescription: nil) == nil {
                errors.append("Missing SF Symbol '\(sys.symbolName)' on system shortcut '\(sys.id)'")
            }
            if let hk = sys.defaultHotkey {
                if let prior = seenHotkeys[hk] {
                    errors.append("System shortcut '\(sys.id)' (\(hk.displayString)) collides with '\(prior)'")
                } else {
                    seenHotkeys[hk] = sys.id
                }
            }
        }
        for app in registry.apps {
            if let hk = app.defaultHotkey {
                if let prior = seenHotkeys[hk] {
                    errors.append("Mini-app '\(app.id)' primary hotkey \(hk.displayString) collides with '\(prior)'")
                } else {
                    seenHotkeys[hk] = app.id
                }
            }
            for sc in app.additionalShortcuts {
                if !sc.symbolName.isEmpty, NSImage(systemSymbolName: sc.symbolName, accessibilityDescription: nil) == nil {
                    errors.append("Missing SF Symbol '\(sc.symbolName)' on shortcut '\(sc.id)'")
                }
                if let hk = sc.defaultHotkey {
                    if let prior = seenHotkeys[hk] {
                        errors.append("Shortcut '\(sc.id)' (\(hk.displayString)) collides with '\(prior)'")
                    } else {
                        seenHotkeys[hk] = sc.id
                    }
                }
            }
        }

        // 3. Validate every registered MCP tool has non-empty metadata & valid JSON schema
        let mcpTools = MiniBoxMCPRegistry.shared.tools
        for tool in mcpTools {
            if tool.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("MCP tool registered with empty name (owner: \(tool.ownerAppID))")
            }
            if tool.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("MCP tool '\(tool.name)' has empty description")
            }
            guard let data = tool.inputSchemaJSON.data(using: .utf8),
                  (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
                errors.append("MCP tool '\(tool.name)' has invalid JSON inputSchema")
                continue
            }
        }

        // 4. Validate app bundle metadata when running from an assembled .app bundle
        let bundle = Bundle.main
        let isAppBundle = bundle.bundlePath.hasSuffix(".app")
        let bundleID = bundle.bundleIdentifier ?? ""
        let version = (bundle.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
        if isAppBundle {
            if bundleID != "com.tiago.minibox" {
                errors.append("Unexpected CFBundleIdentifier '\(bundleID)' (expected 'com.tiago.minibox')")
            }
            if version.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) == nil {
                errors.append("Invalid CFBundleShortVersionString '\(version)' (expected SemVer X.Y.Z)")
            }
        }

        let elapsedMs = Int((Date().timeIntervalSince(start) * 1000).rounded())
        let payload: [String: Any] = [
            "status": errors.isEmpty ? "ok" : "failed",
            "bundleId": bundleID,
            "version": version,
            "isAppBundle": isAppBundle,
            "miniApps": registry.apps.map(\.id),
            "mcpTools": mcpTools.count,
            "hotkeys": seenHotkeys.count,
            "startupMs": elapsedMs,
            "errors": errors
        ]
        if let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
           let jsonString = String(data: jsonData, encoding: .utf8) {
            // minibox-audit:ignore HYGIENE-001 -- intentional machine-readable CLI smoke-check stdout
            print(jsonString)
        }
        return errors.isEmpty ? 0 : 1
    }
}
