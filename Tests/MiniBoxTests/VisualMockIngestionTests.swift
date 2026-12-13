import Darwin
import Foundation
import MiniBoxCore
import Testing
import TickerTool

struct VisualMockIngestionTests {
    private let fm = FileManager.default

    private static let minimalPNGBytes: [UInt8] = [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52
    ]

    private static let minimalJPEGBytes: [UInt8] = [
        0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46
    ]

    private static let minimalWebPBytes: [UInt8] = [
        0x52, 0x49, 0x46, 0x46, 0x24, 0x00, 0x00, 0x00,
        0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x20
    ]

    private func withWorkspace(_ body: (URL, TickerVisualMockIngestion) throws -> Void) throws {
        let base = fm.temporaryDirectory.appendingPathComponent("minibox.test.visualmock.\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let assetsDir = base.appendingPathComponent("mock-assets", isDirectory: true)
        let ingestion = TickerVisualMockIngestion(assetsDirectory: assetsDir)
        try body(base, ingestion)
    }

    @Test("Ingests HTML, SVG, base64 PNG/JPEG/WebP, and local PNG file with 0600 permissions")
    func ingestsValidMultiVariantMockAndLocalFile() throws {
        try withWorkspace { workspace, ingestion in
            let pngFile = workspace.appendingPathComponent("variant-d.png")
            let pngData = Data(Self.minimalPNGBytes)
            try pngData.write(to: pngFile)

            let jpegBase64 = "data:image/jpeg;base64," + Data(Self.minimalJPEGBytes).base64EncodedString()
            let raw: [String: Any] = [
                "title": "Card Layout Review",
                "prompt": "Pick the clearest CTA hierarchy",
                "default_variant_id": "b",
                "viewport": ["width": 1200, "height": 720],
                "variants": [
                    [
                        "id": "a",
                        "label": "HTML Variant",
                        "notes": "Interactive flexbox layout",
                        "html": "<!doctype html><main><h1>Option A</h1></main>"
                    ],
                    [
                        "id": "b",
                        "label": "SVG Variant",
                        "svg": "<?xml version=\"1.0\"?><svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 100 100\"><circle cx=\"50\" cy=\"50\" r=\"40\"/></svg>"
                    ],
                    [
                        "id": "c",
                        "label": "Base64 JPEG",
                        "image_base64": jpegBase64
                    ],
                    [
                        "id": "d",
                        "label": "Local PNG",
                        "file_path": pngFile.path
                    ]
                ]
            ]

            let parsed = try ingestion.ingest(raw: raw, mockID: "ix_visual_42")
            #expect(parsed.mockID == "ix_visual_42")
            #expect(parsed.title == "Card Layout Review")
            #expect(parsed.prompt == "Pick the clearest CTA hierarchy")
            #expect(parsed.defaultVariantID == "b")
            #expect(parsed.allowPins == true)
            #expect(parsed.viewport == TickerParsedVisualMockViewport(width: 1200, height: 720))
            #expect(parsed.variants.count == 4)

            if case .html(let html) = parsed.variants[0].payload {
                #expect(html.contains("Option A"))
            } else {
                Issue.record("Expected HTML payload for variant a")
            }

            if case .svg(let svg) = parsed.variants[1].payload {
                #expect(svg.contains("<svg"))
            } else {
                Issue.record("Expected SVG payload for variant b")
            }

            if case .imageBase64(let b64, let format, let byteCount) = parsed.variants[2].payload {
                #expect(format == .jpeg)
                #expect(byteCount == Self.minimalJPEGBytes.count)
                #expect(Data(base64Encoded: b64) == Data(Self.minimalJPEGBytes))
            } else {
                Issue.record("Expected imageBase64 payload for variant c")
            }

            if case .imageFile(let storedPath, let format, let byteCount, let originalFilename) = parsed.variants[3].payload {
                #expect(format == .png)
                #expect(byteCount == pngData.count)
                #expect(originalFilename == "variant-d.png")
                #expect(storedPath.hasSuffix("/mock-assets/ix_visual_42/d.png"))
                #expect(try Data(contentsOf: URL(fileURLWithPath: storedPath)) == pngData)

                var info = stat()
                #expect(stat(storedPath, &info) == 0)
                #expect((info.st_mode & 0o777) == 0o600)
            } else {
                Issue.record("Expected imageFile payload for variant d")
            }

            // Codable round-trip
            let encoded = try JSONEncoder().encode(parsed)
            let decoded = try JSONDecoder().decode(TickerParsedVisualMock.self, from: encoded)
            #expect(decoded == parsed)

            // Dictionary serialization
            let dict = parsed.toDictionary()
            #expect(dict["mock_id"] as? String == "ix_visual_42")
            #expect((dict["variants"] as? [[String: Any]])?.count == 4)

            // Cleanup helper removes stored folder cleanly
            try ingestion.removeAssets(forMockID: "ix_visual_42")
            let mockFolder = ingestion.assetsDirectory.appendingPathComponent("ix_visual_42")
            #expect(!fm.fileExists(atPath: mockFolder.path))
        }
    }

    @Test("Ingests WebP and SVG local files and clamps viewport bounds to 240..1920 x 180..1400")
    func ingestsWebPAndSVGFilesAndClampsViewport() throws {
        try withWorkspace { workspace, ingestion in
            let webpFile = workspace.appendingPathComponent("hero.webp")
            try Data(Self.minimalWebPBytes).write(to: webpFile)

            let svgFile = workspace.appendingPathComponent("icon.svg")
            let svgBytes = Data("<!-- badge --><svg viewBox='0 0 24 24'><rect width='24' height='24'/></svg>".utf8)
            try svgBytes.write(to: svgFile)

            let lowClamped = try ingestion.ingest(raw: [
                "viewport": ["width": 50, "height": 20],
                "variants": [
                    ["id": "webp_v", "file_path": webpFile.path],
                    ["id": "svg_v", "file_path": svgFile.path]
                ]
            ], mockID: "clamp_test")

            #expect(lowClamped.viewport.width == 240)
            #expect(lowClamped.viewport.height == 180)
            #expect(lowClamped.variants[0].payload.mimeType == "image/webp")
            #expect(lowClamped.variants[1].payload.mimeType == "image/svg+xml")

            let highClamped = try ingestion.ingest(raw: [
                "viewport": ["width": 9999, "height": 5000],
                "variants": [["id": "a", "html": "<div>ok</div>"]]
            ])
            #expect(highClamped.viewport.width == 1920)
            #expect(highClamped.viewport.height == 1400)
        }
    }

    @Test("Rejects file symlinks, directory symlinks, path traversal, unreadable files, and invalid magic bytes")
    func rejectsSymlinksTraversalAndBadMagicBytes() throws {
        try withWorkspace { workspace, ingestion in
            let realPNG = workspace.appendingPathComponent("real.png")
            try Data(Self.minimalPNGBytes).write(to: realPNG)

            // 1. File symlink
            let fileSymlink = workspace.appendingPathComponent("link.png")
            try fm.createSymbolicLink(at: fileSymlink, withDestinationURL: realPNG)
            #expect(throws: TickerVisualMockError.symlinkRejected(variantID: "a", path: fileSymlink.path)) {
                try ingestion.ingest(raw: [
                    "variants": [["id": "a", "file_path": fileSymlink.path]]
                ], mockID: "sec_1")
            }

            // 2. Directory symlink
            let realDir = workspace.appendingPathComponent("real-dir", isDirectory: true)
            try fm.createDirectory(at: realDir, withIntermediateDirectories: true)
            let nestedPNG = realDir.appendingPathComponent("nested.png")
            try Data(Self.minimalPNGBytes).write(to: nestedPNG)
            let dirSymlink = workspace.appendingPathComponent("linked-dir")
            try fm.createSymbolicLink(at: dirSymlink, withDestinationURL: realDir)
            let viaDirSymlink = dirSymlink.appendingPathComponent("nested.png").path
            #expect(throws: TickerVisualMockError.symlinkRejected(variantID: "a", path: viaDirSymlink)) {
                try ingestion.ingest(raw: [
                    "variants": [["id": "a", "file_path": viaDirSymlink]]
                ], mockID: "sec_2")
            }

            // 3. Path traversal
            let traversalPath = workspace.path + "/../etc/passwd"
            #expect(throws: TickerVisualMockError.pathTraversalRejected(variantID: "a", path: traversalPath)) {
                try ingestion.ingest(raw: [
                    "variants": [["id": "a", "file_path": traversalPath]]
                ], mockID: "sec_3")
            }

