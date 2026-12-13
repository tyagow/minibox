import Darwin
import Foundation

// MARK: - Validation Errors

public enum TickerVisualMockError: Error, LocalizedError, Equatable, Sendable {
    case invalidPayload(String)
    case emptyVariants
    case tooManyVariants(count: Int, max: Int)
    case duplicateVariantID(String)
    case invalidVariantID(String)
    case missingVariantContent(variantID: String)
    case ambiguousVariantContent(variantID: String)
    case markupTooLarge(variantID: String, byteCount: Int, limit: Int)
    case invalidSVGMarkup(variantID: String)
    case invalidBase64(variantID: String)
    case imageTooLarge(variantID: String, byteCount: Int, limit: Int)
    case unsupportedMagicBytes(variantID: String)
    case invalidFilePath(variantID: String, path: String)
    case pathTraversalRejected(variantID: String, path: String)
    case symlinkRejected(variantID: String, path: String)
    case unreadableFile(variantID: String, path: String)
    case storageFailed(variantID: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .invalidPayload(let detail):
            return "Invalid visual_mock payload: \(detail)"
        case .emptyVariants:
            return "visual_mock requires at least 1 variant (1..4 allowed)."
        case .tooManyVariants(let count, let max):
            return "visual_mock received \(count) variants; maximum allowed is \(max)."
        case .duplicateVariantID(let id):
            return "visual_mock contains duplicate variant id '\(id)'."
        case .invalidVariantID(let id):
            return "visual_mock variant id '\(id)' contains disallowed characters."
        case .missingVariantContent(let variantID):
            return "visual_mock variant '\(variantID)' must specify one of html, svg, image_base64, or file_path."
        case .ambiguousVariantContent(let variantID):
            return "visual_mock variant '\(variantID)' must specify only one content source (html, svg, image_base64, or file_path)."
        case .markupTooLarge(let variantID, let byteCount, let limit):
            return "visual_mock variant '\(variantID)' markup is \(byteCount) bytes (limit is \(limit) bytes)."
        case .invalidSVGMarkup(let variantID):
            return "visual_mock variant '\(variantID)' SVG content must contain a valid <svg> root element."
        case .invalidBase64(let variantID):
            return "visual_mock variant '\(variantID)' has invalid base64 image data."
        case .imageTooLarge(let variantID, let byteCount, let limit):
            return "visual_mock variant '\(variantID)' image is \(byteCount) bytes (limit is \(limit) bytes)."
        case .unsupportedMagicBytes(let variantID):
            return "visual_mock variant '\(variantID)' asset magic bytes are not PNG, JPEG, WebP, or SVG."
        case .invalidFilePath(let variantID, let path):
            return "visual_mock variant '\(variantID)' file_path '\(path)' must be an absolute path."
        case .pathTraversalRejected(let variantID, let path):
            return "visual_mock variant '\(variantID)' file_path '\(path)' rejected due to path traversal."
        case .symlinkRejected(let variantID, let path):
            return "visual_mock variant '\(variantID)' file_path '\(path)' rejected because symlinks are not allowed."
        case .unreadableFile(let variantID, let path):
            return "visual_mock variant '\(variantID)' file_path '\(path)' could not be read as a regular file."
        case .storageFailed(let variantID, let reason):
            return "visual_mock variant '\(variantID)' asset could not be stored: \(reason)"
        }
    }
}

// MARK: - Normalized Visual Mock Models (Pure TickerTool Types)

public struct TickerParsedVisualMockViewport: Codable, Equatable, Sendable {
    public static let minWidth = 240
    public static let maxWidth = 1920
    public static let defaultWidth = 960

    public static let minHeight = 180
    public static let maxHeight = 1400
    public static let defaultHeight = 600

    public let width: Int
    public let height: Int

    public init(width: Int = Self.defaultWidth, height: Int = Self.defaultHeight) {
        self.width = min(Self.maxWidth, max(Self.minWidth, width))
        self.height = min(Self.maxHeight, max(Self.minHeight, height))
    }

    public func toDictionary() -> [String: Any] {
        [
            "width": width,
            "height": height
        ]
    }
}

public enum TickerParsedVisualMockAssetFormat: String, Codable, Equatable, Sendable {
    case png
    case jpeg
    case webp
    case svg

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .webp: return "webp"
        case .svg: return "svg"
        }
    }

    public var mimeType: String {
        switch self {
        case .png: return "image/png"
        case .jpeg: return "image/jpeg"
        case .webp: return "image/webp"
        case .svg: return "image/svg+xml"
        }
    }
}

public enum TickerParsedVisualMockPayload: Codable, Equatable, Sendable {
    case html(String)
    case svg(String)
    case imageBase64(dataBase64: String, format: TickerParsedVisualMockAssetFormat, byteCount: Int)
    case imageFile(storedPath: String, format: TickerParsedVisualMockAssetFormat, byteCount: Int, originalFilename: String?)

    public var kind: String {
        switch self {
        case .html: return "html"
        case .svg: return "svg"
        case .imageBase64: return "image_base64"
        case .imageFile: return "image_file"
        }
    }

    public var mimeType: String {
        switch self {
        case .html: return "text/html; charset=utf-8"
        case .svg: return "image/svg+xml"
        case .imageBase64(_, let format, _): return format.mimeType
        case .imageFile(_, let format, _, _): return format.mimeType
        }
    }

    public var byteCount: Int {
        switch self {
        case .html(let text): return text.utf8.count
        case .svg(let text): return text.utf8.count
        case .imageBase64(_, _, let count): return count
        case .imageFile(_, _, let count, _): return count
        }
    }

