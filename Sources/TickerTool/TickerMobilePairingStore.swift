import CryptoKit
import Foundation
import MiniBoxCore
import Observation

enum MobileFailure: Int, Error {
    case invalid = 400, unauthorized = 401, forbidden = 403, missing = 404, conflict = 409
    case expired = 410, tooLarge = 413, unsupported = 422, rateLimited = 429, persistence = 503
}

/// One protected, atomically replaced JSON record. No bearer, enrollment secret,
/// signature, decision text or challenge is written to disk.
@MainActor @Observable
public final class TickerMobilePairingStore {
    static let scopes = ["radar.read", "archive.write", "decision.respond", "preview.read", "conversation.sync"]
    public struct Device: Identifiable, Codable, Sendable {
        public let id: UUID
        public let name: String
        public let expiresAt: Date
        public let scopes: [String]
        let publicKey: Data
        let tokenDigest: String
    }

    public struct Session {
        public let qr: Data
        public let code: String
        public let expiresAt: Date
        let digest: String
        let scopes: [String]
        /// What the QR shows: the iPhone camera opens the Veto app with it instead of a browser.
        public var link: String = ""
        /// The Mac address and the long code typed in "Digitar endereço" when there is no camera.
        public var origin: String = ""
        public var manualCode: String = ""

        /// minibox-mobile://pair?p=<base64url of the JSON offer>
        public static func link(for qr: Data) -> String {
            let encoded = qr.base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            return "minibox-mobile://pair?p=" + encoded
        }

        /// Groups of 4 split by spaces. Not "-": the code is base64url, where "-" is a real character.
        public static func grouped(_ secret: String) -> String {
            stride(from: 0, to: secret.count, by: 4).map { start -> String in
                let from = secret.index(secret.startIndex, offsetBy: start)
                let to = secret.index(from, offsetBy: min(4, secret.count - start))
                return String(secret[from..<to])
            }.joined(separator: " ")
        }
    }

    struct Operation: Codable {
        let deviceID: UUID
        let digest: String
        let round: String?
        var status: String = "unknown"
        var httpStatus: Int = 202
        var responseID: String?
        var revision: String?
        var archived: Bool?
        var itemID: UUID?
        var cursor: String?
        var receiptPhase: String?
    }

    private struct Record: Codable {
        var hubID = UUID()
        var devices: [Device] = []
        var operations: [String: Operation] = [:]
    }

    private let storage: MiniBoxProtectedSecretStore
    private static let service = "com.tiago.minibox.mobile"
    private static let account = "hub-v1"
    private var record: Record
    public var devices: [Device] { record.devices }
    var hubID: UUID { record.hubID }
    public let hubName = Host.current().localizedName ?? "MiniBox"
    public private(set) var session: Session?
    private var failures = 0

    init(storage: MiniBoxProtectedSecretStore = .shared) {
        self.storage = storage
        if let saved = storage.read(service: Self.service, account: Self.account),
           let loaded = try? JSONDecoder().decode(Record.self, from: Data(saved.utf8)) {
            record = loaded
        } else {
            record = Record()
        }
    }

    private func save(_ next: Record) throws {
        do {
            let json = try JSONEncoder().encode(next)
            try storage.save(token: String(decoding: json, as: UTF8.self), service: Self.service, account: Self.account)
            record = next
        } catch { throw MobileFailure.persistence }
    }

    static func random() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    // Mobile v1 length-prefixes each field using its UInt32 network byte count.
    static func framed(_ payload: Data) -> Data {
        withUnsafeBytes(of: UInt32(payload.count).bigEndian) { Data($0) } + payload
    }