            // 4. Magic-byte spoofing (text file disguised as .png)
            let spoofedPNG = workspace.appendingPathComponent("spoof.png")
            try Data("not really a png image".utf8).write(to: spoofedPNG)
            #expect(throws: TickerVisualMockError.unsupportedMagicBytes(variantID: "a")) {
                try ingestion.ingest(raw: [
                    "variants": [["id": "a", "file_path": spoofedPNG.path]]
                ], mockID: "sec_4")
            }

            // 5. Base64 magic-byte spoofing
            let spoofedBase64 = Data("plain text payload".utf8).base64EncodedString()
            #expect(throws: TickerVisualMockError.unsupportedMagicBytes(variantID: "a")) {
                try ingestion.ingest(raw: [
                    "variants": [["id": "a", "image_base64": spoofedBase64]]
                ])
            }

            // 6. Missing / unreadable file & directory path
            let missingPath = workspace.appendingPathComponent("missing.png").path
            #expect(throws: TickerVisualMockError.unreadableFile(variantID: "a", path: missingPath)) {
                try ingestion.ingest(raw: [
                    "variants": [["id": "a", "file_path": missingPath]]
                ])
            }
            #expect(throws: TickerVisualMockError.unreadableFile(variantID: "a", path: realDir.path)) {
                try ingestion.ingest(raw: [
                    "variants": [["id": "a", "file_path": realDir.path]]
                ])
            }

            // Verify zero files were written into mock-assets for any rejected call.
            #expect(!fm.fileExists(atPath: ingestion.assetsDirectory.path))
        }
    }

    @Test("Enforces 256 KB HTML/SVG cap, 10 MB image cap, 1..4 variants, and unique IDs")
    func enforcesSizeCapsVariantLimitsAndUniqueIDs() throws {
        try withWorkspace { workspace, ingestion in
            // Exact 256 KB HTML passes
            let exactHTML = String(repeating: "a", count: TickerVisualMockIngestion.maxMarkupBytes)
            let exactParsed = try ingestion.ingest(raw: [
                "variants": [["id": "a", "html": exactHTML]]
            ])
            #expect(exactParsed.variants[0].payload.byteCount == TickerVisualMockIngestion.maxMarkupBytes)

            // 256 KB + 1 byte HTML rejected
            let oversizedHTML = String(repeating: "a", count: TickerVisualMockIngestion.maxMarkupBytes + 1)
            #expect(throws: TickerVisualMockError.markupTooLarge(
                variantID: "a",
                byteCount: TickerVisualMockIngestion.maxMarkupBytes + 1,
                limit: TickerVisualMockIngestion.maxMarkupBytes
            )) {
                try ingestion.ingest(raw: [
                    "variants": [["id": "a", "html": oversizedHTML]]
                ])
            }

            // 256 KB + 1 byte SVG rejected
            let svgPadding = String(repeating: " ", count: TickerVisualMockIngestion.maxMarkupBytes)
            let oversizedSVG = "<svg>\(svgPadding)</svg>"
            #expect(throws: TickerVisualMockError.markupTooLarge(
                variantID: "s",
                byteCount: oversizedSVG.utf8.count,
                limit: TickerVisualMockIngestion.maxMarkupBytes
            )) {
                try ingestion.ingest(raw: [
                    "variants": [["id": "s", "svg": oversizedSVG]]
                ])
            }

            // Invalid inline SVG without <svg> root rejected
            #expect(throws: TickerVisualMockError.invalidSVGMarkup(variantID: "s")) {
                try ingestion.ingest(raw: [
                    "variants": [["id": "s", "svg": "<div>not an svg</div>"]]
                ])
            }

            // Oversized local PNG (> 10 MB) rejected
            let hugePNG = workspace.appendingPathComponent("huge.png")
            var hugeData = Data(Self.minimalPNGBytes)
            hugeData.append(Data(count: TickerVisualMockIngestion.maxImageBytes))
            try hugeData.write(to: hugePNG)
            #expect(throws: TickerVisualMockError.imageTooLarge(
                variantID: "big",
                byteCount: hugeData.count,
                limit: TickerVisualMockIngestion.maxImageBytes
            )) {
                try ingestion.ingest(raw: [
                    "variants": [["id": "big", "file_path": hugePNG.path]]
                ])
            }

            // > 4 variants rejected
            let fiveVariants: [[String: Any]] = (1...5).map { idx in
                ["id": "v\(idx)", "html": "<p>Variant \(idx)</p>"]
            }
            #expect(throws: TickerVisualMockError.tooManyVariants(count: 5, max: 4)) {
                try ingestion.ingest(raw: ["variants": fiveVariants])
            }

            // 0 variants rejected
            #expect(throws: TickerVisualMockError.emptyVariants) {
                try ingestion.ingest(raw: ["variants": []])
            }

            // Duplicate variant IDs (case-insensitive) rejected
            #expect(throws: TickerVisualMockError.duplicateVariantID("A")) {
                try ingestion.ingest(raw: [
                    "variants": [
                        ["id": "a", "html": "<p>One</p>"],
                        ["id": "A", "html": "<p>Two</p>"]
                    ]
                ])
            }
        }
    }

    @Test("Parses and serializes visual_pins and selected_variant_id responses cleanly")
    func parsesAndSerializesVisualPinsAndSelectedVariant() throws {
        let rawResponse: [String: Any] = [
            "selected_variant_id": "b",
            "visual_pins": [
                [
                    "x_pct": 0.251234,
                    "y_pct": 0.75,
                    "comment": "Increase button contrast"
                ],
                [
                    "id": "custom_pin",
                    "number": 2,
                    "variant_id": "a",
                    "x_pct": 1.4, // clamps to 1.0
                    "y_pct": -0.2, // clamps to 0.0
                    "comment": "Tighten header padding"
                ],
                [
                    "x_pct": 0.5,
                    "y_pct": 0.5,
                    "comment": "   " // empty comment ignored
                ]
            ]
        ]

        let review = try #require(TickerParsedVisualReviewResponse.parse(from: rawResponse))
        #expect(review.selectedVariantID == "b")
        #expect(review.pins.count == 2)

        #expect(review.pins[0].id == "pin_1")
        #expect(review.pins[0].number == 1)
        #expect(review.pins[0].variantID == "b")
        #expect(review.pins[0].xPct == 0.2512)
        #expect(review.pins[0].yPct == 0.75)
        #expect(review.pins[0].comment == "Increase button contrast")

        #expect(review.pins[1].id == "custom_pin")
        #expect(review.pins[1].number == 2)
        #expect(review.pins[1].variantID == "a")
        #expect(review.pins[1].xPct == 1.0)
        #expect(review.pins[1].yPct == 0.0)
        #expect(review.pins[1].comment == "Tighten header padding")

        let dict = review.toDictionary()
        #expect(dict["selected_variant_id"] as? String == "b")
        let serializedPins = try #require(dict["visual_pins"] as? [[String: Any]])
        #expect(serializedPins.count == 2)
        #expect(serializedPins[0]["number"] as? Int == 1)
        #expect(serializedPins[1]["variant_id"] as? String == "a")

        let merged = review.mergingInto(["action_id": "approve"])
        #expect(merged["action_id"] as? String == "approve")
        #expect(merged["selected_variant_id"] as? String == "b")
        #expect((merged["visual_pins"] as? [[String: Any]])?.count == 2)

        let encoded = try JSONEncoder().encode(review)
        let decoded = try JSONDecoder().decode(TickerParsedVisualReviewResponse.self, from: encoded)
        #expect(decoded == review)
    }

    @Test("Exposes valid MCP schemas and updates MiniBoxAgentSkillInstaller with visual_mock + visual_review example")
    func exposesSchemasAndSkillPromptContainsVisualReviewExample() throws {
        // 1. Validate MCP schemas serialize cleanly to JSON
        let mockSchemaData = try JSONSerialization.data(
            withJSONObject: TickerVisualMockIngestion.visualMockMCPSchema(),
            options: [.sortedKeys]
        )
        let mockSchemaText = try #require(String(data: mockSchemaData, encoding: .utf8))
        for key in ["variants", "viewport", "html", "svg", "image_base64", "file_path"] {
            #expect(mockSchemaText.contains(key))
        }

        let respSchemaData = try JSONSerialization.data(
            withJSONObject: TickerVisualMockIngestion.visualReviewResponseSchema(),
            options: [.sortedKeys]
        )
        let respSchemaText = try #require(String(data: respSchemaData, encoding: .utf8))
        for key in ["selected_variant_id", "visual_pins", "x_pct", "y_pct"] {
            #expect(respSchemaText.contains(key))
        }

        // 2. Validate MiniBoxAgentSkillInstaller prompts advertise native visual mocks
        let skill = MiniBoxAgentSkillInstaller.canonicalSkillMarkdown(serverPort: 4789)
        for token in [
            "visual_mock",
            "visual_review",
            "ticker_post_interactive",
            "selected_variant_id",
            "visual_pins",
            "x_pct",
            "y_pct",
            "#1, #2, #3",
            "HTML",
            "SVG",
            "PNG"
        ] {
            #expect(skill.contains(token), "Expected SKILL.md to contain '\(token)'")
        }

        let ptPrompt = MiniBoxAgentSkillInstaller.quickTalkToMePrompt(serverPort: 4789, english: false)
        let enPrompt = MiniBoxAgentSkillInstaller.quickTalkToMePrompt(serverPort: 4789, english: true)
        for prompt in [ptPrompt, enPrompt, MiniBoxAgentSkillInstaller.shortPrompt] {
            #expect(prompt.contains("visual_mock"))
            #expect(prompt.contains("visual_review"))
        }

        // 3. Extract the embedded JSON block from canonicalSkillMarkdown() and ingest its visual_mock end-to-end!
        let fenceStart = try #require(skill.range(of: "```json\n"))
        let afterFence = skill[fenceStart.upperBound...]
        let fenceEnd = try #require(afterFence.range(of: "\n```"))
        let exampleJSON = String(afterFence[..<fenceEnd.lowerBound])
        let exampleObject = try #require(
            try JSONSerialization.jsonObject(with: Data(exampleJSON.utf8)) as? [String: Any]
        )
        #expect(exampleObject["template"] as? String == "visual_review")
        let visualMockDict = try #require(exampleObject["visual_mock"] as? [String: Any])

        try withWorkspace { _, ingestion in
            let parsedExample = try ingestion.ingest(raw: visualMockDict, mockID: "skill_example")
            #expect(parsedExample.variants.count == 2)
            #expect(parsedExample.variants[0].payload.kind == "html")
            #expect(parsedExample.variants[1].payload.kind == "svg")
        }
    }
}