    private enum CodingKeys: String, CodingKey {
        case kind, html, svg, imageBase64, storedPath, format, mimeType, byteCount, originalFilename
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(String.self, forKey: .kind)
        switch kind {
        case "html":
            self = .html(try c.decode(String.self, forKey: .html))
        case "svg":
            self = .svg(try c.decode(String.self, forKey: .svg))
        case "image_base64":
            let b64 = try c.decode(String.self, forKey: .imageBase64)
            let format = try c.decode(TickerParsedVisualMockAssetFormat.self, forKey: .format)
            let count = try c.decode(Int.self, forKey: .byteCount)
            self = .imageBase64(dataBase64: b64, format: format, byteCount: count)
        case "image_file":
            let path = try c.decode(String.self, forKey: .storedPath)
            let format = try c.decode(TickerParsedVisualMockAssetFormat.self, forKey: .format)
            let count = try c.decode(Int.self, forKey: .byteCount)
            let name = try c.decodeIfPresent(String.self, forKey: .originalFilename)
            self = .imageFile(storedPath: path, format: format, byteCount: count, originalFilename: name)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .kind,
                in: c,
                debugDescription: "Unsupported visual mock payload kind '\(kind)'."
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(mimeType, forKey: .mimeType)
        switch self {
        case .html(let text):
            try c.encode(text, forKey: .html)
            try c.encode(text.utf8.count, forKey: .byteCount)
        case .svg(let text):
            try c.encode(text, forKey: .svg)
            try c.encode(text.utf8.count, forKey: .byteCount)
        case .imageBase64(let b64, let format, let count):
            try c.encode(b64, forKey: .imageBase64)
            try c.encode(format, forKey: .format)
            try c.encode(count, forKey: .byteCount)
        case .imageFile(let path, let format, let count, let name):
            try c.encode(path, forKey: .storedPath)
            try c.encode(format, forKey: .format)
            try c.encode(count, forKey: .byteCount)
            try c.encodeIfPresent(name, forKey: .originalFilename)
        }
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "kind": kind,
            "mime_type": mimeType,
            "byte_count": byteCount
        ]
        switch self {
        case .html(let text):
            dict["html"] = text
        case .svg(let text):
            dict["svg"] = text
        case .imageBase64(let b64, let format, _):
            dict["image_base64"] = b64
            dict["format"] = format.rawValue
        case .imageFile(let path, let format, _, let originalFilename):
            dict["file_path"] = path
            dict["format"] = format.rawValue
            if let originalFilename {
                dict["original_filename"] = originalFilename
            }
        }
        return dict
    }
}

public struct TickerParsedVisualMockVariant: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let notes: String?
    public let payload: TickerParsedVisualMockPayload

    public init(
        id: String,
        label: String,
        notes: String? = nil,
        payload: TickerParsedVisualMockPayload
    ) {
        self.id = id
        self.label = label
        let cleanedNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = (cleanedNotes?.isEmpty == false) ? cleanedNotes : nil
        self.payload = payload
    }

    public func toDictionary() -> [String: Any] {
        var dict = payload.toDictionary()
        dict["id"] = id
        dict["label"] = label
        if let notes {
            dict["notes"] = notes
        }
        return dict
    }
}

public struct TickerParsedVisualMock: Codable, Equatable, Sendable {
    public let mockID: String
    public let title: String?
    public let prompt: String?
    public let viewport: TickerParsedVisualMockViewport
    public let defaultVariantID: String
    public let allowPins: Bool
    public let variants: [TickerParsedVisualMockVariant]

    public init(
        mockID: String,
        title: String? = nil,
        prompt: String? = nil,
        viewport: TickerParsedVisualMockViewport = TickerParsedVisualMockViewport(),
        defaultVariantID: String? = nil,
        allowPins: Bool = true,
        variants: [TickerParsedVisualMockVariant]
    ) {
        self.mockID = mockID
        let cleanedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = (cleanedTitle?.isEmpty == false) ? cleanedTitle : nil
        let cleanedPrompt = prompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.prompt = (cleanedPrompt?.isEmpty == false) ? cleanedPrompt : nil
        self.viewport = viewport
        if let defaultVariantID, variants.contains(where: { $0.id == defaultVariantID }) {
            self.defaultVariantID = defaultVariantID
        } else {
            self.defaultVariantID = variants.first?.id ?? "a"
        }
        self.allowPins = allowPins
        self.variants = variants
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "mock_id": mockID,
            "viewport": viewport.toDictionary(),
            "default_variant_id": defaultVariantID,
            "allow_pins": allowPins,
            "variants": variants.map { $0.toDictionary() }
        ]
        if let title { dict["title"] = title }
        if let prompt { dict["prompt"] = prompt }
        return dict
    }
}

// MARK: - Visual Review Pin & Response Models

