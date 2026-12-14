import Foundation

/// Safety classification for each disk-cleanup target.
public enum DiskSweepSafety: String, Codable, CaseIterable, Sendable, Identifiable {
    /// 100% regenerable caches and stale build artifacts. Safe for 1-click sweep and scheduled auto-clean.
    case safeAuto
    /// Reclaimable items that require explicit user opt-in (e.g. Trash, old Downloads, device symbols).
    case manualReview
    /// Large storage consumers shown for visibility and Finder navigation — never deleted automatically.
    case inspectOnly

    public var id: String { rawValue }

    public var sectionTitle: String {
        switch self {
        case .safeAuto: "Seguros para limpar"
        case .manualReview: "Revisar antes de limpar"
        case .inspectOnly: "Onde está o resto (só leitura)"
        }
    }

    public var sectionSubtitle: String {
        switch self {
        case .safeAuto: "Caches e builds regeneráveis. Podem entrar na limpeza automática."
        case .manualReview: "Itens que ocupam espaço mas precisam da sua confirmação."
        case .inspectOnly: "Modelos de IA, backups e containers — nunca apagados automaticamente."
        }
    }
}

/// How an item is removed when cleaned.
public enum DiskSweepDeletionMode: String, Codable, Sendable {
    /// Removes contents directly to free APFS space immediately (used for regenerable caches/builds).
    case permanent
    /// Moves items to the macOS Trash so they can be restored if needed (used for user-facing files like old Downloads).
    case trash
    /// Never deleted by DiskSweep; only revealed in Finder.
    case readOnly
}

/// How a target locates files relative to the user's home directory.
public enum DiskSweepMatcher: Equatable, Hashable, Sendable {
    /// Remove the contents inside one or more home-relative directories (keeping the parent directory itself).
    case directoryContents([String])
    /// Match concrete named directories (e.g. `.build`, `node_modules`) inside a home-relative parent tree up to `maxDepth`.
    case namedSubdirectories(root: String, names: [String], maxDepth: Int, minAgeDays: Int)
    /// Match files/folders directly inside a home-relative directory that have not been modified in `minAgeDays` days.
    case staleChildren(root: String, minAgeDays: Int)
    /// Measure one or more home-relative paths for read-only inspection.
    case inspectPaths([String])
}

/// Static definition of a cleanup or inspection category.
public struct DiskSweepTarget: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let symbolName: String
    public let safety: DiskSweepSafety
    public let deletionMode: DiskSweepDeletionMode
    public let matcher: DiskSweepMatcher
    public let defaultAutoClean: Bool

    public init(
        id: String,
        title: String,
        detail: String,
        symbolName: String,
        safety: DiskSweepSafety,
        deletionMode: DiskSweepDeletionMode,
        matcher: DiskSweepMatcher,
        defaultAutoClean: Bool = false
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.symbolName = symbolName
        self.safety = safety
        self.deletionMode = deletionMode
        self.matcher = matcher
        self.defaultAutoClean = defaultAutoClean
    }
}

/// A concrete matched file or directory discovered during a scan.
public struct DiskSweepMatchedItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let displayName: String
    public let bytes: Int64
    public let modifiedAt: Date?

    public init(path: String, displayName: String, bytes: Int64, modifiedAt: Date?) {
        self.path = path
        self.displayName = displayName
        self.bytes = bytes
        self.modifiedAt = modifiedAt
    }
}

/// Scan result for a single `DiskSweepTarget`.
public struct DiskSweepTargetResult: Identifiable, Equatable, Sendable {
    public var id: String { target.id }
    public let target: DiskSweepTarget
    public let totalBytes: Int64
    public let items: [DiskSweepMatchedItem]
    public let warning: String?
    public let scannedAt: Date

