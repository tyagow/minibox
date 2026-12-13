import Foundation
import MiniBoxSharedCore

/// Tier-0 compilation off the main actor (plan §5). Compiles once per item, body digest and lens,
/// keeps the selected and adjacent results warm, and drops results when a revision changes.
public actor MobileSceneCompiler {
    private struct Key: Hashable {
        let itemID: UUID
        let digest: String
        let lens: VisualLensID
    }

    public static let warmLimit = 3
    private var cache: [Key: VisualSceneCompilationResult] = [:]
    private var order: [Key] = []

    public init() {}

    public func compile(itemID: UUID, digest: String, title: String, body: String,
                        lens: VisualLensID = .auto) -> VisualSceneCompilationResult {
        let key = Key(itemID: itemID, digest: digest, lens: lens)
        if let hit = cache[key] { return hit }
        let result = VisualSceneCompiler.compileTier0(title: title, body: body, preferredLens: lens)
        store(result, for: key)
        return result
    }

    public func reframe(_ current: VisualSceneCompilationResult, itemID: UUID, digest: String,
                        to lens: VisualLensID) -> VisualSceneCompilationResult {
        let key = Key(itemID: itemID, digest: digest, lens: lens)
        if let hit = cache[key] { return hit }
        let result = VisualSceneCompiler.reframeTier0(current, to: lens)
        store(result, for: key)
        return result
    }

    /// A Tier-1 answer applies only after the shared verifier accepts it; otherwise the base stays.
    public func applyTier1(_ rawJSON: String, over base: VisualSceneCompilationResult) -> VisualSceneCompilationResult {
        VisualSceneCompiler.parseAndVerifyTier1JSON(rawJSON, over: base)
    }

    /// Keeps only entries whose digest is still current for their item.
    public func retain(currentDigests: [UUID: String]) {
        cache = cache.filter { currentDigests[$0.key.itemID] == $0.key.digest }
        order.removeAll { cache[$0] == nil }
    }

    private func store(_ result: VisualSceneCompilationResult, for key: Key) {
        cache[key] = result
        order.removeAll { $0 == key }
        order.append(key)
        // Selected + adjacent items, each with a few lenses.
        while order.count > Self.warmLimit * 6 {
            cache[order.removeFirst()] = nil
        }
    }
}