public struct TickerParsedVisualPin: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let number: Int
    public let variantID: String
    public let xPct: Double
    public let yPct: Double
    public let comment: String
    public let createdAt: Date?

    public init(
        id: String? = nil,
        number: Int,
        variantID: String,
        xPct: Double,
        yPct: Double,
        comment: String,
        createdAt: Date? = nil
    ) {
        let clampedNumber = max(1, number)
        self.number = clampedNumber
        let cleanedID = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = (cleanedID?.isEmpty == false) ? cleanedID! : "pin_\(clampedNumber)"
        let cleanedVariant = variantID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.variantID = cleanedVariant.isEmpty ? "a" : cleanedVariant
        self.xPct = Self.clampNormalizedCoordinate(xPct)
        self.yPct = Self.clampNormalizedCoordinate(yPct)
        self.comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, number, variantID, variant_id, xPct, x_pct, yPct, y_pct, comment, note, text, createdAt, created_at
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let number = try c.decodeIfPresent(Int.self, forKey: .number) ?? 1
        let id = try c.decodeIfPresent(String.self, forKey: .id)
        let variantID = try c.decodeIfPresent(String.self, forKey: .variant_id)
            ?? c.decodeIfPresent(String.self, forKey: .variantID)
            ?? "a"
        let xPct = try c.decodeIfPresent(Double.self, forKey: .x_pct)
            ?? c.decodeIfPresent(Double.self, forKey: .xPct)
            ?? 0.0
        let yPct = try c.decodeIfPresent(Double.self, forKey: .y_pct)
            ?? c.decodeIfPresent(Double.self, forKey: .yPct)
            ?? 0.0
        let comment = try c.decodeIfPresent(String.self, forKey: .comment)
            ?? c.decodeIfPresent(String.self, forKey: .note)
            ?? c.decodeIfPresent(String.self, forKey: .text)
            ?? ""
        let createdAt = try c.decodeIfPresent(Date.self, forKey: .created_at)
            ?? c.decodeIfPresent(Date.self, forKey: .createdAt)
        self.init(
            id: id,
            number: number,
            variantID: variantID,
            xPct: xPct,
            yPct: yPct,
            comment: comment,
            createdAt: createdAt
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(number, forKey: .number)
        try c.encode(variantID, forKey: .variant_id)
        try c.encode(xPct, forKey: .x_pct)
        try c.encode(yPct, forKey: .y_pct)
        try c.encode(comment, forKey: .comment)
        try c.encodeIfPresent(createdAt, forKey: .created_at)
    }

    public static func clampNormalizedCoordinate(_ raw: Double) -> Double {
        guard raw.isFinite else { return 0.0 }
        let clamped = min(1.0, max(0.0, raw))
        return (clamped * 10_000.0).rounded() / 10_000.0
    }

    public static func parse(
        from dict: [String: Any],
        defaultNumber: Int = 1,
        defaultVariantID: String? = nil
    ) -> TickerParsedVisualPin? {
        let comment = TickerInteractionRuntime.nonEmptyString(dict["comment"])
            ?? TickerInteractionRuntime.nonEmptyString(dict["note"])
            ?? TickerInteractionRuntime.nonEmptyString(dict["text"])
        guard let comment else { return nil }

        let rawX = TickerInteractionRuntime.parseDouble(dict["x_pct"])
            ?? TickerInteractionRuntime.parseDouble(dict["xPct"])
            ?? TickerInteractionRuntime.parseDouble(dict["x"])
        let rawY = TickerInteractionRuntime.parseDouble(dict["y_pct"])
            ?? TickerInteractionRuntime.parseDouble(dict["yPct"])
            ?? TickerInteractionRuntime.parseDouble(dict["y"])
        guard let rawX, let rawY, rawX.isFinite, rawY.isFinite else { return nil }

        let number: Int
        if let n = dict["number"] as? Int {
            number = max(1, n)
        } else if let n = dict["number"] as? NSNumber {
            number = max(1, n.intValue)
        } else if let n = dict["index"] as? Int {
            number = max(1, n)
        } else {
            number = max(1, defaultNumber)
        }

        let variantID = TickerInteractionRuntime.nonEmptyString(dict["variant_id"])
            ?? TickerInteractionRuntime.nonEmptyString(dict["variantId"])
            ?? TickerInteractionRuntime.nonEmptyString(defaultVariantID)
            ?? "a"
        let id = TickerInteractionRuntime.nonEmptyString(dict["id"])
        let createdAt = parseISO8601Date(dict["created_at"] ?? dict["createdAt"])

        return TickerParsedVisualPin(
            id: id,
            number: number,
            variantID: variantID,
            xPct: rawX,
            yPct: rawY,
            comment: comment,
            createdAt: createdAt
        )
    }

    public static func parseArray(from raw: Any?, defaultVariantID: String? = nil) -> [TickerParsedVisualPin] {
        guard let array = raw as? [Any] else { return [] }
        var pins: [TickerParsedVisualPin] = []
        pins.reserveCapacity(array.count)
        for element in array {
            guard let dict = element as? [String: Any] else { continue }
            let nextNumber = pins.count + 1
            if let pin = parse(from: dict, defaultNumber: nextNumber, defaultVariantID: defaultVariantID) {
                pins.append(pin)
            }
        }
        return pins
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "id": id,
            "number": number,
            "variant_id": variantID,
            "x_pct": xPct,
            "y_pct": yPct,
            "comment": comment
        ]
        if let createdAt {
            dict["created_at"] = TickerInteractionRuntime.iso8601String(from: createdAt)
        }
        return dict
    }

    private static func parseISO8601Date(_ raw: Any?) -> Date? {
        if let date = raw as? Date { return date }
        guard let str = TickerInteractionRuntime.nonEmptyString(raw) else { return nil }
        let formatter = ISO8601DateFormatter()
        if let parsed = formatter.date(from: str) { return parsed }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: str)
    }
}

public struct TickerParsedVisualReviewResponse: Codable, Equatable, Sendable {
    public let selectedVariantID: String?
    public let pins: [TickerParsedVisualPin]

    public init(selectedVariantID: String? = nil, pins: [TickerParsedVisualPin] = []) {
        let cleaned = selectedVariantID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.selectedVariantID = (cleaned?.isEmpty == false) ? cleaned : nil
        self.pins = pins
    }

