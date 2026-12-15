import Foundation
import UserNotifications

// Radar notifications on iPhone, in the Radar's voice:
// a short human headline first, then "source · age", then one sentence. PT-BR, never an internal term.
//
// - Opt-in (Ajustes → Avisos no iPhone). Permission is asked only when Tiago turns the switch on.
// - Posted only while no scene is in the foreground; in the app the list itself is the notification.
// - Actions: "Abrir", "Arquivar", and the decision's main choice. None of them commits a decision:
//   the choice opens its review, and Face ID still signs. Archive runs in the app with 5 s to undo.
// - With previews hidden on the Lock Screen iOS shows only "Radar · N avisos".

public struct MobileNotificationContent: Equatable, Sendable {
    public let title: String
    public let subtitle: String
    public let body: String
    public let categoryID: String
    public let threadID: String
    public let itemID: UUID
    public let needsYou: Bool
    /// The decision choice offered as a button, if any.
    public let choice: MobileThumbAction?
}

public enum MobileNotificationPlan {
    public static let threadID = "veto.radar"
    public static let itemCategory = "veto.item"
    public static let decisionCategoryPrefix = "veto.decision."
    public static let openAction = "veto.open"
    public static let archiveAction = "veto.archive"
    public static let choicePrefix = "veto.choice."
    public static let itemKey = "veto.item"
    /// At most this many separate notifications per snapshot; more become one summary.
    public static let burstLimit = 3

    /// iOS truncates near 4 lines; the Radar's headline rule is one short line.
    static func short(_ text: String, _ limit: Int) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.count > limit ? String(clean.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…" : clean
    }

    public static func content(for card: MobileRadarCard, now: Date = .now) -> MobileNotificationContent {
        let reading = MobileCardReading(card: card)
        let needsYou = card.isAnswerable(at: now)
        let age = MobileStatusLine.age(from: card.updatedAt, now: now)
        let when = age == "agora" ? "agora" : "há \(age)"
        let subtitle = needsYou ? "Precisa de você · \(card.source) · \(when)" : "\(card.source) · \(when)"
        var body = reading.summary
        if body.isEmpty, !reading.metrics.isEmpty {
            body = reading.metrics.map { "\($0.label): \($0.value)" }.joined(separator: " · ")
        }
        if let warning = reading.warning { body = body.isEmpty ? warning : body + "\n" + warning }
        let main = MobileThumbActions.main(for: card, now: now)
        var choice: MobileThumbAction?
        if case .review(let id?) = main.intent, !id.isEmpty { choice = main }
        return MobileNotificationContent(
            title: short(reading.headline, 80),
            subtitle: short(subtitle, 60),
            body: short(body, 160),
            categoryID: choice.map { categoryID(forChoice: $0.label) } ?? itemCategory,
            threadID: threadID,
            itemID: card.id,
            needsYou: needsYou,
            choice: choice)
    }

    /// One category per choice label ("Publicar"), so the button carries the Mac's own words.
    public static func categoryID(forChoice label: String) -> String {
        let slug = label.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
            .lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return decisionCategoryPrefix + String(slug.prefix(32))
    }

    /// New items worth a notification: not seen before, and only after the phone had a board to compare with.
    public static func newItems(previous: MobileBoard, next: MobileBoard) -> [MobileRadarCard] {
        guard previous.serverTime != .distantPast else { return [] }
        let known = Set(previous.active.map(\.id))
        return next.orderedActive.filter { !known.contains($0.id) && !$0.isFiltered }
    }

    /// "Radar · 4 avisos novos" for a burst.
    public static func summary(count: Int, needsYou: Int) -> (title: String, body: String) {
        let title = needsYou > 0 ? (needsYou == 1 ? "1 decisão precisa de você" : "\(needsYou) decisões precisam de você")
                                 : "\(count) avisos novos no Radar"
        return (title, needsYou > 0 ? "\(count) avisos novos no Radar" : "Abra o Radar para ler.")
    }

    // MARK: Actions coming back

    public enum Response: Equatable, Sendable {
        case open(UUID)
        case archive(UUID)
        case choose(UUID, actionLabel: String)
    }

    public static func response(actionID: String, categoryID: String, userInfo: [AnyHashable: Any]) -> Response? {
        guard let raw = userInfo[itemKey] as? String, let item = UUID(uuidString: raw) else { return nil }
        switch actionID {
        case archiveAction: return .archive(item)
        case let id where id.hasPrefix(choicePrefix):
            return .choose(item, actionLabel: String(id.dropFirst(choicePrefix.count)))
        default: return .open(item)
        }
    }
}

