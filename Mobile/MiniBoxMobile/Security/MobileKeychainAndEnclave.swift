import CryptoKit
import Foundation
import LocalAuthentication
import Security

// Device secrets and protected local state for MiniBox Mobile (plan §4).
//
// - Keychain: paired Hub record and Bearer token, `AfterFirstUnlockThisDeviceOnly`, never synchronized.
// - Secure Enclave: one P-256 signing key per Hub pairing, usable only after a fresh biometric check
//   (`.privateKeyUsage` + `.biometryCurrentSet`, `WhenUnlockedThisDeviceOnly`).
// - Protected store: last validated snapshot, evidence bodies and unsent drafts in backup-excluded
//   Application Support with `.completeFileProtection`. Never a nonce, signature or approval.

public enum MobileSecurityError: Error, Equatable, Sendable {
    case keychain(OSStatus)
    case accessControlUnavailable
    case enclaveKeyCreationFailed(String)
    case enclaveKeyMissing
    case publicKeyExportFailed
    case biometryUnavailable(String)
    case biometryCancelled
    case biometryFailed(String)
    case signingFailed(String)
    case protectedDataUnavailable
    case encoding
}

// MARK: - Keychain

/// Generic-password items for this app only. No iCloud sync, no access group sharing.
public struct MobileKeychain: Sendable {
    public static let service = "com.tiago.minibox.mobile"

    public enum Account: String, Sendable, CaseIterable {
        case hubPairing = "hub.pairing"
        case hubBearer = "hub.bearer"
        case inferencePairing = "m5.pairing"
        case inferenceBearer = "m5.bearer"
    }

    public init() {}

    private func baseQuery(_ account: Account) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account.rawValue,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }

    public func write(_ data: Data, for account: Account) throws {
        var query = baseQuery(account)
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            query.merge(update) { _, new in new }
            let addStatus = SecItemAdd(query as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw MobileSecurityError.keychain(addStatus) }
        } else if status != errSecSuccess {
            throw MobileSecurityError.keychain(status)
        }
    }

    public func read(_ account: Account) throws -> Data? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default: throw MobileSecurityError.keychain(status)
        }
    }

    public func delete(_ account: Account) throws {
        let status = SecItemDelete(baseQuery(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw MobileSecurityError.keychain(status) }
    }

    public func deleteAll() throws {
        for account in Account.allCases { try delete(account) }
    }

    // Typed helpers.

    public func savePairing(_ pairing: MobileHubPairing, bearer: String) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try write(try encoder.encode(pairing), for: .hubPairing)
        try write(Data(bearer.utf8), for: .hubBearer)
    }

    public func loadPairing() throws -> MobileHubPairing? {
        guard let data = try read(.hubPairing) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(MobileHubPairing.self, from: data)
    }

    public func loadBearer() throws -> String? {
        try read(.hubBearer).flatMap { String(data: $0, encoding: .utf8) }
    }

    public func saveInference(_ pairing: MobileInferencePairing, bearer: String) throws {
        try write(try JSONEncoder().encode(pairing), for: .inferencePairing)
        try write(Data(bearer.utf8), for: .inferenceBearer)
    }

    public func loadInference() throws -> (pairing: MobileInferencePairing, bearer: String)? {
        guard let data = try read(.inferencePairing),
              let pairing = try? JSONDecoder().decode(MobileInferencePairing.self, from: data),
              let bearer = try read(.inferenceBearer).flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
        return (pairing, bearer)
    }
}

// MARK: - Biometry

public enum MobileBiometryStatus: Equatable, Sendable {
    case faceID
    case touchID
    case opticID
    /// No usable biometric: the app stays read-only for decisions.
    case unavailable(message: String)

    public var canSign: Bool {
        if case .unavailable = self { return false }
        return true
    }

    public var label: String {
        switch self {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        case .unavailable: "Biometria indisponível"
        }
    }

    public static let readOnlyMessage =
        "Sem Face ID ou Touch ID cadastrado, o MiniBox fica em modo leitura: você vê o Radar e a prova, mas decide no Mac."

    public static func current() -> MobileBiometryStatus {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            let reason: String
            switch (error as? LAError)?.code {
            case .biometryNotEnrolled: reason = "Nenhuma biometria cadastrada neste aparelho."
            case .biometryLockout: reason = "Biometria bloqueada. Desbloqueie o aparelho com o código e tente de novo."
            case .passcodeNotSet: reason = "Defina um código no aparelho para usar biometria."
            default: reason = "Biometria indisponível neste aparelho."
            }
            return .unavailable(message: reason + " " + readOnlyMessage)
        }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return .unavailable(message: readOnlyMessage)
        }
    }
}

