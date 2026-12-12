import AppKit
import Foundation
import Observation

// MARK: - Defaults Keys (Rule R06 — Scoped `minibox.appContext.*`)

public enum MiniBoxAppContextDefaultsKey {
    public static let profiles = "minibox.appContext.profiles"
    public static let isContextEngineEnabled = "minibox.appContext.enabled"
    public static let autoSwitchTickerLayout = "minibox.appContext.autoSwitchTickerLayout"
    public static let universalWidgetEnabled = "minibox.appContext.universalWidgetEnabled"
    public static let universalWidgetAutoHide = "minibox.appContext.universalWidgetAutoHide"
    public static let universalWidgetPinned = "minibox.appContext.universalWidgetPinned"
    public static let universalWidgetOriginX = "minibox.appContext.universalWidgetOriginX"
    public static let universalWidgetOriginY = "minibox.appContext.universalWidgetOriginY"
    public static let universalWidgetHasSavedOrigin = "minibox.appContext.universalWidgetHasSavedOrigin"
}

// MARK: - Per-App Behavior Enums & Models

/// Controls how Ticker's desktop HUD responds automatically when a given macOS app becomes active.
public enum MiniBoxAppTickerBehavior: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case keep
    case inboxStack
    case calmPill
    case strip
    case autoHide
    case hidden

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .keep: return "Manter HUD atual"
        case .inboxStack: return "Spatial Inbox"
        case .calmPill: return "Calm Pill"
        case .strip: return "Ticker Strip"
        case .autoHide: return "Auto-Hide (Hover)"
        case .hidden: return "Ocultar HUD"
        }
    }

    public var shortLabel: String {
        switch self {
        case .keep: return "Manter"
        case .inboxStack: return "Inbox"
        case .calmPill: return "Pill"
        case .strip: return "Strip"
        case .autoHide: return "Auto-Hide"
        case .hidden: return "Oculto"
        }
    }

    public var symbolName: String {
        switch self {
        case .keep: return "circle.dashed"
        case .inboxStack: return "rectangle.stack.fill"
        case .calmPill: return "capsule.fill"
        case .strip: return "dot.radiowaves.left.and.right"
        case .autoHide: return "eye.slash"
        case .hidden: return "minus.circle"
        }
    }
}

