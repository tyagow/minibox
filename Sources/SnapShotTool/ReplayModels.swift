import Foundation

public struct ReplaySettings: Equatable, Codable, Sendable {
    public var enabled: Bool
    public var minutes: Int { didSet { minutes = min(60, max(1, minutes)) } }
    public var wipeOnQuit: Bool
    public var wipeOnSleep: Bool
    public var blockedBundleIDs: Set<String>

    public init(enabled: Bool = false, minutes: Int = 5, wipeOnQuit: Bool = false, wipeOnSleep: Bool = false,
                blockedBundleIDs: Set<String> = ["com.1password.1password", "com.agilebits.onepassword7",
                    "com.apple.keychainaccess", "com.apple.Passwords", "com.bitwarden.desktop"]) {
        self.enabled = enabled
        self.minutes = min(60, max(1, minutes))
        self.wipeOnQuit = wipeOnQuit
        self.wipeOnSleep = wipeOnSleep
        self.blockedBundleIDs = blockedBundleIDs
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(enabled: values.decode(Bool.self, forKey: .enabled),
                      minutes: values.decode(Int.self, forKey: .minutes),
                      wipeOnQuit: values.decode(Bool.self, forKey: .wipeOnQuit),
                      wipeOnSleep: values.decode(Bool.self, forKey: .wipeOnSleep),
                      blockedBundleIDs: values.decode(Set<String>.self, forKey: .blockedBundleIDs))
    }

    public func estimatedMegabytes(displayCount: Int = 3) -> Int { minutes * max(0, displayCount) * 2 }

    private static let key = "minibox.snapshot.replay.settings"

    static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key), let value = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        return value
    }

    func save(to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}

public struct ReplayDisplay: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let displayID: UInt32
    public let name: String
    public let width: Int
    public let height: Int

    public init(id: String, displayID: UInt32, name: String, width: Int, height: Int) {
        self.id = id
        self.displayID = displayID
        self.name = name
        self.width = width
        self.height = height
    }

    static func dimensions(width: Int, height: Int) -> (width: Int, height: Int) {
        let scale = min(1, 1440 / Double(max(width, height)))
        func even(_ value: Int) -> Int { max(2, Int((Double(value) * scale / 2).rounded()) * 2) }
        return (even(width), even(height))
    }
}

public struct ReplaySegment: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let displayID: String
    public let url: URL
    public let start: Date
    public let end: Date
    public let bytes: Int64

    public init(id: UUID = UUID(), displayID: String, url: URL, start: Date, end: Date, bytes: Int64) {
        self.id = id
        self.displayID = displayID
        self.url = url
        self.start = start
        self.end = end
        self.bytes = bytes
    }
}

public enum ReplayState: Equatable, Sendable {
    case off, starting, recording, paused(String), failed(String)
}