    public init(
        target: DiskSweepTarget,
        totalBytes: Int64,
        items: [DiskSweepMatchedItem],
        warning: String? = nil,
        scannedAt: Date = Date()
    ) {
        self.target = target
        self.totalBytes = totalBytes
        self.items = items
        self.warning = warning
        self.scannedAt = scannedAt
    }

    public var itemCount: Int { items.count }
    public var isEmpty: Bool { totalBytes <= 0 && items.isEmpty }
}

/// Live volume space snapshot for the macOS Data volume.
public struct DiskVolumeSnapshot: Equatable, Sendable {
    public enum Health: String, Sendable {
        case healthy
        case attention
        case critical

        public var label: String {
            switch self {
            case .healthy: "Saudável"
            case .attention: "Atenção"
            case .critical: "Disco quase cheio"
            }
        }
    }

    public let totalBytes: Int64
    public let availableBytes: Int64
    public let importantAvailableBytes: Int64
    public let capturedAt: Date

    public init(
        totalBytes: Int64,
        availableBytes: Int64,
        importantAvailableBytes: Int64? = nil,
        capturedAt: Date = Date()
    ) {
        self.totalBytes = max(0, totalBytes)
        self.availableBytes = max(0, availableBytes)
        self.importantAvailableBytes = max(0, importantAvailableBytes ?? availableBytes)
        self.capturedAt = capturedAt
    }

    public var usedBytes: Int64 {
        max(0, totalBytes - availableBytes)
    }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(usedBytes) / Double(totalBytes)))
    }

    public var availableGB: Double {
        Double(availableBytes) / 1_073_741_824.0
    }

    public func health(thresholdGB: Int) -> Health {
        if availableGB < Double(max(15, thresholdGB / 2)) {
            return .critical
        }
        if availableGB < Double(max(25, thresholdGB)) {
            return .attention
        }
        return .healthy
    }
}

/// Outcome of executing a clean run (manual or scheduled).
public struct DiskSweepCleanSummary: Equatable, Sendable {
    public let bytesFreed: Int64
    public let itemsRemoved: Int
    public let errors: [String]
    public let targetTitles: [String]
    public let isDryRun: Bool

    public init(
        bytesFreed: Int64,
        itemsRemoved: Int,
        errors: [String],
        targetTitles: [String],
        isDryRun: Bool
    ) {
        self.bytesFreed = bytesFreed
        self.itemsRemoved = itemsRemoved
        self.errors = errors
        self.targetTitles = targetTitles
        self.isDryRun = isDryRun
    }
}

/// Persistent audit entry stored in `~/Library/Application Support/MiniBox/disk-sweep-history.json`.
public struct DiskSweepHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable {
        case manual
        case automatic
    }

    public let id: UUID
    public let timestamp: Date
    public let mode: Mode
    public let bytesFreed: Int64
    public let itemsRemoved: Int
    public let targetTitles: [String]
    public let errorCount: Int

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        mode: Mode,
        bytesFreed: Int64,
        itemsRemoved: Int,
        targetTitles: [String],
        errorCount: Int
    ) {
        self.id = id
        self.timestamp = timestamp
        self.mode = mode
        self.bytesFreed = bytesFreed
        self.itemsRemoved = itemsRemoved
        self.targetTitles = targetTitles
        self.errorCount = errorCount
    }
}

/// Frequency presets for scheduled safe cleanup.
public enum DiskSweepSchedule: Int, CaseIterable, Codable, Sendable, Identifiable {
    case every6Hours = 6
    case daily = 24
    case every3Days = 72
    case weekly = 168

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .every6Hours: "A cada 6h"
        case .daily: "Diária"
        case .every3Days: "A cada 3 dias"
        case .weekly: "Semanal"
        }
    }

    public var intervalSeconds: TimeInterval {
        TimeInterval(rawValue) * 3600
    }
}

/// Byte formatting helpers used consistently across UI, history, and MCP output.
public enum DiskSweepFormatter {
    public static func bytes(_ count: Int64) -> String {
        guard count > 0 else { return "0 MB" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = count >= 1_000_000_000 ? [.useGB] : [.useMB, .useKB]
        formatter.countStyle = .binary
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: count)
    }