// MARK: - Posting

@MainActor
public final class MobileNotificationCenter {
    public static let enabledKey = "minibox.mobile.notifications.enabled"
    private static let choicesKey = "minibox.mobile.notifications.choices"

    public init() {}

    public var isEnabledByUser: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
    }

    /// Asks once, when Tiago turns the switch on. Returns whether iOS allows alerts.
    public func enable() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        isEnabledByUser = granted
        if granted { registerCategories() }
        return granted
    }

    public func disable() {
        isEnabledByUser = false
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }

    /// Choice labels seen before, so buttons of delivered notifications keep working after a relaunch.
    private var knownChoices: [String] {
        get { UserDefaults.standard.stringArray(forKey: Self.choicesKey) ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(12)), forKey: Self.choicesKey) }
    }

    public func registerCategories() {
        let placeholder = "Radar · %u avisos"
        let open = UNNotificationAction(identifier: MobileNotificationPlan.openAction, title: "Abrir",
                                        options: [.foreground], icon: UNNotificationActionIcon(systemImageName: "arrow.up.forward.app"))
        let archive = UNNotificationAction(identifier: MobileNotificationPlan.archiveAction, title: "Arquivar",
                                           options: [.foreground], icon: UNNotificationActionIcon(systemImageName: "archivebox"))
        var categories: Set<UNNotificationCategory> = [
            UNNotificationCategory(identifier: MobileNotificationPlan.itemCategory, actions: [open, archive], intentIdentifiers: [],
                                   hiddenPreviewsBodyPlaceholder: placeholder, options: [])
        ]
        for label in knownChoices {
            let choice = UNNotificationAction(identifier: MobileNotificationPlan.choicePrefix + label, title: label,
                                              options: [.foreground, .authenticationRequired],
                                              icon: UNNotificationActionIcon(systemImageName: "faceid"))
            categories.insert(UNNotificationCategory(identifier: MobileNotificationPlan.categoryID(forChoice: label),
                                                     actions: [open, choice], intentIdentifiers: [],
                                                     hiddenPreviewsBodyPlaceholder: placeholder, options: []))
        }
        UNUserNotificationCenter.current().setNotificationCategories(categories)
    }

    /// Posts the new items of one snapshot. Never called while the app is in the foreground.
    public func post(_ cards: [MobileRadarCard], now: Date = .now) {
        guard isEnabledByUser, !cards.isEmpty else { return }
        let contents = cards.map { MobileNotificationPlan.content(for: $0, now: now) }
        let labels = contents.compactMap(\.choice?.label).filter { !knownChoices.contains($0) }
        if !labels.isEmpty {
            knownChoices += labels
            registerCategories()
        }
        let center = UNUserNotificationCenter.current()
        if contents.count > MobileNotificationPlan.burstLimit {
            let text = MobileNotificationPlan.summary(count: contents.count, needsYou: contents.filter(\.needsYou).count)
            let note = UNMutableNotificationContent()
            note.title = text.title
            note.body = text.body
            note.threadIdentifier = MobileNotificationPlan.threadID
            note.sound = .default
            center.add(UNNotificationRequest(identifier: "veto.summary.\(Int(now.timeIntervalSince1970))", content: note, trigger: nil))
            return
        }
        for content in contents {
            let note = UNMutableNotificationContent()
            note.title = content.title
            note.subtitle = content.subtitle
            note.body = content.body
            note.categoryIdentifier = content.categoryID
            note.threadIdentifier = content.threadID
            note.userInfo = [MobileNotificationPlan.itemKey: content.itemID.uuidString]
            note.relevanceScore = content.needsYou ? 1 : 0.4
            note.interruptionLevel = content.needsYou ? .active : .passive
            note.sound = content.needsYou ? .default : nil
            // One notification per item: a newer revision replaces the older one.
            center.add(UNNotificationRequest(identifier: "veto.item.\(content.itemID.uuidString)", content: note, trigger: nil))
        }
    }

    /// Removes the item's notification once it was archived, answered or opened.
    public func clear(_ itemID: UUID) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["veto.item.\(itemID.uuidString)"])
    }
}

/// Routes a tapped notification or button into the store. Set as the center's delegate at launch.
final class MobileNotificationRouter: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = MobileNotificationRouter()

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        guard let route = MobileNotificationPlan.response(actionID: response.actionIdentifier,
                                                          categoryID: request.content.categoryIdentifier,
                                                          userInfo: request.content.userInfo) else { return }
        await MainActor.run { MobileAppServices.store.handle(route) }
    }

    /// In the foreground the list is the notification: show nothing on top of it.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        []
    }
}