// MARK: - Secure Enclave signer

/// One Secure Enclave P-256 key per Hub pairing. The private key never leaves the Enclave and
/// signs only after a fresh `LAContext` biometric evaluation that is invalidated right after use.
@MainActor
public final class MobileSecureEnclaveSigner {
    public let hubID: String

    public init(hubID: String) { self.hubID = hubID }

    private var tag: Data { Data("com.tiago.minibox.mobile.signing.\(hubID)".utf8) }

    /// Creates the key if needed and returns its DER-encoded SubjectPublicKeyInfo.
    public func publicKeyCreatingIfNeeded() throws -> Data {
        if let existing = try? existingPrivateKey(context: nil) { return try exportPublicKey(of: existing) }
        var cfError: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            kCFAllocatorDefault,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            [.privateKeyUsage, .biometryCurrentSet],
            &cfError
        ) else {
            throw MobileSecurityError.accessControlUnavailable
        }
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tag,
                kSecAttrAccessControl as String: access
            ] as [String: Any]
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &cfError) else {
            let message = cfError?.takeRetainedValue().localizedDescription ?? "unknown"
            throw MobileSecurityError.enclaveKeyCreationFailed(message)
        }
        return try exportPublicKey(of: key)
    }

    /// Signs the exact canonical challenge bytes after a fresh biometric check.
    /// Returns an ASN.1 DER ECDSA signature over SHA-256 (`ecdsaSignatureMessageX962SHA256`).
    public func sign(_ challengeBytes: Data, reason: String) async throws -> Data {
        let status = MobileBiometryStatus.current()
        guard status.canSign else {
            if case .unavailable(let message) = status { throw MobileSecurityError.biometryUnavailable(message) }
            throw MobileSecurityError.biometryUnavailable(MobileBiometryStatus.readOnlyMessage)
        }
        let context = LAContext()
        context.localizedFallbackTitle = ""          // biometric only: no passcode fallback button
        context.touchIDAuthenticationAllowableReuseDuration = 0
        defer { context.invalidate() }

        try await Self.evaluate(context, reason: reason)

        let key = try existingPrivateKey(context: context)
        var cfError: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256,
                                                    challengeBytes as CFData, &cfError) as Data? else {
            let message = cfError?.takeRetainedValue().localizedDescription ?? "unknown"
            throw MobileSecurityError.signingFailed(message)
        }
        return signature
    }

    /// Removes the signing key (unpair, revoke or re-enrollment).
    public func deleteKey() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom
        ]
        SecItemDelete(query as CFDictionary)
    }

    private func existingPrivateKey(context: LAContext?) throws -> SecKey {
        var query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecReturnRef as String: true
        ]
        if let context { query[kSecUseAuthenticationContext as String] = context }
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let item, CFGetTypeID(item) == SecKeyGetTypeID() else {
            throw MobileSecurityError.enclaveKeyMissing
        }
        return item as! SecKey // swiftlint:disable:this force_cast — type ID checked above
    }

    private func exportPublicKey(of privateKey: SecKey) throws -> Data {
        guard let publicKey = SecKeyCopyPublicKey(privateKey),
              let x963 = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
              let p256Key = try? P256.Signing.PublicKey(x963Representation: x963) else {
            throw MobileSecurityError.publicKeyExportFailed
        }
        return p256Key.derRepresentation
    }

    private static func evaluate(_ context: LAContext, reason: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { @Sendable success, error in
                if success {
                    continuation.resume()
                    return
                }
                switch (error as? LAError)?.code {
                case .userCancel, .appCancel, .systemCancel:
                    continuation.resume(throwing: MobileSecurityError.biometryCancelled)
                default:
                    continuation.resume(throwing: MobileSecurityError.biometryFailed(error?.localizedDescription ?? "unknown"))
                }
            }
        }
    }
}

// MARK: - Protected offline store

