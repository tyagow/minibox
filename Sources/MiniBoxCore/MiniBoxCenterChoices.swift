import Foundation

/// Which actions appear in the center, for a screen outside the center itself.
public extension MiniBoxCenterController {
    struct Choice: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let isShown: Bool
    }

    func choices(from all: [MiniBoxCenterAction]) -> [Choice] {
        let shown = Set(shownActions.map(\.id))
        return all.map { Choice(id: $0.id, title: $0.title, isShown: shown.contains($0.id)) }
    }

    func show(_ shown: Bool, actionID: String) { setShown(shown, actionID) }
}
