import Foundation
import MiniBoxCore
import Testing

struct MiniBoxProtectedSecretStoreTests {
    private let fm = FileManager.default
    private let root: URL

    init() throws {
        // Foundation rewrites /private/var as /var, a symlink refused by O_NOFOLLOW_ANY.
        let temporary = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(temporary) }
        root = URL(fileURLWithPath: String(cString: temporary)).appendingPathComponent(UUID().uuidString)
    }

    private var directory: URL { root.appendingPathComponent("secrets", isDirectory: true) }
    private let service = "test/../service"
    private let account = "../../account"

    @Test func permissionsAtomicReplacementAndMigration() throws {
        defer { try? fm.removeItem(at: root) }
        let store = MiniBoxProtectedSecretStore(directoryURL: directory)
        var reads = 0
        var deletes = 0
        func migrate(_ instance: MiniBoxProtectedSecretStore) -> String? {
            instance.readMigratingLegacyKeychain(service: service, account: account, legacyRead: {
                reads += 1
                return "original"
            }, legacyDelete: {
                #expect(instance.read(service: service, account: account) == "original")
                deletes += 1
            })
        }
        #expect(migrate(store) == "original")
        #expect(migrate(MiniBoxProtectedSecretStore(directoryURL: directory)) == "original")
        #expect(reads == 1 && deletes == 1)
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let target = try #require(files.first)
        #expect(target.lastPathComponent.count == 64 && target.lastPathComponent.allSatisfy(\.isHexDigit))
        #expect(try fm.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int == 0o700)
        #expect(try fm.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int == 0o600)

        let original = try FileHandle(forReadingFrom: target)
        defer { try? original.close() }
        try store.save(token: "updated", service: service, account: account)
        #expect(try original.readToEnd() == Data("original".utf8))
        #expect(try fm.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int == 0o600)
        #expect(migrate(store) == "updated")
        store.delete(service: service, account: account)
        #expect(!fm.fileExists(atPath: target.path))
        #expect(migrate(store) == nil)
        #expect(reads == 1 && deletes == 1)

        var misses = 0
        for _ in 0..<2 {
            let fresh = MiniBoxProtectedSecretStore(directoryURL: directory)
            let value = fresh.readMigratingLegacyKeychain(service: service, account: "absent", legacyRead: {
                misses += 1
                return nil
            }, legacyDelete: { Issue.record("Cannot delete a missing item") })
            #expect(value == nil)
        }
        #expect(misses == 1)
    }

    @Test func refusesSymlinksWithoutConsultingKeychain() throws {
        let other = root.appendingPathExtension("other")
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: other)
        }
        let store = MiniBoxProtectedSecretStore(directoryURL: directory)
        func checkRefusal(_ link: URL, to destination: URL) throws {
            try fm.createSymbolicLink(at: link, withDestinationURL: destination)
            #expect(throws: (any Error).self) {
                try store.save(token: "blocked", service: service, account: account)
            }
            #expect(store.read(service: service, account: account) == nil)
            _ = store.readMigratingLegacyKeychain(service: service, account: account, legacyRead: {
                Issue.record("Unsafe local path triggered a legacy read")
                return nil
            }, legacyDelete: { Issue.record("Unsafe local path triggered a legacy deletion") })
            store.delete(service: service, account: account)
            #expect(try fm.destinationOfSymbolicLink(atPath: link.path) == destination.path)
            try fm.removeItem(at: link)
        }
        try checkRefusal(root, to: other)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        try checkRefusal(directory, to: other)
        try store.save(token: "valid", service: service, account: account)
        let target = try #require(fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let outside = other.appendingPathComponent("outside")
        try fm.moveItem(at: target, to: outside)
        try checkRefusal(target, to: outside)
        #expect(try String(contentsOf: outside, encoding: .utf8) == "valid")
    }
}