/// Bounded offline state under Application Support/MiniBoxMobile, excluded from backup and
/// written with complete file protection. While the device is locked writes fail; callers keep
/// state in memory and call again after `protectedDataDidBecomeAvailable`.
public actor MobileProtectedStore {
    public static let maxEvidenceBodies = 150

    private let root: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(fileManager: FileManager = .default) throws {
        guard let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw MobileSecurityError.protectedDataUnavailable
        }
        var root = support.appendingPathComponent("MiniBoxMobile", isDirectory: true)
        for folder in ["", "drafts", "evidence"] {
            try fileManager.createDirectory(at: root.appendingPathComponent(folder, isDirectory: true),
                                            withIntermediateDirectories: true,
                                            attributes: [.protectionKey: FileProtectionType.complete])
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        self.root = root
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        let data = try encoder.encode(value)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    private func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    /// Pending private turns survive a disconnect. Unpair removes this file with the evidence cache.
    private var pendingURL: URL { root.appendingPathComponent("pending-chat.json") }

    func pendingChat() -> [UUID: [MobileConversationLine]] {
        read([UUID: [MobileConversationLine]].self, from: pendingURL) ?? [:]
    }

    func enqueue(_ line: MobileConversationLine, for id: UUID) throws {
        var pending = pendingChat()
        pending[id, default: []].append(line)
        try write(pending, to: pendingURL)
    }

    func sent(_ line: MobileConversationLine, for id: UUID) throws {
        var pending = pendingChat()
        pending[id]?.removeAll { $0.id == line.id }
        if pending[id]?.isEmpty == true { pending[id] = nil }
        try write(pending, to: pendingURL)
    }

    // Snapshot. Persisted only after it was applied successfully, together with its cursor.

    public func saveSnapshot(_ board: MobileBoard) throws {
        try write(board, to: root.appendingPathComponent("snapshot.json"))
    }

    public func loadSnapshot() -> MobileBoard? {
        read(MobileBoard.self, from: root.appendingPathComponent("snapshot.json"))
    }

    // Evidence bodies keyed by item and digest. A changed digest is a different file.

    private func evidenceURL(itemID: UUID, digest: String) -> URL {
        let safeDigest = digest.filter { $0.isHexDigit }.prefix(64)
        return root.appendingPathComponent("evidence/\(itemID.uuidString)-\(safeDigest).json")
    }

    public func saveEvidence(_ evidence: MobileEvidence) throws {
        try write(evidence, to: evidenceURL(itemID: evidence.itemID, digest: evidence.digest))
        try trimEvidence()
    }

    public func loadEvidence(itemID: UUID, digest: String) -> MobileEvidence? {
        read(MobileEvidence.self, from: evidenceURL(itemID: itemID, digest: digest))
    }

    private func trimEvidence() throws {
        let folder = root.appendingPathComponent("evidence", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        guard files.count > Self.maxEvidenceBodies else { return }
        let dated = files.map { url in
            (url, (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }.sorted { $0.1 > $1.1 }
        for (url, _) in dated.dropFirst(Self.maxEvidenceBodies) { try? FileManager.default.removeItem(at: url) }
    }

    // Drafts: 20 at most, 7 days at most. Returns evicted drafts so the UI can say what was dropped.

    public func allDrafts(now: Date = .now) -> [MobileDraft] {
        let folder = root.appendingPathComponent("drafts", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { read(MobileDraft.self, from: $0) }
    }

    @discardableResult
    public func saveDraft(_ draft: MobileDraft, now: Date = .now) throws -> [MobileDraft] {
        try write(draft, to: draftURL(draft.key))
        let pruned = MobileDraftPolicy.prune(allDrafts(), now: now)
        for evicted in pruned.evicted { try? FileManager.default.removeItem(at: draftURL(evicted.key)) }
        return pruned.evicted
    }

    public func loadDraft(_ key: MobileDraftKey) -> MobileDraft? {
        read(MobileDraft.self, from: draftURL(key))
    }

    public func deleteDraft(_ key: MobileDraftKey) {
        try? FileManager.default.removeItem(at: draftURL(key))
    }

    private func draftURL(_ key: MobileDraftKey) -> URL {
        root.appendingPathComponent("drafts/\(key.fileStem).json")
    }

    /// Unpair or observed revocation: delete cached bodies, snapshot and drafts.
    public func wipe() {
        let fileManager = FileManager.default
        for name in ["snapshot.json", "drafts", "evidence", "pending-chat.json"] {
            try? fileManager.removeItem(at: root.appendingPathComponent(name))
        }
        for folder in ["drafts", "evidence"] {
            try? fileManager.createDirectory(at: root.appendingPathComponent(folder, isDirectory: true),
                                             withIntermediateDirectories: true,
                                             attributes: [.protectionKey: FileProtectionType.complete])
        }
    }
}
