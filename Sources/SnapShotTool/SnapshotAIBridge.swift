import AppKit
import CoreGraphics
import Foundation
import MiniBoxCore
import Vision

// MARK: - Shared On-Device Vision OCR Model

/// A single recognized text span mapped into top-left `logicalBounds` display coordinates.
public struct SnapshotOCRLine: Equatable, Sendable {
    public let text: String
    public let rect: CGRect
    public let confidence: Float

    public init(text: String, rect: CGRect, confidence: Float = 1.0) {
        self.text = text
        self.rect = rect
        self.confidence = confidence
    }
}

/// Fast on-device Apple Vision OCR engine with accurate top-left logical coordinate mapping.
public enum SnapshotOCREngine: Sendable {
    public static let defaultLanguages = ["pt-BR", "en-US"]

    /// Crops `cgImage` to `selectionRect`, runs on-device `VNRecognizeTextRequest` with `["pt-BR", "en-US"]`,
    /// converts bounding boxes into `logicalBounds` top-left coordinates, and sorts in reading order.
    public static func recognizeLines(
        in cgImage: CGImage,
        logicalBounds: CGRect,
        selectionRect: CGRect,
        accurate: Bool = true
    ) async -> [SnapshotOCRLine] {
        guard logicalBounds.width > 0, logicalBounds.height > 0,
              cgImage.width > 0, cgImage.height > 0 else {
            return []
        }

        let clamped = selectionRect.standardized.intersection(logicalBounds)
        guard !clamped.isNull, clamped.width >= 2, clamped.height >= 2 else {
            return []
        }

        let scaleX = CGFloat(cgImage.width) / logicalBounds.width
        let scaleY = CGFloat(cgImage.height) / logicalBounds.height
        let imageBounds = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)

        let rawPixelCrop = CGRect(
            x: ((clamped.minX - logicalBounds.minX) * scaleX).rounded(.down),
            y: ((clamped.minY - logicalBounds.minY) * scaleY).rounded(.down),
            width: max(1, (clamped.width * scaleX).rounded(.up)),
            height: max(1, (clamped.height * scaleY).rounded(.up))
        )
        let pixelCrop = rawPixelCrop.intersection(imageBounds)
        guard !pixelCrop.isNull, pixelCrop.width >= 2, pixelCrop.height >= 2,
              let cropped = cgImage.cropping(to: pixelCrop) else {
            return []
        }

        let cropLogicalRect = CGRect(
            x: logicalBounds.minX + pixelCrop.minX / scaleX,
            y: logicalBounds.minY + pixelCrop.minY / scaleY,
            width: pixelCrop.width / scaleX,
            height: pixelCrop.height / scaleY
        )

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = accurate ? .accurate : .fast
                request.recognitionLanguages = Self.defaultLanguages
                request.usesLanguageCorrection = accurate

                let handler = VNImageRequestHandler(cgImage: cropped, orientation: .up, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    continuation.resume(returning: [])
                    return
                }

                guard let observations = request.results, !observations.isEmpty else {
                    continuation.resume(returning: [])
                    return
                }

                var lines: [SnapshotOCRLine] = []
                lines.reserveCapacity(observations.count)

                for observation in observations {
                    guard let candidate = observation.topCandidates(1).first else { continue }
                    let cleaned = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleaned.isEmpty else { continue }

                    let logicalRect = Self.convertVisionBoundingBox(
                        observation.boundingBox,
                        cropLogicalRect: cropLogicalRect
                    )
                    lines.append(SnapshotOCRLine(
                        text: cleaned,
                        rect: logicalRect,
                        confidence: candidate.confidence
                    ))
                }

                continuation.resume(returning: Self.sortReadingOrder(lines))
            }
        }
    }

    /// Converts a bottom-left normalized Vision bounding box into top-left `cropLogicalRect` coordinates.
    public static func convertVisionBoundingBox(
        _ normalizedBox: CGRect,
        cropLogicalRect: CGRect
    ) -> CGRect {
        CGRect(
            x: cropLogicalRect.minX + normalizedBox.minX * cropLogicalRect.width,
            y: cropLogicalRect.minY + (1.0 - normalizedBox.maxY) * cropLogicalRect.height,
            width: normalizedBox.width * cropLogicalRect.width,
            height: normalizedBox.height * cropLogicalRect.height
        )
    }

    /// Deterministically sorts OCR spans in reading order (visual rows top-to-bottom, left-to-right).
    public static func sortReadingOrder(_ lines: [SnapshotOCRLine]) -> [SnapshotOCRLine] {
        let rows = groupIntoVisualRows(lines)
        return rows.flatMap(\.lines)
    }

    // MARK: - Internal Row Grouping

    struct VisualRow: Sendable {
        var lines: [SnapshotOCRLine]
        var minY: CGFloat
        var maxY: CGFloat
        var minX: CGFloat
        var maxX: CGFloat

        var midY: CGFloat { (minY + maxY) / 2 }
        var avgHeight: CGFloat {
            guard !lines.isEmpty else { return 0 }
            let sum = lines.reduce(CGFloat(0)) { $0 + max(1, $1.rect.height) }
            return sum / CGFloat(lines.count)
        }
    }

    static func medianLineHeight(of lines: [SnapshotOCRLine]) -> CGFloat {
        let heights = lines.map(\.rect.height).filter { $0 > 0.5 }.sorted()
        guard !heights.isEmpty else { return 14.0 }
        let mid = heights.count / 2
        if heights.count % 2 == 1 {
            return heights[mid]
        }
        return (heights[mid - 1] + heights[mid]) / 2
    }

    static func groupIntoVisualRows(_ lines: [SnapshotOCRLine]) -> [VisualRow] {
        let nonEmpty = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !nonEmpty.isEmpty else { return [] }

        let medianH = medianLineHeight(of: nonEmpty)
        let yTolerance = max(4.0, medianH * 0.52)

        let byY = nonEmpty.sorted { lhs, rhs in
            if abs(lhs.rect.midY - rhs.rect.midY) > 0.001 {
                return lhs.rect.midY < rhs.rect.midY
            }
            return lhs.rect.minX < rhs.rect.minX
        }

        var rows: [VisualRow] = []

        for line in byY {
            let lineRect = line.rect.standardized
            var bestIndex: Int?
            var bestDelta = CGFloat.greatestFiniteMagnitude

            for idx in rows.indices {
                let row = rows[idx]
                let centerDelta = abs(lineRect.midY - row.midY)
                let overlapTop = max(lineRect.minY, row.minY)
                let overlapBottom = min(lineRect.maxY, row.maxY)
                let overlap = max(0, overlapBottom - overlapTop)
                let minH = max(1, min(lineRect.height, row.avgHeight))
                let overlapRatio = overlap / minH

                if centerDelta <= yTolerance || overlapRatio >= 0.48 {
                    if centerDelta < bestDelta {
                        bestDelta = centerDelta
                        bestIndex = idx
                    }
                }
            }

            if let idx = bestIndex {
                rows[idx].lines.append(line)
                rows[idx].minY = min(rows[idx].minY, lineRect.minY)
                rows[idx].maxY = max(rows[idx].maxY, lineRect.maxY)
                rows[idx].minX = min(rows[idx].minX, lineRect.minX)
                rows[idx].maxX = max(rows[idx].maxX, lineRect.maxX)
            } else {
                rows.append(VisualRow(
                    lines: [line],
                    minY: lineRect.minY,
                    maxY: lineRect.maxY,
                    minX: lineRect.minX,
                    maxX: lineRect.maxX
                ))
            }
        }

        for idx in rows.indices {
            rows[idx].lines.sort { lhs, rhs in
                if abs(lhs.rect.minX - rhs.rect.minX) > 0.001 {
                    return lhs.rect.minX < rhs.rect.minX
                }
                return lhs.rect.minY < rhs.rect.minY
            }
        }

        rows.sort { lhs, rhs in
            if abs(lhs.midY - rhs.midY) > 0.001 {
                return lhs.midY < rhs.midY
            }
            return lhs.minX < rhs.minX
        }

        return rows
    }
}

