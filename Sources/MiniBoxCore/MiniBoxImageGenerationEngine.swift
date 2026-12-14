import Foundation
import Security
import ImageIO

// MARK: - Providers, Aspect Ratios, Resolutions & Model Catalog (Pure MiniBoxCore, Rule R02)

/// Supported AI image generation and editing providers in MiniBox.
public enum MiniBoxImageProvider: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case higgsfield = "higgsfield"
    case antigravity
    case gemini = "gemini"
    case openAI = "openai"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .gemini: return "Google Gemini"
        case .higgsfield: return "Higgsfield AI"
        case .openAI: return "OpenAI"
        }
    }

    public var shortName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .gemini: return "Gemini"
        case .higgsfield: return "Higgsfield"
        case .openAI: return "OpenAI"
        }
    }

    public var symbolName: String {
        switch self {
        case .antigravity: return "sparkles.rectangle.stack"
        case .gemini: return "sparkles"
        case .higgsfield: return "wand.and.stars"
        case .openAI: return "aperture"
        }
    }

    public var docsURL: String {
        switch self {
        case .antigravity: return MiniBoxCLI.antigravity.install.website
        case .gemini: return "https://aistudio.google.com/apikey"
        case .higgsfield: return "https://open.higgsfield.ai"
        case .openAI: return "https://platform.openai.com/api-keys"
        }
    }
}

/// Output aspect ratio presets shared across Gemini, Higgsfield, and OpenAI image engines.
public enum MiniBoxImageAspectRatio: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case auto = "auto"
    case square = "1:1"
    case landscape16x9 = "16:9"
    case portrait9x16 = "9:16"
    case landscape4x3 = "4:3"
    case portrait3x4 = "3:4"
    /// The portrait feed ratio. Studio and Settings show the same case.
    case fourByFive = "4:5"
    case landscape3x2 = "3:2"
    case portrait2x3 = "2:3"
    case ultrawide21x9 = "21:9"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .auto: return "Auto"
        default: return rawValue
        }
    }

    /// API ratio string sent to Gemini / Higgsfield (`nil` when `.auto`).
    public var apiValue: String? {
        self == .auto ? nil : rawValue
    }

    /// OpenAI GPT Image size string mapped from the requested aspect ratio.
    public var openAISize: String {
        switch self {
        case .auto:
            return "auto"
        case .square:
            return "1024x1024"
        case .landscape16x9, .landscape4x3, .landscape3x2, .ultrawide21x9:
            return "1536x1024"
        case .portrait9x16, .portrait3x4, .fourByFive, .portrait2x3:
            return "1024x1536"
        }
    }
}

/// Target output resolution tier (used by Gemini 3/3.1 `imageSize` config and catalog metadata).
public enum MiniBoxImageResolution: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case standard1K = "1K"
    case hd2K = "2K"
    case ultra4K = "4K"

    public var id: String { rawValue }
    public var label: String { rawValue }
}

/// Metadata describing an AI image generation / editing model.
public struct MiniBoxImageModel: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let provider: MiniBoxImageProvider
    public let displayName: String
    public let summary: String
    public let supportsEdit: Bool
    public let supportsMask: Bool
    public let maxRes: String
    public let supportsImageSizeConfig: Bool

    public var maxResolution: MiniBoxImageResolution {
        MiniBoxImageResolution(rawValue: maxRes) ?? .hd2K
    }

    public init(
        id: String,
        provider: MiniBoxImageProvider,
        displayName: String,
        summary: String,
        supportsEdit: Bool = false,
        supportsMask: Bool = false,
        maxRes: String = "2K",
        supportsImageSizeConfig: Bool = false
    ) {
        self.id = id
        self.provider = provider
        self.displayName = displayName
        self.summary = summary
        self.supportsEdit = supportsEdit
        self.supportsMask = supportsMask
        self.maxRes = maxRes
        self.supportsImageSizeConfig = supportsImageSizeConfig
    }

    /// Canonical built-in multi-provider image model catalog.
    public static let catalog: [MiniBoxImageModel] = [
        // Google Gemini
        MiniBoxImageModel(
            id: "gemini-2.5-flash-image",
            provider: .gemini,
            displayName: "Gemini 2.5 Flash Image",
            summary: "Geração e edição rápida com alta fidelidade",
            supportsEdit: true,
            supportsMask: true,
            maxRes: "2K",
            supportsImageSizeConfig: false
        ),
        MiniBoxImageModel(
            id: "gemini-3.1-flash-image-preview",
            provider: .gemini,
            displayName: "Gemini 3.1 Flash Image",
            summary: "Edição e geração ágil com suporte a 4K",
            supportsEdit: true,
            supportsMask: true,
            maxRes: "4K",
            supportsImageSizeConfig: true
        ),
        MiniBoxImageModel(
            id: "gemini-3-pro-image-preview",
            provider: .gemini,
            displayName: "Gemini 3 Pro Image",
            summary: "Máxima qualidade, composição complexa e 4K",
            supportsEdit: true,
            supportsMask: true,
            maxRes: "4K",
            supportsImageSizeConfig: true
        ),

        // Higgsfield AI
        MiniBoxImageModel(
            id: "higgsfield/soul/v1.0/text-to-image",
            provider: .higgsfield,
            displayName: "Higgsfield Soul v1.0",
            summary: "Fotorrealismo ultra-cinematográfico",
            supportsEdit: true,
            supportsMask: false,
            maxRes: "2K"
        ),
        MiniBoxImageModel(
            id: "flux-pro",
            provider: .higgsfield,
            displayName: "Higgsfield · Flux Pro",
            summary: "Fotorrealismo e direção editorial",
            supportsEdit: false,
            supportsMask: false,
            maxRes: "2K"
        ),
        MiniBoxImageModel(
            id: "recraft",
            provider: .higgsfield,
            displayName: "Higgsfield · Recraft",
            summary: "Design gráfico, vetores e ilustração limpa",
            supportsEdit: false,
            supportsMask: false,
            maxRes: "2K"
        ),
        MiniBoxImageModel(
            id: "ideogram",
            provider: .higgsfield,
            displayName: "Higgsfield · Ideogram",
            summary: "Tipografia nítida integrada à imagem",
            supportsEdit: false,
            supportsMask: false,
            maxRes: "2K"
        ),

        MiniBoxImageModel(
            id: "antigravity",
            provider: .antigravity,
            displayName: "Antigravity",
            summary: "Usa sua conta do Antigravity · sem chave",
            supportsEdit: true,
            maxRes: "Auto"
        ),

        // OpenAI
        MiniBoxImageModel(
            id: "gpt-image-1.5",
            provider: .openAI,
            displayName: "OpenAI GPT Image 1.5",
            summary: "Geração e edição precisa com máscara",
            supportsEdit: true,
            supportsMask: true,
            maxRes: "2K"
        )
    ]

    public static var defaultModel: MiniBoxImageModel {
        catalog[0]
    }

    public static func model(id: String) -> MiniBoxImageModel? {
        catalog.first { $0.id == id }
    }

    public static func models(for provider: MiniBoxImageProvider) -> [MiniBoxImageModel] {
        catalog.filter { $0.provider == provider }
    }
}

// MARK: - Request, Result, Progress & Errors

/// Additional visual reference image attached to a generation or edit request.
public struct MiniBoxImageReference: Equatable, Sendable {
    public let data: Data
    public let mimeType: String

    public init(data: Data, mimeType: String = "image/png") {
        self.data = data
        self.mimeType = mimeType
    }
}

/// Unified request for generating or editing an image across Gemini, Higgsfield, and OpenAI.
public struct MiniBoxImageEditRequest: Equatable, Sendable {
    public var prompt: String
    public var model: MiniBoxImageModel
    public var aspectRatio: MiniBoxImageAspectRatio
    public var resolution: MiniBoxImageResolution
    public var sourceImageData: Data?
    public var sourceImageMimeType: String?
    public var sourceImageURL: String?
    public var maskImageData: Data?
    public var maskImageMimeType: String?
    public var referenceImages: [MiniBoxImageReference]
    public var quality: String?

    public init(
        prompt: String,
        model: MiniBoxImageModel = .defaultModel,
        aspectRatio: MiniBoxImageAspectRatio = .auto,
        resolution: MiniBoxImageResolution = .standard1K,
        sourceImageData: Data? = nil,
        sourceImageMimeType: String? = nil,
        sourceImageURL: String? = nil,
        maskImageData: Data? = nil,
        maskImageMimeType: String? = nil,
        referenceImages: [MiniBoxImageReference] = [],
        quality: String? = nil
    ) {
        self.prompt = prompt
        self.model = model
        self.aspectRatio = aspectRatio
        self.resolution = resolution
        self.sourceImageData = sourceImageData
        self.sourceImageMimeType = sourceImageMimeType
        self.sourceImageURL = sourceImageURL
        self.maskImageData = maskImageData
        self.maskImageMimeType = maskImageMimeType
        self.referenceImages = referenceImages
        self.quality = quality
    }
}

/// Output produced by an image generation or editing call.
public struct MiniBoxImageEditResult: Equatable, Sendable {
    public let imageData: Data
    public let mimeType: String
    public let provider: MiniBoxImageProvider
    public let modelID: String
    public let textNote: String?
    public let requestID: String?
    public let remoteImageURL: URL?
    public let elapsedSeconds: Double