/// A configurable per-app profile driving MiniBox's Universal Hover Widget, Ticker HUD adaptation,
/// automatic DND, and default Quick Chat (`pi` Full Power) project folder binding.
public struct MiniBoxAppHoverProfile: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var bundleIdentifier: String
    public var appName: String
    public var appPath: String?
    public var symbolName: String
    public var isEnabled: Bool
    public var tickerBehavior: MiniBoxAppTickerBehavior
    public var enableDND: Bool
    public var focusChannels: [String]
    public var defaultWorkspacePath: String?
    public var quickPromptHint: String?
    public var showUniversalWidget: Bool
    public var notes: String?
    public var preferredWidth: CGFloat?
    public var preferredHeight: CGFloat?
    public var preferredOriginX: CGFloat?
    public var preferredOriginY: CGFloat?
    public var pinnedFilters: [MiniBoxSurfaceFilter]?
    public var muteInformational: Bool?
    public var readingScale: Double?
    public var density: MiniBoxVisualDensity?

    fileprivate var surfaceFrame: CGRect? {
        get {
            guard let x = preferredOriginX, let y = preferredOriginY, let w = preferredWidth, let h = preferredHeight else { return nil }
            return CGRect(x: x, y: y, width: w, height: h)
        }
        set {
            preferredOriginX = newValue?.origin.x
            preferredOriginY = newValue?.origin.y
            preferredWidth = newValue?.width
            preferredHeight = newValue?.height
        }
    }

    public var surfaceRule: MiniBoxSurfaceRule? {
        get {
            guard pinnedFilters != nil || surfaceFrame != nil || muteInformational != nil || readingScale != nil || density != nil else { return nil }
            return .init(frame: surfaceFrame, filters: pinnedFilters, mute: muteInformational, readingScale: readingScale, density: density)
        }
        set {
            surfaceFrame = newValue?.frame
            pinnedFilters = newValue?.filters
            muteInformational = newValue?.mute
            readingScale = newValue?.readingScale
            density = newValue?.density
        }
    }

    public init(
        id: UUID = UUID(),
        bundleIdentifier: String,
        appName: String,
        appPath: String? = nil,
        symbolName: String = "app.badge.checkmark",
        isEnabled: Bool = true,
        tickerBehavior: MiniBoxAppTickerBehavior = .keep,
        enableDND: Bool = false,
        focusChannels: [String] = [],
        defaultWorkspacePath: String? = nil,
        quickPromptHint: String? = nil,
        showUniversalWidget: Bool = true,
        notes: String? = nil,
        readingScale: Double? = nil,
        density: MiniBoxVisualDensity? = nil
    ) {
        self.id = id
        self.readingScale = readingScale.map(MiniBoxDisplayScale.clamp)
        self.density = density
        self.bundleIdentifier = Self.normalizeBundleID(bundleIdentifier)
        let trimmedName = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appName = trimmedName.isEmpty ? "App" : trimmedName
        let trimmedPath = appPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appPath = (trimmedPath?.isEmpty == false) ? trimmedPath : nil
        let trimmedSymbol = symbolName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.symbolName = trimmedSymbol.isEmpty ? "app.badge.checkmark" : trimmedSymbol
        self.isEnabled = isEnabled
        self.tickerBehavior = tickerBehavior
        self.enableDND = enableDND
        self.focusChannels = Self.normalizeChannels(focusChannels)
        let trimmedWorkspace = defaultWorkspacePath?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultWorkspacePath = (trimmedWorkspace?.isEmpty == false) ? trimmedWorkspace : nil
        let trimmedPrompt = quickPromptHint?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.quickPromptHint = (trimmedPrompt?.isEmpty == false) ? trimmedPrompt : nil
        self.showUniversalWidget = showUniversalWidget
        let trimmedNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = (trimmedNotes?.isEmpty == false) ? trimmedNotes : nil
    }

    public static func normalizeBundleID(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func normalizeChannels(_ channels: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in channels {
            let clean = raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                .lowercased()
            guard !clean.isEmpty, seen.insert(clean).inserted else { continue }
            result.append(clean)
        }
        return result
    }

    /// Returns true if this enabled profile matches the active external macOS app.
    public func matches(bundleIdentifier activeBundleID: String, appName activeAppName: String) -> Bool {
        guard isEnabled else { return false }
        let targetBundle = Self.normalizeBundleID(activeBundleID)
        if !bundleIdentifier.isEmpty, !targetBundle.isEmpty, bundleIdentifier == targetBundle {
            return true
        }
        let cleanProfileName = appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanActiveName = activeAppName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !cleanProfileName.isEmpty && !cleanActiveName.isEmpty && cleanProfileName == cleanActiveName
    }

    /// Concise human summary pill shown in the Universal Hover Widget and Profile list.
    public var ruleSummary: String {
        var parts: [String] = []
        if enableDND {
            parts.append("DND")
        }
        if tickerBehavior != .keep {
            parts.append(tickerBehavior.shortLabel)
        }
        if !focusChannels.isEmpty {
            let preview = focusChannels.prefix(2).map { "#\($0)" }.joined(separator: " ")
            parts.append(preview)
        }
        if let workspace = defaultWorkspacePath {
            let folderName = URL(fileURLWithPath: workspace).lastPathComponent
            if !folderName.isEmpty {
                parts.append("📁 \(folderName)")
            }
        }
        if !showUniversalWidget {
            parts.append("Widget oculto")
        }
        return parts.isEmpty ? "Padrão" : parts.joined(separator: " · ")
    }

    /// Curated starter presets (calm by default: zero Ticker layout shifts on ⌘Tab; only Zoom enables DND).
    public static var starterProfiles: [MiniBoxAppHoverProfile] {
        [
            MiniBoxAppHoverProfile(
                id: UUID(uuidString: "11111111-2700-4000-8000-000000000001") ?? UUID(),
                bundleIdentifier: "com.todesktop.230313mzl4w4u92",
                appName: "Cursor",
                symbolName: "curlybraces.square.fill",
                isEnabled: true,
                tickerBehavior: .keep,
                enableDND: false,
                focusChannels: [],
                quickPromptHint: "Revise o diff atual ou explique o erro neste repositório",
                showUniversalWidget: true,
                notes: "Vincule a pasta do projeto para abrir o ⚡ Pi direto no repositório."
            ),
            MiniBoxAppHoverProfile(
                id: UUID(uuidString: "11111111-2700-4000-8000-000000000002") ?? UUID(),
                bundleIdentifier: "com.apple.dt.xcode",
                appName: "Xcode",
                symbolName: "hammer.fill",
                isEnabled: true,
                tickerBehavior: .keep,
                enableDND: false,
                focusChannels: [],
                quickPromptHint: "Investigue warnings ou erros de compilação Swift neste projeto",
                showUniversalWidget: true,
                notes: "Acesso rápido ao ⚡ Pi no projeto Swift atual."
            ),
            MiniBoxAppHoverProfile(
                id: UUID(uuidString: "11111111-2700-4000-8000-000000000003") ?? UUID(),
                bundleIdentifier: "com.google.chrome",
                appName: "Google Chrome",
                symbolName: "globe",
                isEnabled: true,
                tickerBehavior: .keep,
                enableDND: false,
                focusChannels: [],
                quickPromptHint: "Resuma ou pesquise sobre o que estou lendo agora",
                showUniversalWidget: true,
                notes: "Leitura e pesquisa rápida com Prism."
            ),
            MiniBoxAppHoverProfile(
                id: UUID(uuidString: "11111111-2700-4000-8000-000000000004") ?? UUID(),
                bundleIdentifier: "com.tinyspeck.slackmacgap",
                appName: "Slack",
                symbolName: "bubble.left.and.bubble.right.fill",
                isEnabled: true,
                tickerBehavior: .keep,
                enableDND: false,
                focusChannels: [],
                quickPromptHint: "Me ajude a responder esta thread de forma curta e natural",
                showUniversalWidget: true,
                notes: "Rascunhos rápidos de resposta no Slack."
            ),
            MiniBoxAppHoverProfile(
                id: UUID(uuidString: "11111111-2700-4000-8000-000000000005") ?? UUID(),
                bundleIdentifier: "us.zoom.xos",
                appName: "zoom.us",
                symbolName: "video.fill",
                isEnabled: true,
                tickerBehavior: .keep,
                enableDND: true,
                focusChannels: [],
                showUniversalWidget: true,
                notes: "Ativa DND automático em reuniões (sem mudar o layout do HUD) e restaura ao sair."
            ),
            MiniBoxAppHoverProfile(
                id: UUID(uuidString: "11111111-2700-4000-8000-000000000006") ?? UUID(),
                bundleIdentifier: "com.apple.terminal",
                appName: "Terminal",
                symbolName: "terminal.fill",
                isEnabled: true,
                tickerBehavior: .keep,
                enableDND: false,
                focusChannels: [],
                quickPromptHint: "Explique a saída deste comando ou sugira o próximo passo",
                showUniversalWidget: true,
                notes: "Acesso rápido ao Pi Full Power a partir do Terminal."
            )
        ]
    }
}