    public static func relativeDate(_ date: Date, now: Date = Date()) -> String {
        let elapsed = max(0, now.timeIntervalSince(date))
        if elapsed < 60 { return "agora há pouco" }
        if elapsed < 3600 { return "há \(Int(elapsed / 60)) min" }
        if elapsed < 86_400 { return "há \(Int(elapsed / 3600)) h" }
        let days = Int(elapsed / 86_400)
        return days == 1 ? "há 1 dia" : "há \(days) dias"
    }
}

/// Default catalog of macOS & developer/AI workstation targets.
public enum DiskSweepCatalog {
    public static let defaultTargets: [DiskSweepTarget] = [
        // MARK: Safe & regenerable (eligible for auto-clean)
        DiskSweepTarget(
            id: "worktree-builds",
            title: "Builds antigos em worktrees",
            detail: "Pastas .build e target intocadas há 2+ dias dentro de ~/.t3/worktrees",
            symbolName: "hammer",
            safety: .safeAuto,
            deletionMode: .permanent,
            matcher: .namedSubdirectories(root: ".t3/worktrees", names: [".build", "target", ".next"], maxDepth: 5, minAgeDays: 2),
            defaultAutoClean: true
        ),
        DiskSweepTarget(
            id: "xcode-derived-data",
            title: "Xcode DerivedData",
            detail: "Arquivos intermediários de compilação do Xcode (recriados no próximo build)",
            symbolName: "wrench.and.screwdriver",
            safety: .safeAuto,
            deletionMode: .permanent,
            matcher: .directoryContents(["Library/Developer/Xcode/DerivedData"]),
            defaultAutoClean: true
        ),
        DiskSweepTarget(
            id: "swiftpm-cache",
            title: "Cache do SwiftPM",
            detail: "Pacotes baixados pelo Swift Package Manager",
            symbolName: "shippingbox",
            safety: .safeAuto,
            deletionMode: .permanent,
            matcher: .directoryContents(["Library/Caches/org.swift.swiftpm"]),
            defaultAutoClean: true
        ),
        DiskSweepTarget(
            id: "homebrew-cache",
            title: "Cache do Homebrew",
            detail: "Instaladores e garrafas antigos baixados pelo brew",
            symbolName: "mug",
            safety: .safeAuto,
            deletionMode: .permanent,
            matcher: .directoryContents(["Library/Caches/Homebrew"]),
            defaultAutoClean: true
        ),
        DiskSweepTarget(
            id: "js-pkg-caches",
            title: "Caches npm, pnpm e Playwright",
            detail: "Caches de pacotes Node/JS e navegadores de teste",
            symbolName: "cube",
            safety: .safeAuto,
            deletionMode: .permanent,
            matcher: .directoryContents([".npm/_cacache", "Library/Caches/ms-playwright", ".cache/ms-playwright"]),
            defaultAutoClean: true
        ),
        DiskSweepTarget(
            id: "python-pkg-caches",
            title: "Caches Python (uv e pip)",
            detail: "Wheels e pacotes baixados pelo uv e pip",
            symbolName: "terminal",
            safety: .safeAuto,
            deletionMode: .permanent,
            matcher: .directoryContents([".cache/uv", "Library/Caches/pip", ".cache/pip"]),
            defaultAutoClean: true
        ),
        DiskSweepTarget(
            id: "user-logs",
            title: "Logs antigos de apps",
            detail: "Arquivos de log em ~/Library/Logs sem modificação há 7+ dias",
            symbolName: "doc.text",
            safety: .safeAuto,
            deletionMode: .permanent,
            matcher: .staleChildren(root: "Library/Logs", minAgeDays: 7),
            defaultAutoClean: true
        ),
        DiskSweepTarget(
            id: "browser-caches",
            title: "Caches de navegadores",
            detail: "Cache HTTP temporário de Chrome, Brave e Dia (não apaga logins nem histórico)",
            symbolName: "globe",
            safety: .safeAuto,
            deletionMode: .permanent,
            matcher: .directoryContents([
                "Library/Caches/Google/Chrome",
                "Library/Caches/BraveSoftware/Brave-Browser"
            ]),
            defaultAutoClean: false
        ),

        // MARK: Manual review (never auto-cleaned)
        DiskSweepTarget(
            id: "ios-device-support",
            title: "Xcode iOS DeviceSupport",
            detail: "Símbolos antigos de iPhones conectados (o Xcode baixa de novo se precisar)",
            symbolName: "iphone",
            safety: .manualReview,
            deletionMode: .permanent,
            matcher: .directoryContents(["Library/Developer/Xcode/iOS DeviceSupport"]),
            defaultAutoClean: false
        ),
        DiskSweepTarget(
            id: "macos-trash",
            title: "Lixo do macOS",
            detail: "Itens já enviados para ~/.Trash aguardando esvaziar",
            symbolName: "trash",
            safety: .manualReview,
            deletionMode: .permanent,
            matcher: .directoryContents([".Trash"]),
            defaultAutoClean: false
        ),
        DiskSweepTarget(
            id: "old-downloads",
            title: "Downloads antigos (30+ dias)",
            detail: "Arquivos em ~/Downloads parados há mais de 30 dias (envia para o Lixo)",
            symbolName: "arrow.down.circle",
            safety: .manualReview,
            deletionMode: .trash,
            matcher: .staleChildren(root: "Downloads", minAgeDays: 30),
            defaultAutoClean: false
        ),

        // MARK: Inspect-only visibility (NEVER deleted by DiskSweep)
        DiskSweepTarget(
            id: "inspect-worktrees",
            title: "Worktrees do T3 (~/.t3/worktrees)",
            detail: "Checkouts isolados de threads antigas — limpe no T3 Code ou abra no Finder",
            symbolName: "folder.badge.gearshape",
            safety: .inspectOnly,
            deletionMode: .readOnly,
            matcher: .inspectPaths([".t3/worktrees"])
        ),
        DiskSweepTarget(
            id: "inspect-local-ai-models",
            title: "Modelos de IA locais (oMLX, LM Studio, HF)",
            detail: "Pesos GGUF/MLX em ~/.omlx, ~/.lmstudio/models e ~/.cache/huggingface",
            symbolName: "cpu",
            safety: .inspectOnly,
            deletionMode: .readOnly,
            matcher: .inspectPaths([".omlx", ".lmstudio/models", ".cache/huggingface"])
        ),
        DiskSweepTarget(
            id: "inspect-docker",
            title: "Disco virtual do Docker",
            detail: "Imagens, volumes e cache em Docker.raw — use `docker system prune` se quiser enxugar",
            symbolName: "shippingbox.fill",
            safety: .inspectOnly,
            deletionMode: .readOnly,
            matcher: .inspectPaths(["Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"])
        ),
        DiskSweepTarget(
            id: "inspect-simulators",
            title: "Simuladores do Xcode",
            detail: "Runtimes e dispositivos em CoreSimulator — gerencie com `xcrun simctl`",
            symbolName: "apps.iphone",
            safety: .inspectOnly,
            deletionMode: .readOnly,
            matcher: .inspectPaths(["Library/Developer/CoreSimulator"])
        ),
        DiskSweepTarget(
            id: "inspect-backups",
            title: "Backups locais (PraxisBackups)",
            detail: "Cópias diárias locais em ~/PraxisBackups — abra no Finder para revisar",
            symbolName: "externaldrive",
            safety: .inspectOnly,
            deletionMode: .readOnly,
            matcher: .inspectPaths(["PraxisBackups"])
        )
    ]
}