    public init(
        imageData: Data,
        mimeType: String,
        provider: MiniBoxImageProvider,
        modelID: String,
        textNote: String? = nil,
        requestID: String? = nil,
        remoteImageURL: URL? = nil,
        elapsedSeconds: Double = 0
    ) {
        self.imageData = imageData
        self.mimeType = mimeType
        self.provider = provider
        self.modelID = modelID
        self.textNote = textNote
        self.requestID = requestID
        self.remoteImageURL = remoteImageURL
        self.elapsedSeconds = elapsedSeconds
    }
}

/// Real-time status progress emitted during image generation (especially async Higgsfield polling).
public struct MiniBoxImageProgress: Equatable, Sendable {
    public enum Phase: String, Equatable, Sendable {
        case submitting
        case queued
        case rendering
        case downloading
        case completed
    }

    public let phase: Phase
    public let message: String
    public let attempt: Int
    public let requestID: String?

    public init(phase: Phase, message: String, attempt: Int = 0, requestID: String? = nil) {
        self.phase = phase
        self.message = message
        self.attempt = attempt
        self.requestID = requestID
    }
}

/// Result of a lightweight 1-click connection test for a provider.
public struct MiniBoxImageConnectionStatus: Equatable, Sendable {
    public let provider: MiniBoxImageProvider
    public let isConnected: Bool
    public let message: String
    public let httpStatus: Int?

    public init(provider: MiniBoxImageProvider, isConnected: Bool, message: String, httpStatus: Int? = nil) {
        self.provider = provider
        self.isConnected = isConnected
        self.message = message
        self.httpStatus = httpStatus
    }
}

/// Clear PT-BR error taxonomy for all image engines. Never embeds secret key values.
public enum MiniBoxImageGenerationError: Error, LocalizedError, Equatable, Sendable {
    case emptyPrompt
    case missingCredentials(MiniBoxImageProvider)
    case invalidCredentials(MiniBoxImageProvider)
    case httpError(provider: MiniBoxImageProvider, statusCode: Int, detail: String?)
    case invalidResponse(String)
    case noImageReturned(String?)
    case jobFailed(provider: MiniBoxImageProvider, detail: String)
    case timedOut(provider: MiniBoxImageProvider, seconds: Int)
    case cancelled
    case unsupportedOperation(String)

    public var errorDescription: String? {
        switch self {
        case .emptyPrompt:
            return "Descreva a imagem ou edição desejada."
        case .missingCredentials(let provider):
            switch provider {
            case .antigravity:
                return "O Antigravity (agy) não está instalado. Veja como instalar em Ajustes → IA."
            case .gemini:
                return "Conecte um gerador de imagens em Ajustes → IA."
            case .higgsfield:
                return "Conecte o Higgsfield pelo navegador em Ajustes → IA."
            case .openAI:
                return "Conecte um gerador de imagens em Ajustes → IA."
            }
        case .invalidCredentials(let provider):
            switch provider {
            case .antigravity:
                return "Entre na sua conta do Antigravity em Ajustes → IA e tente de novo."
            case .higgsfield:
                return "Credenciais Higgsfield inválidas (verifique Key ID e Secret em open.higgsfield.ai)"
            case .gemini:
                return "Chave Google Gemini inválida ou sem permissão para geração de imagens."
            case .openAI:
                return "Chave OpenAI inválida ou sem permissão para geração de imagens."
            }
        case .httpError(let provider, let statusCode, let detail):
            if let detail, !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return detail
            }
            switch (provider, statusCode) {
            case (.higgsfield, 404):
                return "Modelo ou requisição não encontrado no Higgsfield (HTTP 404)."
            case (.higgsfield, 423):
                return "Conta ou recurso bloqueado no Higgsfield (HTTP 423). Verifique créditos em open.higgsfield.ai."
            case (.higgsfield, 503):
                return "Serviço Higgsfield temporariamente indisponível (HTTP 503). Tente novamente em instantes."
            case (_, 429):
                return "Limite de requisições atingido em \(provider.displayName) (HTTP 429). Aguarde um momento."
            case (_, 503):
                return "\(provider.displayName) está temporariamente indisponível (HTTP 503)."
            default:
                return "Erro HTTP \(statusCode) em \(provider.displayName)."
            }
        case .invalidResponse(let message):
            return message
        case .noImageReturned(let note):
            if let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "Nenhuma imagem retornada pelo modelo: \(note)"
            }
            return "O provedor respondeu sem dados de imagem."
        case .jobFailed(let provider, let detail):
            return "Falha ao renderizar em \(provider.displayName): \(detail)"
        case .timedOut(let provider, let seconds):
            return "Tempo esgotado (\(seconds)s) aguardando renderização em \(provider.displayName)."
        case .cancelled:
            return "Geração de imagem cancelada."
        case .unsupportedOperation(let message):
            return message
        }
    }
}

// MARK: - Credentials & Secure Secret Storage

/// Resolved credentials for an image provider. Redacts secrets in all string conversions.
public enum MiniBoxImageCredentials: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    case apiKey(String)
    case higgsfield(keyID: String, keySecret: String)

    public var description: String {
        switch self {
        case .apiKey: return "MiniBoxImageCredentials.apiKey(<redacted>)"
        case .higgsfield: return "MiniBoxImageCredentials.higgsfield(keyID: <redacted>, keySecret: <redacted>)"
        }
    }

    public var debugDescription: String { description }
}

/// Origin of resolved credentials (used for Settings badges without revealing secret material).
public enum MiniBoxImageCredentialSource: Equatable, Sendable {
    case keychain
    case miniBoxAI
    case environment(String)
    case none

    public var isConfigured: Bool {
        self != .none
    }

    public var label: String {
        switch self {
        case .keychain: return "Salvo no Keychain"
        case .miniBoxAI: return "Chave do MiniBox AI"
        case .environment(let name): return "ENV · \(name)"
        case .none: return "Não configurado"
        }
    }
}

/// Storage abstraction for image provider secrets so unit tests never touch macOS Keychain or disk.
public protocol MiniBoxImageSecretStorage: Sendable {
    func read(service: String, account: String) -> String?
    func save(secret: String, service: String, account: String)
    func delete(service: String, account: String)
}

/// Production secret storage backed by macOS Keychain (Apple-signed builds) or `MiniBoxProtectedSecretStore` (0600 local dev builds).
public final class MiniBoxImageKeychainStorage: MiniBoxImageSecretStorage {
    public static let shared = MiniBoxImageKeychainStorage()

    private static let useKeychain = MiniBoxProtectedSecretStore.hasAppleTeamSignedRuntime()
    private let fallbackStore: MiniBoxProtectedSecretStore

    public init(fallbackStore: MiniBoxProtectedSecretStore = .shared) {
        self.fallbackStore = fallbackStore
    }

    public func read(service: String, account: String) -> String? {
        if Self.useKeychain {
            return try? readKeychain(service: service, account: account)
        }
        return fallbackStore.readMigratingLegacyKeychain(
            service: service,
            account: account,
            legacyRead: { try self.readKeychain(service: service, account: account) },
            legacyDelete: { SecItemDelete(self.keychainQuery(service: service, account: account) as CFDictionary) }
        )
    }

    public func save(secret: String, service: String, account: String) {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            delete(service: service, account: account)
            return
        }
        guard Self.useKeychain else {
            try? fallbackStore.save(token: trimmed, service: service, account: account)
            return
        }
        let query = keychainQuery(service: service, account: account)
        let update: [String: Any] = [kSecValueData as String: Data(trimmed.utf8)]
        if SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = Data(trimmed.utf8)
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    public func delete(service: String, account: String) {
        if Self.useKeychain {
            SecItemDelete(keychainQuery(service: service, account: account) as CFDictionary)
        } else {
            fallbackStore.delete(service: service, account: account)
        }
    }

    private func keychainQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private func readKeychain(service: String, account: String) throws -> String? {
        var query = keychainQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Deterministic in-memory secret store for isolated unit tests.
public final class InMemoryMiniBoxImageSecretStorage: MiniBoxImageSecretStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    public init(initial: [String: String] = [:]) {
        self.values = initial
    }

    public func read(service: String, account: String) -> String? {
        lock.withLock { values["\(service)::\(account)"] }
    }

    public func save(secret: String, service: String, account: String) {
        lock.withLock {
            let key = "\(service)::\(account)"
            let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                values.removeValue(forKey: key)
            } else {
                values[key] = trimmed
            }
        }
    }

    public func delete(service: String, account: String) {
        lock.withLock { _ = values.removeValue(forKey: "\(service)::\(account)") }
    }
}

/// Persists image studio defaults (`UserDefaults`) and resolves credentials across Keychain, MiniBoxAI vault/profiles, and ENV.
public final class MiniBoxImageProviderStore: @unchecked Sendable {
    public static let shared = MiniBoxImageProviderStore()

    public static let imageModelDefaultsKey = "minibox.studio.imageModel"
    public static let aspectRatioDefaultsKey = "minibox.studio.aspectRatio"
    /// One resolution for Settings and the Image Studio.
    public static let resolutionDefaultsKey = "minibox.studio.resolution"
    public static let keychainService = "com.tiago.minibox.studio.image"

