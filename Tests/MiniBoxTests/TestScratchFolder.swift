import Foundation

/// A private folder for one test, under `$TMPDIR/minibox-tests/`.
/// Several test runs share one Mac (one per worktree or agent). Copies of `scripts/test.sh` older than 2026-12-14 delete every
/// `$TMPDIR/minibox.test.*` folder when their run ends, including the live folders of a run still going; this name is outside
/// that pattern. The current `test.sh` removes only folders here untouched for 3 hours.
enum TestScratchFolder {
    static let parent = FileManager.default.temporaryDirectory.appendingPathComponent("minibox-tests", isDirectory: true)

    static func make(_ prefix: String) -> URL {
        parent.appendingPathComponent("\(prefix).\(UUID().uuidString)", isDirectory: true)
    }
}