    private enum CodingKeys: String, CodingKey {
        case selectedVariantID, selected_variant_id, pins, visual_pins, visualPins
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let selected = try c.decodeIfPresent(String.self, forKey: .selected_variant_id)
            ?? c.decodeIfPresent(String.self, forKey: .selectedVariantID)
        let pins = try c.decodeIfPresent([TickerParsedVisualPin].self, forKey: .visual_pins)
            ?? c.decodeIfPresent([TickerParsedVisualPin].self, forKey: .visualPins)
            ?? c.decodeIfPresent([TickerParsedVisualPin].self, forKey: .pins)
            ?? []
        self.init(selectedVariantID: selected, pins: pins)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(selectedVariantID, forKey: .selected_variant_id)
        try c.encode(pins, forKey: .visual_pins)
    }

    public static func parse(from dict: [String: Any]) -> TickerParsedVisualReviewResponse? {
        let selectedVariantID = TickerInteractionRuntime.nonEmptyString(dict["selected_variant_id"])
            ?? TickerInteractionRuntime.nonEmptyString(dict["selectedVariantId"])
        let rawPins = dict["visual_pins"] ?? dict["visualPins"] ?? dict["pins"]
        let pins = TickerParsedVisualPin.parseArray(from: rawPins, defaultVariantID: selectedVariantID)
        guard selectedVariantID != nil || !pins.isEmpty else { return nil }
        return TickerParsedVisualReviewResponse(selectedVariantID: selectedVariantID, pins: pins)
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "visual_pins": pins.map { $0.toDictionary() }
        ]
        if let selectedVariantID {
            dict["selected_variant_id"] = selectedVariantID
        }
        return dict
    }

    public func mergingInto(_ responseDictionary: [String: Any]) -> [String: Any] {
        var merged = responseDictionary
        if let selectedVariantID {
            merged["selected_variant_id"] = selectedVariantID
        }
        if !pins.isEmpty {
            merged["visual_pins"] = pins.map { $0.toDictionary() }
        }
        return merged
    }
}

// MARK: - Pure Sendable Validator & Safe Asset Ingester

public struct TickerVisualMockIngestion: Sendable {
    public static let minVariants = 1
    public static let maxVariants = 4
    public static let maxMarkupBytes = 256 * 1024 // 256 KB
    public static let maxImageBytes = 10 * 1024 * 1024 // 10 MB

