import CryptoKit
import Foundation
import MiniBoxSharedCore
import Testing

@Suite("MiniBoxSharedCore Mobile Wire & Crypto Contract")
struct MiniBoxSharedCoreTests {
    @Test("MobilePairingQRPayload round-trips valid HTTPS origins canonically")
    func pairingQRPayloadValidRoundTrip() throws {
        let hubID = try #require(UUID(uuidString: "11111111-2222-3333-4444-555555555555"))
        let expiresAt = Date(timeIntervalSince1970: 1_800_000_000.25)
        let payload = MobilePairingQRPayload(
            version: 1,
            origin: "HTTPS://My-Mac.Tail1234.TS.NET:8443/",
            hubID: hubID,
            hubName: "Tiago's Mac Studio",
            pairingSecret: "sec_pairing_entropy_987654321",
            expiresAt: expiresAt
        )

        #expect(payload.origin == "https://my-mac.tail1234.ts.net:8443")
        #expect(payload.shortCode.count == 6)
        #expect(payload.shortCode.allSatisfy { $0.isNumber } == true)

        let json = try payload.canonicalJSON()
        #expect(json.contains("\"origin\":\"https://my-mac.tail1234.ts.net:8443\""))
        #expect(!json.contains("\\/"))

        let parsed = try MobilePairingQRPayload.parse(from: json)
        #expect(parsed == payload)
        #expect(try parsed.canonicalJSON() == json)
    }

    @Test(
        "MobilePairingQRPayload rejects non-HTTPS, userinfo, query, fragment, and path origins",
        arguments: [
            "http://hub.example.ts.net",
            "ftp://hub.example.ts.net",
            "https://user:pass@hub.example.ts.net",
            "https://user@hub.example.ts.net",
            "https://@hub.example.ts.net",
            "https://hub.example.ts.net?token=abc",
            "https://hub.example.ts.net#section",
            "https://hub.example.ts.net/api/v1",
            "https://",
            "",
            "hub.example.ts.net"
        ]
    )
    func pairingQRPayloadRejectsUnsafeOrigins(_ badOrigin: String) throws {
        let hubID = try #require(UUID(uuidString: "11111111-2222-3333-4444-555555555555"))
        let rawJSON = """
        {
          "expiresAt": "2027-01-15T12:00:00.000Z",
          "hubID": "\(hubID.uuidString)",
          "hubName": "Mac Hub",
          "origin": "\(badOrigin)",
          "pairingSecret": "secret-123",
          "shortCode": "123456",
          "version": 1
        }
        """

        #expect(throws: MobileProtocolError.self) {
            _ = try MobilePairingQRPayload.parse(from: rawJSON)
        }

