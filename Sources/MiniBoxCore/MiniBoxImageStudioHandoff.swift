import Foundation

// MARK: - Image Studio Handoff (Pure MiniBoxCore, Rules R01 + R02)

/// One picture sent to the Veto Image Studio. SnapShot builds it, the host routes it, the Chat opens it.
/// No tool imports another: the payload and the bus live here.
public struct MiniBoxImageStudioHandoff: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let imagePNGData: Data
    public let sourceLabel: String
    public let initialPrompt: String?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        imagePNGData: Data,
        sourceLabel: String,
        initialPrompt: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.imagePNGData = imagePNGData
        let label = sourceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceLabel = label.isEmpty ? "Imagem" : label
        let prompt = initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.initialPrompt = (prompt?.isEmpty ?? true) ? nil : prompt
        self.createdAt = createdAt
    }

    /// True when the data starts with the PNG signature.
    public var isPNG: Bool {
        imagePNGData.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    }
}

/// The notification bus between SnapShot, the host and the Chat.
/// `open(_:)` posts `openNotification`; the host listens, shows the Chat page and loads the picture.
/// `openImageSettings()` posts `openImageSettingsNotification`; the host opens Settings on the image keys.
@MainActor
public enum MiniBoxImageStudioBus {
    public static let openNotification = Notification.Name("minibox.imageStudio.open")
    public static let openImageSettingsNotification = Notification.Name("minibox.imageStudio.openSettings")
    /// The Settings entry for image keys. The host passes it on when it opens Settings.
    public static let imageSettingsEntryID = "ai-image"
    nonisolated static let handoffKey = "handoff"

    /// How many receivers listen for `openNotification`. SnapShot warns when nobody does.
    public private(set) static var receiverCount = 0
    /// The last handoff posted. A Chat that starts later can take it once.
    public private(set) static var lastHandoff: MiniBoxImageStudioHandoff?

    public static var hasReceiver: Bool { receiverCount > 0 }

    /// Sends the picture to the Studio. Returns false when no receiver listens.
    @discardableResult
    public static func open(_ handoff: MiniBoxImageStudioHandoff, center: NotificationCenter = .default) -> Bool {
        lastHandoff = handoff
        center.post(name: openNotification, object: nil, userInfo: [handoffKey: handoff])
        return hasReceiver
    }

    /// Asks the host to open Settings on the image provider keys.
    public static func openImageSettings(center: NotificationCenter = .default) {
        center.post(name: openImageSettingsNotification, object: nil)
    }

    /// Reads the payload of an `openNotification`.
    public nonisolated static func handoff(from notification: Notification) -> MiniBoxImageStudioHandoff? {
        notification.userInfo?[handoffKey] as? MiniBoxImageStudioHandoff
    }

    /// Takes the last handoff once, so it never opens twice.
    public static func takeLastHandoff() -> MiniBoxImageStudioHandoff? {
        defer { lastHandoff = nil }
        return lastHandoff
    }

    /// Registers a receiver for `openNotification`. Keep the token and pass it to `removeReceiver(_:center:)`.
    public static func addReceiver(
        center: NotificationCenter = .default,
        _ handler: @escaping @MainActor (MiniBoxImageStudioHandoff) -> Void
    ) -> NSObjectProtocol {
        receiverCount += 1
        // `open` posts on the main actor, so the block runs there at once (queue nil = the posting thread).
        return center.addObserver(forName: openNotification, object: nil, queue: nil) { notification in
            let payload = notification.userInfo?[handoffKey] as? MiniBoxImageStudioHandoff
            MainActor.assumeIsolated {
                guard let payload else { return }
                if lastHandoff?.id == payload.id { lastHandoff = nil }
                handler(payload)
            }
        }
    }

    public static func removeReceiver(_ token: NSObjectProtocol, center: NotificationCenter = .default) {
        center.removeObserver(token)
        receiverCount = max(0, receiverCount - 1)
    }
}