/// Snapshot emitted whenever the active external macOS app or matching profile changes.
public struct MiniBoxAppContextSnapshot: Equatable, Sendable {
    public let bundleIdentifier: String
    public let appName: String
    public let appPath: String?
    public let profile: MiniBoxAppHoverProfile?
    public let isContextEngineEnabled: Bool
    public let autoSwitchTickerLayout: Bool

    public init(
        bundleIdentifier: String,
        appName: String,
        appPath: String?,
        profile: MiniBoxAppHoverProfile?,
        isContextEngineEnabled: Bool,
        autoSwitchTickerLayout: Bool = true
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.appPath = appPath
        self.profile = profile
        self.isContextEngineEnabled = isContextEngineEnabled
        self.autoSwitchTickerLayout = autoSwitchTickerLayout
    }
}

/// Discovered installed or currently running macOS application for the 1-click profile picker.
public struct MiniBoxInstalledApp: Identifiable, Hashable, Sendable {
    public var id: String { bundleIdentifier.isEmpty ? path.lowercased() : bundleIdentifier }
    public let bundleIdentifier: String
    public let name: String
    public let path: String
    public let isRunning: Bool

    public init(bundleIdentifier: String, name: String, path: String, isRunning: Bool) {
        self.bundleIdentifier = MiniBoxAppHoverProfile.normalizeBundleID(bundleIdentifier)
        self.name = name
        self.path = path
        self.isRunning = isRunning
    }
}

// MARK: - MiniBoxAppContextStore (Pure MiniBoxCore Decoupled Engine)

@MainActor
@Observable
public final class MiniBoxAppContextStore {
    public static let shared = MiniBoxAppContextStore()

    public static let miniBoxBundleID = "com.tiago.minibox"
    public static let openProfilesNotification = Notification.Name("MiniBoxAppContext.openProfiles")

    private static let ignoredSystemBundleIDs: Set<String> = [
        "com.tiago.minibox",
        "com.apple.loginwindow",
        "com.apple.usernotificationcenter",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.dock",
        "com.apple.windowmanager",
        "com.apple.screensaver.engine",
        "com.apple.securityagent",
        "com.apple.spotlight",
        "com.apple.systemuiserver",
        "com.apple.universalcontrol"
    ]

    public private(set) var profiles: [MiniBoxAppHoverProfile] = []
    public private(set) var frontmostBundleID: String = ""
    public private(set) var frontmostAppName: String = ""
    public private(set) var frontmostAppPath: String?

    /// Last non-MiniBox frontmost application so clicking MiniBox Hub, Quick Chat, or the Hover Widget
    /// preserves the user's real working app context without flickering or losing DND/folder rules.
    public private(set) var lastExternalBundleID: String = ""
    public private(set) var lastExternalAppName: String = ""
    public private(set) var lastExternalAppPath: String?

    /// Profile ID requested to be focused when opening the App Profiles UI (e.g. from "⚙ Configurar este App").
    public var requestedFocusProfileID: UUID?

