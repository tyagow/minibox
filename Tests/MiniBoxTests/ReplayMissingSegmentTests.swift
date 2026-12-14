import AVFoundation
import Foundation
import Testing
@testable import SnapShotTool

/// Regressions for "o replay quebrou, diz que o arquivo não existe" (2026-12-14).
struct ReplayMissingSegmentTests {
    /// A test process must never bootstrap `ReplayCoordinator.shared` on the owner's real cache:
    /// its `restore()` unlinks every `.partial.mov`, including the ones the installed app is writing.
    @Test @MainActor func testProcessIsDetectedSoTheRealCacheIsNeverTouched() {
        #expect(ReplayPrivacyGuard.suppressed)
    }
}

extension ReplayMissingSegmentTests {
    @Test @MainActor func sharedCoordinatorInATestProcessNeverPointsAtTheRealCache() {
        let real = ReplayRingBufferStore.cache.standardizedFileURL.path
        #expect(!ReplayCoordinator.shared.cacheRoot.standardizedFileURL.path.hasPrefix(real))
    }
}