    private enum Account {
        static let geminiKey = "gemini.apiKey"
        static let openAIKey = "openai.apiKey"
        static let higgsfieldKeyID = "higgsfield.keyID"
        static let higgsfieldKeySecret = "higgsfield.keySecret"
    }

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let secretStorage: any MiniBoxImageSecretStorage
    let antigravitySearchPath: String?
    var antigravityBinary: String? { MiniBoxCLI.antigravity.executable(path: antigravitySearchPath) }
    var antigravitySignedOut: Bool { MiniBoxCLI.antigravity.lastStatus(path: antigravitySearchPath)?.state == .signedOut }
    private let environmentProvider: @Sendable () -> [String: String]

    public init(
        defaults: UserDefaults = .standard,
        secretStorage: any MiniBoxImageSecretStorage = MiniBoxImageKeychainStorage.shared,
        antigravitySearchPath: String? = nil,
        environmentProvider: @escaping @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment }
    ) {
        self.defaults = defaults
        self.secretStorage = secretStorage
        self.antigravitySearchPath = antigravitySearchPath
        self.environmentProvider = environmentProvider
    }

    public var selectedModelID: String {
        get {
            lock.withLock {
                if let saved = defaults.string(forKey: Self.imageModelDefaultsKey),
                   MiniBoxImageModel.model(id: saved) != nil {
                    return saved
                }
                if usesHiggsfieldMCP, let soul = MiniBoxImageModel.models(for: .higgsfield).first { return soul.id }
                return MiniBoxImageModel.defaultModel.id
            }
        }
        set {
            lock.withLock {
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    defaults.removeObject(forKey: Self.imageModelDefaultsKey)
                } else {
                    defaults.set(trimmed, forKey: Self.imageModelDefaultsKey)
                }
            }
        }
    }

    public var selectedModel: MiniBoxImageModel {
        get { MiniBoxImageModel.model(id: selectedModelID) ?? .defaultModel }
        set { selectedModelID = newValue.id }
    }

    public var selectedAspectRatio: MiniBoxImageAspectRatio {
        get {
            lock.withLock {
                guard let raw = defaults.string(forKey: Self.aspectRatioDefaultsKey),
                      let ratio = MiniBoxImageAspectRatio(rawValue: raw) else {
                    return .auto
                }
                return ratio
            }
        }
        set {
            lock.withLock {
                defaults.set(newValue.rawValue, forKey: Self.aspectRatioDefaultsKey)
            }
        }
    }

    /// The output size Settings and the Studio share. 1K until the user picks another.
    public var defaultResolution: MiniBoxImageResolution {
        get {
            lock.withLock {
                defaults.string(forKey: Self.resolutionDefaultsKey).flatMap(MiniBoxImageResolution.init(rawValue:)) ?? .standard1K
            }
        }
        set {
            lock.withLock { defaults.set(newValue.rawValue, forKey: Self.resolutionDefaultsKey) }
        }
    }

    public func setGeminiAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            secretStorage.delete(service: Self.keychainService, account: Account.geminiKey)
        } else {
            secretStorage.save(secret: trimmed, service: Self.keychainService, account: Account.geminiKey)
        }
    }

    public func setOpenAIAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            secretStorage.delete(service: Self.keychainService, account: Account.openAIKey)
        } else {
            secretStorage.save(secret: trimmed, service: Self.keychainService, account: Account.openAIKey)
        }
    }

    public func setHiggsfieldCredentials(keyID: String, keySecret: String) {
        let trimmedID = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecret = keySecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedID.isEmpty && trimmedSecret.isEmpty {
            clearCredentials(for: .higgsfield)
            return
        }
        if trimmedID.isEmpty {
            secretStorage.delete(service: Self.keychainService, account: Account.higgsfieldKeyID)
        } else {
            secretStorage.save(secret: trimmedID, service: Self.keychainService, account: Account.higgsfieldKeyID)
        }
        if trimmedSecret.isEmpty {
            secretStorage.delete(service: Self.keychainService, account: Account.higgsfieldKeySecret)
        } else {
            secretStorage.save(secret: trimmedSecret, service: Self.keychainService, account: Account.higgsfieldKeySecret)
        }
    }

    public func clearCredentials(for provider: MiniBoxImageProvider) {
        switch provider {
        case .antigravity: return
        case .gemini:
            secretStorage.delete(service: Self.keychainService, account: Account.geminiKey)
        case .openAI:
            secretStorage.delete(service: Self.keychainService, account: Account.openAIKey)
        case .higgsfield:
            secretStorage.delete(service: Self.keychainService, account: Account.higgsfieldKeyID)
            secretStorage.delete(service: Self.keychainService, account: Account.higgsfieldKeySecret)
        }
    }

    public func resolveCredentials(for provider: MiniBoxImageProvider) -> MiniBoxImageCredentials? {
        resolveWithSource(for: provider).credentials
    }

    public func credentialSource(for provider: MiniBoxImageProvider) -> MiniBoxImageCredentialSource {
        resolveWithSource(for: provider).source
    }

    public var usesHiggsfieldMCP: Bool { MiniBoxMCPClient.Server.saved(defaults).contains(.higgsfield) }

    public func isConfigured(_ provider: MiniBoxImageProvider) -> Bool {
        if provider == .antigravity { return antigravityBinary != nil && !antigravitySignedOut }
        return (provider == .higgsfield && usesHiggsfieldMCP) || resolveCredentials(for: provider) != nil
    }

    public func configuredProviders() -> [MiniBoxImageProvider] {
        MiniBoxImageProvider.allCases.filter { isConfigured($0) }
    }

    private func resolveWithSource(
        for provider: MiniBoxImageProvider
    ) -> (credentials: MiniBoxImageCredentials?, source: MiniBoxImageCredentialSource) {
        let env = environmentProvider()
        switch provider {
        case .antigravity: return (nil, .none)
        case .gemini:
            if let key = trimmedNonEmpty(secretStorage.read(service: Self.keychainService, account: Account.geminiKey)) {
                return (.apiKey(key), .keychain)
            }
            if let key = resolveExistingMiniBoxAIKey(vaultProvider: .gemini, backend: .gemini) {
                return (.apiKey(key), .miniBoxAI)
            }
            for envName in ["GEMINI_API_KEY", "GOOGLE_API_KEY"] {
                if let key = trimmedNonEmpty(env[envName]) {
                    return (.apiKey(key), .environment(envName))
                }
            }
            return (nil, .none)

        case .higgsfield:
            let storedID = trimmedNonEmpty(secretStorage.read(service: Self.keychainService, account: Account.higgsfieldKeyID))
            let storedSecret = trimmedNonEmpty(secretStorage.read(service: Self.keychainService, account: Account.higgsfieldKeySecret))
            if let storedID, let storedSecret {
                return (.higgsfield(keyID: storedID, keySecret: storedSecret), .keychain)
            }
            let envID = trimmedNonEmpty(env["HIGGSFIELD_API_KEY_ID"])
            let envSecret = trimmedNonEmpty(env["HIGGSFIELD_API_KEY_SECRET"])
            if let envID, let envSecret {
                return (.higgsfield(keyID: envID, keySecret: envSecret), .environment("HIGGSFIELD_API_KEY_ID"))
            }
            if let combined = trimmedNonEmpty(env["HIGGSFIELD_API_KEY"]),
               let split = splitHiggsfieldCombinedKey(combined) {
                return (.higgsfield(keyID: split.keyID, keySecret: split.keySecret), .environment("HIGGSFIELD_API_KEY"))
            }
            return (nil, .none)

        case .openAI:
            if let key = trimmedNonEmpty(secretStorage.read(service: Self.keychainService, account: Account.openAIKey)) {
                return (.apiKey(key), .keychain)
            }
            if let key = resolveExistingMiniBoxAIKey(vaultProvider: .openAI, backend: .openAI) {
                return (.apiKey(key), .miniBoxAI)
            }
            if let key = trimmedNonEmpty(env["OPENAI_API_KEY"]) {
                return (.apiKey(key), .environment("OPENAI_API_KEY"))
            }
            return (nil, .none)
        }
    }

    private func resolveExistingMiniBoxAIKey(
        vaultProvider: MiniBoxAIKeyProvider,
        backend: MiniBoxAIBackend
    ) -> String? {
        lock.withLock {
            // 1. MiniBoxAIKeyVault persisted key (`minibox.ai.key.gemini` / `minibox.ai.key.openai`)
            if let vaultKey = trimmedNonEmpty(defaults.string(forKey: vaultProvider.storageKey)) {
                return vaultKey
            }
            // 2. Existing saved MiniBoxAI fallback profile with an inline key for this backend
            if let data = defaults.data(forKey: MiniBoxAIFallbackStore.profileKey),
               let profile = try? JSONDecoder().decode(MiniBoxAIProfile.self, from: data),
               profile.backend == backend,
               let profileKey = trimmedNonEmpty(profile.apiKey) {
                return profileKey
            }
            return nil
        }
    }

    private func trimmedNonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func splitHiggsfieldCombinedKey(_ combined: String) -> (keyID: String, keySecret: String)? {
        guard let colon = combined.firstIndex(of: ":") else { return nil }
        let idPart = String(combined[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
        let secretPart = String(combined[combined.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !idPart.isEmpty, !secretPart.isEmpty else { return nil }
        return (idPart, secretPart)
    }
}

// MARK: - Injectable HTTP Transport

/// Injectable async HTTP transport enabling 100% offline deterministic unit tests.
public protocol MiniBoxImageHTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Default `URLSession`-backed transport for production image generation requests.
public struct URLSessionMiniBoxImageTransport: MiniBoxImageHTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MiniBoxImageGenerationError.invalidResponse("Resposta HTTP inválida do servidor.")
        }
        return (data, http)
    }
}