    public var isContextEngineEnabled: Bool {
        didSet {
            defaults.set(isContextEngineEnabled, forKey: MiniBoxAppContextDefaultsKey.isContextEngineEnabled)
            notifyObservers()
        }
    }

    /// Opt-in gate for automatic Ticker HUD mode/visibility switching when changing macOS apps.
    /// Off by default so ⌘Tab never causes jarring Ticker layout shifts unless explicitly enabled.
    public var autoSwitchTickerLayout: Bool {
        didSet {
            defaults.set(autoSwitchTickerLayout, forKey: MiniBoxAppContextDefaultsKey.autoSwitchTickerLayout)
            notifyObservers(force: true)
        }
    }

    public var universalWidgetEnabled: Bool {
        didSet {
            defaults.set(universalWidgetEnabled, forKey: MiniBoxAppContextDefaultsKey.universalWidgetEnabled)
            notifyObservers()
        }
    }

    public var universalWidgetAutoHide: Bool {
        didSet {
            defaults.set(universalWidgetAutoHide, forKey: MiniBoxAppContextDefaultsKey.universalWidgetAutoHide)
        }
    }

    public var universalWidgetPinned: Bool {
        didSet {
            defaults.set(universalWidgetPinned, forKey: MiniBoxAppContextDefaultsKey.universalWidgetPinned)
        }
    }

    @ObservationIgnored
    private let defaults: UserDefaults

    @ObservationIgnored
    private var observers: [String: @MainActor (MiniBoxAppContextSnapshot) -> Void] = [:]

    @ObservationIgnored
    private var workspaceObserverHandle: WorkspaceObserverHandle?

    private final class WorkspaceObserverHandle: @unchecked Sendable {
        private let token: NSObjectProtocol

        init(token: NSObjectProtocol) {
            self.token = token
        }

        deinit {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
    }

    @ObservationIgnored
    private var lastEmittedSnapshot: MiniBoxAppContextSnapshot?

    public init(defaults: UserDefaults = .standard, observeWorkspace: Bool = true) {
        self.defaults = defaults

        if defaults.object(forKey: MiniBoxAppContextDefaultsKey.isContextEngineEnabled) != nil {
            self.isContextEngineEnabled = defaults.bool(forKey: MiniBoxAppContextDefaultsKey.isContextEngineEnabled)
        } else {
            self.isContextEngineEnabled = true
        }

        if defaults.object(forKey: MiniBoxAppContextDefaultsKey.autoSwitchTickerLayout) != nil {
            self.autoSwitchTickerLayout = defaults.bool(forKey: MiniBoxAppContextDefaultsKey.autoSwitchTickerLayout)
        } else {
            self.autoSwitchTickerLayout = false
        }

        if defaults.object(forKey: MiniBoxAppContextDefaultsKey.universalWidgetEnabled) != nil {
            self.universalWidgetEnabled = defaults.bool(forKey: MiniBoxAppContextDefaultsKey.universalWidgetEnabled)
        } else {
            self.universalWidgetEnabled = true
        }

        if defaults.object(forKey: MiniBoxAppContextDefaultsKey.universalWidgetAutoHide) != nil {
            self.universalWidgetAutoHide = defaults.bool(forKey: MiniBoxAppContextDefaultsKey.universalWidgetAutoHide)
        } else {
            self.universalWidgetAutoHide = true
        }

        if defaults.object(forKey: MiniBoxAppContextDefaultsKey.universalWidgetPinned) != nil {
            self.universalWidgetPinned = defaults.bool(forKey: MiniBoxAppContextDefaultsKey.universalWidgetPinned)
        } else {
            self.universalWidgetPinned = false
        }

        self.profiles = Self.loadProfiles(from: defaults)

        if observeWorkspace && !Self.isRunningUnderTests {
            startWorkspaceObservation()
        }
    }

    private nonisolated static var isRunningUnderTests: Bool {
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil || env["SWIFT_TESTING_ENABLED"] != nil {
            return true
        }
        return NSClassFromString("XCTestCase") != nil
    }

    // MARK: - Derived Context

    /// The currently active external app profile, or `nil` when the engine is disabled or no enabled profile matches.
    /// Exact normalized `bundleIdentifier` matches always take precedence over display-name fallbacks.
    public var activeProfile: MiniBoxAppHoverProfile? {
        guard isContextEngineEnabled else { return nil }
        let bundleID = lastExternalBundleID
        let appName = lastExternalAppName
        guard !bundleID.isEmpty || !appName.isEmpty else { return nil }

        // Pass 1: exact normalized bundle ID match across all enabled profiles
        if !bundleID.isEmpty {
            if let exactBundleMatch = profiles.first(where: {
                $0.isEnabled && !$0.bundleIdentifier.isEmpty && $0.bundleIdentifier == bundleID
            }) {
                return exactBundleMatch
            }
            // If the user explicitly disabled a profile for this exact bundle ID, honor that instead of falling back by name.
            if profiles.contains(where: { !$0.isEnabled && $0.bundleIdentifier == bundleID }) {
                return nil
            }
        }

        // Pass 2: fallback by display name (preferring bundle-less profiles first)
        let cleanActiveName = appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanActiveName.isEmpty else { return nil }
        if let bundlelessNameMatch = profiles.first(where: {
            $0.isEnabled && $0.bundleIdentifier.isEmpty
                && $0.appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == cleanActiveName
        }) {
            return bundlelessNameMatch
        }
        return profiles.first(where: {
            $0.isEnabled
                && $0.appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == cleanActiveName
        })
    }

