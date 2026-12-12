import Foundation
import Observation

/// Every change in Settings is saved at once. This is the way back: ⌘Z, or "Desfazer" for five seconds.
@MainActor @Observable
final class SettingsUndo {
    @MainActor final class Change: Identifiable {
        let title: String
        fileprivate let apply: @MainActor () -> Void
        fileprivate let revert: @MainActor () -> Void

        fileprivate init(_ title: String, apply: @escaping @MainActor () -> Void, revert: @escaping @MainActor () -> Void) {
            self.title = title
            self.apply = apply
            self.revert = revert
        }
    }

    /// The change that "Desfazer" shows now.
    private(set) var offered: Change?
    /// The undo manager of the window. It does not keep its targets alive, so `changes` does.
    @ObservationIgnored weak var manager: UndoManager?
    @ObservationIgnored private var changes: [Change] = []
    @ObservationIgnored private let offerTime: Duration
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored var onChange: @MainActor () -> Void = {}

    func waitForOfferExpiry() async { await expiry?.value }

    init(offerTime: Duration = .seconds(5)) { self.offerTime = offerTime }

    func perform(_ title: String, apply: @escaping @MainActor () -> Void, revert: @escaping @MainActor () -> Void) {
        apply()
        register(title, apply: apply, revert: revert)
    }

    /// For work that already happened.
    func register(_ title: String, apply: @escaping @MainActor () -> Void, revert: @escaping @MainActor () -> Void) {
        let change = Change(title, apply: apply, revert: revert)
        changes = changes.suffix(30) + [change]
        arm(change, undoing: true)
        offered = change
        expiry?.cancel()
        expiry = Task { [weak self, offerTime] in
            try? await Task.sleep(for: offerTime)
            if !Task.isCancelled, self?.offered === change { self?.offered = nil }
        }
        onChange()
    }

    func undoOffered() {
        guard let change = offered else { return }
        manager?.removeAllActions(withTarget: change)
        run(change, undoing: true)
    }

    private func arm(_ change: Change, undoing: Bool) {
        manager?.registerUndo(withTarget: change) { [weak self] change in
            MainActor.assumeIsolated {
                self?.arm(change, undoing: !undoing)
                self?.run(change, undoing: undoing)
            }
        }
        manager?.setActionName(change.title)
    }

    private func run(_ change: Change, undoing: Bool) {
        undoing ? change.revert() : change.apply()
        if offered === change { offered = nil }
        onChange()
    }
}