    public static var defaultAssetsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("MiniBox", isDirectory: true)
            .appendingPathComponent("mock-assets", isDirectory: true)
    }

    public let assetsDirectory: URL

    public init(assetsDirectory: URL = TickerVisualMockIngestion.defaultAssetsDirectory) {
        self.assetsDirectory = assetsDirectory
    }

    /// Validates and ingests a raw MCP/REST `visual_mock` JSON dictionary into a normalized, safe `TickerParsedVisualMock`.
    public func ingest(
        raw rawDictionary: [String: Any],
        mockID explicitMockID: String? = nil
    ) throws -> TickerParsedVisualMock {
        let rawMockID = TickerInteractionRuntime.nonEmptyString(explicitMockID)
            ?? TickerInteractionRuntime.nonEmptyString(rawDictionary["mock_id"])
            ?? TickerInteractionRuntime.nonEmptyString(rawDictionary["id"])
        let safeMockID = Self.sanitizeIdentifier(rawMockID)
            ?? "mock-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased())"

        let title = TickerInteractionRuntime.nonEmptyString(rawDictionary["title"])
        let prompt = TickerInteractionRuntime.nonEmptyString(rawDictionary["prompt"])
            ?? TickerInteractionRuntime.nonEmptyString(rawDictionary["instructions"])
        let allowPins = TickerInteractionRuntime.parseBool(rawDictionary["allow_pins"])
            ?? TickerInteractionRuntime.parseBool(rawDictionary["allowPins"])
            ?? true

        let viewport = Self.parseViewport(from: rawDictionary)
        let rawVariants = try Self.extractRawVariants(from: rawDictionary)

        guard rawVariants.count >= Self.minVariants else {
            throw TickerVisualMockError.emptyVariants
        }
        guard rawVariants.count <= Self.maxVariants else {
            throw TickerVisualMockError.tooManyVariants(count: rawVariants.count, max: Self.maxVariants)
        }

        let defaultLetters = ["a", "b", "c", "d"]
        var seenIDs: Set<String> = []
        var parsedVariants: [TickerParsedVisualMockVariant] = []
        parsedVariants.reserveCapacity(rawVariants.count)

        for (index, variantDict) in rawVariants.enumerated() {
            let fallbackID = index < defaultLetters.count ? defaultLetters[index] : "variant_\(index + 1)"
            let rawID = TickerInteractionRuntime.nonEmptyString(variantDict["id"]) ?? fallbackID
            let validatedID = try Self.validateVariantID(rawID)
            let dedupeKey = validatedID.lowercased()
            guard seenIDs.insert(dedupeKey).inserted else {
                throw TickerVisualMockError.duplicateVariantID(validatedID)
            }

            let label = TickerInteractionRuntime.nonEmptyString(variantDict["label"])
                ?? TickerInteractionRuntime.nonEmptyString(variantDict["title"])
                ?? TickerInteractionRuntime.nonEmptyString(variantDict["name"])
                ?? "Variant \(validatedID.uppercased())"
            let notes = TickerInteractionRuntime.nonEmptyString(variantDict["notes"])
                ?? TickerInteractionRuntime.nonEmptyString(variantDict["caption"])
                ?? TickerInteractionRuntime.nonEmptyString(variantDict["description"])

            let payload = try ingestVariantPayload(
                from: variantDict,
                mockID: safeMockID,
                variantID: validatedID
            )

            parsedVariants.append(
                TickerParsedVisualMockVariant(
                    id: validatedID,
                    label: label,
                    notes: notes,
                    payload: payload
                )
            )
        }

        let requestedDefault = TickerInteractionRuntime.nonEmptyString(rawDictionary["default_variant_id"])
            ?? TickerInteractionRuntime.nonEmptyString(rawDictionary["defaultVariantId"])
            ?? TickerInteractionRuntime.nonEmptyString(rawDictionary["active_variant_id"])
        let defaultVariantID: String
        if let requestedDefault,
           let matched = parsedVariants.first(where: { $0.id.caseInsensitiveCompare(requestedDefault) == .orderedSame }) {
            defaultVariantID = matched.id
        } else {
            defaultVariantID = parsedVariants[0].id
        }

        return TickerParsedVisualMock(
            mockID: safeMockID,
            title: title,
            prompt: prompt,
            viewport: viewport,
            defaultVariantID: defaultVariantID,
            allowPins: allowPins,
            variants: parsedVariants
        )
    }

    /// Removes stored mock asset files for a specific mock ID (safe no-op if absent).
    public func removeAssets(forMockID mockID: String) throws {
        guard let safeMockID = Self.sanitizeIdentifier(mockID) else { return }
        let targetDir = assetsDirectory.appendingPathComponent(safeMockID, isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: targetDir.path) else { return }
        var info = stat()
        guard lstat(targetDir.path, &info) == 0 else { return }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { return }
        try fm.removeItem(at: targetDir)
    }

    // MARK: - Magic Byte Inspection

    public static func detectAssetFormat(from data: Data) -> TickerParsedVisualMockAssetFormat? {
        guard !data.isEmpty else { return nil }
        let prefix = [UInt8](data.prefix(16))

        // PNG: 89 50 4E 47
        if prefix.count >= 4,
           prefix[0] == 0x89, prefix[1] == 0x50, prefix[2] == 0x4E, prefix[3] == 0x47 {
            return .png
        }

        // JPEG: FF D8 FF
        if prefix.count >= 3,
           prefix[0] == 0xFF, prefix[1] == 0xD8, prefix[2] == 0xFF {
            return .jpeg
        }

        // WebP: RIFF....WEBP
        if prefix.count >= 12,
           prefix[0] == 0x52, prefix[1] == 0x49, prefix[2] == 0x46, prefix[3] == 0x46,
           prefix[8] == 0x57, prefix[9] == 0x45, prefix[10] == 0x42, prefix[11] == 0x50 {
            return .webp
        }

        // SVG: UTF-8 XML/SVG starting with <svg after optional XML declaration / comments / DOCTYPE
        if looksLikeSVG(data) {
            return .svg
        }

        return nil
    }

    public static func looksLikeSVG(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        // Inspect the leading 8 KB (or full data if smaller) and reject binary NULs.
        let sample = data.prefix(8192)
        if sample.contains(0x00) { return false }
        guard let text = String(data: sample, encoding: .utf8) else { return false }
        return looksLikeSVGString(text)
    }

    public static func looksLikeSVGString(_ raw: String) -> Bool {
        var remaining = raw[...]
        if remaining.first == "\u{FEFF}" {
            remaining = remaining.dropFirst()
        }

        while true {
            remaining = remaining.drop(while: { $0.isWhitespace })
            if remaining.hasPrefix("<?") {
                guard let endRange = remaining.range(of: "?>") else { return false }
                remaining = remaining[endRange.upperBound...]
            } else if remaining.hasPrefix("<!--") {
                guard let endRange = remaining.range(of: "-->") else { return false }
                remaining = remaining[endRange.upperBound...]
            } else if remaining.prefix(9).lowercased() == "<!doctype" {
                guard let gt = remaining.firstIndex(of: ">") else { return false }
                remaining = remaining[remaining.index(after: gt)...]
            } else {
                break
            }
        }

        let lower = remaining.prefix(5).lowercased()
        guard lower.hasPrefix("<svg") else { return false }
        if remaining.count == 4 { return false }
        let nextIndex = remaining.index(remaining.startIndex, offsetBy: 4)
        let nextChar = remaining[nextIndex]
        return nextChar.isWhitespace || nextChar == ">" || nextChar == "/"
    }

    // MARK: - MCP / REST JSON Schema Helpers

    public static func visualMockMCPSchema() -> [String: Any] {
        [
            "type": "object",
            "description": "Interactive visual mock rendered natively inside the MiniBox Radar card (offline sandboxed HTML/SVG/image canvas with 1..4 A/B/C/D variants and numbered pin comments).",
            "properties": [
                "title": ["type": "string", "description": "Optional visual review title shown above the canvas."],
                "prompt": ["type": "string", "description": "Optional review question or focus instructions for the human reviewer."],
                "default_variant_id": ["type": "string", "description": "Optional variant id selected initially (defaults to the first variant)."],
                "allow_pins": ["type": "boolean", "description": "Enable clickable numbered pin comments (#1, #2, #3) with normalized x_pct/y_pct coordinates (default true)."],
                "viewport": [
                    "type": "object",
                    "description": "Logical mock viewport clamped to 240..1920 width and 180..1400 height.",
                    "properties": [
                        "width": ["type": "integer", "minimum": TickerParsedVisualMockViewport.minWidth, "maximum": TickerParsedVisualMockViewport.maxWidth],
                        "height": ["type": "integer", "minimum": TickerParsedVisualMockViewport.minHeight, "maximum": TickerParsedVisualMockViewport.maxHeight]
                    ]
                ],
                "variants": [
                    "type": "array",
                    "description": "1 to 4 unique variants (A/B/C/D). Each variant supplies exactly one of html (<=256 KB), svg (<=256 KB), image_base64 (<=10 MB PNG/JPEG/WebP), or local file_path (<=10 MB PNG/JPEG/WebP or <=256 KB SVG).",
                    "minItems": minVariants,
                    "maxItems": maxVariants,
                    "items": [
                        "type": "object",
                        "properties": [
                            "id": ["type": "string", "description": "Unique variant identifier (e.g. 'a', 'b', 'c')."],
                            "label": ["type": "string", "description": "Human-readable variant tab label (e.g. 'Variant A')."],
                            "notes": ["type": "string", "description": "Optional short design notes for this variant."],
                            "html": ["type": "string", "description": "Self-contained inline HTML document/fragment (<= 256 KB UTF-8, rendered offline sandboxed)."],
                            "svg": ["type": "string", "description": "Inline <svg> markup (<= 256 KB UTF-8)."],
                            "image_base64": ["type": "string", "description": "Base64-encoded PNG, JPEG, WebP, or SVG image (optional data: URI prefix allowed; <= 10 MB decoded)."],
                            "file_path": ["type": "string", "description": "Absolute local file path to a regular PNG, JPEG, WebP, or SVG file (no symlinks, no path traversal; ingested privately with 0600 permissions)."]
                        ]
                    ]
                ]
            ],
            "required": ["variants"]
        ]
    }

    public static func visualReviewResponseSchema() -> [String: Any] {
        [
            "type": "object",
            "description": "Structured visual mock feedback returned on human response.",
            "properties": [
                "selected_variant_id": [
                    "type": "string",
                    "description": "The variant id active or chosen by the human reviewer."
                ],
                "visual_pins": [
                    "type": "array",
                    "description": "Numbered pin comments (#1, #2, #3) placed on the visual mock canvas.",
                    "items": [
                        "type": "object",
                        "properties": [
                            "id": ["type": "string"],
                            "number": ["type": "integer", "minimum": 1],
                            "variant_id": ["type": "string"],
                            "x_pct": ["type": "number", "minimum": 0.0, "maximum": 1.0],
                            "y_pct": ["type": "number", "minimum": 0.0, "maximum": 1.0],
                            "comment": ["type": "string"],
                            "created_at": ["type": "string"]
                        ],
                        "required": ["number", "variant_id", "x_pct", "y_pct", "comment"]
                    ]
                ]
            ]
        ]
    }

    // MARK: - Private Ingestion Helpers

    private static func extractRawVariants(from dict: [String: Any]) throws -> [[String: Any]] {
        if let rawAny = dict["variants"] {
            guard let array = rawAny as? [Any] else {
                throw TickerVisualMockError.invalidPayload("'variants' must be an array of variant objects.")
            }
            var result: [[String: Any]] = []
            result.reserveCapacity(array.count)
            for element in array {
                guard let item = element as? [String: Any] else {
                    throw TickerVisualMockError.invalidPayload("Every item in 'variants' must be a JSON object.")
                }
                result.append(item)
            }
            return result
        }

        // Single-variant shorthand when top-level html/svg/image_base64/file_path is provided directly.
        let hasDirectContent = dict["html"] != nil
            || dict["svg"] != nil
            || dict["image_base64"] != nil
            || dict["file_path"] != nil
            || dict["image_file"] != nil
        guard hasDirectContent else {
            throw TickerVisualMockError.emptyVariants
        }
        return [dict]
    }

    private static func parseViewport(from dict: [String: Any]) -> TickerParsedVisualMockViewport {
        let viewportDict = dict["viewport"] as? [String: Any]
        let width = parseInt(viewportDict?["width"])
            ?? parseInt(dict["viewport_width"])
            ?? parseInt(dict["width"])
            ?? TickerParsedVisualMockViewport.defaultWidth
        let height = parseInt(viewportDict?["height"])
            ?? parseInt(dict["viewport_height"])
            ?? parseInt(dict["height"])
            ?? TickerParsedVisualMockViewport.defaultHeight
        return TickerParsedVisualMockViewport(width: width, height: height)
    }

    private static func parseInt(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let d = raw as? Double, d.isFinite { return Int(d.rounded()) }
        if let n = raw as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? Int(d.rounded()) : nil
        }
        if let s = raw as? String, let d = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)), d.isFinite {
            return Int(d.rounded())
        }
        return nil
    }

    private static func validateVariantID(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 48,
              trimmed != ".",
              trimmed != "..",
              !trimmed.hasPrefix("."),
              !trimmed.contains(".."),
              trimmed.wholeMatch(of: /^[A-Za-z0-9][A-Za-z0-9._-]{0,47}$/) != nil else {
            throw TickerVisualMockError.invalidVariantID(raw)
        }
        return trimmed
    }

    private static func sanitizeIdentifier(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var out = ""
        out.reserveCapacity(min(trimmed.count, 64))
        for ch in trimmed {
            if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == ".") {
                out.append(ch)
            } else {
                out.append("_")
            }
            if out.count >= 64 { break }
        }
        while out.hasPrefix(".") {
            out.removeFirst()
        }
        out = out.replacingOccurrences(of: "..", with: "_")
        guard !out.isEmpty, out != ".", out != ".." else { return nil }
        return out
    }

    private func ingestVariantPayload(
        from dict: [String: Any],
        mockID: String,
        variantID: String
    ) throws -> TickerParsedVisualMockPayload {
        let rawHTML = TickerInteractionRuntime.nonEmptyString(dict["html"])
        let rawSVG = TickerInteractionRuntime.nonEmptyString(dict["svg"])
        let rawBase64 = TickerInteractionRuntime.nonEmptyString(dict["image_base64"])
            ?? TickerInteractionRuntime.nonEmptyString(dict["imageBase64"])
        let rawFilePath = TickerInteractionRuntime.nonEmptyString(dict["file_path"])
            ?? TickerInteractionRuntime.nonEmptyString(dict["filePath"])
            ?? TickerInteractionRuntime.nonEmptyString(dict["image_file"])
            ?? TickerInteractionRuntime.nonEmptyString(dict["imageFile"])

        let presentSources = [rawHTML != nil, rawSVG != nil, rawBase64 != nil, rawFilePath != nil].filter { $0 }.count
        if presentSources == 0 {
            throw TickerVisualMockError.missingVariantContent(variantID: variantID)
        }
        if presentSources > 1 {
            throw TickerVisualMockError.ambiguousVariantContent(variantID: variantID)
        }

        if let html = rawHTML {
            let byteCount = html.utf8.count
            guard byteCount <= Self.maxMarkupBytes else {
                throw TickerVisualMockError.markupTooLarge(
                    variantID: variantID,
                    byteCount: byteCount,
                    limit: Self.maxMarkupBytes
                )
            }
            return .html(html)
        }

        if let svg = rawSVG {
            let byteCount = svg.utf8.count
            guard byteCount <= Self.maxMarkupBytes else {
                throw TickerVisualMockError.markupTooLarge(
                    variantID: variantID,
                    byteCount: byteCount,
                    limit: Self.maxMarkupBytes
                )
            }
            guard Self.looksLikeSVGString(svg) else {
                throw TickerVisualMockError.invalidSVGMarkup(variantID: variantID)
            }
            return .svg(svg)
        }

        if let base64Input = rawBase64 {
            return try ingestBase64Image(base64Input, variantID: variantID)
        }

        if let filePath = rawFilePath {
            return try ingestLocalImageFile(filePath, mockID: mockID, variantID: variantID)
        }

        throw TickerVisualMockError.missingVariantContent(variantID: variantID)
    }

    private func ingestBase64Image(
        _ rawInput: String,
        variantID: String
    ) throws -> TickerParsedVisualMockPayload {
        var payloadString = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip optional data URI prefix (`data:image/png;base64,...`).
        if payloadString.lowercased().hasPrefix("data:") {
            guard let commaIndex = payloadString.firstIndex(of: ",") else {
                throw TickerVisualMockError.invalidBase64(variantID: variantID)
            }
            let header = payloadString[..<commaIndex].lowercased()
            guard header.contains(";base64") else {
                throw TickerVisualMockError.invalidBase64(variantID: variantID)
            }
            payloadString = String(payloadString[payloadString.index(after: commaIndex)...])
        }

        // Remove ASCII whitespace only; reject corrupt non-base64 characters.
        let compact = String(payloadString.unicodeScalars.filter { scalar in
            scalar != " " && scalar != "\n" && scalar != "\r" && scalar != "\t"
        })
        guard !compact.isEmpty else {
            throw TickerVisualMockError.invalidBase64(variantID: variantID)
        }

        // Pre-check approximate decoded size before allocating full Data.
        let estimatedBytes = (compact.utf8.count * 3) / 4
        if estimatedBytes > Self.maxImageBytes + 4 {
            throw TickerVisualMockError.imageTooLarge(
                variantID: variantID,
                byteCount: estimatedBytes,
                limit: Self.maxImageBytes
            )
        }

        guard let decoded = Data(base64Encoded: compact), !decoded.isEmpty else {
            throw TickerVisualMockError.invalidBase64(variantID: variantID)
        }

        guard let format = Self.detectAssetFormat(from: decoded) else {
            throw TickerVisualMockError.unsupportedMagicBytes(variantID: variantID)
        }

        if format == .svg {
            guard decoded.count <= Self.maxMarkupBytes else {
                throw TickerVisualMockError.markupTooLarge(
                    variantID: variantID,
                    byteCount: decoded.count,
                    limit: Self.maxMarkupBytes
                )
            }
        } else {
            guard decoded.count <= Self.maxImageBytes else {
                throw TickerVisualMockError.imageTooLarge(
                    variantID: variantID,
                    byteCount: decoded.count,
                    limit: Self.maxImageBytes
                )
            }
        }

        return .imageBase64(
            dataBase64: decoded.base64EncodedString(),
            format: format,
            byteCount: decoded.count
        )
    }

    private func ingestLocalImageFile(
        _ rawPath: String,
        mockID: String,
        variantID: String
    ) throws -> TickerParsedVisualMockPayload {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\0") else {
            throw TickerVisualMockError.invalidFilePath(variantID: variantID, path: rawPath)
        }

        // Reject path traversal components before any expansion or resolution.
        let rawSegments = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        if rawSegments.contains(where: { $0 == ".." }) || trimmed.contains("\\") {
            throw TickerVisualMockError.pathTraversalRejected(variantID: variantID, path: rawPath)
        }

        let expandedPath: String
        if trimmed == "~" || trimmed.hasPrefix("~/") {
            expandedPath = (trimmed as NSString).expandingTildeInPath
        } else {
            expandedPath = trimmed
        }

        guard expandedPath.hasPrefix("/") else {
            throw TickerVisualMockError.invalidFilePath(variantID: variantID, path: rawPath)
        }

        // Check leaf lstat first so broken or active leaf symlinks are explicitly flagged as symlinkRejected.
        var leafInfo = stat()
        if lstat(expandedPath, &leafInfo) == 0 {
            if (leafInfo.st_mode & S_IFMT) == S_IFLNK {
                throw TickerVisualMockError.symlinkRejected(variantID: variantID, path: rawPath)
            }
            guard (leafInfo.st_mode & S_IFMT) == S_IFREG else {
                throw TickerVisualMockError.unreadableFile(variantID: variantID, path: rawPath)
            }
        } else if errno == ELOOP {
            throw TickerVisualMockError.symlinkRejected(variantID: variantID, path: rawPath)
        } else {
            throw TickerVisualMockError.unreadableFile(variantID: variantID, path: rawPath)
        }

        // Canonicalize symlinks via resolvingSymlinksInPath() and detect any non-system symlink redirection.
        let inputURL = URL(fileURLWithPath: expandedPath).standardizedFileURL
        let resolvedURL = inputURL.resolvingSymlinksInPath()
        let normalizedInput = Self.normalizeMacOSSystemSymlinkPrefix(inputURL.path)
        let normalizedResolved = Self.normalizeMacOSSystemSymlinkPrefix(resolvedURL.path)
        guard normalizedInput == normalizedResolved else {
            throw TickerVisualMockError.symlinkRejected(variantID: variantID, path: rawPath)
        }

        // Open canonical file without following symlinks and verify regular file + size cap.
        let fd = open(resolvedURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ELOOP {
                throw TickerVisualMockError.symlinkRejected(variantID: variantID, path: rawPath)
            }
            throw TickerVisualMockError.unreadableFile(variantID: variantID, path: rawPath)
        }
        defer { close(fd) }

        var fdInfo = stat()
        guard fstat(fd, &fdInfo) == 0, (fdInfo.st_mode & S_IFMT) == S_IFREG else {
            throw TickerVisualMockError.unreadableFile(variantID: variantID, path: rawPath)
        }

        let declaredSize = Int(fdInfo.st_size)
        if declaredSize > Self.maxImageBytes {
            throw TickerVisualMockError.imageTooLarge(
                variantID: variantID,
                byteCount: declaredSize,
                limit: Self.maxImageBytes
            )
        }

        let data = try Self.readBoundedBytes(
            from: fd,
            maxBytes: Self.maxImageBytes,
            variantID: variantID,
            path: rawPath
        )
        guard !data.isEmpty else {
            throw TickerVisualMockError.unsupportedMagicBytes(variantID: variantID)
        }

        guard let format = Self.detectAssetFormat(from: data) else {
            throw TickerVisualMockError.unsupportedMagicBytes(variantID: variantID)
        }

        if format == .svg, data.count > Self.maxMarkupBytes {
            throw TickerVisualMockError.markupTooLarge(
                variantID: variantID,
                byteCount: data.count,
                limit: Self.maxMarkupBytes
            )
        }

        let storedURL = try persistAssetSecurely(
            data: data,
            mockID: mockID,
            variantID: variantID,
            fileExtension: format.fileExtension
        )

        return .imageFile(
            storedPath: storedURL.path,
            format: format,
            byteCount: data.count,
            originalFilename: resolvedURL.lastPathComponent
        )
    }

    private static func normalizeMacOSSystemSymlinkPrefix(_ path: String) -> String {
        for alias in ["/var", "/tmp", "/etc"] {
            if path == alias {
                return "/private" + alias
            }
            if path.hasPrefix(alias + "/") {
                return "/private" + path
            }
        }
        return path
    }

    private static func readBoundedBytes(
        from fd: Int32,
        maxBytes: Int,
        variantID: String,
        path: String
    ) throws -> Data {
        var result = Data()
        let chunkSize = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        while true {
            let bytesRead = read(fd, &buffer, chunkSize)
            if bytesRead < 0 {
                if errno == EINTR { continue }
                throw TickerVisualMockError.unreadableFile(variantID: variantID, path: path)
            }
            if bytesRead == 0 {
                break
            }
            if result.count + bytesRead > maxBytes {
                throw TickerVisualMockError.imageTooLarge(
                    variantID: variantID,
                    byteCount: result.count + bytesRead,
                    limit: maxBytes
                )
            }
            result.append(contentsOf: buffer[0..<bytesRead])
        }
        return result
    }

    private func persistAssetSecurely(
        data: Data,
        mockID: String,
        variantID: String,
        fileExtension: String
    ) throws -> URL {
        let fm = FileManager.default
        let targetDir = assetsDirectory.appendingPathComponent(mockID, isDirectory: true)
        do {
            try fm.createDirectory(
                at: targetDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw TickerVisualMockError.storageFailed(variantID: variantID, reason: error.localizedDescription)
        }

        let dirFD = open(targetDir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dirFD >= 0 else {
            throw TickerVisualMockError.storageFailed(
                variantID: variantID,
                reason: "Unable to open asset storage directory safely (errno \(errno))."
            )
        }
        defer { close(dirFD) }

        let finalFilename = "\(variantID).\(fileExtension)"
        let tempFilename = ".\(UUID().uuidString).tmp"
        let outFD = openat(
            dirFD,
            tempFilename,
            O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
            0o600
        )
        guard outFD >= 0 else {
            throw TickerVisualMockError.storageFailed(
                variantID: variantID,
                reason: "Unable to create temporary asset file (errno \(errno))."
            )
        }
        defer { unlinkat(dirFD, tempFilename, 0) }

        // Enforce strict 0600 permissions regardless of process umask.
        guard fchmod(outFD, 0o600) == 0 else {
            close(outFD)
            throw TickerVisualMockError.storageFailed(
                variantID: variantID,
                reason: "Unable to set 0600 permissions on stored asset (errno \(errno))."
            )
        }

        do {
            let handle = FileHandle(fileDescriptor: outFD, closeOnDealloc: true)
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            throw TickerVisualMockError.storageFailed(variantID: variantID, reason: error.localizedDescription)
        }

        guard renameat(dirFD, tempFilename, dirFD, finalFilename) == 0 else {
            throw TickerVisualMockError.storageFailed(
                variantID: variantID,
                reason: "Unable to atomically place stored asset (errno \(errno))."
            )
        }

        return targetDir.appendingPathComponent(finalFilename, isDirectory: false)
    }
}