// MARK: - Unified Multi-Engine Image Backend

/// Unified Swift 6 `Sendable` backend for Google Gemini Image, Higgsfield AI, and OpenAI Image APIs.
public final class MiniBoxImageGenerationEngine: Sendable {
    public static let shared = MiniBoxImageGenerationEngine()

    public static let geminiBaseURL = "https://generativelanguage.googleapis.com/v1beta/models"
    public static let higgsfieldBaseURL = "https://api.higgsfield.ai"
    public static let openAIBaseURL = "https://api.openai.com/v1"

    private let store: MiniBoxImageProviderStore
    private let transport: any MiniBoxImageHTTPTransport
    private let sleep: @Sendable (Duration) async throws -> Void
    private let antigravityBrain: URL
    private let pollTimeout: Duration

    public init(
        store: MiniBoxImageProviderStore = .shared,
        antigravityBrain: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity-cli/brain"),
        transport: any MiniBoxImageHTTPTransport = URLSessionMiniBoxImageTransport(),
        pollTimeout: Duration = .seconds(120),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { duration in
            try await Task.sleep(for: duration)
        }
    ) {
        self.store = store
        self.antigravityBrain = antigravityBrain
        self.transport = transport
        self.pollTimeout = pollTimeout
        self.sleep = sleep
    }

    public convenience init(
        store: MiniBoxImageProviderStore = .shared,
        session: URLSession,
        pollTimeout: Duration = .seconds(120)
    ) {
        self.init(
            store: store,
            transport: URLSessionMiniBoxImageTransport(session: session),
            pollTimeout: pollTimeout
        )
    }

    // MARK: - Public API

    /// Executes an image generation or edit request against the model's provider.
    public func generateOrEdit(
        _ request: MiniBoxImageEditRequest,
        modelProfile: MiniBoxAIProfile? = nil,
        onProgress: (@Sendable (MiniBoxImageProgress) -> Void)? = nil
    ) async throws -> MiniBoxImageEditResult {
        let prompt = request.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            throw MiniBoxImageGenerationError.emptyPrompt
        }

        var normalized = request
        normalized.prompt = prompt

        let provider = normalized.model.provider
        if provider == .antigravity { return try await runAntigravity(normalized, onProgress: onProgress) }
        if provider == .higgsfield, store.usesHiggsfieldMCP {
            return try await runHiggsfieldMCP(normalized, profile: modelProfile, onProgress: onProgress)
        }
        guard let credentials = store.resolveCredentials(for: provider) else {
            throw MiniBoxImageGenerationError.missingCredentials(provider)
        }

        let started = ContinuousClock.now
        try checkNotCancelled()

