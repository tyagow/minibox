import AppKit
import CoreGraphics
import Foundation
import MiniBoxCore
@testable import SnapShotTool
import Testing

@Suite("Snapshot AI Bridge Tests", .serialized)
struct SnapshotAIBridgeTests {

    // MARK: - 2c: Reading-Order Text & Paragraph Grouping

    @Test("Clean text extraction merges same-row spans in reading order and preserves paragraph gaps")
    func cleanTextReadingOrderAndParagraphs() {
        let lines = [
            // Intentionally shuffled across rows and columns
            SnapshotOCRLine(text: "Mundo", rect: CGRect(x: 92, y: 21, width: 60, height: 16)),
            SnapshotOCRLine(text: "Segundo parágrafo isolado.", rect: CGRect(x: 10, y: 92, width: 220, height: 16)),
            SnapshotOCRLine(text: "Olá", rect: CGRect(x: 10, y: 20, width: 42, height: 16)),
            SnapshotOCRLine(text: "Continuação da mesma ideia.", rect: CGRect(x: 10, y: 42, width: 210, height: 16)),
            SnapshotOCRLine(text: "2026", rect: CGRect(x: 160, y: 20, width: 44, height: 16))
        ]

        let result = SnapshotStructuredExtractor.extract(lines: lines, mode: .text)

        #expect(result.mode == .text)
        #expect(!result.usedVisionModel)
        #expect(result.lineCount == 3)
        #expect(result.output == """
        Olá Mundo 2026
        Continuação da mesma ideia.

        Segundo parágrafo isolado.
        """)
    }

    @Test("Extract modes expose expected PT-BR labels and handle empty input cleanly")
    func extractModeLabelsAndEmptyInput() {
        #expect(SnapshotExtractMode.text.title == "Texto limpo")
        #expect(SnapshotExtractMode.tableMarkdown.title == "Tabela Markdown")
        #expect(SnapshotExtractMode.codeBlock.title == "Bloco de código")
        #expect(SnapshotExtractMode.text.label == "Texto limpo")

        for mode in SnapshotExtractMode.allCases {
            let empty = SnapshotStructuredExtractor.extract(lines: [], mode: mode)
            #expect(empty.output.isEmpty)
            #expect(empty.lineCount == 0)
            #expect(!empty.usedVisionModel)
        }
    }

    // MARK: - 2c: Deterministic GFM Markdown Table

    @Test("Markdown table reconstructs multi-column rows, escapes pipes, and never invents ragged cells")
    func markdownTableReconstruction() {
        let boxes = [
            // Header row (y = 20)
            SnapshotOCRLine(text: "Item", rect: CGRect(x: 10, y: 20, width: 52, height: 16)),
            SnapshotOCRLine(text: "Preço", rect: CGRect(x: 160, y: 21, width: 54, height: 16)),
            SnapshotOCRLine(text: "Qtd", rect: CGRect(x: 290, y: 20, width: 34, height: 16)),

            // Data row 1 (y = 48) — includes pipe that must be escaped
            SnapshotOCRLine(text: "Café | Especial", rect: CGRect(x: 12, y: 48, width: 112, height: 16)),
            SnapshotOCRLine(text: "R$ 42,00", rect: CGRect(x: 158, y: 49, width: 70, height: 16)),
            SnapshotOCRLine(text: "2", rect: CGRect(x: 302, y: 48, width: 12, height: 16)),

            // Data row 2 (y = 76) — ragged row missing middle column
            SnapshotOCRLine(text: "Chá Verde", rect: CGRect(x: 10, y: 76, width: 82, height: 16)),
            SnapshotOCRLine(text: "5", rect: CGRect(x: 300, y: 77, width: 12, height: 16))
        ].reversed()

        let result = SnapshotStructuredExtractor.extract(lines: Array(boxes), mode: .tableMarkdown)

        #expect(result.mode == .tableMarkdown)
        #expect(!result.usedVisionModel)
        #expect(result.lineCount == 3)
        #expect(result.output == """
        | Item | Preço | Qtd |
        |---|---|---|
        | Café \\| Especial | R$ 42,00 | 2 |
        | Chá Verde |  | 5 |
        """)
    }

    // MARK: - 2c: Indentation-Preserving Code Block & Language Detection

    @Test("Code block extraction preserves relative indentation stops and detects Swift fence")
    func codeBlockIndentationAndSwiftDetection() {
        let lines = [
            SnapshotOCRLine(text: "func greet(name: String) -> String {", rect: CGRect(x: 20, y: 10, width: 252, height: 14)),
            SnapshotOCRLine(text: "guard !name.isEmpty else {", rect: CGRect(x: 44, y: 30, width: 182, height: 14)),
            SnapshotOCRLine(text: "return \"Oi\"", rect: CGRect(x: 68, y: 50, width: 77, height: 14)),
            SnapshotOCRLine(text: "}", rect: CGRect(x: 44, y: 70, width: 10, height: 14)),
            SnapshotOCRLine(text: "return \"Olá, \\(name)\"", rect: CGRect(x: 44, y: 90, width: 147, height: 14)),
            SnapshotOCRLine(text: "}", rect: CGRect(x: 20, y: 110, width: 10, height: 14))
        ]

        let result = SnapshotStructuredExtractor.extract(lines: lines, mode: .codeBlock)

        #expect(result.mode == .codeBlock)
        #expect(result.lineCount == 6)
        #expect(result.output == """
        ```swift
        func greet(name: String) -> String {
          guard !name.isEmpty else {
            return "Oi"
          }
          return "Olá, \\(name)"
        }
        ```
        """)
    }

    @Test("Deterministic language detector identifies json, python, bash, ts, swift, and plain fallback")
    func codeLanguageDetection() {
        #expect(SnapshotStructuredExtractor.detectCodeLanguage(from: """
        {
          "app": "MiniBox",
          "version": 5
        }
        """) == "json")

        #expect(SnapshotStructuredExtractor.detectCodeLanguage(from: """
        def sum_values(items):
          if not items:
            return 0
          return sum(items)
        """) == "python")

        #expect(SnapshotStructuredExtractor.detectCodeLanguage(from: """
        #!/bin/bash
        git status | grep modified
        """) == "bash")

        #expect(SnapshotStructuredExtractor.detectCodeLanguage(from: """
        export interface CardState {
          id: string;
          active: boolean;
        }
        """) == "ts")

        #expect(SnapshotStructuredExtractor.detectCodeLanguage(from: "Texto comum sem sintaxe.") == "")
    }

    @Test("Optional Vision refiner enhances output when fast and falls back cleanly on timeout")
    func optionalVisionRefinerSuccessAndTimeoutFallback() async {
        let lines = [
            SnapshotOCRLine(text: "Linha A", rect: CGRect(x: 10, y: 10, width: 80, height: 16))
        ]
        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])

        let refined = await SnapshotStructuredExtractor.extract(
            lines: lines,
            mode: .text,
            imagePNGData: fakePNG,
            refinerTimeoutSeconds: 1.0
        ) { _, mode, draft in
            #expect(mode == .text)
            #expect(draft == "Linha A")
            return "Linha A refinada"
        }

        #expect(refined.usedVisionModel)
        #expect(refined.output == "Linha A refinada")

        let timedOut = await SnapshotStructuredExtractor.extract(
            lines: lines,
            mode: .text,
            imagePNGData: fakePNG,
            refinerTimeoutSeconds: 0.06
        ) { _, _, _ in
            try? await Task.sleep(nanoseconds: 500_000_000)
            return "Tarde demais"
        }

        #expect(!timedOut.usedVisionModel)
        #expect(timedOut.output == "Linha A")
    }

    // MARK: - 2d: Auto-Callout 1, 2, 3 Step-Badge Review Builder

    @Test("Step-badge review sorts badges, matches OCR under pins and arrow tips, pairs notes, and stays honest without OCR")
    func stepBadgeCalloutReviewBuilder() {
        let ocrLines = [
            SnapshotOCRLine(text: "Botão Salvar", rect: CGRect(x: 100, y: 100, width: 96, height: 18)),
            SnapshotOCRLine(text: "Filtro Ativo", rect: CGRect(x: 340, y: 180, width: 88, height: 18))
        ]

        // Intentionally insert badges out of order (3, 1, 2)
        let annotations: [Annotation] = [
            // Badge 3 on an empty visual area with no OCR nearby
            Annotation(
                kind: .stepBadge(center: CGPoint(x: 520, y: 420), number: 3, radius: 14),
                color: .crimson,
                strokeWidth: 3
            ),
            // Badge 1 directly over "Botão Salvar" with a nearby text note
            Annotation(
                kind: .stepBadge(center: CGPoint(x: 145, y: 109), number: 1, radius: 14),
                color: .crimson,
                strokeWidth: 3
            ),
            Annotation(
                kind: .text(origin: CGPoint(x: 170, y: 88), text: "Aumentar contraste", fontSize: 16),
                color: .crimson,
                strokeWidth: 2
            ),
            // Badge 2 placed in margin with an arrow pointing to "Filtro Ativo"
            Annotation(
                kind: .stepBadge(center: CGPoint(x: 240, y: 188), number: 2, radius: 14),
                color: .blue,
                strokeWidth: 3
            ),
            Annotation(
                kind: .arrow(start: CGPoint(x: 256, y: 188), end: CGPoint(x: 345, y: 188)),
                color: .blue,
                strokeWidth: 3
            )
        ]

        let report = SnapshotStepCalloutBuilder.buildReview(
            annotations: annotations,
            ocrLines: ocrLines,
            sourceAppName: "Safari",
            windowTitle: "PR #42 — MiniBox",
            extraNote: "Conferir no modo escuro"
        )

        #expect(report.entries.count == 3)
        #expect(report.entries.map(\.number) == [1, 2, 3])
        #expect(report.entries[0].nearbyText == "Botão Salvar")
        #expect(report.entries[0].note == "Aumentar contraste")
        #expect(report.entries[1].nearbyText == "Filtro Ativo")
        #expect(report.entries[1].note == nil)
        #expect(report.entries[2].nearbyText.isEmpty)

        #expect(report.sourceContext == "Safari — PR #42 — MiniBox")
        #expect(report.summary == "Revisão com 3 pontos marcados · Safari — PR #42 — MiniBox")
        #expect(report.markdown.contains("1. **Elemento:** \"Botão Salvar\" — Aumentar contraste"))
        #expect(report.markdown.contains("2. **Elemento:** \"Filtro Ativo\""))
        #expect(report.markdown.contains("3. **Elemento:** (área visual sem texto OCR)"))
        #expect(report.markdown.contains("**Nota:** Conferir no modo escuro"))
    }

    // MARK: - 2b: Rabisco → AI / Veto Radar Brief & Handoff

    @Test("Agent brief prioritizes circled rabisco OCR over background noise and omits pixelated text")
    func rabiscoFocusedOCRPrioritization() {
        let selection = CGRect(x: 0, y: 0, width: 600, height: 400)
        let ocrLines = [
            SnapshotOCRLine(text: "Barra de menu irrelevante", rect: CGRect(x: 20, y: 15, width: 200, height: 16)),
            SnapshotOCRLine(text: "Erro 502 Bad Gateway", rect: CGRect(x: 140, y: 160, width: 180, height: 18)),
            SnapshotOCRLine(text: "Segredo borrado", rect: CGRect(x: 400, y: 260, width: 120, height: 18)),
            SnapshotOCRLine(text: "Rodapé padrão", rect: CGRect(x: 20, y: 360, width: 110, height: 14))
        ]

        // Freehand loop circling "Erro 502 Bad Gateway" + manual pixelate over "Segredo borrado"
        let annotations: [Annotation] = [
            Annotation(
                kind: .freehand(
                    points: [
                        CGPoint(x: 130, y: 150),
                        CGPoint(x: 330, y: 150),
                        CGPoint(x: 330, y: 190),
                        CGPoint(x: 130, y: 190),
                        CGPoint(x: 130, y: 150)
                    ],
                    isHighlighter: false
                ),
                color: .crimson,
                strokeWidth: 4
            ),
            Annotation(
                kind: .pixelate(rect: CGRect(x: 395, y: 255, width: 130, height: 28), blockSize: 12),
                color: .black,
                strokeWidth: 2
            )
        ]

        let brief = SnapshotAgentActionBuilder.buildBrief(
            selectionRect: selection,
            annotations: annotations,
            ocrLines: ocrLines,
            userInstruction: "Por que esse endpoint falhou?",
            sourceAppName: "Arc",
            windowTitle: "Staging Logs"
        )

        #expect(brief.focusedOCR == ["Erro 502 Bad Gateway"])
        #expect(brief.stepCalloutCount == 0)
        #expect(brief.sourceContext == "Arc — Staging Logs")
        #expect(brief.title.contains("Arc"))
        #expect(brief.title.contains("Por que esse endpoint falhou?"))
        #expect(brief.promptMarkdown.contains("**Origem:** Arc — Staging Logs"))
        #expect(brief.promptMarkdown.contains("**Instrução:** Por que esse endpoint falhou?"))
        #expect(brief.promptMarkdown.contains("### Trecho destacado\n- Erro 502 Bad Gateway"))
        #expect(!brief.promptMarkdown.contains("Segredo borrado"))

        // Focused section must appear before ambient context
        let focusedRange = brief.promptMarkdown.range(of: "### Trecho destacado")
        let contextRange = brief.promptMarkdown.range(of: "### Contexto ao redor")
        #expect(focusedRange != nil)
        #expect(contextRange != nil)
        if let f = focusedRange, let c = contextRange {
            #expect(f.lowerBound < c.lowerBound)
        }
    }

    @Test("Dispatch delivers image + prompt to localAI and structured entity to vetoRadar via MiniBoxHandoff")
    @MainActor
    func dispatchToLocalAIAndVetoRadar() throws {
        let image = try makeSyntheticTextImage(
            width: 320,
            height: 160,
            lines: [("MINIBOX TEST", CGPoint(x: 24, y: 40))]
        )

        let brief = SnapshotAnnotatedBrief(
            title: "Revisão de erro 502",
            promptMarkdown: "**Instrução:** Investigar timeout\n\n### Trecho destacado\n- Erro 502",
            focusedOCR: ["Erro 502"],
            stepCalloutCount: 1,
            sourceContext: "Arc — Staging"
        )

        let prevImageHandler = MiniBoxHandoff.shared.onImageForAnalysis
        let prevTickerHandler = MiniBoxHandoff.shared.onBroadcastToTicker
        defer {
            MiniBoxHandoff.shared.onImageForAnalysis = prevImageHandler
            MiniBoxHandoff.shared.onBroadcastToTicker = prevTickerHandler
        }

        // 1. localAI handoff
        var receivedImagePayload: ImageHandoffPayload?
        MiniBoxHandoff.shared.onImageForAnalysis = { receivedImagePayload = $0 }

        let sentAI = SnapshotAgentActionBuilder.dispatch(
            compositeImage: image,
            brief: brief,
            target: .localAI
        )
        #expect(sentAI)
        let aiPayload = try #require(receivedImagePayload)
        #expect(aiPayload.pixelWidth == 320)
        #expect(aiPayload.pixelHeight == 160)
        #expect(aiPayload.sourceName == "SnapShot")
        #expect(aiPayload.initialInstruction == brief.promptMarkdown)
        #expect(Array(aiPayload.pngData.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])

        // 2. vetoRadar handoff
        var receivedEntity: MiniBoxEntity?
        MiniBoxHandoff.shared.onBroadcastToTicker = { receivedEntity = $0 }

        let sentRadar = SnapshotAgentActionBuilder.dispatch(
            compositeImage: image,
            brief: brief,
            target: .vetoRadar
        )
        #expect(sentRadar)
        let entity = try #require(receivedEntity)
        #expect(entity.kind == .text)
        #expect(entity.title == brief.title)
        #expect(entity.details == brief.promptMarkdown)
        #expect(entity.sourceAppID == "snapshot")
        #expect(entity.sourceName == "SnapShot")
        #expect(entity.pixelWidth == 320)
        #expect(entity.pixelHeight == 160)
        #expect(entity.pngData != nil)

        // 3. Returns false when handlers are absent
        MiniBoxHandoff.shared.onImageForAnalysis = nil
        MiniBoxHandoff.shared.onBroadcastToTicker = nil
        #expect(!SnapshotAgentActionBuilder.dispatch(compositeImage: image, brief: brief, target: .localAI))
        #expect(!SnapshotAgentActionBuilder.dispatch(compositeImage: image, brief: brief, target: .vetoRadar))
    }

    // MARK: - End-to-End On-Device Vision OCR Smoke Test

    @Test("Vision bounding box conversion maps bottom-left normalized rects to top-left logical bounds accurately")
    func visionCoordinateConversion() {
        let cropLogical = CGRect(x: 100, y: 200, width: 400, height: 300)
        // Vision bottom-left box near the top edge: minY = 0.80, height = 0.10 => maxY = 0.90 => top-left y = 0.10
        let topBox = CGRect(x: 0.25, y: 0.80, width: 0.50, height: 0.10)
        let mapped = SnapshotOCREngine.convertVisionBoundingBox(topBox, cropLogicalRect: cropLogical)

        #expect(abs(mapped.minX - 200) < 0.01)
        #expect(abs(mapped.minY - 230) < 0.01)
        #expect(abs(mapped.width - 200) < 0.01)
        #expect(abs(mapped.height - 30) < 0.01)
    }

    @Test("SnapshotOCREngine recognizes rendered text from synthetic CGImage in reading order and logical coordinates")
    func syntheticImageVisionOCRSmokeTest() async throws {
        // 800x400 px image representing 400x200 logical bounds (2x Retina scale)
        let cgImage = try makeSyntheticTextImage(
            width: 800,
            height: 400,
            lines: [
                ("HELLO MINIBOX", CGPoint(x: 80, y: 90)),
                ("STATUS 2026", CGPoint(x: 80, y: 210))
            ],
            fontSize: 52
        )

        let logicalBounds = CGRect(x: 0, y: 0, width: 400, height: 200)
        let selectionRect = CGRect(x: 20, y: 20, width: 360, height: 160)

        let lines = await SnapshotOCREngine.recognizeLines(
            in: cgImage,
            logicalBounds: logicalBounds,
            selectionRect: selectionRect,
            accurate: true
        )

        #expect(lines.count >= 2)
        let combinedUpper = lines.map { $0.text.uppercased() }.joined(separator: "\n")
        #expect(combinedUpper.contains("HELLO") || combinedUpper.contains("MINIBOX"))
        #expect(combinedUpper.contains("STATUS") || combinedUpper.contains("2026"))

        // Verify all returned rects stay within selectionRect in top-left logical coordinates
        for line in lines {
            #expect(line.rect.minX >= selectionRect.minX - 2)
            #expect(line.rect.maxX <= selectionRect.maxX + 2)
            #expect(line.rect.minY >= selectionRect.minY - 2)
            #expect(line.rect.maxY <= selectionRect.maxY + 2)
        }

        // Verify top-to-bottom ordering in top-left coordinates
        if let firstIdx = lines.firstIndex(where: { $0.text.uppercased().contains("HELLO") || $0.text.uppercased().contains("MINIBOX") }),
           let secondIdx = lines.firstIndex(where: { $0.text.uppercased().contains("STATUS") || $0.text.uppercased().contains("2026") }) {
            #expect(firstIdx < secondIdx)
            #expect(lines[firstIdx].rect.minY < lines[secondIdx].rect.minY)
        }
    }

    // MARK: - Test Image Helper

    private func makeSyntheticTextImage(
        width: Int,
        height: Int,
        lines: [(String, CGPoint)],
        fontSize: CGFloat = 28
    ) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Flip to top-left origin so test coordinates match logical display space
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        defer { NSGraphicsContext.current = previous }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: fontSize),
            .foregroundColor: NSColor.black
        ]

        for (text, origin) in lines {
            NSAttributedString(string: text, attributes: attrs).draw(at: origin)
        }
        ctx.restoreGState()

        return try #require(ctx.makeImage())
    }
}