    public var currentSnapshot: MiniBoxAppContextSnapshot {
        MiniBoxAppContextSnapshot(
            bundleIdentifier: lastExternalBundleID,
            appName: lastExternalAppName,
            appPath: lastExternalAppPath,
            profile: activeProfile,
            isContextEngineEnabled: isContextEngineEnabled,
            autoSwitchTickerLayout: autoSwitchTickerLayout
        )
    }

    /// Preferred workspace path for the active external app, validated as an existing directory.
    public var activeDefaultWorkspacePath: String? {
        guard let raw = activeProfile?.defaultWorkspacePath else { return nil }
        let expanded = NSString(string: raw).expandingTildeInPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        return expanded
    }

    // MARK: - Observers (Rule R01 Decoupled Bus)

    public func addObserver(
        id: String,
        deliverInitial: Bool = true,
        handler: @escaping @MainActor (MiniBoxAppContextSnapshot) -> Void
    ) {
        observers[id] = handler
        if deliverInitial {
            handler(currentSnapshot)
        }
    }

    public func removeObserver(id: String) {
        observers.removeValue(forKey: id)
    }

    private func notifyObservers(force: Bool = false) {
        let snapshot = currentSnapshot
        if !force, snapshot == lastEmittedSnapshot {
            return
        }
        lastEmittedSnapshot = snapshot
        for handler in observers.values {
            handler(snapshot)
        }
    }

    // MARK: - Workspace Observation

    private func startWorkspaceObservation() {
        if let current = NSWorkspace.shared.frontmostApplication {
            handleAppActivation(
                bundleIdentifier: current.bundleIdentifier ?? "",
                appName: current.localizedName ?? "",
                appPath: current.bundleURL?.path
            )
        }

        let token = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier ?? ""
            let appName = app?.localizedName ?? ""
            let appPath = app?.bundleURL?.path
            Task { @MainActor [weak self] in
                self?.handleAppActivation(
                    bundleIdentifier: bundleID,
                    appName: appName,
                    appPath: appPath
                )
            }
        }
        workspaceObserverHandle = WorkspaceObserverHandle(token: token)
    }

    /// Updates frontmost application state and notifies all mini-app observers cleanly.
    /// Ignores MiniBox itself when updating `lastExternal*` so interacting with MiniBox never drops the user's app context.
    public func handleAppActivation(bundleIdentifier: String, appName: String, appPath: String?) {
        let normalizedID = MiniBoxAppHoverProfile.normalizeBundleID(bundleIdentifier)
        let cleanName = appName.trimmingCharacters(in: .whitespacesAndNewlines)

        frontmostBundleID = normalizedID
        frontmostAppName = cleanName
        frontmostAppPath = appPath

        let isIgnoredSystemOrSelf = Self.ignoredSystemBundleIDs.contains(normalizedID)
            || cleanName.lowercased() == "minibox"
            || cleanName.lowercased() == "loginwindow"
        guard !isIgnoredSystemOrSelf else { return }
        guard !normalizedID.isEmpty || !cleanName.isEmpty else { return }

        if lastExternalBundleID != normalizedID { suggestion = nil }
        lastExternalBundleID = normalizedID
        lastExternalAppName = cleanName
        lastExternalAppPath = appPath
        notifyObservers()
    }

    public private(set) var suggestion: SurfaceSuggestion?
    @ObservationIgnored private var expiry: Task<Void, Never>?

    public struct SurfaceSuggestion {
        public let bundle: String
        public let name: String
        public let before: MiniBoxSurfaceRule
        public let after: MiniBoxSurfaceRule
        fileprivate var previous: MiniBoxAppProfile?
        fileprivate var saved: MiniBoxAppProfile?
        public var savedID: UUID? { saved?.id }
    }

