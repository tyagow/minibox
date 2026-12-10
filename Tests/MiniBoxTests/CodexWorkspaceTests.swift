import Foundation
import MiniBoxCore
import Testing

@Suite("Codex workspace")
struct CodexWorkspaceTests {
    @Test("Each Codex invocation starts in an empty private directory")
    func isolatesInvocations() throws {
        let first = try MiniBoxCodexWorkspace()
        defer { first.remove() }
        let second = try MiniBoxCodexWorkspace()
        defer { second.remove() }

        let temporaryRoot = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let firstDirectory = first.directory.resolvingSymlinksInPath()
        try #require(firstDirectory.deletingLastPathComponent().path == temporaryRoot.path)
        try #require(first.directory != second.directory)
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: firstDirectory.path)
        #expect(directoryAttributes[.posixPermissions] as? Int == 0o700)
        #expect(try FileManager.default.contentsOfDirectory(atPath: firstDirectory.path).isEmpty)

        let output = Pipe()
        let subprocess = Process()
        subprocess.executableURL = URL(fileURLWithPath: "/bin/pwd")
        subprocess.currentDirectoryURL = first.directory
        subprocess.standardOutput = output
        try subprocess.run()
        subprocess.waitUntilExit()
        let workingDirectory = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .newlines)
        #expect(subprocess.terminationStatus == 0)
        // /bin/pwd -P can report /private/var where Foundation reports /var.
        let workingDirectoryAttributes = try FileManager.default.attributesOfItem(atPath: workingDirectory)
        let expectedInode = try #require(directoryAttributes[.systemFileNumber] as? UInt64)
        #expect(workingDirectoryAttributes[.systemFileNumber] as? UInt64 == expectedInode)
        #expect(workingDirectoryAttributes[.systemNumber] as? Int == directoryAttributes[.systemNumber] as? Int)

        try Data("only in the first run".utf8).write(to: firstDirectory.appendingPathComponent("fixture.txt"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: second.directory.path).isEmpty)
        first.remove()
        #expect(!FileManager.default.fileExists(atPath: first.directory.path))
        #expect(FileManager.default.fileExists(atPath: second.directory.path))
    }
}
