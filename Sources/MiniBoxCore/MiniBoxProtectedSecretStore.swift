import Foundation
import Security

/// Local builds store UTF-8 secrets with owner-only filesystem permissions.
/// This does not provide Keychain's per-application access controls.
public final class MiniBoxProtectedSecretStore: Sendable {
    public static let shared = MiniBoxProtectedSecretStore(
        directoryURL: URL.applicationSupportDirectory.appending(path: "MiniBox/secrets", directoryHint: .isDirectory)
    )

    private let directoryURL: URL
    private let lock = NSLock()

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    public static func hasAppleTeamSignedRuntime() -> Bool {
        var code: SecCode?
        var executable: SecStaticCode?
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &executable) == errSecSuccess, let executable,
              SecCodeCopySigningInformation(executable, flags, &info) == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
        else { return false }
        return !team.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func read(service: String, account: String) -> String? {
        try? withDirectory(create: false) { directory in
            try readFile(directory, name: filename(service, account))
        }
    }

    public func save(token: String, service: String, account: String) throws {
        try lock.withLock {
            try withDirectory(create: true) { directory in
                try replace(directory, name: filename(service, account), data: Data(token.utf8))
            }
        }
    }

    public func delete(service: String, account: String) {
        try? lock.withLock {
            try withDirectory(create: true) { directory in
                let name = filename(service, account)
                let exists = try hasFile(directory, name: name)
                // A stale legacy entry must never resurrect an explicitly removed token.
                try replace(directory, name: name + ".migrated", data: Data())
                if exists && unlinkat(directory, name, 0) != 0 { throw fileError() }
            }
        }
    }

    /// A nil legacy value means "absent". Throw on cancelled/failed access so it can be retried.
    public func readMigratingLegacyKeychain(
        service: String, account: String,
        legacyRead: () throws -> String?, legacyDelete: () -> Void
    ) -> String? {
        try? lock.withLock {
            try withDirectory(create: true) { directory -> String? in
                let name = filename(service, account)
                if let local = try readFile(directory, name: name) { return local }
                guard try !hasFile(directory, name: name + ".migrated") else { return nil }
                guard let legacy = try legacyRead() else {
                    try replace(directory, name: name + ".migrated", data: Data())
                    return nil
                }
                let data = Data(legacy.utf8)
                try replace(directory, name: name, data: data)
                if let saved = read(service: service, account: account), saved.utf8.elementsEqual(data) {
                    legacyDelete()
                }
                return legacy
            }
        }
    }

    private func filename(_ service: String, _ account: String) -> String {
        // Length-prefix the service so separators in either field cannot alias another pair.
        MiniBoxContextVault.sha256Hex("\(service.utf8.count):\(service)\(account)")
    }

    private func withDirectory<T>(create: Bool, _ body: (Int32) throws -> T) throws -> T {
        let root = directoryURL.deletingLastPathComponent()
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC
        var directory = open(root.deletingLastPathComponent().path, flags)
        guard directory >= 0 else { throw fileError() }
        defer { close(directory) }
        // Pin both MiniBox and secrets. Never follow a replacement path during a write.
        for name in [root.lastPathComponent, directoryURL.lastPathComponent] {
            if create && mkdirat(directory, name, 0o700) != 0 && errno != EEXIST { throw fileError() }
            let child = openat(directory, name, flags)
            guard child >= 0 else { throw fileError() }
            close(directory)
            directory = child
        }
        var info = stat()
        guard fstat(directory, &info) == 0 else { throw fileError() }
        guard info.st_uid == geteuid() else { throw POSIXError(.EPERM) }
        if info.st_mode & 0o7777 != 0o700 && fchmod(directory, 0o700) != 0 { throw fileError() }
        return try body(directory)
    }

    private func hasFile(_ directory: Int32, name: String) throws -> Bool {
        var info = stat()
        guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return false }
            throw fileError()
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(), info.st_nlink == 1
        else { throw POSIXError(.EPERM) }
        return true
    }

    private func readFile(_ directory: Int32, name: String) throws -> String? {
        guard try hasFile(directory, name: name) else { return nil }
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw fileError() }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw fileError() }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o7777 == 0o600,
              info.st_uid == geteuid(), info.st_nlink == 1,
              let token = String(data: try file.readToEnd() ?? Data(), encoding: .utf8)
        else { throw POSIXError(.EIO) }
        return token
    }

    private func replace(_ directory: Int32, name: String, data: Data) throws {
        let temporary = ".\(UUID().uuidString).tmp"
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw fileError() }
        defer { unlinkat(directory, temporary, 0) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard fchmod(fd, 0o600) == 0 else { throw fileError() }
        try file.write(contentsOf: data)
        try file.synchronize()
        try file.close()
        _ = try hasFile(directory, name: name)
        guard renameat(directory, temporary, directory, name) == 0 else { throw fileError() }
    }

    private func fileError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