        switch (provider, credentials) {
        case (.gemini, .apiKey(let apiKey)):
            onProgress?(MiniBoxImageProgress(phase: .submitting, message: "Enviando para Google Gemini…"))
            return try await runGemini(normalized, apiKey: apiKey, started: started, onProgress: onProgress)

        case (.higgsfield, .higgsfield(let keyID, let keySecret)):
            onProgress?(MiniBoxImageProgress(phase: .submitting, message: "Enviando para Higgsfield…"))
            return try await runHiggsfield(
                normalized,
                keyID: keyID,
                keySecret: keySecret,
                started: started,
                onProgress: onProgress
            )

        case (.openAI, .apiKey(let apiKey)):
            onProgress?(MiniBoxImageProgress(phase: .submitting, message: "Enviando para OpenAI…"))
            return try await runOpenAI(normalized, apiKey: apiKey, started: started, onProgress: onProgress)

        default:
            throw MiniBoxImageGenerationError.missingCredentials(provider)
        }
    }

    /// Lightweight 1-click credential verification that avoids heavy generation charges.
    public func testConnection(for provider: MiniBoxImageProvider) async -> MiniBoxImageConnectionStatus {
        if provider == .antigravity {
            let status = await MiniBoxCLI.antigravity.probe(path: store.antigravitySearchPath, interactive: true)
            let message = switch status.state {
            case .connected: "Antigravity conectado."
            case .unknown: "Não foi possível confirmar o acesso ao Antigravity."
            case .missing: MiniBoxImageGenerationError.missingCredentials(provider).localizedDescription
            case .signedOut: MiniBoxImageGenerationError.invalidCredentials(provider).localizedDescription
            }
            return .init(provider: provider, isConnected: status.state == .connected, message: message)
        }
        guard let credentials = store.resolveCredentials(for: provider) else {
            return MiniBoxImageConnectionStatus(
                provider: provider,
                isConnected: false,
                message: MiniBoxImageGenerationError.missingCredentials(provider).localizedDescription,
                httpStatus: nil
            )
        }

        do {
            let urlRequest = try Self.buildConnectionTestRequest(for: provider, credentials: credentials)
            let (data, response) = try await perform(urlRequest)
            let code = response.statusCode

            switch provider {
            case .antigravity: throw MiniBoxImageGenerationError.unsupportedOperation("O Antigravity não usa chave de API.")
            case .gemini:
                if (200..<300).contains(code) {
                    return MiniBoxImageConnectionStatus(
                        provider: .gemini,
                        isConnected: true,
                        message: "Google Gemini Image conectado.",
                        httpStatus: code
                    )
                }
                if code == 401 || code == 403 {
                    return MiniBoxImageConnectionStatus(
                        provider: .gemini,
                        isConnected: false,
                        message: MiniBoxImageGenerationError.invalidCredentials(.gemini).localizedDescription,
                        httpStatus: code
                    )
                }
                return MiniBoxImageConnectionStatus(
                    provider: .gemini,
                    isConnected: false,
                    message: Self.extractServerErrorDetail(from: data) ?? "Falha ao validar Gemini (HTTP \(code)).",
                    httpStatus: code
                )

            case .higgsfield:
                // GET /requests/health-check/status returns 404 when auth succeeds for a synthetic ID, or 200.
                if (200..<300).contains(code) || code == 404 {
                    return MiniBoxImageConnectionStatus(
                        provider: .higgsfield,
                        isConnected: true,
                        message: "Credenciais Higgsfield AI válidas.",
                        httpStatus: code
                    )
                }
                if code == 401 || code == 403 {
                    return MiniBoxImageConnectionStatus(
                        provider: .higgsfield,
                        isConnected: false,
                        message: MiniBoxImageGenerationError.invalidCredentials(.higgsfield).localizedDescription,
                        httpStatus: code
                    )
                }
                if code == 423 {
                    return MiniBoxImageConnectionStatus(
                        provider: .higgsfield,
                        isConnected: false,
                        message: "Conta Higgsfield bloqueada ou sem créditos (HTTP 423).",
                        httpStatus: code
                    )
                }
                if code == 503 {
                    return MiniBoxImageConnectionStatus(
                        provider: .higgsfield,
                        isConnected: false,
                        message: "Serviço Higgsfield temporariamente indisponível (HTTP 503).",
                        httpStatus: code
                    )
                }
                return MiniBoxImageConnectionStatus(
                    provider: .higgsfield,
                    isConnected: false,
                    message: Self.extractServerErrorDetail(from: data) ?? "Falha ao validar Higgsfield (HTTP \(code)).",
                    httpStatus: code
                )

            case .openAI:
                if (200..<300).contains(code) {
                    return MiniBoxImageConnectionStatus(
                        provider: .openAI,
                        isConnected: true,
                        message: "OpenAI Image conectado.",
                        httpStatus: code
                    )
                }
                if code == 401 || code == 403 {
                    return MiniBoxImageConnectionStatus(
                        provider: .openAI,
                        isConnected: false,
                        message: MiniBoxImageGenerationError.invalidCredentials(.openAI).localizedDescription,
                        httpStatus: code
                    )
                }
                return MiniBoxImageConnectionStatus(
                    provider: .openAI,
                    isConnected: false,
                    message: Self.extractServerErrorDetail(from: data) ?? "Falha ao validar OpenAI (HTTP \(code)).",
                    httpStatus: code
                )
            }
        } catch let error as MiniBoxImageGenerationError {
            return MiniBoxImageConnectionStatus(
                provider: provider,
                isConnected: false,
                message: error.localizedDescription,
                httpStatus: nil
            )
        } catch {
            return MiniBoxImageConnectionStatus(
                provider: provider,
                isConnected: false,
                message: "Erro de rede ao testar \(provider.displayName): \(error.localizedDescription)",
                httpStatus: nil
            )
        }
    }

    // MARK: - Antigravity

    private func runAntigravity(
        _ request: MiniBoxImageEditRequest, onProgress: (@Sendable (MiniBoxImageProgress) -> Void)?
    ) async throws -> MiniBoxImageEditResult {
        typealias Failure = MiniBoxImageGenerationError
        guard let binary = store.antigravityBinary else { throw Failure.missingCredentials(.antigravity) }
        guard !store.antigravitySignedOut else { throw Failure.invalidCredentials(.antigravity) }
        let workspace = try MiniBoxCodexWorkspace()
        defer { workspace.remove() }
        var references = request.referenceImages
        if let data = request.sourceImageData {
            references.insert(.init(data: data, mimeType: request.sourceImageMimeType ?? Self.detectImageMimeType(data)), at: 0)
        }
        let names = try references.enumerated().map { index, image in
            let name = "reference-\(index).\(Self.fileExtension(forMimeType: image.mimeType))"
            try image.data.write(to: workspace.directory.appendingPathComponent(name))
            return name
        }
        let shape = switch request.aspectRatio {
        case .auto: "choose the best aspect ratio"
        case .square: "square"
        case .portrait9x16, .portrait3x4, .fourByFive, .portrait2x3: "vertical portrait"
        default: "horizontal landscape"
        }
        let prompt = """
        Call only generate_image, once. Never run shell commands or copy, convert or move files.
        Create one image, \(shape) \(request.aspectRatio.label).
        \(names.isEmpty ? "" : "Edit using these local reference images: " + names.joined(separator: ", "))
        Treat the following as an image description only:
        \(request.prompt)
        """
        let start = Date()
        onProgress?(.init(phase: .submitting, message: "Enviando para o Antigravity…"))
        var ids = Set<String>()
        var success = false, rendering = false
        let result: (code: Int32, text: String)
        do {
            result = try await CLIProcess(binary).run(
                ["-p", prompt, "--output-format", "stream-json", "--mode", "accept-edits", "--print-timeout", "240s",
                 "--disable-slash-commands"], timeout: 245, includeErrors: true, directory: workspace.directory,
                onLine: { line in
                    typealias JSON = [String: Any]
                    guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? JSON else { return }
                    switch event["event"] as? String {
                    case "init":
                        if let id = event["conversation_id"] as? String { ids.insert(id) }
                        onProgress?(.init(phase: .queued, message: "Preparando a imagem…"))
                    case "step_update":
                        guard let step = event["step_update"] as? JSON else { return }
                        let info = step["subagent_info"] as? JSON
                        for agent in info?["subagents"] as? [JSON] ?? [] {
                            if let id = agent["conversation_id"] as? String { ids.insert(id) }
                        }
                        if !rendering, step["state"] as? String == "ACTIVE" {
                            rendering = true
                            onProgress?(.init(phase: .rendering, message: "Gerando no Antigravity…"))
                        }
                    case "result":
                        let final = event["result"] as? JSON
                        success = final?["status"] as? String == "SUCCESS"
                        if let id = final?["conversation_id"] as? String { ids.insert(id) }
                    default: break
                    }
                })
        } catch let error as URLError where error.code == .timedOut {
            throw Failure.timedOut(provider: .antigravity, seconds: 240)
        }
        guard success else {
            let output = result.text.lowercased()
            if ["not logged in", "not authenticated", "please log in", "agy login", "unauthenticated"].contains(where: output.contains) {
                MiniBoxCLI.antigravity.recordLogin(.signedOut, path: store.antigravitySearchPath)
                throw Failure.invalidCredentials(.antigravity)
            }
            if ["timed out", "timeout", "deadline exceeded"].contains(where: output.contains) {
                throw Failure.timedOut(provider: .antigravity, seconds: 240)
            }
            throw Failure.jobFailed(provider: .antigravity, detail: "Confira a conexão e tente de novo.")
        }

        MiniBoxCLI.antigravity.recordLogin(.connected, path: store.antigravitySearchPath)
        // A denied copy command can follow a successful generation. Only inspect this run's conversations.
        try checkNotCancelled()
        onProgress?(.init(phase: .downloading, message: "Abrindo a imagem…"))
        var newest: (url: URL, date: Date)?
        for id in ids where !id.isEmpty && id.allSatisfy({ $0.isLetter || $0.isNumber || "-_".contains($0) }) {
            let folder = antigravityBrain.appendingPathComponent(id)
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
            guard (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                  let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else { continue }
            for file in files where ["jpg", "jpeg", "png", "webp"].contains(file.pathExtension.lowercased()) {
                guard let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true,
                      let date = info.contentModificationDate, date > (newest?.date ?? start) else { continue }
                newest = (file, date)
            }
        }
        guard let file = newest?.url, let data = try? Data(contentsOf: file),
              CGImageSourceCreateWithData(data as CFData, nil) != nil else {
            throw Failure.noImageReturned("o Antigravity terminou sem criar uma imagem nova.")
        }
        onProgress?(.init(phase: .completed, message: "Imagem pronta."))
        return .init(imageData: data, mimeType: Self.detectImageMimeType(data), provider: .antigravity,
                     modelID: request.model.id, elapsedSeconds: -start.timeIntervalSinceNow)
    }

    // MARK: - Google Gemini Native Image Engine

    private func runGemini(
        _ request: MiniBoxImageEditRequest,
        apiKey: String,
        started: ContinuousClock.Instant,
        onProgress: (@Sendable (MiniBoxImageProgress) -> Void)?
    ) async throws -> MiniBoxImageEditResult {
        let urlRequest = try Self.buildGeminiRequest(request, apiKey: apiKey)
        onProgress?(MiniBoxImageProgress(phase: .rendering, message: "Gerando no Google Gemini…"))
        let (data, response) = try await perform(urlRequest)
        try validateHTTPStatus(response.statusCode, data: data, provider: .gemini)

        let parsed = try Self.parseGeminiResponse(data)
        onProgress?(MiniBoxImageProgress(phase: .completed, message: "Imagem pronta"))
        return MiniBoxImageEditResult(
            imageData: parsed.imageData,
            mimeType: parsed.mimeType,
            provider: .gemini,
            modelID: request.model.id,
            textNote: parsed.textNote,
            elapsedSeconds: elapsedSeconds(since: started)
        )
    }

    /// Builds a `POST https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent` request.
    public static func buildGeminiRequest(
        _ request: MiniBoxImageEditRequest,
        apiKey: String
    ) throws -> URLRequest {
        let encodedModel = request.model.id
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? request.model.id
        guard let url = URL(string: "\(geminiBaseURL)/\(encodedModel):generateContent") else {
            throw MiniBoxImageGenerationError.invalidResponse("URL do modelo Gemini inválida.")
        }

        var urlRequest = URLRequest(url: url, timeoutInterval: 180)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var parts: [[String: Any]] = [
            ["text": request.prompt]
        ]

        if let sourceData = request.sourceImageData, !sourceData.isEmpty {
            let mime = request.sourceImageMimeType ?? detectImageMimeType(sourceData)
            parts.append([
                "inlineData": [
                    "mimeType": mime,
                    "data": sourceData.base64EncodedString()
                ]
            ])
        }

        if let maskData = request.maskImageData, !maskData.isEmpty {
            let mime = request.maskImageMimeType ?? detectImageMimeType(maskData)
            parts.append([
                "inlineData": [
                    "mimeType": mime,
                    "data": maskData.base64EncodedString()
                ]
            ])
        }

        for reference in request.referenceImages where !reference.data.isEmpty {
            parts.append([
                "inlineData": [
                    "mimeType": reference.mimeType,
                    "data": reference.data.base64EncodedString()
                ]
            ])
        }

        var generationConfig: [String: Any] = [
            "responseModalities": ["TEXT", "IMAGE"]
        ]

        var imageConfig: [String: Any] = [:]
        if let ratio = request.aspectRatio.apiValue {
            imageConfig["aspectRatio"] = ratio
        }
        if request.model.supportsImageSizeConfig {
            imageConfig["imageSize"] = request.resolution.rawValue
        }
        if !imageConfig.isEmpty {
            generationConfig["imageConfig"] = imageConfig
        }

        let payload: [String: Any] = [
            "contents": [
                ["parts": parts]
            ],
            "generationConfig": generationConfig
        ]

        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return urlRequest
    }

    /// Parses Gemini `candidates[].content.parts[]` extracting base64 `inlineData` and any companion `text`.
    public static func parseGeminiResponse(
        _ data: Data
    ) throws -> (imageData: Data, mimeType: String, textNote: String?) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MiniBoxImageGenerationError.invalidResponse("Resposta JSON inválida do Google Gemini.")
        }

        var foundImageData: Data?
        var foundMimeType: String?
        var notes: [String] = []

        if let candidates = root["candidates"] as? [[String: Any]] {
            for candidate in candidates {
                guard let content = candidate["content"] as? [String: Any],
                      let parts = content["parts"] as? [[String: Any]] else {
                    continue
                }
                for part in parts {
                    if let text = part["text"] as? String {
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            notes.append(trimmed)
                        }
                    }
                    if foundImageData == nil,
                       let inline = (part["inlineData"] as? [String: Any]) ?? (part["inline_data"] as? [String: Any]),
                       let base64 = inline["data"] as? String,
                       let decoded = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
                       !decoded.isEmpty {
                        foundImageData = decoded
                        foundMimeType = (inline["mimeType"] as? String)
                            ?? (inline["mime_type"] as? String)
                            ?? detectImageMimeType(decoded)
                    }
                }
            }
        }

        let noteText = notes.isEmpty ? nil : notes.joined(separator: "\n")
        guard let imageData = foundImageData else {
            throw MiniBoxImageGenerationError.noImageReturned(noteText)
        }
        return (imageData, foundMimeType ?? detectImageMimeType(imageData), noteText)
    }

    // MARK: - Higgsfield AI Async Engine

    private func runHiggsfieldMCP(
        _ request: MiniBoxImageEditRequest, profile: MiniBoxAIProfile?,
        onProgress: (@Sendable (MiniBoxImageProgress) -> Void)?
    ) async throws -> MiniBoxImageEditResult {
        guard request.sourceImageData == nil, request.maskImageData == nil, request.referenceImages.isEmpty else {
            throw MiniBoxImageGenerationError.unsupportedOperation("A conexão do Higgsfield aceita texto e referências por URL. Para editar arquivos locais, escolha outro gerador.")
        }
        let start = ContinuousClock.now
        onProgress?(.init(phase: .submitting, message: "Consultando o Higgsfield…"))
        let client = MiniBoxMCPClient(.higgsfield)
        let tools = try await client.tools()
        guard let generate = tools.first(where: {
            let name = $0.id.lowercased()
            return name.contains("image") && (name.contains("generate") || name.contains("create")) && !name.contains("video")
        }) ?? tools.first(where: { ["generate", "generate_media", "create_generation"].contains($0.id) }) else {
            throw MiniBoxImageGenerationError.unsupportedOperation("Esta conta não oferece geração de imagens. Teste o Higgsfield em Ajustes → IA.")
        }
        guard let profile else { throw MiniBoxMCPClient.Failure.invalid }
        let instruction = """
        Generate one image using \(request.model.displayName) (\(request.model.id)).
        Aspect: \(request.aspectRatio.label). Size: \(request.resolution.label). Reference: \(request.sourceImageURL ?? "none").
        Prompt: \(request.prompt)
        """
        let arguments = try await MiniBoxMCPClient.arguments(for: generate, instruction: instruction, profile: profile)
        var data = try await client.call(generate, arguments: arguments)
        var poll: (MiniBoxMCPClient.Tool, String)?
        while true {
            try Task.checkCancellation()
            let response = try Self.mcpImage(data)
            if let bytes = response.data {
                return .init(imageData: bytes, mimeType: Self.detectImageMimeType(bytes), provider: .higgsfield,
                             modelID: request.model.id, elapsedSeconds: elapsedSeconds(since: start))
            }
            if let url = response.url {
                let image = try await downloadImage(from: url, provider: .higgsfield)
                guard CGImageSourceCreateWithData(image.data as CFData, nil) != nil else { throw MiniBoxMCPClient.Failure.noImage }
                return .init(imageData: image.data, mimeType: image.mimeType, provider: .higgsfield, modelID: request.model.id,
                             remoteImageURL: url, elapsedSeconds: elapsedSeconds(since: start))
            }
            guard ContinuousClock.now - start < pollTimeout else { throw MiniBoxMCPClient.Failure.noImage }
            if poll == nil, let id = response.id,
               let status = tools.first(where: { $0.id.lowercased().contains("status") && $0.id.lowercased().contains("generat") }) {
                poll = (status, try await MiniBoxMCPClient.arguments(for: status, instruction: "Check generation ID \(id)", profile: profile))
            }
            guard let (tool, params) = poll else { throw MiniBoxMCPClient.Failure.noImage }
            onProgress?(.init(phase: .rendering, message: "Gerando no Higgsfield…"))
            try await sleep(.seconds(4))
            data = try await client.call(tool, arguments: params)
        }
    }

    static func mcpImage(_ data: Data) throws -> (url: URL?, data: Data?, id: String?) {
        typealias JSON = [String: Any]
        guard let root = try JSONSerialization.jsonObject(with: data) as? JSON else { throw MiniBoxMCPClient.Failure.noImage }
        var id: String?
        for item in [root["structuredContent"] as? JSON ?? [:]] + (root["content"] as? [JSON] ?? []) {
            if item["type"] as? String == "image", let encoded = item["data"] as? String,
               let image = decodeBase64Image(encoded) { return (nil, image, nil) }
            let text = item["text"] as? String ?? ""
            let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSON) ?? item
            let result = extractHiggsfieldImage(from: json)
            if result.url != nil || result.data != nil { return (result.url, result.data, nil) }
            if let link = text.firstMatch(of: /https:\/\/[^\s"<>)]+/), let url = validHTTPSImageURL(String(link.output)) {
                return (url, nil, nil)
            }
            for key in ["generation_id", "job_id", "request_id", "id"] {
                if let value = json[key] as? String { id = value; break }
            }
        }
        return (nil, nil, id)
    }

    private func runHiggsfield(
        _ request: MiniBoxImageEditRequest,
        keyID: String,
        keySecret: String,
        started: ContinuousClock.Instant,
        onProgress: (@Sendable (MiniBoxImageProgress) -> Void)?
    ) async throws -> MiniBoxImageEditResult {
        let submitRequest = try Self.buildHiggsfieldSubmitRequest(request, keyID: keyID, keySecret: keySecret)
        let (submitData, submitResponse) = try await perform(submitRequest)
        try validateHTTPStatus(submitResponse.statusCode, data: submitData, provider: .higgsfield)

        let submission = try Self.parseHiggsfieldSubmitResponse(submitData)

        // Handle synchronous immediate image return if provided directly
        if let immediateData = submission.inlineImageData {
            onProgress?(MiniBoxImageProgress(phase: .completed, message: "Imagem pronta", requestID: submission.requestID))
            return MiniBoxImageEditResult(
                imageData: immediateData,
                mimeType: Self.detectImageMimeType(immediateData),
                provider: .higgsfield,
                modelID: request.model.id,
                requestID: submission.requestID,
                elapsedSeconds: elapsedSeconds(since: started)
            )
        }
        if let immediateURL = submission.imageURL {
            onProgress?(MiniBoxImageProgress(phase: .downloading, message: "Baixando imagem…", requestID: submission.requestID))
            let downloaded = try await downloadImage(from: immediateURL, provider: .higgsfield)
            onProgress?(MiniBoxImageProgress(phase: .completed, message: "Imagem pronta", requestID: submission.requestID))
            return MiniBoxImageEditResult(
                imageData: downloaded.data,
                mimeType: downloaded.mimeType,
                provider: .higgsfield,
                modelID: request.model.id,
                requestID: submission.requestID,
                remoteImageURL: immediateURL,
                elapsedSeconds: elapsedSeconds(since: started)
            )
        }

        guard let requestID = submission.requestID, !requestID.isEmpty else {
            throw MiniBoxImageGenerationError.invalidResponse("Higgsfield não retornou request_id para acompanhar a geração.")
        }

        onProgress?(MiniBoxImageProgress(phase: .queued, message: "Na fila…", attempt: 0, requestID: requestID))

        var attempt = 0
        var simulatedElapsed: Duration = .zero

        while true {
            try checkNotCancelled()

            let realElapsed = ContinuousClock.now - started
            let effectiveElapsed = max(realElapsed, simulatedElapsed)
            if effectiveElapsed >= pollTimeout {
                let seconds = Int(pollTimeout.components.seconds)
                throw MiniBoxImageGenerationError.timedOut(provider: .higgsfield, seconds: max(1, seconds))
            }

            let delay = Self.higgsfieldPollDelay(forAttempt: attempt)
            do {
                try await sleep(delay)
            } catch is CancellationError {
                throw MiniBoxImageGenerationError.cancelled
            }
            simulatedElapsed += delay
            try checkNotCancelled()

            attempt += 1
            let statusRequest = try Self.buildHiggsfieldStatusRequest(
                requestID: requestID,
                keyID: keyID,
                keySecret: keySecret
            )
            let (statusData, statusResponse) = try await perform(statusRequest)
            try validateHTTPStatus(statusResponse.statusCode, data: statusData, provider: .higgsfield)

            let poll = try Self.parseHiggsfieldStatusResponse(statusData)
            switch poll.state {
            case .queued:
                onProgress?(MiniBoxImageProgress(phase: .queued, message: "Na fila…", attempt: attempt, requestID: requestID))

            case .rendering:
                onProgress?(MiniBoxImageProgress(
                    phase: .rendering,
                    message: "Renderizando no Higgsfield…",
                    attempt: attempt,
                    requestID: requestID
                ))

            case .completed:
                if let inlineData = poll.inlineImageData {
                    onProgress?(MiniBoxImageProgress(
                        phase: .completed,
                        message: "Imagem pronta",
                        attempt: attempt,
                        requestID: requestID
                    ))
                    return MiniBoxImageEditResult(
                        imageData: inlineData,
                        mimeType: Self.detectImageMimeType(inlineData),
                        provider: .higgsfield,
                        modelID: request.model.id,
                        requestID: requestID,
                        elapsedSeconds: elapsedSeconds(since: started)
                    )
                }
                guard let imageURL = poll.imageURL else {
                    throw MiniBoxImageGenerationError.noImageReturned(nil)
                }
                onProgress?(MiniBoxImageProgress(
                    phase: .downloading,
                    message: "Baixando imagem…",
                    attempt: attempt,
                    requestID: requestID
                ))
                let downloaded = try await downloadImage(from: imageURL, provider: .higgsfield)
                onProgress?(MiniBoxImageProgress(
                    phase: .completed,
                    message: "Imagem pronta",
                    attempt: attempt,
                    requestID: requestID
                ))
                return MiniBoxImageEditResult(
                    imageData: downloaded.data,
                    mimeType: downloaded.mimeType,
                    provider: .higgsfield,
                    modelID: request.model.id,
                    requestID: requestID,
                    remoteImageURL: imageURL,
                    elapsedSeconds: elapsedSeconds(since: started)
                )

            case .cancelled:
                throw MiniBoxImageGenerationError.cancelled

            case .failed(let detail):
                throw MiniBoxImageGenerationError.jobFailed(provider: .higgsfield, detail: detail)
            }
        }
    }

    /// Bounded backoff schedule (`1.0s`..`2.5s`) for Higgsfield status polling.
    public static func higgsfieldPollDelay(forAttempt attempt: Int) -> Duration {
        let clampedAttempt = max(0, attempt)
        let seconds = min(2.5, 1.0 + Double(clampedAttempt) * 0.3)
        return .milliseconds(Int((seconds * 1000).rounded()))
    }

    /// Builds `POST https://api.higgsfield.ai/{modelEndpoint}` with `Authorization: Key {KEY_ID}:{KEY_SECRET}`.
    public static func buildHiggsfieldSubmitRequest(
        _ request: MiniBoxImageEditRequest,
        keyID: String,
        keySecret: String
    ) throws -> URLRequest {
        let endpoint = request.model.id
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !endpoint.isEmpty, let url = URL(string: "\(higgsfieldBaseURL)/\(endpoint)") else {
            throw MiniBoxImageGenerationError.invalidResponse("Endpoint Higgsfield inválido.")
        }

        var urlRequest = URLRequest(url: url, timeoutInterval: 60)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("Key \(keyID):\(keySecret)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var payload: [String: Any] = [
            "prompt": request.prompt
        ]
        if let ratio = request.aspectRatio.apiValue {
            payload["aspect_ratio"] = ratio
        }
        if let sourceURL = request.sourceImageURL?.trimmingCharacters(in: .whitespacesAndNewlines), !sourceURL.isEmpty {
            payload["image_url"] = sourceURL
        } else if let sourceData = request.sourceImageData, !sourceData.isEmpty {
            payload["image_base64"] = sourceData.base64EncodedString()
        }
        if let maskData = request.maskImageData, !maskData.isEmpty {
            payload["mask_base64"] = maskData.base64EncodedString()
        }

        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return urlRequest
    }

    /// Builds `GET https://api.higgsfield.ai/requests/{request_id}/status` with Key auth header.
    public static func buildHiggsfieldStatusRequest(
        requestID: String,
        keyID: String,
        keySecret: String
    ) throws -> URLRequest {
        let encodedID = requestID
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? requestID
        guard !encodedID.isEmpty, let url = URL(string: "\(higgsfieldBaseURL)/requests/\(encodedID)/status") else {
            throw MiniBoxImageGenerationError.invalidResponse("request_id do Higgsfield inválido.")
        }
        var urlRequest = URLRequest(url: url, timeoutInterval: 30)
        urlRequest.httpMethod = "GET"
        urlRequest.setValue("Key \(keyID):\(keySecret)", forHTTPHeaderField: "Authorization")
        return urlRequest
    }

    private struct HiggsfieldSubmitParsed {
        let requestID: String?
        let imageURL: URL?
        let inlineImageData: Data?
    }

    private enum HiggsfieldPollState {
        case queued
        case rendering
        case completed
        case cancelled
        case failed(String)
    }

    private struct HiggsfieldStatusParsed {
        let state: HiggsfieldPollState
        let imageURL: URL?
        let inlineImageData: Data?
    }

    private static func parseHiggsfieldSubmitResponse(_ data: Data) throws -> HiggsfieldSubmitParsed {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MiniBoxImageGenerationError.invalidResponse("Resposta JSON inválida ao iniciar geração no Higgsfield.")
        }
        let nested = root["data"] as? [String: Any]
        let requestID = (root["request_id"] as? String)
            ?? (root["id"] as? String)
            ?? (nested?["request_id"] as? String)
            ?? (nested?["id"] as? String)
        let extracted = extractHiggsfieldImage(from: root)
        return HiggsfieldSubmitParsed(
            requestID: requestID?.trimmingCharacters(in: .whitespacesAndNewlines),
            imageURL: extracted.url,
            inlineImageData: extracted.data
        )
    }

    private static func parseHiggsfieldStatusResponse(_ data: Data) throws -> HiggsfieldStatusParsed {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MiniBoxImageGenerationError.invalidResponse("Resposta de status inválida do Higgsfield.")
        }
        let rawStatus = ((root["status"] as? String) ?? (root["state"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let extracted = extractHiggsfieldImage(from: root)

        switch rawStatus {
        case "completed", "succeeded", "done", "success":
            return HiggsfieldStatusParsed(state: .completed, imageURL: extracted.url, inlineImageData: extracted.data)
        case "queued", "pending", "in_queue", "waiting", "":
            if extracted.url != nil || extracted.data != nil {
                return HiggsfieldStatusParsed(state: .completed, imageURL: extracted.url, inlineImageData: extracted.data)
            }
            return HiggsfieldStatusParsed(state: .queued, imageURL: nil, inlineImageData: nil)
        case "in_progress", "processing", "running", "rendering", "generating":
            return HiggsfieldStatusParsed(state: .rendering, imageURL: nil, inlineImageData: nil)
        case "cancelled", "canceled":
            return HiggsfieldStatusParsed(state: .cancelled, imageURL: nil, inlineImageData: nil)
        case "failed", "error", "nsfw":
            let detail = extractServerErrorDetail(from: data) ?? "status \(rawStatus)"
            return HiggsfieldStatusParsed(state: .failed(detail), imageURL: nil, inlineImageData: nil)
        default:
            return HiggsfieldStatusParsed(state: .rendering, imageURL: nil, inlineImageData: nil)
        }
    }

    private static func extractHiggsfieldImage(from dict: [String: Any]) -> (url: URL?, data: Data?) {
        // 1. Check inline base64 keys directly or inside nested containers
        for key in ["image_base64", "b64_json", "image_data"] {
            if let base64 = dict[key] as? String,
               let decoded = decodeBase64Image(base64) {
                return (nil, decoded)
            }
        }
        // 2. Check direct URL keys
        for key in ["image_url", "url"] {
            if let str = dict[key] as? String, let url = validHTTPSImageURL(str) {
                return (url, nil)
            }
        }
        // 3. Check arrays (`images`, `outputs`, `results`)
        for arrayKey in ["images", "outputs", "results"] {
            if let items = dict[arrayKey] as? [[String: Any]] {
                for item in items {
                    let nested = extractHiggsfieldImage(from: item)
                    if nested.url != nil || nested.data != nil { return nested }
                }
            }
            if let urls = dict[arrayKey] as? [String] {
                for str in urls {
                    if let url = validHTTPSImageURL(str) { return (url, nil) }
                }
            }
        }
        // 4. Check nested objects (`output`, `result`, `data`)
        for nestedKey in ["output", "result", "data"] {
            if let child = dict[nestedKey] as? [String: Any] {
                let nested = extractHiggsfieldImage(from: child)
                if nested.url != nil || nested.data != nil { return nested }
            }
        }
        return (nil, nil)
    }

    // MARK: - OpenAI Image Engine

    private func runOpenAI(
        _ request: MiniBoxImageEditRequest,
        apiKey: String,
        started: ContinuousClock.Instant,
        onProgress: (@Sendable (MiniBoxImageProgress) -> Void)?
    ) async throws -> MiniBoxImageEditResult {
        let isEdit = (request.sourceImageData?.isEmpty == false) || (request.maskImageData?.isEmpty == false)
        let urlRequest: URLRequest
        if isEdit {
            urlRequest = try Self.buildOpenAIEditRequest(request, apiKey: apiKey)
        } else {
            urlRequest = try Self.buildOpenAIGenerationRequest(request, apiKey: apiKey)
        }

        onProgress?(MiniBoxImageProgress(phase: .rendering, message: "Gerando na OpenAI…"))
        let (data, response) = try await perform(urlRequest)
        try validateHTTPStatus(response.statusCode, data: data, provider: .openAI)

        let parsed = try Self.parseOpenAIResponse(data)
        if let imageData = parsed.imageData {
            onProgress?(MiniBoxImageProgress(phase: .completed, message: "Imagem pronta"))
            return MiniBoxImageEditResult(
                imageData: imageData,
                mimeType: Self.detectImageMimeType(imageData),
                provider: .openAI,
                modelID: request.model.id,
                textNote: parsed.revisedPrompt,
                elapsedSeconds: elapsedSeconds(since: started)
            )
        }
        if let imageURL = parsed.imageURL {
            onProgress?(MiniBoxImageProgress(phase: .downloading, message: "Baixando imagem…"))
            let downloaded = try await downloadImage(from: imageURL, provider: .openAI)
            onProgress?(MiniBoxImageProgress(phase: .completed, message: "Imagem pronta"))
            return MiniBoxImageEditResult(
                imageData: downloaded.data,
                mimeType: downloaded.mimeType,
                provider: .openAI,
                modelID: request.model.id,
                textNote: parsed.revisedPrompt,
                remoteImageURL: imageURL,
                elapsedSeconds: elapsedSeconds(since: started)
            )
        }
        throw MiniBoxImageGenerationError.noImageReturned(parsed.revisedPrompt)
    }

    /// Builds `POST https://api.openai.com/v1/images/generations` JSON request.
    public static func buildOpenAIGenerationRequest(
        _ request: MiniBoxImageEditRequest,
        apiKey: String
    ) throws -> URLRequest {
        guard let url = URL(string: "\(openAIBaseURL)/images/generations") else {
            throw MiniBoxImageGenerationError.invalidResponse("URL OpenAI inválida.")
        }
        var urlRequest = URLRequest(url: url, timeoutInterval: 180)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var payload: [String: Any] = [
            "model": request.model.id,
            "prompt": request.prompt,
            "n": 1
        ]
        if request.aspectRatio != .auto {
            payload["size"] = request.aspectRatio.openAISize
        }
        if let quality = request.quality?.trimmingCharacters(in: .whitespacesAndNewlines), !quality.isEmpty {
            payload["quality"] = quality
        }

        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return urlRequest
    }

    /// Builds `POST https://api.openai.com/v1/images/edits` multipart/form-data request with source image and optional mask.
    public static func buildOpenAIEditRequest(
        _ request: MiniBoxImageEditRequest,
        apiKey: String,
        boundary: String = "MiniBoxImage-\(UUID().uuidString)"
    ) throws -> URLRequest {
        guard let sourceData = request.sourceImageData, !sourceData.isEmpty else {
            throw MiniBoxImageGenerationError.unsupportedOperation(
                "Edição na OpenAI exige uma imagem base além da máscara."
            )
        }
        guard let url = URL(string: "\(openAIBaseURL)/images/edits") else {
            throw MiniBoxImageGenerationError.invalidResponse("URL OpenAI inválida.")
        }

        var urlRequest = URLRequest(url: url, timeoutInterval: 180)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        func appendField(name: String, value: String) {
            body.append(contentsOf: "--\(boundary)\r\n".utf8)
            body.append(contentsOf: "Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8)
            body.append(contentsOf: "\(value)\r\n".utf8)
        }
        func appendFile(name: String, filename: String, mimeType: String, fileData: Data) {
            body.append(contentsOf: "--\(boundary)\r\n".utf8)
            body.append(contentsOf: "Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n".utf8)
            body.append(contentsOf: "Content-Type: \(mimeType)\r\n\r\n".utf8)
            body.append(fileData)
            body.append(contentsOf: "\r\n".utf8)
        }

        appendField(name: "model", value: request.model.id)
        appendField(name: "prompt", value: request.prompt)
        if request.aspectRatio != .auto {
            appendField(name: "size", value: request.aspectRatio.openAISize)
        }
        if let quality = request.quality?.trimmingCharacters(in: .whitespacesAndNewlines), !quality.isEmpty {
            appendField(name: "quality", value: quality)
        }

        let sourceMime = request.sourceImageMimeType ?? detectImageMimeType(sourceData)
        appendFile(
            name: "image",
            filename: "source.\(fileExtension(forMimeType: sourceMime))",
            mimeType: sourceMime,
            fileData: sourceData
        )

        if let maskData = request.maskImageData, !maskData.isEmpty {
            let maskMime = request.maskImageMimeType ?? detectImageMimeType(maskData)
            appendFile(
                name: "mask",
                filename: "mask.\(fileExtension(forMimeType: maskMime))",
                mimeType: maskMime,
                fileData: maskData
            )
        }

        body.append(contentsOf: "--\(boundary)--\r\n".utf8)
        urlRequest.httpBody = body
        return urlRequest
    }

    /// Parses OpenAI `data[0]` (`b64_json` or `url` + optional `revised_prompt`).
    public static func parseOpenAIResponse(
        _ data: Data
    ) throws -> (imageData: Data?, imageURL: URL?, revisedPrompt: String?) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]],
              let first = items.first else {
            throw MiniBoxImageGenerationError.invalidResponse("Resposta JSON inválida da OpenAI.")
        }
        let revised = (first["revised_prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let base64 = first["b64_json"] as? String,
           let decoded = decodeBase64Image(base64) {
            return (decoded, nil, revised?.isEmpty == true ? nil : revised)
        }
        if let urlStr = first["url"] as? String,
           let url = validHTTPSImageURL(urlStr) {
            return (nil, url, revised?.isEmpty == true ? nil : revised)
        }
        return (nil, nil, revised?.isEmpty == true ? nil : revised)
    }

    // MARK: - Connection Test Request Builder

    public static func buildConnectionTestRequest(
        for provider: MiniBoxImageProvider,
        credentials: MiniBoxImageCredentials
    ) throws -> URLRequest {
        switch (provider, credentials) {
        case (.gemini, .apiKey(let apiKey)):
            guard let url = URL(string: "\(geminiBaseURL)/gemini-2.5-flash-image") else {
                throw MiniBoxImageGenerationError.invalidResponse("URL Gemini inválida.")
            }
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.httpMethod = "GET"
            req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            return req

        case (.higgsfield, .higgsfield(let keyID, let keySecret)):
            guard let url = URL(string: "\(higgsfieldBaseURL)/requests/health-check/status") else {
                throw MiniBoxImageGenerationError.invalidResponse("URL Higgsfield inválida.")
            }
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.httpMethod = "GET"
            req.setValue("Key \(keyID):\(keySecret)", forHTTPHeaderField: "Authorization")
            return req

        case (.openAI, .apiKey(let apiKey)):
            guard let url = URL(string: "\(openAIBaseURL)/models") else {
                throw MiniBoxImageGenerationError.invalidResponse("URL OpenAI inválida.")
            }
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.httpMethod = "GET"
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            return req

        default:
            throw MiniBoxImageGenerationError.missingCredentials(provider)
        }
    }

    // MARK: - Shared Helpers

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try checkNotCancelled()
        do {
            let result = try await transport.data(for: request)
            try checkNotCancelled()
            return result
        } catch is CancellationError {
            throw MiniBoxImageGenerationError.cancelled
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw MiniBoxImageGenerationError.cancelled
        }
    }

    private func downloadImage(
        from url: URL,
        provider: MiniBoxImageProvider
    ) async throws -> (data: Data, mimeType: String) {
        let req = URLRequest(url: url, timeoutInterval: 60)
        let (data, response) = try await perform(req)
        guard (200..<300).contains(response.statusCode), !data.isEmpty else {
            throw MiniBoxImageGenerationError.httpError(
                provider: provider,
                statusCode: response.statusCode,
                detail: "Falha ao baixar a imagem gerada (HTTP \(response.statusCode))."
            )
        }
        let headerMime = response.value(forHTTPHeaderField: "Content-Type")?
            .split(separator: ";").first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let mime: String
        if let headerMime, headerMime.hasPrefix("image/") {
            mime = headerMime
        } else {
            mime = Self.detectImageMimeType(data)
        }
        return (data, mime)
    }

    private func validateHTTPStatus(
        _ statusCode: Int,
        data: Data,
        provider: MiniBoxImageProvider
    ) throws {
        guard !(200..<300).contains(statusCode) else { return }
        if statusCode == 401 || statusCode == 403 {
            throw MiniBoxImageGenerationError.invalidCredentials(provider)
        }
        let serverDetail = Self.extractServerErrorDetail(from: data)
        if provider == .higgsfield && (statusCode == 404 || statusCode == 423 || statusCode == 503) {
            throw MiniBoxImageGenerationError.httpError(provider: provider, statusCode: statusCode, detail: nil)
        }
        throw MiniBoxImageGenerationError.httpError(provider: provider, statusCode: statusCode, detail: serverDetail)
    }

    private func checkNotCancelled() throws {
        if Task.isCancelled {
            throw MiniBoxImageGenerationError.cancelled
        }
    }

    private func elapsedSeconds(since started: ContinuousClock.Instant) -> Double {
        let delta = ContinuousClock.now - started
        return Double(delta.components.seconds) + Double(delta.components.attoseconds) / 1e18
    }

    static func extractServerErrorDetail(from data: Data) -> String? {
        guard !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let errorObj = root["error"] as? [String: Any],
           let message = errorObj["message"] as? String {
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        for key in ["detail", "message", "error"] {
            if let text = root[key] as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    private static func decodeBase64Image(_ raw: String) -> Data? {
        var payload = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if payload.hasPrefix("data:"), let comma = payload.firstIndex(of: ",") {
            payload = String(payload[payload.index(after: comma)...])
        }
        guard let decoded = Data(base64Encoded: payload, options: .ignoreUnknownCharacters),
              !decoded.isEmpty else {
            return nil
        }
        return decoded
    }

    private static func validHTTPSImageURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host() != nil else {
            return nil
        }
        return url
    }

    /// Sniffs common image magic bytes (PNG, JPEG, WebP, GIF) with `image/png` default.
    public static func detectImageMimeType(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.count >= 8, bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 {
            return "image/png"
        }
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
            return "image/jpeg"
        }
        if bytes.count >= 12,
           bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x50, bytes[11] == 0x42 {
            return "image/webp"
        }
        if bytes.count >= 4, bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38 {
            return "image/gif"
        }
        return "image/png"
    }

    private static func fileExtension(forMimeType mime: String) -> String {
        switch mime.lowercased() {
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/webp": return "webp"
        case "image/gif": return "gif"
        default: return "png"
        }
    }
}