// MARK: - 2c: 1-Click Structured Extract (Texto / Tabela Markdown / Bloco de Código)

public enum SnapshotExtractMode: String, CaseIterable, Identifiable, Sendable {
    case text
    case tableMarkdown
    case codeBlock

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .text: return "Texto limpo"
        case .tableMarkdown: return "Tabela Markdown"
        case .codeBlock: return "Bloco de código"
        }
    }

    public var label: String { title }

    public var symbolName: String {
        switch self {
        case .text: return "doc.plaintext"
        case .tableMarkdown: return "tablecells"
        case .codeBlock: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

public struct SnapshotExtractResult: Equatable, Sendable {
    public let mode: SnapshotExtractMode
    public let output: String
    public let lineCount: Int
    public let usedVisionModel: Bool

    public init(
        mode: SnapshotExtractMode,
        output: String,
        lineCount: Int,
        usedVisionModel: Bool = false
    ) {
        self.mode = mode
        self.output = output
        self.lineCount = lineCount
        self.usedVisionModel = usedVisionModel
    }
}

public enum SnapshotStructuredExtractor: Sendable {
    public typealias VisionRefiner = @Sendable (Data, SnapshotExtractMode, String) async -> String?

    /// Deterministic 0-network Apple Vision reconstructor for text, GFM tables, and fenced code blocks.
    public static func extract(
        lines: [SnapshotOCRLine],
        mode: SnapshotExtractMode
    ) -> SnapshotExtractResult {
        extractDeterministic(lines: lines, mode: mode)
    }

    private static func extractDeterministic(
        lines: [SnapshotOCRLine],
        mode: SnapshotExtractMode
    ) -> SnapshotExtractResult {
        switch mode {
        case .text:
            return extractCleanText(from: lines)
        case .tableMarkdown:
            return extractMarkdownTable(from: lines)
        case .codeBlock:
            return extractCodeBlock(from: lines)
        }
    }

    /// Runs the deterministic Vision reconstructor immediately and optionally refines via a local
    /// Vision-LLM hook with a strict timeout, always keeping the deterministic output as fallback.
    public static func extract(
        lines: [SnapshotOCRLine],
        mode: SnapshotExtractMode,
        imagePNGData: Data?,
        refinerTimeoutSeconds: TimeInterval = 4.0,
        optionalVisionRefiner: VisionRefiner?
    ) async -> SnapshotExtractResult {
        let deterministic = extractDeterministic(lines: lines, mode: mode)

        guard let refiner = optionalVisionRefiner,
              let pngData = imagePNGData,
              !pngData.isEmpty else {
            return deterministic
        }

        let boundedTimeout = max(0.05, refinerTimeoutSeconds)
        let refined = await runRefinerWithTimeout(
            timeoutSeconds: boundedTimeout,
            pngData: pngData,
            mode: mode,
            draft: deterministic.output,
            refiner: refiner
        )

        if let refined {
            let trimmed = refined.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let contentCount = max(
                    deterministic.lineCount,
                    trimmed.split(separator: "\n", omittingEmptySubsequences: true).count
                )
                return SnapshotExtractResult(
                    mode: mode,
                    output: trimmed,
                    lineCount: contentCount,
                    usedVisionModel: true
                )
            }
        }

        return deterministic
    }

    /// Convenience end-to-end extractor directly from a `CGImage` and selection rectangle.
    public static func extract(
        from cgImage: CGImage,
        logicalBounds: CGRect,
        selectionRect: CGRect,
        mode: SnapshotExtractMode,
        accurate: Bool = true,
        refinerTimeoutSeconds: TimeInterval = 4.0,
        optionalVisionRefiner: VisionRefiner? = nil
    ) async -> SnapshotExtractResult {
        let lines = await SnapshotOCREngine.recognizeLines(
            in: cgImage,
            logicalBounds: logicalBounds,
            selectionRect: selectionRect,
            accurate: accurate
        )

        var pngData: Data?
        if optionalVisionRefiner != nil,
           let cropped = AnnotationRenderer.renderComposite(
               sourceImage: cgImage,
               logicalBounds: logicalBounds,
               selectionRect: selectionRect,
               annotations: []
           ) {
            pngData = AnnotationRenderer.pngData(from: cropped)
        }

        return await extract(
            lines: lines,
            mode: mode,
            imagePNGData: pngData,
            refinerTimeoutSeconds: refinerTimeoutSeconds,
            optionalVisionRefiner: optionalVisionRefiner
        )
    }

    // MARK: - Clean Text Extraction

    private static func extractCleanText(from lines: [SnapshotOCRLine]) -> SnapshotExtractResult {
        let rows = SnapshotOCREngine.groupIntoVisualRows(lines)
        guard !rows.isEmpty else {
            return SnapshotExtractResult(mode: .text, output: "", lineCount: 0, usedVisionModel: false)
        }

        let medianH = SnapshotOCREngine.medianLineHeight(of: lines)
        var renderedRows: [(text: String, row: SnapshotOCREngine.VisualRow)] = []
        renderedRows.reserveCapacity(rows.count)

        for row in rows {
            let joined = row.lines
                .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !joined.isEmpty {
                renderedRows.append((joined, row))
            }
        }

        guard !renderedRows.isEmpty else {
            return SnapshotExtractResult(mode: .text, output: "", lineCount: 0, usedVisionModel: false)
        }

        var output = renderedRows[0].text
        for idx in 1..<renderedRows.count {
            let prev = renderedRows[idx - 1].row
            let curr = renderedRows[idx].row
            let refHeight = max(medianH, min(prev.avgHeight, curr.avgHeight))
            let gap = curr.minY - prev.maxY
            let baselineDelta = curr.midY - prev.midY

            if gap > refHeight * 0.85 || baselineDelta > refHeight * 1.85 {
                output += "\n\n" + renderedRows[idx].text
            } else {
                output += "\n" + renderedRows[idx].text
            }
        }

        return SnapshotExtractResult(
            mode: .text,
            output: output,
            lineCount: renderedRows.count,
            usedVisionModel: false
        )
    }

    // MARK: - Deterministic GFM Markdown Table Extraction

    private struct ColumnInterval {
        var minX: CGFloat
        var maxX: CGFloat

        var midX: CGFloat { (minX + maxX) / 2 }
    }

    private static func extractMarkdownTable(from lines: [SnapshotOCRLine]) -> SnapshotExtractResult {
        let rows = SnapshotOCREngine.groupIntoVisualRows(lines)
        guard !rows.isEmpty else {
            return SnapshotExtractResult(mode: .tableMarkdown, output: "", lineCount: 0, usedVisionModel: false)
        }

        let medianH = SnapshotOCREngine.medianLineHeight(of: lines)
        let sameCellGap = max(2.0, medianH * 0.22)

        // Step 1: Within each row, merge only immediately touching horizontal fragments.
        var mergedRows: [[SnapshotOCRLine]] = []
        mergedRows.reserveCapacity(rows.count)

        for row in rows {
            var cells: [SnapshotOCRLine] = []
            for span in row.lines {
                let text = span.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let cleanSpan = SnapshotOCRLine(text: text, rect: span.rect.standardized, confidence: span.confidence)

                if var last = cells.last,
                   cleanSpan.rect.minX - last.rect.maxX <= sameCellGap {
                    let combinedRect = last.rect.union(cleanSpan.rect)
                    last = SnapshotOCRLine(
                        text: last.text + " " + cleanSpan.text,
                        rect: combinedRect,
                        confidence: min(last.confidence, cleanSpan.confidence)
                    )
                    cells[cells.count - 1] = last
                } else {
                    cells.append(cleanSpan)
                }
            }
            if !cells.isEmpty {
                mergedRows.append(cells)
            }
        }

        guard !mergedRows.isEmpty else {
            return SnapshotExtractResult(mode: .tableMarkdown, output: "", lineCount: 0, usedVisionModel: false)
        }

        // Step 2: Build deterministic column X-intervals across all cells.
        let allCells = mergedRows.flatMap { $0 }.sorted { lhs, rhs in
            if abs(lhs.rect.minX - rhs.rect.minX) > 0.001 {
                return lhs.rect.minX < rhs.rect.minX
            }
            return lhs.rect.maxX < rhs.rect.maxX
        }

        let columnEdgeTolerance = max(2.0, medianH * 0.25)
        var columns: [ColumnInterval] = []
        for cell in allCells {
            let box = cell.rect
            var matchedIndex: Int?
            var bestScore: CGFloat = -columnEdgeTolerance

            for idx in columns.indices {
                let col = columns[idx]
                let overlap = min(box.maxX, col.maxX) - max(box.minX, col.minX)
                if overlap > bestScore {
                    bestScore = overlap
                    matchedIndex = idx
                }
            }

            if let idx = matchedIndex {
                columns[idx].minX = min(columns[idx].minX, box.minX)
                columns[idx].maxX = max(columns[idx].maxX, box.maxX)
            } else {
                columns.append(ColumnInterval(minX: box.minX, maxX: box.maxX))
                columns.sort { $0.minX < $1.minX }
            }
        }

        // Guard against any same-row cells collapsing columns that actually have distinct columns:
        let colCount = max(1, columns.count)

        // Step 3: Place each row's cells into their best-matching column without ever inventing values.
        var matrix: [[String]] = []
        matrix.reserveCapacity(mergedRows.count)

        for rowCells in mergedRows {
            var buckets = Array(repeating: [String](), count: colCount)
            for cell in rowCells {
                let colIndex = bestColumnIndex(for: cell.rect, in: columns)
                buckets[colIndex].append(escapeMarkdownCell(cell.text))
            }
            matrix.append(buckets.map { $0.joined(separator: " ") })
        }

        let header = formatMarkdownRow(matrix[0])
        let separator = "|" + Array(repeating: "---", count: colCount).joined(separator: "|") + "|"
        var mdLines = [header, separator]
        for rowIndex in 1..<matrix.count {
            mdLines.append(formatMarkdownRow(matrix[rowIndex]))
        }

        return SnapshotExtractResult(
            mode: .tableMarkdown,
            output: mdLines.joined(separator: "\n"),
            lineCount: matrix.count,
            usedVisionModel: false
        )
    }

    private static func bestColumnIndex(for rect: CGRect, in columns: [ColumnInterval]) -> Int {
        guard !columns.isEmpty else { return 0 }

        var bestOverlapIdx: Int?
        var bestOverlap: CGFloat = 0

        for idx in columns.indices {
            let col = columns[idx]
            let overlap = min(rect.maxX, col.maxX) - max(rect.minX, col.minX)
            if overlap > bestOverlap {
                bestOverlap = overlap
                bestOverlapIdx = idx
            }
        }

        if let bestOverlapIdx {
            return bestOverlapIdx
        }

        var nearestIdx = 0
        var nearestDist = CGFloat.greatestFiniteMagnitude
        for idx in columns.indices {
            let dist = abs(rect.midX - columns[idx].midX)
            if dist < nearestDist {
                nearestDist = dist
                nearestIdx = idx
            }
        }
        return nearestIdx
    }

    private static func escapeMarkdownCell(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "|", with: "\\|")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func formatMarkdownRow(_ cells: [String]) -> String {
        "| " + cells.joined(separator: " | ") + " |"
    }

    // MARK: - Indentation-Preserving Code Block Extraction

    private static func extractCodeBlock(from lines: [SnapshotOCRLine]) -> SnapshotExtractResult {
        let rows = SnapshotOCREngine.groupIntoVisualRows(lines)
        guard !rows.isEmpty else {
            return SnapshotExtractResult(mode: .codeBlock, output: "", lineCount: 0, usedVisionModel: false)
        }

        let medianH = SnapshotOCREngine.medianLineHeight(of: lines)

        // Estimate average monospace character width from non-trivial spans.
        var charWidths: [CGFloat] = []
        for row in rows {
            for span in row.lines {
                let trimmed = span.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count >= 4 && span.rect.width > 1 {
                    charWidths.append(span.rect.width / CGFloat(trimmed.count))
                }
            }
        }
        charWidths.sort()
        let estimatedCharWidth: CGFloat = {
            guard !charWidths.isEmpty else { return max(6.0, medianH * 0.58) }
            return max(4.0, charWidths[charWidths.count / 2])
        }()

        let baseMinX = rows.map(\.minX).min() ?? 0
        let rawOffsets = rows.map { max(0, $0.minX - baseMinX) }
        let maxOffset = rawOffsets.max() ?? 0
        let indentClusterTolerance = max(4.0, estimatedCharWidth * 0.9)

        // Cluster horizontal indent stops to recover exact relative indent levels.
        let sortedOffsets = rawOffsets.sorted()
        var stops: [CGFloat] = []
        for offset in sortedOffsets {
            if let last = stops.last, abs(offset - last) <= indentClusterTolerance {
                continue
            }
            stops.append(offset)
        }

        let indentUnit: CGFloat = {
            guard stops.count >= 2 else { return max(8.0, estimatedCharWidth * 2.0) }
            var deltas: [CGFloat] = []
            for idx in 1..<stops.count {
                let d = stops[idx] - stops[idx - 1]
                if d >= indentClusterTolerance {
                    deltas.append(d)
                }
            }
            if let minDelta = deltas.min() {
                return max(6.0, minDelta)
            }
            return max(8.0, estimatedCharWidth * 2.0)
        }()

        let hasGeometryIndentation = maxOffset >= indentClusterTolerance
        var codeLines: [String] = []
        codeLines.reserveCapacity(rows.count)

        for (index, row) in rows.enumerated() {
            let rowText = joinCodeRow(row.lines, charWidth: estimatedCharWidth, preserveLeadingWhitespace: !hasGeometryIndentation)
            guard !rowText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

            if hasGeometryIndentation {
                let offset = rawOffsets[index]
                let level = min(16, max(0, Int((offset / indentUnit).rounded())))
                let prefix = String(repeating: "  ", count: level)
                let cleaned = rowText.drop(while: { $0 == " " || $0 == "\t" })
                codeLines.append(prefix + String(cleaned))
            } else {
                codeLines.append(rowText)
            }
        }

        guard !codeLines.isEmpty else {
            return SnapshotExtractResult(mode: .codeBlock, output: "", lineCount: 0, usedVisionModel: false)
        }

        let rawCode = codeLines.joined(separator: "\n")
        let language = detectCodeLanguage(from: rawCode)
        let fence = rawCode.contains("```") ? "````" : "```"
        let fenced = "\(fence)\(language)\n\(rawCode)\n\(fence)"

        return SnapshotExtractResult(
            mode: .codeBlock,
            output: fenced,
            lineCount: codeLines.count,
            usedVisionModel: false
        )
    }

    private static func joinCodeRow(
        _ spans: [SnapshotOCRLine],
        charWidth: CGFloat,
        preserveLeadingWhitespace: Bool
    ) -> String {
        guard !spans.isEmpty else { return "" }
        var result = ""
        var prevMaxX: CGFloat?

        for (idx, span) in spans.enumerated() {
            let piece: String
            if idx == 0 && preserveLeadingWhitespace {
                piece = span.text.replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
            } else {
                piece = span.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !piece.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

            if let prev = prevMaxX {
                let gap = span.rect.minX - prev
                if gap > charWidth * 2.4 {
                    let spaces = min(8, max(2, Int((gap / charWidth).rounded())))
                    result += String(repeating: " ", count: spaces)
                } else {
                    result += " "
                }
            }
            result += piece
            prevMaxX = span.rect.maxX
        }
        return result
    }

    /// Deterministically identifies the likely language fence (`swift`, `json`, `python`, `bash`, `ts`, or `""`).
    public static func detectCodeLanguage(from code: String) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        // Fast exact check for valid JSON objects / arrays
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) ||
            (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")),
           let data = trimmed.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: data)) != nil {
            return "json"
        }

        let scores: [(lang: String, score: Int)] = [
            ("json", scoreJSON(trimmed)),
            ("swift", scoreSwift(trimmed)),
            ("ts", scoreTypeScript(trimmed)),
            ("python", scorePython(trimmed)),
            ("bash", scoreBash(trimmed))
        ]

        let best = scores.max { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score < rhs.score }
            return lhs.lang > rhs.lang
        }

        guard let best, best.score >= 2 else { return "" }
        return best.lang
    }

    private static func matchesRegex(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    private static func scoreJSON(_ text: String) -> Int {
        var score = 0
        if matchesRegex(#"^\s*[\{\[]"#, in: text) { score += 1 }
        if matchesRegex(#""[^"\n]+"\s*:"#, in: text) { score += 2 }
        if matchesRegex(#"\b(func|def|const|let|var|import|class)\b"#, in: text) { score -= 4 }
        return score
    }

    private static func scoreSwift(_ text: String) -> Int {
        var score = 0
        if matchesRegex(#"\bfunc\s+[A-Za-z_]\w*\s*\("#, in: text) { score += 3 }
        if matchesRegex(#"\b(struct|enum|protocol|actor)\s+[A-Z]\w*"#, in: text) { score += 2 }
        if matchesRegex(#"\bguard\s+.+\s+else\b"#, in: text) { score += 3 }
        if matchesRegex(#"@(MainActor|Observable|State|Published|Sendable|Test)\b"#, in: text) { score += 3 }
        if matchesRegex(#"\bimport\s+(Foundation|SwiftUI|AppKit|UIKit|Vision|CoreGraphics|Testing)\b"#, in: text) { score += 3 }
        if matchesRegex(#"\b(let|var)\s+[A-Za-z_]\w*\s*:\s*[A-Z\[]"#, in: text) { score += 1 }
        if matchesRegex(#"->\s*[A-Z\[\(]"#, in: text) { score += 2 }
        if matchesRegex(#"\bSendable\b"#, in: text) { score += 2 }
        return score
    }

    private static func scoreTypeScript(_ text: String) -> Int {
        var score = 0
        if matchesRegex(#"\binterface\s+[A-Z]\w*"#, in: text) { score += 3 }
        if matchesRegex(#"\btype\s+[A-Z]\w*\s*="#, in: text) { score += 3 }
        if matchesRegex(#"\bexport\s+(default\s+)?(const|function|class|interface|type)\b"#, in: text) { score += 3 }
        if matchesRegex(#"\bconst\s+\w+\s*:\s*(string|number|boolean|Record<|Promise<|Array<|[A-Z]\w*)"#, in: text) { score += 3 }
        if matchesRegex(#"\bimport\s+\{[^}]+\}\s+from\s+['"]"#, in: text) { score += 3 }
        if matchesRegex(#"\bconsole\.(log|warn|error)\("#, in: text) { score += 2 }
        if matchesRegex(#"=>\s*\{"#, in: text) { score += 1 }
        return score
    }

    private static func scorePython(_ text: String) -> Int {
        var score = 0
        if matchesRegex(#"(?m)^\s*(async\s+)?def\s+[A-Za-z_]\w*\s*\([^)]*\)\s*(->[^:]+)?:\s*$"#, in: text) { score += 4 }
        if matchesRegex(#"(?m)^\s*from\s+[\w.]+\s+import\s+"#, in: text) { score += 3 }
        if matchesRegex(#"\belif\b"#, in: text) { score += 2 }
        if matchesRegex(#"\bself\.\w+"#, in: text) { score += 2 }
        if matchesRegex(#"\b(None|True|False)\b"#, in: text) { score += 1 }
        if matchesRegex(#"(?m)^\s*class\s+[A-Z]\w*(\([^)]*\))?:\s*$"#, in: text) { score += 2 }
        if matchesRegex(#"\b__init__\b|\b__name__\b"#, in: text) { score += 3 }
        return score
    }

    private static func scoreBash(_ text: String) -> Int {
        var score = 0
        if matchesRegex(#"(?m)^#!/bin/(ba|z)?sh\b"#, in: text) { score += 4 }
        if matchesRegex(#"(?m)^\s*\$\s+[a-z][a-z0-9._-]*"#, in: text) { score += 2 }
        if matchesRegex(#"(?m)^\s*(export|echo|curl|git|npm|brew|swift|docker|chmod|mkdir|cd)\s+"#, in: text) { score += 2 }
        if matchesRegex(#"\|\s*(grep|awk|sed|jq|xargs|head|tail|sort|uniq)\b"#, in: text) { score += 2 }
        if matchesRegex(#"\b(fi|esac|done)\b"#, in: text) { score += 2 }
        if matchesRegex(#"\bif\s+\[\[?"#, in: text) { score += 2 }
        return score
    }

    private static func runRefinerWithTimeout(
        timeoutSeconds: TimeInterval,
        pngData: Data,
        mode: SnapshotExtractMode,
        draft: String,
        refiner: @escaping VisionRefiner
    ) async -> String? {
        await withTaskGroup(of: String?.self) { group in
            group.addTask {
                await refiner(pngData, mode, draft)
            }
            group.addTask {
                let nanos = UInt64((timeoutSeconds * 1_000_000_000).rounded())
                try? await Task.sleep(nanoseconds: nanos)
                return nil
            }

            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

// MARK: - 2d: Auto-Callout 1, 2, 3 Step-Badge Review Builder

public struct StepCalloutEntry: Equatable, Sendable {
    public let number: Int
    public let center: CGPoint
    public let nearbyText: String
    public let note: String?

    public init(
        number: Int,
        center: CGPoint,
        nearbyText: String,
        note: String? = nil
    ) {
        self.number = number
        self.center = center
        self.nearbyText = nearbyText
        self.note = note
    }
}

public struct SnapshotStepCalloutReport: Equatable, Sendable {
    public let entries: [StepCalloutEntry]
    public let markdown: String
    public let summary: String
    public let sourceContext: String

    public init(
        entries: [StepCalloutEntry],
        markdown: String,
        summary: String,
        sourceContext: String
    ) {
        self.entries = entries
        self.markdown = markdown
        self.summary = summary
        self.sourceContext = sourceContext
    }
}

public enum SnapshotStepCalloutBuilder: Sendable {
    public static let noOCRPlaceholder = "(área visual sem texto OCR)"

    public static func buildReview(
        annotations: [Annotation],
        ocrLines: [SnapshotOCRLine],
        sourceAppName: String? = nil,
        windowTitle: String? = nil,
        extraNote: String? = nil
    ) -> SnapshotStepCalloutReport {
        let context = formatSourceContext(appName: sourceAppName, windowTitle: windowTitle)
        let visibleOCR = filterUnredactedOCR(ocrLines, annotations: annotations)
        let medianH = SnapshotOCREngine.medianLineHeight(of: visibleOCR)

        struct BadgeInfo {
            let id: UUID
            let center: CGPoint
            let number: Int
            let radius: CGFloat
        }

        let badges: [BadgeInfo] = annotations.compactMap { ann in
            guard case .stepBadge(let center, let number, let radius) = ann.kind else { return nil }
            return BadgeInfo(id: ann.id, center: center, number: number, radius: radius)
        }.sorted { lhs, rhs in
            if lhs.number != rhs.number { return lhs.number < rhs.number }
            if abs(lhs.center.y - rhs.center.y) > 0.001 { return lhs.center.y < rhs.center.y }
            return lhs.center.x < rhs.center.x
        }

        guard !badges.isEmpty else {
            let summary = context.isEmpty
                ? "Revisão sem marcadores numerados"
                : "Revisão sem marcadores numerados · \(context)"
            var md = "Nenhum marcador numerado encontrado na captura."
            if !context.isEmpty {
                md = "**Contexto:** \(context)\n\n" + md
            }
            if let note = cleanNonEmpty(extraNote) {
                md += "\n\n**Nota:** \(note)"
            }
            return SnapshotStepCalloutReport(
                entries: [],
                markdown: md,
                summary: summary,
                sourceContext: context
            )
        }

        let arrows: [(id: UUID, start: CGPoint, end: CGPoint)] = annotations.compactMap { ann in
            guard case .arrow(let start, let end) = ann.kind else { return nil }
            return (ann.id, start, end)
        }

        let texts: [(id: UUID, box: CGRect, text: String)] = annotations.compactMap { ann in
            guard case .text(_, let rawText, _) = ann.kind,
                  let cleaned = cleanNonEmpty(rawText) else { return nil }
            return (ann.id, ann.boundingBox, cleaned)
        }

        var usedArrowIDs = Set<UUID>()
        var usedTextIDs = Set<UUID>()
        var entries: [StepCalloutEntry] = []
        entries.reserveCapacity(badges.count)

        for badge in badges {
            // Pair closest unpaired arrow starting near this badge.
            let arrowThreshold = max(badge.radius * 3.5, 56.0)
            var pairedArrow: (id: UUID, start: CGPoint, end: CGPoint)?
            var bestArrowDist = CGFloat.greatestFiniteMagnitude

            for arrow in arrows where !usedArrowIDs.contains(arrow.id) {
                let d = hypot(arrow.start.x - badge.center.x, arrow.start.y - badge.center.y)
                if d <= arrowThreshold && d < bestArrowDist {
                    bestArrowDist = d
                    pairedArrow = arrow
                }
            }
            if let pairedArrow {
                usedArrowIDs.insert(pairedArrow.id)
            }

            // Pair closest unpaired text annotation near this badge (or arrow start).
            let noteThreshold = max(badge.radius * 5.0, 96.0)
            var pairedNote: (id: UUID, text: String)?
            var bestNoteDist = CGFloat.greatestFiniteMagnitude

            for noteCandidate in texts where !usedTextIDs.contains(noteCandidate.id) {
                let distToBadge = distanceFromPoint(badge.center, toRect: noteCandidate.box)
                if distToBadge <= noteThreshold && distToBadge < bestNoteDist {
                    bestNoteDist = distToBadge
                    pairedNote = (noteCandidate.id, noteCandidate.text)
                }
            }
            if let pairedNote {
                usedTextIDs.insert(pairedNote.id)
            }

            let adaptiveRadius = max(badge.radius * 2.4, medianH * 2.2, 34.0)
            var matchedText = ""
            if let pairedArrow {
                matchedText = matchNearbyOCR(
                    around: pairedArrow.end,
                    directRadius: max(badge.radius, 14.0),
                    adaptiveRadius: adaptiveRadius,
                    medianHeight: medianH,
                    ocrLines: visibleOCR
                )
            }
            if matchedText.isEmpty {
                matchedText = matchNearbyOCR(
                    around: badge.center,
                    directRadius: max(badge.radius + 4.0, 14.0),
                    adaptiveRadius: adaptiveRadius,
                    medianHeight: medianH,
                    ocrLines: visibleOCR
                )
            }

            entries.append(StepCalloutEntry(
                number: badge.number,
                center: badge.center,
                nearbyText: matchedText,
                note: pairedNote?.text
            ))
        }

        let pointLabel = entries.count == 1 ? "1 ponto" : "\(entries.count) pontos"
        let summaryBase = entries.count == 1
            ? "Revisão com 1 ponto marcado"
            : "Revisão com \(entries.count) pontos marcados"
        let summary = context.isEmpty ? summaryBase : "\(summaryBase) · \(context)"

        var sections: [String] = ["### Revisão visual (\(pointLabel))"]
        if !context.isEmpty {
            sections.append("**Contexto:** \(context)")
        }

        let bullets = entries.map { entry -> String in
            let elementPart: String
            if entry.nearbyText.isEmpty {
                elementPart = noOCRPlaceholder
            } else {
                elementPart = "\"\(entry.nearbyText)\""
            }

            if let note = entry.note, !note.isEmpty {
                return "\(entry.number). **Elemento:** \(elementPart) — \(note)"
            }
            return "\(entry.number). **Elemento:** \(elementPart)"
        }
        sections.append(bullets.joined(separator: "\n"))

        if let note = cleanNonEmpty(extraNote) {
            sections.append("**Nota:** \(note)")
        }

        return SnapshotStepCalloutReport(
            entries: entries,
            markdown: sections.joined(separator: "\n\n"),
            summary: summary,
            sourceContext: context
        )
    }

    private static func matchNearbyOCR(
        around point: CGPoint,
        directRadius: CGFloat,
        adaptiveRadius: CGFloat,
        medianHeight: CGFloat,
        ocrLines: [SnapshotOCRLine]
    ) -> String {
        guard !ocrLines.isEmpty else { return "" }

        let scored: [(line: SnapshotOCRLine, dist: CGFloat)] = ocrLines.compactMap { line in
            let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let d = distanceFromPoint(point, toRect: line.rect.standardized)
            return d <= adaptiveRadius ? (line, d) : nil
        }

        guard !scored.isEmpty else { return "" }

        // Prefer OCR directly overlapping or touching the pin/tip.
        let direct = scored.filter { $0.dist <= directRadius }
        let selected: [SnapshotOCRLine]
        if !direct.isEmpty {
            selected = SnapshotOCREngine.sortReadingOrder(direct.map(\.line))
        } else {
            let minDist = scored.map(\.dist).min() ?? adaptiveRadius
            let band = minDist + max(6.0, medianHeight * 0.75)
            let nearest = scored.filter { $0.dist <= band }.map(\.line)
            selected = SnapshotOCREngine.sortReadingOrder(nearest)
        }

        return selected
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

// MARK: - 2b: Rabisco → Direct Action to AI / Veto Radar

public enum SnapshotAgentTarget: String, CaseIterable, Identifiable, Sendable {
    case localAI
    case vetoRadar

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .localAI: return "Enviar para IA local"
        case .vetoRadar: return "Enviar para Veto Radar"
        }
    }

    public var symbolName: String {
        switch self {
        case .localAI: return "sparkles"
        case .vetoRadar: return "dot.radiowaves.left.and.right"
        }
    }
}

public struct SnapshotAnnotatedBrief: Equatable, Sendable {
    public let title: String
    public let promptMarkdown: String
    public let focusedOCR: [String]
    public let stepCalloutCount: Int
    public let sourceContext: String

    public init(
        title: String,
        promptMarkdown: String,
        focusedOCR: [String],
        stepCalloutCount: Int,
        sourceContext: String
    ) {
        self.title = title
        self.promptMarkdown = promptMarkdown
        self.focusedOCR = focusedOCR
        self.stepCalloutCount = stepCalloutCount
        self.sourceContext = sourceContext
    }
}

public enum SnapshotAgentActionBuilder: Sendable {
    public static func buildBrief(
        selectionRect: CGRect,
        annotations: [Annotation],
        ocrLines: [SnapshotOCRLine],
        userInstruction: String? = nil,
        sourceAppName: String? = nil,
        windowTitle: String? = nil
    ) -> SnapshotAnnotatedBrief {
        let context = formatSourceContext(appName: sourceAppName, windowTitle: windowTitle)
        let instruction = cleanNonEmpty(userInstruction)

        let scopedOCR: [SnapshotOCRLine] = {
            let unredacted = filterUnredactedOCR(ocrLines, annotations: annotations)
            let stdSel = selectionRect.standardized
            guard stdSel.width >= 2, stdSel.height >= 2 else { return unredacted }
            let expanded = stdSel.insetBy(dx: -2, dy: -2)
            return unredacted.filter { $0.rect.standardized.intersects(expanded) }
        }()

        let sortedOCR = SnapshotOCREngine.sortReadingOrder(scopedOCR)
        let medianH = SnapshotOCREngine.medianLineHeight(of: sortedOCR)

        // Prioritize OCR inside or pointed to by user rabiscos (freehand, highlight, shapes, arrows, badges).
        var focusedLines: [SnapshotOCRLine] = []
        var focusedIDs = Set<Int>()

        for (idx, line) in sortedOCR.enumerated() {
            if isLineFocused(line, by: annotations, medianHeight: medianH) {
                focusedLines.append(line)
                focusedIDs.insert(idx)
            }
        }

        let focusedOCR = deduplicatePreservingOrder(
            focusedLines.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        )

        let remainingOCR = deduplicatePreservingOrder(
            sortedOCR.enumerated().compactMap { idx, line in
                focusedIDs.contains(idx) ? nil : line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        )

        let calloutReport = SnapshotStepCalloutBuilder.buildReview(
            annotations: annotations,
            ocrLines: sortedOCR,
            sourceAppName: sourceAppName,
            windowTitle: windowTitle,
            extraNote: nil
        )
        let stepCount = calloutReport.entries.count

        // Collect standalone text annotations not already attached to a step badge.
        let pairedNotes = Set(calloutReport.entries.compactMap(\.note))
        let standaloneNotes = deduplicatePreservingOrder(annotations.compactMap { ann -> String? in
            guard case .text(_, let raw, _) = ann.kind,
                  let cleaned = cleanNonEmpty(raw),
                  !pairedNotes.contains(cleaned) else {
                return nil
            }
            return cleaned
        })

        let title = buildBriefTitle(
            instruction: instruction,
            focusedOCR: focusedOCR,
            stepCalloutCount: stepCount,
            sourceAppName: cleanNonEmpty(sourceAppName),
            sourceContext: context
        )

        var sections: [String] = []
        if !context.isEmpty {
            sections.append("**Origem:** \(context)")
        }
        if let instruction {
            sections.append("**Instrução:** \(instruction)")
        }
        if !focusedOCR.isEmpty {
            let bullets = focusedOCR.map { "- \($0)" }.joined(separator: "\n")
            sections.append("### Trecho destacado\n\(bullets)")
        }
        if stepCount > 0 {
            let calloutBullets = calloutReport.entries.map { entry -> String in
                let label = entry.nearbyText.isEmpty
                    ? SnapshotStepCalloutBuilder.noOCRPlaceholder
                    : "\"\(entry.nearbyText)\""
                if let note = entry.note, !note.isEmpty {
                    return "\(entry.number). **Elemento:** \(label) — \(note)"
                }
                return "\(entry.number). **Elemento:** \(label)"
            }.joined(separator: "\n")
            sections.append("### Pontos marcados (\(stepCount))\n\(calloutBullets)")
        }
        if !standaloneNotes.isEmpty {
            let notesBlock = standaloneNotes.map { "- \($0)" }.joined(separator: "\n")
            sections.append("### Notas na captura\n\(notesBlock)")
        }
        if !remainingOCR.isEmpty {
            let cap = focusedOCR.isEmpty ? 12 : 6
            let excerpt = remainingOCR.prefix(cap).map { "- \($0)" }.joined(separator: "\n")
            let header = focusedOCR.isEmpty ? "### Texto na captura" : "### Contexto ao redor"
            sections.append("\(header)\n\(excerpt)")
        }

        if sections.isEmpty {
            sections.append("Analisar esta captura anotada do SnapShot.")
        }

        return SnapshotAnnotatedBrief(
            title: title,
            promptMarkdown: sections.joined(separator: "\n\n"),
            focusedOCR: focusedOCR,
            stepCalloutCount: stepCount,
            sourceContext: context
        )
    }

    @MainActor
    @discardableResult
    public static func dispatch(
        compositeImage: CGImage,
        brief: SnapshotAnnotatedBrief,
        target: SnapshotAgentTarget,
        attachmentURL: URL? = nil
    ) -> Bool {
        switch target {
        case .localAI:
            guard let pngData = AnnotationRenderer.pngData(from: compositeImage) else {
                return false
            }
            let payload = ImageHandoffPayload(
                pngData: pngData,
                pixelWidth: compositeImage.width,
                pixelHeight: compositeImage.height,
                sourceName: "SnapShot",
                initialInstruction: brief.promptMarkdown
            )
            return MiniBoxHandoff.shared.sendImageForAnalysis(payload)

        case .vetoRadar:
            let pngData = AnnotationRenderer.pngData(from: compositeImage)
            var details = brief.promptMarkdown
            if let attachmentURL {
                details += "\n\n**Imagem:** `\(attachmentURL.path)`"
            }
            let entity = MiniBoxEntity(
                kind: .text,
                title: brief.title,
                text: brief.title,
                details: details,
                filePath: attachmentURL?.path,
                pngData: pngData,
                pixelWidth: compositeImage.width,
                pixelHeight: compositeImage.height,
                sourceAppID: "snapshot",
                sourceName: "SnapShot",
                channel: "snapshot",
                priority: "normal"
            )
            return MiniBoxHandoff.shared.broadcastToTicker(entity)
        }
    }

    // MARK: - Focus Geometry Helpers

    private static func isLineFocused(
        _ line: SnapshotOCRLine,
        by annotations: [Annotation],
        medianHeight: CGFloat
    ) -> Bool {
        let rect = line.rect.standardized
        let center = CGPoint(x: rect.midX, y: rect.midY)

        for ann in annotations {
            switch ann.kind {
            case .freehand(let points, let isHighlighter):
                guard !points.isEmpty else { continue }
                let pad = max(ann.strokeWidth, isHighlighter ? 14.0 : 8.0)
                let bounds = pointsBoundingBox(points).insetBy(dx: -pad, dy: -pad)
                if rect.intersects(bounds) {
                    if isHighlighter {
                        // Highlighters trace directly across target lines.
                        for pt in points where distanceFromPoint(pt, toRect: rect) <= pad {
                            return true
                        }
                        if points.count >= 2 {
                            for idx in 1..<points.count {
                                if distanceFromSegment(points[idx - 1], points[idx], toRect: rect) <= pad {
                                    return true
                                }
                            }
                        }
                    } else {
                        // Freehand circles/brackets cover everything inside their enclosed box.
                        return true
                    }
                }

            case .rectangle(let r, _):
                if rect.intersects(r.standardized.insetBy(dx: -6, dy: -6)) {
                    return true
                }

            case .ellipse(let r, _):
                let std = r.standardized
                guard std.width > 1, std.height > 1 else { continue }
                let expanded = std.insetBy(dx: -6, dy: -6)
                if rect.intersects(expanded) {
                    // Check center or corners against ellipse equation for accuracy
                    let rx = max(1, expanded.width / 2)
                    let ry = max(1, expanded.height / 2)
                    let dx = (center.x - expanded.midX) / rx
                    let dy = (center.y - expanded.midY) / ry
                    if dx * dx + dy * dy <= 1.15 {
                        return true
                    }
                    // Also allow when the ellipse is smaller than a wide text span
                    if rect.contains(CGPoint(x: std.midX, y: std.midY)) {
                        return true
                    }
                }

            case .arrow(_, let end):
                let tipRadius = max(medianHeight * 2.0, 32.0)
                if distanceFromPoint(end, toRect: rect) <= tipRadius {
                    return true
                }

            case .line(let start, let end):
                let segDist = distanceFromSegment(start, end, toRect: rect)
                if segDist <= max(ann.strokeWidth + 8.0, 14.0) {
                    return true
                }
                // Underline directly below text line
                let minX = min(start.x, end.x) - 6
                let maxX = max(start.x, end.x) + 6
                let avgY = (start.y + end.y) / 2
                if abs(start.y - end.y) <= 14,
                   rect.maxX >= minX && rect.minX <= maxX,
                   avgY >= rect.minY && avgY - rect.maxY <= max(medianHeight * 1.1, 18.0) {
                    return true
                }

            case .stepBadge(let badgeCenter, _, let radius):
                let badgeRadius = max(radius * 2.4, medianHeight * 2.0, 34.0)
                if distanceFromPoint(badgeCenter, toRect: rect) <= badgeRadius {
                    return true
                }

            case .text, .pixelate:
                continue
            }
        }

        return false
    }

    private static func buildBriefTitle(
        instruction: String?,
        focusedOCR: [String],
        stepCalloutCount: Int,
        sourceAppName: String?,
        sourceContext: String
    ) -> String {
        if let instruction {
            let firstLine = instruction
                .split(separator: "\n", omittingEmptySubsequences: true)
                .first
                .map(String.init) ?? instruction
            let capped = truncate(firstLine, maxLength: 76)
            if let app = sourceAppName {
                return "\(app): \(capped)"
            }
            return capped
        }

        if stepCalloutCount > 0 {
            let label = stepCalloutCount == 1 ? "1 ponto" : "\(stepCalloutCount) pontos"
            if let app = sourceAppName {
                return "Revisão (\(label)) · \(app)"
            }
            return "Revisão visual (\(label))"
        }

        if let firstFocus = focusedOCR.first {
            let excerpt = truncate(firstFocus, maxLength: 56)
            if let app = sourceAppName {
                return "\(app) · \(excerpt)"
            }
            return "Captura: \(excerpt)"
        }

        if !sourceContext.isEmpty {
            return "Captura anotada · \(truncate(sourceContext, maxLength: 60))"
        }

        return "Captura anotada do SnapShot"
    }
}

// MARK: - Shared Private Geometry & Formatting Helpers

private func cleanNonEmpty(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
          !trimmed.isEmpty else {
        return nil
    }
    return trimmed
}

private func formatSourceContext(appName: String?, windowTitle: String?) -> String {
    let app = cleanNonEmpty(appName)
    let window = cleanNonEmpty(windowTitle)
    switch (app, window) {
    case (let a?, let w?) where a.caseInsensitiveCompare(w) != .orderedSame:
        return "\(a) — \(w)"
    case (let a?, _):
        return a
    case (nil, let w?):
        return w
    case (nil, nil):
        return ""
    }
}

private func filterUnredactedOCR(
    _ lines: [SnapshotOCRLine],
    annotations: [Annotation]
) -> [SnapshotOCRLine] {
    let pixelateRects: [CGRect] = annotations.compactMap { ann in
        guard case .pixelate(let rect, _) = ann.kind else { return nil }
        return rect.standardized
    }
    guard !pixelateRects.isEmpty else { return lines }

    return lines.filter { line in
        let r = line.rect.standardized
        let area = max(1, r.width * r.height)
        for mask in pixelateRects {
            let inter = r.intersection(mask)
            if !inter.isNull && (inter.width * inter.height) / area >= 0.45 {
                return false
            }
        }
        return true
    }
}

private func deduplicatePreservingOrder(_ items: [String]) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for item in items {
        let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { continue }
        if seen.insert(trimmed).inserted {
            result.append(trimmed)
        }
    }
    return result
}

private func truncate(_ text: String, maxLength: Int) -> String {
    guard text.count > maxLength, maxLength > 1 else { return text }
    return String(text.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
}

private func pointsBoundingBox(_ points: [CGPoint]) -> CGRect {
    guard let first = points.first else { return .zero }
    var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
    for pt in points.dropFirst() {
        minX = min(minX, pt.x)
        maxX = max(maxX, pt.x)
        minY = min(minY, pt.y)
        maxY = max(maxY, pt.y)
    }
    return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
}

private func distanceFromPoint(_ p: CGPoint, toRect rect: CGRect) -> CGFloat {
    let r = rect.standardized
    let dx = max(r.minX - p.x, 0, p.x - r.maxX)
    let dy = max(r.minY - p.y, 0, p.y - r.maxY)
    return hypot(dx, dy)
}

private func distanceFromSegment(_ a: CGPoint, _ b: CGPoint, toRect rect: CGRect) -> CGFloat {
    let r = rect.standardized
    if r.contains(a) || r.contains(b) { return 0 }

    // Sample segment endpoints, midpoint, and quarter points plus rect corners to segment.
    let corners = [
        CGPoint(x: r.minX, y: r.minY),
        CGPoint(x: r.maxX, y: r.minY),
        CGPoint(x: r.maxX, y: r.maxY),
        CGPoint(x: r.minX, y: r.maxY),
        CGPoint(x: r.midX, y: r.midY)
    ]

    var minDist = min(distanceFromPoint(a, toRect: r), distanceFromPoint(b, toRect: r))
    for corner in corners {
        minDist = min(minDist, Annotation.distanceFromPoint(corner, toSegment: a, b))
    }
    for t in [CGFloat(0.25), 0.5, 0.75] {
        let pt = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        minDist = min(minDist, distanceFromPoint(pt, toRect: r))
    }
    return minDist
}