    public static func validOrigin(_ origin: String) -> Bool {
        guard let url = URLComponents(string: origin), url.scheme == "https",
              let host = url.host, host.hasSuffix(".ts.net"), host.count > 7,
              host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }),
              (1...65535).contains(url.port ?? 443) else { return false }
        return origin == "https://" + host + (url.port.map { ":\($0)" } ?? "")
    }

    public func beginPairing(origin: String, readOnly: Bool = false, now: Date = Date()) throws {
        guard Self.validOrigin(origin) else { throw MobileFailure.invalid }
        let secret = Self.random().base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let expiry = now.addingTimeInterval(90)
        let scopes = readOnly ? ["radar.read", "preview.read"] : Self.scopes
        let transcript = ["minibox.mobile.pairing.code", origin, hubID.uuidString.lowercased(), secret]
            .reduce(into: Data()) { $0 += Self.framed(Data($1.utf8)) }
        let code = String(format: "%06d", SHA256.hash(data: transcript).prefix(4)
            .reduce(0) { ($0 << 8) | Int($1) } % 1_000_000)
        let qr = try JSONSerialization.data(withJSONObject: [
            "version": 1, "hub_id": hubID.uuidString, "hub_name": hubName, "origin": origin,
            "pairing_secret": secret, "short_code": code, "expires_at": expiry.ISO8601Format(),
            "granted_scopes": scopes
        ])
        failures = 0
        session = Session(qr: qr, code: code, expiresAt: expiry,
                          digest: MiniBoxContextVault.sha256Hex(secret), scopes: scopes,
                          link: Session.link(for: qr), origin: origin, manualCode: Session.grouped(secret))
    }

    public func cancelPairing() { session = nil }

    struct Enrollment: Decodable {
        let pairing_secret: String
        let device_name: String
        let public_key_der_base64: Data
        let requested_scopes: [String]?
    }

    func pair(_ request: Enrollment, now: Date = Date()) throws -> (Device, String) {
        guard let session, session.expiresAt > now else { self.session = nil; throw MobileFailure.unauthorized }
        guard failures < 5 else { throw MobileFailure.rateLimited }
        failures += 1
        guard MiniBoxContextVault.sha256Hex(request.pairing_secret) == session.digest else {
            throw MobileFailure.unauthorized
        }
        let name = request.device_name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80, name.rangeOfCharacter(from: .controlCharacters) == nil,
              let key = try? P256.Signing.PublicKey(derRepresentation: request.public_key_der_base64),
              key.derRepresentation == request.public_key_der_base64 else { throw MobileFailure.invalid }
        let requested = request.requested_scopes ?? session.scopes
        let scopes = session.scopes.filter(requested.contains)
        guard !scopes.isEmpty else { throw MobileFailure.forbidden }
        self.session = nil
        let token = Self.random().base64EncodedString()
        let device = Device(id: UUID(), name: name, expiresAt: now.addingTimeInterval(30 * 86400),
                            scopes: scopes, publicKey: key.derRepresentation,
                            tokenDigest: MiniBoxContextVault.sha256Hex(token))
        var next = record
        next.devices.removeAll { $0.expiresAt <= now }
        next.devices.append(device)
        let ids = Set(next.devices.map(\.id))
        next.operations = next.operations.filter { ids.contains($0.value.deviceID) || $0.value.status == "unknown" }
        try save(next)
        return (device, token)
    }

    func authenticate(_ header: String?, now: Date = Date()) throws -> Device {
        guard let header, header.hasPrefix("Bearer ") else { throw MobileFailure.unauthorized }
        let digest = MiniBoxContextVault.sha256Hex(String(header.dropFirst(7)))
        guard let device = devices.first(where: { $0.tokenDigest == digest && $0.expiresAt > now }) else {
            throw MobileFailure.unauthorized
        }
        return device
    }

    func revoke(_ id: UUID) throws {
        var next = record
        next.devices.removeAll { $0.id == id }
        try save(next)
    }

    func operation(_ id: UUID) -> Operation? { record.operations[id.uuidString] }

    func isReserved(_ round: String) -> Bool {
        record.operations.values.contains { $0.round == round && $0.status != "rejected" }
    }

    func saveOperation(_ id: UUID, _ operation: Operation) throws {
        var next = record
        next.operations[id.uuidString] = operation
        try save(next)
    }
}
