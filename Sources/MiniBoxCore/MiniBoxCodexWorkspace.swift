import Foundation

package struct MiniBoxCodexWorkspace {
    package let directory: URL

    package init() throws {
        let files = FileManager.default
        // LaunchServices can start MiniBox in /. Never use that as the workspace for Codex tools.
        directory = files.temporaryDirectory.appendingPathComponent("minibox-codex-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    package func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}
