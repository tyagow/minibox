import Foundation
import MiniBoxCore
import Testing

@Suite
struct CapabilityRegistryTests {
    private typealias Registry = MiniBoxCapabilityRegistry

    @Test func catalogIsConsistent() throws {
        let all = Registry.all
        #expect(Registry.currentGeneration == all.map(\.sinceGeneration).max())
        #expect(Set(all.map(\.id)).count == all.count)
        let instructions = Registry.agentInstructionsMarkdown(serverPort: 5432)
        for capability in all {
            #expect(!capability.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(!capability.howToUse.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if capability.status == .active {
                #expect(instructions.contains(capability.id))
            }
            if let example = capability.examplePayload {
                _ = try JSONSerialization.jsonObject(with: Data(example.utf8))
            }
        }
        #expect(Registry.capabilities(since: 1) == Registry.latestHighlights())
    }

    @Test func discoveryPayloadsAdvertiseVisualReview() throws {
        let manifest = Registry.manifestDictionary(serverVersion: "5.2.0", serverPort: 5432)
        let health = Registry.compactHealthSummary()
        #expect(JSONSerialization.isValidJSONObject(manifest))
        #expect(JSONSerialization.isValidJSONObject(health))
        #expect(manifest["protocol_generation"] as? Int == 2)
        #expect(health["protocol_generation"] as? Int == 2)
        let entries = try #require(manifest["capabilities"] as? [[String: Any]])
        let ids = try #require(health["capability_ids"] as? [String])
        #expect(entries.contains { $0["id"] as? String == "visual_mock_review" })
        #expect(ids.contains("visual_mock_review"))
    }

    @Test func newSessionGetsOnlyCurrentHighlightsOnce() throws {
        let tracker = MiniBoxProtocolDeltaTracker()
        let update = try #require(tracker.consumeUpdate(for: " session\n"))
        #expect(update.protocolGeneration == 2)
        #expect(update.previousGeneration == nil)
        #expect(update.newCapabilities.map(\.id) == ["visual_mock_review"])
        #expect(JSONSerialization.isValidJSONObject(update.toDictionary()))
        #expect(tracker.consumeUpdate(for: "session") == nil)
    }

    @Test func clientReportedGenerationIsRemembered() {
        let tracker = MiniBoxProtocolDeltaTracker()
        #expect(tracker.consumeUpdate(for: "cli", clientKnownGeneration: 2) == nil)
        #expect(tracker.consumeUpdate(for: "cli") == nil)
    }

    @Test func readingInstructionsSuppressesUpdatesUntilReset() {
        let tracker = MiniBoxProtocolDeltaTracker()
        tracker.markSeen(clientKey: "ide")
        #expect(tracker.consumeUpdate(for: "ide") == nil)
        tracker.reset()
        #expect(tracker.consumeUpdate(for: "ide") != nil)
    }

    @Test func upgradeOnlyAnnouncesNewCapabilitiesOnce() throws {
        let tracker = MiniBoxProtocolDeltaTracker()
        tracker.markSeen(clientKey: "remote", generation: 2)
        let next = MiniBoxCapability(
            id: "future_feature", sinceGeneration: 3, title: "Future feature",
            summary: "Test a new generation.", howToUse: "Call future_feature."
        )
        let catalog = Registry.all + [next]
        let update = try #require(tracker.consumeUpdate(for: "remote", currentGeneration: 3, capabilities: catalog))
        #expect(update.previousGeneration == 2)
        #expect(update.protocolGeneration == 3)
        #expect(update.newCapabilities == [next])
        #expect(tracker.consumeUpdate(for: "remote", currentGeneration: 3, capabilities: catalog) == nil)
    }

    @Test func evictsLeastRecentlyUsedClientAtCapacity() {
        let tracker = MiniBoxProtocolDeltaTracker()
        for id in 0..<256 { tracker.markSeen(clientKey: "client-\(id)") }
        #expect(tracker.consumeUpdate(for: "client-0") == nil)
        tracker.markSeen(clientKey: "client-256")
        #expect(tracker.consumeUpdate(for: "client-0") == nil)
        #expect(tracker.consumeUpdate(for: "client-1") != nil)
    }
}