        let direct = MobilePairingQRPayload(
            version: 1,
            origin: badOrigin,
            hubID: hubID,
            hubName: "Mac Hub",
            pairingSecret: "secret-123",
            expiresAt: Date(timeIntervalSince1970: 1_800_000_000),
            shortCode: "123456"
        )
        #expect(throws: MobileProtocolError.self) {
            _ = try direct.canonicalJSON()
        }
    }

    @Test("MobileCanonicalCrypto sha256Hex and shortPairingCode are deterministic")
    func canonicalCryptoHashAndShortCode() throws {
        #expect(
            MobileCanonicalCrypto.sha256Hex(Data())
                == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        #expect(
            MobileCanonicalCrypto.sha256Hex("abc")
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )

        let hubID = try #require(UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"))
        let codeA = MobileCanonicalCrypto.shortPairingCode(
            origin: "https://hub.example.ts.net",
            hubID: hubID,
            secret: "s3cr3t"
        )
        let codeB = MobileCanonicalCrypto.shortPairingCode(
            origin: "HTTPS://HUB.EXAMPLE.TS.NET/",
            hubID: hubID,
            secret: "s3cr3t"
        )
        let codeDifferentSecret = MobileCanonicalCrypto.shortPairingCode(
            origin: "https://hub.example.ts.net",
            hubID: hubID,
            secret: "s3cr3t-2"
        )

        #expect(codeA == codeB)
        #expect(codeA.count == 6)
        #expect(codeA.allSatisfy { $0.isNumber } == true)
        #expect(codeA != codeDifferentSecret)
    }

    @Test("MobileCanonicalCrypto challenge bytes are deterministic and collision-free across field boundaries")
    func canonicalChallengeBytes() throws {
        let hubID = try #require(UUID(uuidString: "10000000-0000-0000-0000-000000000001"))
        let deviceID = try #require(UUID(uuidString: "20000000-0000-0000-0000-000000000002"))
        let opID = try #require(UUID(uuidString: "30000000-0000-0000-0000-000000000003"))
        let nonce = Data([0x01, 0x02, 0x03, 0x04, 0xAA, 0xBB, 0xCC, 0xDD])

        let first = MobileCanonicalCrypto.buildChallengeBytes(
            hubID: hubID,
            deviceID: deviceID,
            operationID: opID,
            interactionID: "ab",
            revision: "c",
            roundHash: "round-1",
            payloadSHA256: "ABCD1234",
            nonce: nonce
        )
        let second = MobileCanonicalCrypto.buildChallengeBytes(
            hubID: hubID,
            deviceID: deviceID,
            operationID: opID,
            interactionID: "ab",
            revision: "c",
            roundHash: "round-1",
            payloadSHA256: "abcd1234",
            nonce: nonce
        )
        let shiftedBoundary = MobileCanonicalCrypto.buildChallengeBytes(
            hubID: hubID,
            deviceID: deviceID,
            operationID: opID,
            interactionID: "a",
            revision: "bc",
            roundHash: "round-1",
            payloadSHA256: "abcd1234",
            nonce: nonce
        )
        let differentVersion = MobileCanonicalCrypto.buildChallengeBytes(
            version: 2,
            hubID: hubID,
            deviceID: deviceID,
            operationID: opID,
            interactionID: "ab",
            revision: "c",
            roundHash: "round-1",
            payloadSHA256: "abcd1234",
            nonce: nonce
        )

        #expect(first == second)
        #expect(first != shiftedBoundary)
        #expect(first != differentVersion)
    }

    @Test("MobileCanonicalCrypto verifies P-256 DER and raw signatures and rejects tampering or wrong keys")
    func p256SignAndVerifyRoundTrip() throws {
        let key = P256.Signing.PrivateKey()
        let otherKey = P256.Signing.PrivateKey()
        let pubKeyDERBase64 = key.publicKey.derRepresentation.base64EncodedString()
        let otherPubKeyDERBase64 = otherKey.publicKey.derRepresentation.base64EncodedString()

        let challenge = MobileCanonicalCrypto.buildChallengeBytes(
            hubID: UUID(),
            deviceID: UUID(),
            operationID: UUID(),
            interactionID: "int-42",
            revision: "rev-7",
            roundHash: "rh-999",
            payloadSHA256: MobileCanonicalCrypto.sha256Hex("{\"action\":\"approve\"}"),
            nonce: Data((0..<16).map { UInt8($0) })
        )

        let signature = try key.signature(for: challenge)
        let derSig = signature.derRepresentation
        let rawSig = signature.rawRepresentation
        #expect(rawSig.count == 64)

        // Valid DER and raw compact signatures must verify.
        #expect(
            MobileCanonicalCrypto.verifyP256Signature(
                signatureDEROrRaw: derSig,
                over: challenge,
                publicKeyDERBase64: pubKeyDERBase64
            )
        )
        #expect(
            MobileCanonicalCrypto.verifyP256Signature(
                signatureDEROrRaw: rawSig,
                over: challenge,
                publicKeyDERBase64: pubKeyDERBase64
            )
        )

        // Tampered message must fail.
        var tampered = challenge
        tampered[tampered.count - 1] ^= 0xFF
        #expect(
            !MobileCanonicalCrypto.verifyP256Signature(
                signatureDEROrRaw: derSig,
                over: tampered,
                publicKeyDERBase64: pubKeyDERBase64
            )
        )
        #expect(
            !MobileCanonicalCrypto.verifyP256Signature(
                signatureDEROrRaw: rawSig,
                over: tampered,
                publicKeyDERBase64: pubKeyDERBase64
            )
        )

        // Wrong key must fail.
        #expect(
            !MobileCanonicalCrypto.verifyP256Signature(
                signatureDEROrRaw: derSig,
                over: challenge,
                publicKeyDERBase64: otherPubKeyDERBase64
            )
        )

        // Corrupt key or signature must fail safely without crashing.
        #expect(
            !MobileCanonicalCrypto.verifyP256Signature(
                signatureDEROrRaw: Data([0x01, 0x02, 0x03]),
                over: challenge,
                publicKeyDERBase64: pubKeyDERBase64
            )
        )
        #expect(
            !MobileCanonicalCrypto.verifyP256Signature(
                signatureDEROrRaw: derSig,
                over: challenge,
                publicKeyDERBase64: "not-valid-base64!!!"
            )
        )
    }

    @Test("MobileSSELineParser frames events across blank-line delimiters, ignores heartbeats, and enforces 8 KiB cap")
    func sseLineParserFramingHeartbeatsAndCap() throws {
        var parser = MobileSSELineParser()

        // Heartbeats do not emit events and do not overflow frame size across many heartbeats.
        for _ in 0..<200 {
            let emitted = try parser.feedLine(": keepalive-heartbeat-payload")
            #expect(emitted == nil)
        }
        #expect(parser.heartbeatCount == 200)

        // Incremental chunks with split CRLF and multiline data preserve blank-line event delimiters.
        let chunk1 = "id: cur-10\r\nevent: board.changed\r\ndata: {\"cursor\":\"cur-10\"}\r"
        let chunk2 = "\ndata: {\"extra\":true}\r\n\r\n: ping\n\ndata: default-event\n\n"
        let events1 = try parser.feed(chunk: chunk1)
        #expect(events1.isEmpty)

        let events2 = try parser.feed(chunk: chunk2)
        #expect(events2.count == 2)
        #expect(
            events2[0]
                == MobileSSEInvalidation(
                    id: "cur-10",
                    event: "board.changed",
                    data: "{\"cursor\":\"cur-10\"}\n{\"extra\":true}"
                )
        )
        #expect(events2[1] == MobileSSEInvalidation(id: nil, event: "message", data: "default-event"))
        #expect(parser.lastEventID == "cur-10")
        #expect(parser.heartbeatCount == 201)

        // Exact 8 KiB line succeeds.
        let maxData = String(repeating: "x", count: MobileSSELineParser.defaultMaxFrameBytes - 6)
        #expect(try parser.feedLine("data: \(maxData)") == nil)
        let maxEvent = try parser.feedLine("")
        #expect(maxEvent == MobileSSEInvalidation(id: nil, event: "message", data: maxData))

        // Exceeding 8 KiB throws sseFrameTooLarge and recovers cleanly after the blank-line delimiter.
        let oversizedData = String(repeating: "y", count: MobileSSELineParser.defaultMaxFrameBytes - 5)
        #expect(throws: MobileProtocolError.sseFrameTooLarge(maxBytes: MobileSSELineParser.defaultMaxFrameBytes)) {
            _ = try parser.feedLine("data: \(oversizedData)")
        }
        // Blank line clears the poisoned frame without emitting corrupt partial data.
        #expect(try parser.feedLine("") == nil)

        // Subsequent valid frame parses cleanly.
        #expect(try parser.feedLine("event: sync") == nil)
        #expect(try parser.feedLine("data: ok") == nil)
        #expect(try parser.feedLine("") == MobileSSEInvalidation(id: nil, event: "sync", data: "ok"))
    }

    @Test("MobileBoardSnapshot and MobileSignedRespondRequest round-trip cleanly via Codable")
    func wireModelsCodableRoundTrip() throws {
        let encoder = MobileWireJSON.makeEncoder()
        let decoder = MobileWireJSON.makeDecoder()

        let now = Date(timeIntervalSince1970: 1_800_123_456.5)
        let itemID = try #require(UUID(uuidString: "44444444-5555-6666-7777-888888888888"))
        let archivedID = try #require(UUID(uuidString: "99999999-aaaa-bbbb-cccc-dddddddddddd"))

        let snapshot = MobileBoardSnapshot(
            epoch: "epoch-01",
            cursor: "cur-42",
            revision: 42,
            serverTime: now,
            active: [
                MobileRadarItemSummary(
                    id: itemID,
                    revision: "rev-12",
                    source: "claude-code",
                    channel: "deploy",
                    text: "Approve production rollout?",
                    details: "Canary latency held steady at 42 ms.",
                    priority: "high",
                    updatedAt: now,
                    isRead: false,
                    isPinned: true,
                    archivedAt: nil,
                    hasPendingInteraction: true,
                    interactionID: "int-88",
                    roundHash: "rh-abc123",
                    expiresAt: now.addingTimeInterval(600),
                    actions: [
                        MobileActionDescriptor(
                            id: "approve",
                            label: "Approve",
                            style: "primary",
                            symbol: "checkmark.circle",
                            requiresInput: false,
                            requiresConfirmation: true,
                            isHighStakes: true
                        )
                    ],
                    decisionSheet: MobileDecisionSheetWire(
                        title: "Rollout Gate",
                        summary: "Confirm two key decisions before promoting.",
                        preselectNormalRecommendations: true,
                        items: [
                            MobileDecisionItemWire(
                                id: "d1",
                                title: "Enable traffic shift",
                                recommendation: "Shift 100% to new build",
                                meaning: "Routes all traffic to v5.3.0",
                                ifAccept: "Users receive v5.3.0 immediately",
                                ifOpposite: "Keeps canary at 10%",
                                acceptLabel: "Promote",
                                oppositeLabel: "Hold",
                                stakes: "high",
                                evidence: ["p99 latency 42ms", "0 error spikes"]
                            )
                        ]
                    ),
                    visualMock: MobileVisualMockManifest(
                        reviewID: "vm-01",
                        revision: 2,
                        title: "Mobile Header Layout",
                        viewportWidth: 390,
                        viewportHeight: 844,
                        allowPins: true,
                        variants: [
                            MobileVisualMockManifest.Variant(
                                id: "v-a",
                                label: "Obsidian Compact",
                                format: "png",
                                assetID: "asset-001",
                                byteCount: 64_120,
                                sha256: MobileCanonicalCrypto.sha256Hex("mock-image-bytes")
                            )
                        ]
                    ),
                    receiptPhase: "awaiting_user",
                    receiptDetail: nil,
                    bodyDigest: MobileCanonicalCrypto.sha256Hex("Approve production rollout?"),
                    isRemoteStream: false
                )
            ],
            archived: [
                MobileRadarItemSummary(
                    id: archivedID,
                    revision: "rev-09",
                    source: "codex",
                    channel: "ci",
                    text: "Nightly suite passed",
                    priority: "low",
                    updatedAt: now.addingTimeInterval(-300),
                    isRead: true,
                    archivedAt: now.addingTimeInterval(-60)
                )
            ]
        )

        let encodedSnapshot = try encoder.encode(snapshot)
        let decodedSnapshot = try decoder.decode(MobileBoardSnapshot.self, from: encodedSnapshot)
        #expect(decodedSnapshot == snapshot)

        let respondRequest = MobileSignedRespondRequest(
            operationID: UUID(),
            challengeID: "chal-77",
            signatureBase64: Data([0xDE, 0xAD, 0xBE, 0xEF]).base64EncodedString(),
            actionID: "approve",
            inputText: "Ship it after checking metrics",
            selectedVariantID: "v-a",
            visualPins: [
                MobileVisualPinWire(
                    id: "pin-1",
                    number: 1,
                    variantID: "v-a",
                    xPct: 0.42,
                    yPct: 0.18,
                    comment: "Tighten spacing by 4pt"
                )
            ],
            decisionAnswers: [
                "d1": MobileDecisionAnswerWire(choice: "accept", note: "Metrics look solid")
            ],
            expectedRevision: "rev-12",
            expectedRoundHash: "rh-abc123"
        )

        let encodedRequest = try encoder.encode(respondRequest)
        let decodedRequest = try decoder.decode(MobileSignedRespondRequest.self, from: encodedRequest)
        #expect(decodedRequest == respondRequest)

        let respondResponse = MobileSignedRespondResponse(
            operationID: respondRequest.operationID,
            responseID: UUID(),
            status: "accepted",
            receiptPhase: "delivered",
            detail: "Forwarded to claude-code",
            cursor: "cur-43",
            idempotent: false
        )
        #expect(try decoder.decode(MobileSignedRespondResponse.self, from: encoder.encode(respondResponse)) == respondResponse)

        let evidence = MobileItemEvidenceResponse(
            itemID: itemID,
            revision: "rev-12",
            canonicalBody: "CPU 94%\nSwap: 5,187 / 6,144 MB",
            bodyDigest: MobileCanonicalCrypto.sha256Hex("CPU 94%\nSwap: 5,187 / 6,144 MB"),
            source: "claude-code",
            updatedAt: now,
            threadMessages: [
                .init(id: "t-1", role: "agent", author: "Claude", text: "Ready to deploy", timestamp: now)
            ]
        )
        #expect(try decoder.decode(MobileItemEvidenceResponse.self, from: encoder.encode(evidence)) == evidence)
    }
}