    public func suggestSurface(before: MiniBoxSurfaceRule, after: MiniBoxSurfaceRule) {
        guard isContextEngineEnabled, !lastExternalBundleID.isEmpty, before != after,
              !profiles.contains(where: { !$0.isEnabled && $0.bundleIdentifier == lastExternalBundleID }) else { return }
        suggestion = .init(bundle: lastExternalBundleID, name: lastExternalAppName,
                           before: before, after: after)
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.suggestion = nil }
        }
    }

    public func acceptSurface() {
        guard var offer = suggestion, offer.bundle == lastExternalBundleID, offer.savedID == nil,
              isContextEngineEnabled else { return }
        offer.previous = profiles.first { $0.bundleIdentifier == offer.bundle }
        guard offer.previous?.isEnabled != false else { return }
        var profile = offer.previous ?? MiniBoxAppProfile(bundleIdentifier: offer.bundle, appName: offer.name,
                                                          appPath: lastExternalAppPath)
        if offer.before.frame != offer.after.frame { profile.surfaceFrame = offer.after.frame }
        if offer.before.filters != offer.after.filters { profile.pinnedFilters = offer.after.filters }
        if offer.before.mute != offer.after.mute { profile.muteInformational = offer.after.mute }
        if offer.before.readingScale != offer.after.readingScale { profile.readingScale = offer.after.readingScale }
        if offer.before.density != offer.after.density { profile.density = offer.after.density }
        offer.saved = profile
        suggestion = offer
        upsertProfile(profile)
        scheduleExpiry()
    }

    public func undoSurface(current: MiniBoxSurfaceRule? = nil) -> MiniBoxSurfaceRule? {
        guard let offer = suggestion, offer.bundle == lastExternalBundleID else { return nil }
        suggestion = nil
        var restored = current ?? offer.after
        let before = offer.before, after = offer.after
        if restored.frame == after.frame { restored.frame = before.frame }
        if restored.filters == after.filters { restored.filters = before.filters }
        if restored.mute == after.mute { restored.mute = before.mute }
        if restored.readingScale == after.readingScale { restored.readingScale = before.readingScale }
        if restored.density == after.density { restored.density = before.density }
        guard let saved = offer.saved else { return restored }
        guard var live = profiles.first(where: { $0.id == saved.id }) else { return nil }
        if offer.previous == nil && live == saved {
            deleteProfile(id: saved.id)
            return restored
        }
        if before.frame != after.frame && live.surfaceFrame == saved.surfaceFrame {
            live.surfaceFrame = offer.previous?.surfaceFrame
            restored.frame = live.surfaceFrame ?? before.frame
        } else if before.frame != after.frame, let frame = live.surfaceFrame { restored.frame = frame }
        if before.filters != after.filters && live.pinnedFilters == saved.pinnedFilters {
            live.pinnedFilters = offer.previous?.pinnedFilters
            restored.filters = live.pinnedFilters ?? before.filters
        } else if before.filters != after.filters, let filters = live.pinnedFilters { restored.filters = filters }
        if before.mute != after.mute && live.muteInformational == saved.muteInformational {
            live.muteInformational = offer.previous?.muteInformational
            restored.mute = live.muteInformational ?? before.mute
        } else if before.mute != after.mute, let mute = live.muteInformational { restored.mute = mute }
        if before.readingScale != after.readingScale {
            if live.readingScale == saved.readingScale { live.readingScale = offer.previous?.readingScale }
            if current == nil || current?.readingScale == after.readingScale {
                restored.readingScale = live.readingScale ?? before.readingScale
            }
        }
        if before.density != after.density {
            if live.density == saved.density { live.density = offer.previous?.density }
            if current == nil || current?.density == after.density {
                restored.density = live.density ?? before.density
            }
        }
        upsertProfile(live)
        return restored
    }

    public func clearSurfaceRule() {
        suggestion = nil
        guard var profile = activeProfile else { return }
        profile.surfaceRule = nil
        upsertProfile(profile)
    }

    // MARK: - Profile CRUD

    @discardableResult
    public func upsertProfile(_ profile: MiniBoxAppHoverProfile) -> MiniBoxAppHoverProfile {
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
        } else if !profile.bundleIdentifier.isEmpty,
                  let idx = profiles.firstIndex(where: { $0.bundleIdentifier == profile.bundleIdentifier }) {
            var merged = profile
            merged = MiniBoxAppHoverProfile(
                id: profiles[idx].id,
                bundleIdentifier: profile.bundleIdentifier,
                appName: profile.appName,
                appPath: profile.appPath ?? profiles[idx].appPath,
                symbolName: profile.symbolName,
                isEnabled: profile.isEnabled,
                tickerBehavior: profile.tickerBehavior,
                enableDND: profile.enableDND,
                focusChannels: profile.focusChannels,
                defaultWorkspacePath: profile.defaultWorkspacePath,
                quickPromptHint: profile.quickPromptHint,
                showUniversalWidget: profile.showUniversalWidget,
                notes: profile.notes
            )
            merged.surfaceRule = profile.surfaceRule ?? profiles[idx].surfaceRule
            profiles[idx] = merged
            saveProfiles()
            notifyObservers(force: true)
            return merged
        } else {
            profiles.insert(profile, at: 0)
        }
        saveProfiles()
        notifyObservers(force: true)
        return profile
    }

    /// Looks up an existing profile by exact normalized bundle ID (or display name only when bundle IDs
    /// are unavailable) without overwriting its saved rules, or inserts a new default profile if none exists.
    @discardableResult
    public func findOrCreateProfile(
        bundleIdentifier: String,
        appName: String,
        appPath: String? = nil,
        symbolName: String = "app.badge.checkmark"
    ) -> MiniBoxAppHoverProfile {
        let normalizedID = MiniBoxAppHoverProfile.normalizeBundleID(bundleIdentifier)
        let cleanName = appName.trimmingCharacters(in: .whitespacesAndNewlines)

        // Pass 1: exact normalized bundle ID match across all profiles
        if !normalizedID.isEmpty,
           let idx = profiles.firstIndex(where: { !$0.bundleIdentifier.isEmpty && $0.bundleIdentifier == normalizedID }) {
            if profiles[idx].appPath == nil, let appPath, !appPath.isEmpty {
                profiles[idx].appPath = appPath
                saveProfiles()
            }
            return profiles[idx]
        }

        // Pass 2: display-name match only when either side lacks a bundle ID (never hijack a distinct bundle ID)
        if !cleanName.isEmpty,
           let idx = profiles.firstIndex(where: { existing in
               (normalizedID.isEmpty || existing.bundleIdentifier.isEmpty)
                   && existing.appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == cleanName.lowercased()
           }) {
            if profiles[idx].bundleIdentifier.isEmpty && !normalizedID.isEmpty {
                profiles[idx].bundleIdentifier = normalizedID
                saveProfiles()
            }
            if profiles[idx].appPath == nil, let appPath, !appPath.isEmpty {
                profiles[idx].appPath = appPath
                saveProfiles()
            }
            return profiles[idx]
        }

        let created = MiniBoxAppHoverProfile(
            bundleIdentifier: normalizedID,
            appName: cleanName.isEmpty ? (normalizedID.isEmpty ? "App" : normalizedID) : cleanName,
            appPath: appPath,
            symbolName: symbolName,
            isEnabled: true,
            tickerBehavior: .keep,
            enableDND: false,
            showUniversalWidget: true
        )
        return upsertProfile(created)
    }

    public func deleteProfile(id: UUID) {
        let before = profiles.count
        profiles.removeAll(where: { $0.id == id })
        guard profiles.count != before else { return }
        saveProfiles()
        notifyObservers(force: true)
    }

    public func toggleProfile(id: UUID) {
        guard let idx = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[idx].isEnabled.toggle()
        saveProfiles()
        notifyObservers(force: true)
    }

    /// Returns the existing profile for the currently active external macOS app (matching exact bundle ID first),
    /// or creates & persists a fresh one without hijacking a different app that shares the same display name.
    @discardableResult
    public func ensureProfileForCurrentApp() -> MiniBoxAppHoverProfile? {
        guard !lastExternalBundleID.isEmpty || !lastExternalAppName.isEmpty else { return nil }
        let saved = findOrCreateProfile(
            bundleIdentifier: lastExternalBundleID,
            appName: lastExternalAppName.isEmpty ? lastExternalBundleID : lastExternalAppName,
            appPath: lastExternalAppPath,
            symbolName: "app.badge.checkmark"
        )
        requestedFocusProfileID = saved.id
        return saved
    }

    public func resetStarterProfiles() {
        profiles = MiniBoxAppHoverProfile.starterProfiles
        saveProfiles()
        notifyObservers(force: true)
    }

    // MARK: - Universal Widget Origin Persistence

    public func savedWidgetOrigin() -> NSPoint? {
        guard defaults.bool(forKey: MiniBoxAppContextDefaultsKey.universalWidgetHasSavedOrigin) else {
            return nil
        }
        let x = defaults.double(forKey: MiniBoxAppContextDefaultsKey.universalWidgetOriginX)
        let y = defaults.double(forKey: MiniBoxAppContextDefaultsKey.universalWidgetOriginY)
        guard x.isFinite, y.isFinite else { return nil }
        return NSPoint(x: x, y: y)
    }

    public func saveWidgetOrigin(_ origin: NSPoint) {
        guard origin.x.isFinite, origin.y.isFinite else { return }
        defaults.set(Double(origin.x), forKey: MiniBoxAppContextDefaultsKey.universalWidgetOriginX)
        defaults.set(Double(origin.y), forKey: MiniBoxAppContextDefaultsKey.universalWidgetOriginY)
        defaults.set(true, forKey: MiniBoxAppContextDefaultsKey.universalWidgetHasSavedOrigin)
    }

    public func clearSavedWidgetOrigin() {
        defaults.removeObject(forKey: MiniBoxAppContextDefaultsKey.universalWidgetOriginX)
        defaults.removeObject(forKey: MiniBoxAppContextDefaultsKey.universalWidgetOriginY)
        defaults.set(false, forKey: MiniBoxAppContextDefaultsKey.universalWidgetHasSavedOrigin)
    }

    // MARK: - Persistence Helpers

    private static func loadProfiles(from defaults: UserDefaults) -> [MiniBoxAppHoverProfile] {
        guard let data = defaults.data(forKey: MiniBoxAppContextDefaultsKey.profiles) else {
            return MiniBoxAppHoverProfile.starterProfiles
        }
        if let decoded = try? JSONDecoder().decode([MiniBoxAppHoverProfile].self, from: data) {
            return decoded
        }
        return MiniBoxAppHoverProfile.starterProfiles
    }

    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: MiniBoxAppContextDefaultsKey.profiles)
        }
    }

    // MARK: - Installed & Running App Discovery (Any macOS .app)

    /// Reads bundle metadata from any `.app` URL chosen by the user via Finder (`NSOpenPanel`) or scanned from disk.
    public static func profileFromAppURL(_ url: URL) -> MiniBoxAppHoverProfile? {
        let standardized = url.standardizedFileURL
        guard standardized.pathExtension.lowercased() == "app" else { return nil }
        let bundle = Bundle(url: standardized)
        let rawBundleID = bundle?.bundleIdentifier ?? ""
        let bundleID = MiniBoxAppHoverProfile.normalizeBundleID(rawBundleID)
        let displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? standardized.deletingPathExtension().lastPathComponent
        guard !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return MiniBoxAppHoverProfile(
            bundleIdentifier: bundleID,
            appName: displayName,
            appPath: standardized.path,
            symbolName: "app.badge.checkmark",
            isEnabled: true,
            tickerBehavior: .keep,
            enableDND: false,
            showUniversalWidget: true
        )
    }

    /// Discovers running regular macOS apps and installed `.app` bundles in `/Applications`, `/System/Applications`, and `~/Applications`.
    public static func discoverInstalledApps() -> [MiniBoxInstalledApp] {
        var byKey: [String: MiniBoxInstalledApp] = [:]

        // 1. Currently running foreground-capable apps first
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bundleID = app.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !bundleID.isEmpty else { continue }
            let normalizedID = MiniBoxAppHoverProfile.normalizeBundleID(bundleID)
            guard normalizedID != miniBoxBundleID else { continue }
            let name = app.localizedName ?? bundleID
            let path = app.bundleURL?.path ?? ""
            byKey[normalizedID] = MiniBoxInstalledApp(
                bundleIdentifier: normalizedID,
                name: name,
                path: path,
                isRunning: true
            )
        }

        // 2. Installed .app bundles in standard macOS directories
        let fm = FileManager.default
        let searchRoots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]

        for root in searchRoots {
            guard let entries = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for entry in entries where entry.pathExtension.lowercased() == "app" {
                guard let profile = profileFromAppURL(entry) else { continue }
                let key = profile.bundleIdentifier.isEmpty ? entry.path.lowercased() : profile.bundleIdentifier
                guard key != miniBoxBundleID else { continue }
                if let existing = byKey[key] {
                    if existing.path.isEmpty {
                        byKey[key] = MiniBoxInstalledApp(
                            bundleIdentifier: existing.bundleIdentifier,
                            name: existing.name,
                            path: entry.path,
                            isRunning: existing.isRunning
                        )
                    }
                } else {
                    byKey[key] = MiniBoxInstalledApp(
                        bundleIdentifier: profile.bundleIdentifier,
                        name: profile.appName,
                        path: entry.path,
                        isRunning: false
                    )
                }
            }
        }

        return byKey.values.sorted { lhs, rhs in
            if lhs.isRunning != rhs.isRunning {
                return lhs.isRunning && !rhs.isRunning
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Resolves a crisp native macOS icon for any app path or bundle identifier.
    public static func appIcon(forPath path: String?, bundleIdentifier: String?) -> NSImage? {
        if let path, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        if let bundleIdentifier, !bundleIdentifier.isEmpty,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return nil
    }
}

public typealias MiniBoxAppProfile = MiniBoxAppHoverProfile

public struct MiniBoxSurfaceRule: Equatable, Sendable {
    public var frame: CGRect?
    public var filters: [MiniBoxSurfaceFilter]?
    public var mute: Bool?
    public var readingScale: Double?
    public var density: MiniBoxVisualDensity?

    public init(frame: CGRect? = nil, filters: [MiniBoxSurfaceFilter]? = nil, mute: Bool? = nil,
                readingScale: Double? = nil, density: MiniBoxVisualDensity? = nil) {
        self.readingScale = readingScale.map(MiniBoxDisplayScale.clamp)
        self.density = density
        self.frame = frame
        self.filters = filters
        self.mute = mute
    }
}
