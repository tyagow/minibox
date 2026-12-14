import Foundation
import MiniBoxSharedCore
import Testing

@Suite("MiniBoxStoryEngine & MiniBoxBench Corpus Gates")
struct MiniBoxStoryBenchTests {
    private let baseDate = Date(timeIntervalSince1970: 1_797_180_000)
    private let engine = MiniBoxStoryEngine()

    private func date(minutesAfter offset: Int) -> Date {
        baseDate.addingTimeInterval(TimeInterval(offset * 60))
    }

    @Test func conflictingPullRequestsKeepIndependentDecisionsAndBaselines() throws {
        let events = [1, 2].map { number in
            MiniBoxStoryEvent(id: "d\(number)", source: "ops", channel: "review",
                              title: "inc_alpha org/app#\(number)", body: "Approve?",
                              hasPendingDecision: true, decisionID: "d\(number)",
                              revision: number, timestamp: baseDate)
        }
        let stories = engine.buildStories(from: events)
        #expect(stories == engine.buildStories(from: events.reversed()))
        #expect(Set(stories.map(\.id)).count == 2)
        let first = try #require(stories.first { $0.events.first?.id == "d1" })
        let second = try #require(stories.first { $0.events.first?.id == "d2" })
        #expect(first.linkedStoryIDs == [second.id])
        #expect(first.decisionBranches.map(\.eventID) == ["d1"])
        #expect(second.decisionBranches.map(\.eventID) == ["d2"])
        let diffs = engine.computeDiffs(stories: stories, lastSeenRevisions: [first.id: 1, second.id: 0])
        #expect(diffs[first.id]?.hasMaterialChange == false)
        #expect(diffs[second.id]?.newDecisionBranches.map(\.eventID) == ["d2"])
    }

    // MARK: - 1. Deterministic Literal Anchor Extraction

    @Test("Extracts verbatim CIDRs, entity IDs, incident IDs, WebACLs, repo PRs, SHAs, threads, and dedupe keys without hallucination")
    func literalAnchorExtractionPreservesVerbatimTokens() {
        let anchors = MiniBoxAnchorExtractor.extract(
            title: "Active Defense [inc_ad_80253249] scraper burst from 80.253.249.14/32 on WebACL: `waf-prod-storefront`",
            body: """
            Tracked entity:subnet:qwins-80.253.249 hitting arn:aws:wafv2:us-east-1:123456789012:regional/webacl/prod-checkout-acl/99aabbcc
            Linked fix in filterbuy/active-defense#31 (commit 184a5ca) and PR #42 on thread:ops-waf-01.
            Also observed upstream 10.20.30.40/16 and bare origin IP 198.51.100.77 (app v1.2.3.4, invalid 999.1.2.3/24, 1.2.3.4/33).
            8 blind WebACLs detected; WebACL coverage status is 94%.
            """,
            fullContent: "Escalated on WebACL prod-api-edge while monitoring inc_ad_80253249.",
            dedupeKey: "  ad-qwins-block-v1  "
        )

        // Incident ID
        let incidents = anchors.filter { $0.kind == .incidentID }
        #expect(incidents.count == 1)
        #expect(incidents.first?.rawToken == "inc_ad_80253249")
        #expect(incidents.first?.canonicalValue == "inc_ad_80253249")
        #expect(incidents.first?.isStrongJoinKey == true)

        // Entity ID
        let entities = anchors.filter { $0.kind == .entityID }
        #expect(entities.map(\.rawToken) == ["entity:subnet:qwins-80.253.249"])
        #expect(entities.first?.isStrongJoinKey == true)

        // CIDRs: /32 normalized to /24, /16 normalized to exact network CIDR, invalid CIDRs rejected
        let cidrs = anchors.filter { $0.kind == .cidr }
        #expect(cidrs.count == 2)
        #expect(cidrs.contains(where: { $0.rawToken == "80.253.249.14/32" && $0.canonicalValue == "80.253.249.0/24" }))
        #expect(cidrs.contains(where: { $0.rawToken == "10.20.30.40/16" && $0.canonicalValue == "10.20.0.0/16" }))

        // Bare IPv4 preserved as non-strong metadata; version string v1.2.3.4 excluded
        let ips = anchors.filter { $0.kind == .ipAddress }
        #expect(ips.map(\.rawToken) == ["198.51.100.77"])
        #expect(ips.first?.isStrongJoinKey == false)

        // WebACLs: explicit waf-*, ARN, and structured WebACL name extracted; prose stopwords rejected
        let webACLs = anchors.filter { $0.kind == .webACL }
        #expect(Set(webACLs.map(\.canonicalValue)) == [
            "webacl:waf-prod-storefront",
            "webacl:prod-checkout-acl",
            "webacl:prod-api-edge"
        ])
        #expect(!webACLs.contains(where: { $0.rawToken.lowercased() == "coverage" || $0.rawToken.lowercased() == "detected" }))

        // Repo PRs: qualified owner/repo#31 + distinct bare PR #42
        let prs = anchors.filter { $0.kind == .repoPR }
        #expect(Set(prs.map(\.canonicalValue)) == ["filterbuy/active-defense#31", "pr#42"])

        // Commit SHA, Thread ID, and Explicit Dedupe Key
        #expect(anchors.contains(where: { $0.kind == .commitSHA && $0.rawToken == "184a5ca" && !$0.isStrongJoinKey }))
        #expect(anchors.contains(where: { $0.kind == .threadID && $0.rawToken == "thread:ops-waf-01" && !$0.isStrongJoinKey }))
        #expect(anchors.contains(where: { $0.kind == .explicitDedupeKey && $0.rawToken == "ad-qwins-block-v1" && $0.isStrongJoinKey }))
    }

    @Test("Preserves raw literal anchor provenance in story displayTitle when title omits it")
    func storyPreservesAnchorProvenanceFromBody() {
        let events = [
            MiniBoxStoryEvent(
                id: "e-prov-1",
                source: "active-defense",
                channel: "waf",
                title: "Automated scraper spike detected",
                body: "Tracked under inc_ad_qwins_99 and entity:subnet:80.253.249.0 for 80.253.249.19/32.",
                timestamp: date(minutesAfter: 1)
            )
        ]

        let stories = engine.buildStories(from: events)
        #expect(stories.count == 1)
        #expect(stories[0].primaryAnchor?.rawToken == "inc_ad_qwins_99")
        #expect(stories[0].displayTitle.contains("inc_ad_qwins_99"))
        #expect(stories[0].strongAnchors.contains(where: { $0.canonicalValue == "80.253.249.0/24" }))
        #expect(stories[0].strongAnchors.contains(where: { $0.rawToken == "entity:subnet:80.253.249.0" }))
    }

    // MARK: - 2. Strict Anti-False-Merge Rules & Many-to-Many Digests

    @Test("Zero false merges between distinct incidents, distinct PRs, and unrelated prose from the same agent")
    func zeroFalseMergesAcrossSameSourceAndSharedWebACL() {
        let events = [
            // Incident A on shared waf-prod-storefront
            MiniBoxStoryEvent(
                id: "inc-a-1",
                source: "active-defense",
                channel: "security",
                title: "Scraper burst inc_waf_101 on waf-prod-storefront",
                body: "Origin 80.253.249.0/24 hitting /catalog at 420 req/m.",
                dedupeKey: "waf-101-detect",
                timestamp: date(minutesAfter: 1)
            ),
            // Incident B on the SAME shared waf-prod-storefront — MUST NOT MERGE with inc_waf_101
            MiniBoxStoryEvent(
                id: "inc-b-1",
                source: "active-defense",
                channel: "security",
                title: "Credential stuffing inc_waf_202 on waf-prod-storefront",
                body: "Origin 185.220.101.0/24 hitting /login at 310 req/m.",
                dedupeKey: "waf-202-detect",
                timestamp: date(minutesAfter: 2)
            ),
            // Multi-incident digest citing BOTH inc_waf_101 and inc_waf_202 — MUST LINK, NEVER BRIDGE
            MiniBoxStoryEvent(
                id: "digest-1",
                source: "active-defense",
                channel: "security",
                title: "Hourly Active Defense Roundup",
                body: "Active incidents: inc_waf_101 (420 req/m) and inc_waf_202 (310 req/m) on waf-prod-storefront.",
                timestamp: date(minutesAfter: 5)
            ),
            // Shared-WebACL-only alert (no inc_ ID) when two distinct incidents share waf-prod-storefront — MUST NOT GUESS/MERGE
            MiniBoxStoryEvent(
                id: "shared-acl-only",
                source: "active-defense",
                channel: "security",
                title: "WebACL: waf-prod-storefront rule capacity at 82%",
                body: "General WCU utilization check without incident ID.",
                timestamp: date(minutesAfter: 5)
            ),
            // Two distinct PRs from same agent on same repo
            MiniBoxStoryEvent(
                id: "pr-31",
                source: "brain-review",
                channel: "reviews",
                title: "Review complete for filterbuy/active-defense#31",
                body: "All 5 checks green on WAF approval path.",
                timestamp: date(minutesAfter: 6)
            ),
            MiniBoxStoryEvent(
                id: "pr-32",
                source: "brain-review",
                channel: "reviews",
                title: "Review complete for filterbuy/active-defense#32",
                body: "All 5 checks green on Terraform output tags.",
                timestamp: date(minutesAfter: 7)
            ),
            // Two unrelated prose-only alerts from same source with similar wording
            MiniBoxStoryEvent(
                id: "prose-1",
                source: "ops-agent",
                channel: "alerts",
                title: "Latency warning on checkout worker pool",
                body: "p99 response time reached 640ms on checkout workers.",
                timestamp: date(minutesAfter: 8)
            ),
            MiniBoxStoryEvent(
                id: "prose-2",
                source: "ops-agent",
                channel: "alerts",
                title: "Latency warning on billing export pool",
                body: "p99 response time reached 710ms on billing export workers.",
                timestamp: date(minutesAfter: 9)
            )
        ]

        let stories = engine.buildStories(from: events)
        // Expected: 8 separate rows (inc_waf_101, inc_waf_202, digest, shared-acl-only, pr#31, pr#32, prose-1, prose-2)
        #expect(stories.count == 8)

        let story101 = stories.first(where: { $0.primaryAnchor?.canonicalValue == "inc_waf_101" })
        let story202 = stories.first(where: { $0.primaryAnchor?.canonicalValue == "inc_waf_202" })
        let digestStory = stories.first(where: { $0.isMultiSituationDigest })

        #expect(story101 != nil)
        #expect(story202 != nil)
        #expect(digestStory != nil)
        #expect(story101?.events.map(\.id) == ["inc-a-1"])
        #expect(story202?.events.map(\.id) == ["inc-b-1"])

        // Many-to-many links exist without merging histories
        if let id101 = story101?.id, let id202 = story202?.id, let digestID = digestStory?.id {
            #expect(story101?.linkedStoryIDs.contains(id202) == true)
            #expect(story101?.linkedStoryIDs.contains(digestID) == true)
            #expect(story101?.linkedDigestEventIDs == ["digest-1"])
            #expect(story202?.linkedDigestEventIDs == ["digest-1"])
            #expect(digestStory?.linkedStoryIDs.contains(id101) == true)
            #expect(digestStory?.linkedStoryIDs.contains(id202) == true)
        }
    }

    // MARK: - 3. 100% Independent Pending Decision Branch Preservation

    @Test("Preserves 100% of independent pending decision branches inside a shared incident story across multiple dedupe keys")
    func independentDecisionBranchesNeverCollapseOrOverwrite() {
        let events = [
            MiniBoxStoryEvent(
                id: "ad-1",
                source: "active-defense",
                channel: "security",
                title: "Incident inc_ad_777 opened for 80.253.249.0/24",
                body: "Initial traffic anomaly on storefront.",
                dedupeKey: "k-open",
                priority: "high",
                revision: 1,
                timestamp: date(minutesAfter: 1),
                isRead: true
            ),
            MiniBoxStoryEvent(
                id: "ad-2",
                source: "active-defense",
                channel: "security",
                title: "Approve /24 block for 80.253.249.14/32",
                body: "Block CIDR 80.253.249.0/24 on waf-prod-storefront?",
                dedupeKey: "k-decision-block",
                priority: "breaking",
                hasPendingDecision: true,
                decisionID: "dec_block_80_253_249",
                revision: 2,
                timestamp: date(minutesAfter: 2)
            ),
            MiniBoxStoryEvent(
                id: "ad-3",
                source: "active-defense",
                channel: "security",
                title: "Traffic telemetry update for inc_ad_777",
                body: "Sustained 510 req/m from 80.253.249.0/24.",
                dedupeKey: "k-telemetry",
                priority: "info",
                hasPendingDecision: false,
                revision: 3,
                timestamp: date(minutesAfter: 4)
            ),
            MiniBoxStoryEvent(
                id: "ad-4",
                source: "active-defense",
                channel: "security",
                title: "Approve CAPTCHA challenge rule for inc_ad_777",
                body: "Enable strict rate rule on checkout API while block propagates?",
                dedupeKey: "k-decision-rate",
                priority: "high",
                hasPendingDecision: true,
                decisionID: "dec_rate_rule_777",
                revision: 4,
                timestamp: date(minutesAfter: 5)
            ),
            MiniBoxStoryEvent(
                id: "ad-5",
                source: "active-defense",
                channel: "security",
                title: "Approve partner allowlist exception for inc_ad_777",
                body: "Pending approval without explicit decision ID still stays independent.",
                dedupeKey: "k-decision-anon",
                priority: "high",
                hasPendingDecision: true,
                decisionID: nil,
                revision: 5,
                timestamp: date(minutesAfter: 6)
            )
        ]

        let stories = engine.buildStories(from: events)
        #expect(stories.count == 1)

        let story = stories[0]
        #expect(story.events.count == 5)
        #expect(story.pendingDecisionCount == 3)
        #expect(story.decisionBranches.count == 3)
        #expect(Set(story.decisionBranches.map(\.decisionID)) == [
            "dec_block_80_253_249",
            "dec_rate_rule_777",
            "event:ad-5"
        ])
    }

    // MARK: - 4. Silent ×N Noise Folding & Escalation Rescue

    @Test("Folds volatile-timestamp heartbeats into ×N while rescuing priority escalations and numeric changes")
    func silentNoiseFoldingAndEscalationRescue() {
        let events = [
            // Anchorless heartbeat stream with volatile timestamps
            MiniBoxStoryEvent(
                id: "hb-1",
                source: "sensor-watch",
                channel: "ops",
                title: "WAF sensor heartbeat #1 at 2026-12-13T10:00:00Z",
                body: "14/14 sensors healthy (checked 2m ago, uptime 12h 00m).",
                priority: "info",
                revision: 1,
                timestamp: date(minutesAfter: 0),
                isRead: true
            ),
            MiniBoxStoryEvent(
                id: "hb-2",
                source: "sensor-watch",
                channel: "ops",
                title: "WAF sensor heartbeat #2 at 2026-12-13T10:15:00Z",
                body: "14/14 sensors healthy (checked 1m ago, uptime 12h 15m).",
                priority: "info",
                revision: 2,
                timestamp: date(minutesAfter: 15)
            ),
            MiniBoxStoryEvent(
                id: "hb-3",
                source: "sensor-watch",
                channel: "ops",
                title: "WAF sensor heartbeat #3 at 2026-12-13T10:30:00Z",
                body: "14/14 sensors healthy (checked 5m ago, uptime 12h 30m).",
                priority: "info",
                revision: 3,
                timestamp: date(minutesAfter: 30)
            ),
            // Anchored stream: heartbeat folded, then priority escalation rescued, then new metric evidence rescued
            MiniBoxStoryEvent(
                id: "st-1",
                source: "active-defense",
                channel: "waf",
                title: "Monitoring entity:edge-us-east at 10:00 UTC",
                body: "Blocked rate steady at 120 req/m.",
                priority: "info",
                revision: 1,
                timestamp: date(minutesAfter: 1),
                isRead: true
            ),
            MiniBoxStoryEvent(
                id: "st-2",
                source: "active-defense",
                channel: "waf",
                title: "Monitoring entity:edge-us-east at 10:15 UTC",
                body: "Blocked rate steady at 120 req/m.",
                priority: "info",
                revision: 2,
                timestamp: date(minutesAfter: 16)
            ),
            MiniBoxStoryEvent(
                id: "st-3",
                source: "active-defense",
                channel: "waf",
                title: "Monitoring entity:edge-us-east at 10:20 UTC",
                body: "Blocked rate steady at 120 req/m.",
                priority: "breaking",
                revision: 3,
                timestamp: date(minutesAfter: 21)
            ),
            MiniBoxStoryEvent(
                id: "st-4",
                source: "active-defense",
                channel: "waf",
                title: "Monitoring entity:edge-us-east at 10:25 UTC",
                body: "Blocked rate surged to 980 req/m.",
                priority: "breaking",
                revision: 4,
                timestamp: date(minutesAfter: 26)
            )
        ]

        let stories = engine.buildStories(from: events)
        #expect(stories.count == 2)

        let heartbeatStory = stories.first(where: { $0.sources == ["sensor-watch"] })
        #expect(heartbeatStory?.foldedNoiseCount == 2)
        #expect(heartbeatStory?.noiseFoldBadge == "×3")
        #expect(heartbeatStory?.hasPriorityEscalation == false)

        // Baseline diff on pure folded noise after rev 1 reports NO material change
        if let hb = heartbeatStory {
            let hbDiff = engine.diff(for: hb, lastSeenRevision: 1)
            #expect(hbDiff.hasMaterialChange == false)
            #expect(hbDiff.addedLines.isEmpty)
            #expect(hbDiff.newFoldedNoiseCount == 2)
        }

        let edgeStory = stories.first(where: { $0.primaryAnchor?.rawToken == "entity:edge-us-east" })
        #expect(edgeStory != nil)
        #expect(edgeStory?.foldedEventIDs == ["st-2"])
        #expect(edgeStory?.foldedNoiseCount == 1)
        // st-3 (priority escalation) and st-4 (980 req/m new numeric evidence) are BOTH rescued!
        #expect(edgeStory?.substantiveEventIDs == ["st-1", "st-3", "st-4"])
        #expect(edgeStory?.hasPriorityEscalation == true)
        #expect(edgeStory?.highestPriority == "breaking")

        if let edge = edgeStory {
            let edgeDiff = engine.diff(for: edge, lastSeenRevision: 1)
            #expect(edgeDiff.hasMaterialChange == true)
            #expect(edgeDiff.priorityEscalated == true)
            #expect(edgeDiff.addedLines == ["Blocked rate surged to 980 req/m."])
            #expect(edgeDiff.newFoldedNoiseCount == 1)
        }
    }

    // MARK: - 5. lastSeenRevision Baseline Diff on 56-Line Dossier

    @Test("lastSeenRevision baseline diff isolates only genuinely new lines, anchors, and decisions from a 56-line dossier")
    func baselineDiffIsolatesDeltaInLargeDossier() {
        let unchangedLines = (1...54).map { idx in
            "SensorRow \(String(format: "%02d", idx)) | WebACL: waf-prod-storefront | status=NOMINAL | latency=\(20 + idx)ms"
        }
        let rev1Dossier = (["Incident inc_ad_dossier_56 baseline dossier"] + unchangedLines + ["Origin count: 30"]).joined(separator: "\n")
        let rev3Dossier = (
            ["Incident inc_ad_dossier_56 baseline dossier"]
            + unchangedLines
            + [
                "Origin count: 30",
                "NEW ALERT: Unprotected origin 203.0.113.0/24 bypassed rate limit",
                "ACTION REQUIRED: Approve emergency block on waf-prod-storefront"
            ]
        ).joined(separator: "\n")

        let events = [
            MiniBoxStoryEvent(
                id: "dos-1",
                source: "active-defense",
                channel: "waf",
                title: "WebACL Audit inc_ad_dossier_56",
                body: "56-line baseline audit",
                fullContent: rev1Dossier,
                priority: "info",
                revision: 1,
                timestamp: date(minutesAfter: 0),
                isRead: true
            ),
            MiniBoxStoryEvent(
                id: "dos-2",
                source: "active-defense",
                channel: "waf",
                title: "WebACL Audit inc_ad_dossier_56",
                body: "56-line baseline audit",
                fullContent: rev1Dossier + "\nChecked at 2026-12-13T10:15:00Z",
                priority: "info",
                revision: 2,
                timestamp: date(minutesAfter: 15)
            ),
            MiniBoxStoryEvent(
                id: "dos-3",
                source: "active-defense",
                channel: "waf",
                title: "WebACL Audit inc_ad_dossier_56",
                body: "56-line baseline audit",
                fullContent: rev3Dossier,
                priority: "high",
                hasPendingDecision: true,
                decisionID: "dec_emergency_block_203",
                revision: 3,
                timestamp: date(minutesAfter: 30)
            )
        ]

        let stories = engine.buildStories(from: events)
        #expect(stories.count == 1)
        let story = stories[0]

        let diffs = engine.computeDiffs(stories: stories, lastSeenRevisions: [story.id: 1])
        let diff = diffs[story.id]

        #expect(diff != nil)
        #expect(diff?.hasMaterialChange == true)
        #expect(diff?.priorityEscalated == true)
        #expect(diff?.newDecisionBranches.map(\.decisionID) == ["dec_emergency_block_203"])
        #expect(diff?.newAnchors.contains(where: { $0.kind == .cidr && $0.canonicalValue == "203.0.113.0/24" }) == true)
        #expect(diff?.newAnchorCount == 1)
        #expect(diff?.addedLines.contains("NEW ALERT: Unprotected origin 203.0.113.0/24 bypassed rate limit") == true)
        #expect(diff?.addedLines.contains("ACTION REQUIRED: Approve emergency block on waf-prod-storefront") == true)
        #expect((diff?.addedLines.count ?? 99) <= 3)
        #expect((diff?.unchangedLineCount ?? 0) >= 56)
        #expect((diff?.lineReductionRatio ?? 0.0) > 0.90)
    }

    // MARK: - 6. Full 60-Event Realistic MiniBoxBench Corpus Gate

    @Test("MiniBoxBench 60-event realistic corpus clears >= 35% row cut, 0 false merges, 100% decision preservation, and strong diff reduction")
    func fullSixtyEventMiniBoxBenchGate() {
        let corpus = buildRealisticSixtyEventCorpus()
        #expect(corpus.count == 60)

        let report = engine.evaluateBench(corpus: corpus)

        #expect(report.rawEventCount == 60)
        #expect(report.storyRowCount == 24)
        #expect(report.rowReductionRatio >= 0.35)
        #expect(report.falseMergeCount == 0)
        #expect(report.pendingDecisionInputCount == 10)
        #expect(report.pendingDecisionPreservedCount == 10)
        #expect(report.decisionPreservationRatio == 1.0)
        #expect(report.noiseEventsFoldedCount >= 11)
        #expect(report.evaluatedDiffStoryCount >= 4)
        #expect(report.averageDiffLineReductionRatio >= 0.70)
    }

    // MARK: - Realistic 60-Event Corpus Builder

    private func buildRealisticSixtyEventCorpus() -> [MiniBoxBenchLabeledEvent] {
        var items: [MiniBoxBenchLabeledEvent] = []
        var minute = 0

        func add(
            id: String,
            truth: String,
            source: String,
            channel: String,
            title: String,
            body: String,
            fullContent: String? = nil,
            dedupeKey: String? = nil,
            priority: String = "info",
            decision: String? = nil,
            revision: Int = 1,
            isRead: Bool = false
        ) {
            minute += 2
            items.append(MiniBoxBenchLabeledEvent(
                event: MiniBoxStoryEvent(
                    id: id,
                    source: source,
                    channel: channel,
                    title: title,
                    body: body,
                    fullContent: fullContent,
                    dedupeKey: dedupeKey,
                    priority: priority,
                    hasPendingDecision: decision != nil,
                    decisionID: decision,
                    revision: revision,
                    timestamp: date(minutesAfter: minute),
                    isRead: isRead
                ),
                groundTruthSituationID: truth
            ))
        }

        // Helper to generate realistic 36-line operational table dossier
        func makeDossier(header: String, webACL: String = "waf-prod-storefront", rowCount: Int, extraLines: [String] = []) -> String {
            let rows = (1...rowCount).map { i in
                "| origin-\(String(format: "%02d", i)) | \(webACL) | active | \(10 + i)ms |"
            }
            return ([header, "| Origin | WebACL | State | Latency |"] + rows + extraLines).joined(separator: "\n")
        }

        // 1. Active Defense Incident #1 (6 events, 4 dedupe keys, 2 independent decisions, 1 folded repeat, 40-line dossier delta)
        let qwinsBaseDossier = makeDossier(header: "QWINS inc_ad_80253249 baseline for 80.253.249.0/24", rowCount: 38)
        add(
            id: "qwins-1", truth: "sit_qwins", source: "active-defense", channel: "security",
            title: "Active Defense [inc_ad_80253249] QWINS burst 80.253.249.0/24",
            body: "Entity entity:subnet:qwins-80.253.249 hitting waf-prod-storefront at 480 req/m.",
            fullContent: qwinsBaseDossier, dedupeKey: "ad-qwins-open", priority: "high", revision: 1, isRead: true
        )
        add(
            id: "qwins-2", truth: "sit_qwins", source: "active-defense", channel: "security",
            title: "Active Defense [inc_ad_80253249] QWINS burst 80.253.249.0/24",
            body: "Entity entity:subnet:qwins-80.253.249 hitting waf-prod-storefront at 480 req/m.",
            fullContent: qwinsBaseDossier, dedupeKey: "ad-qwins-repeat", priority: "info", revision: 2
        )
        add(
            id: "qwins-3", truth: "sit_qwins", source: "active-defense", channel: "security",
            title: "[NEEDS DECISION] Block 80.253.249.14/32 on waf-prod-storefront",
            body: "Approve permanent /24 CIDR block for inc_ad_80253249?",
            dedupeKey: "ad-qwins-dec-block", priority: "breaking", decision: "dec_block_qwins_cidr", revision: 3
        )
        add(
            id: "qwins-4", truth: "sit_qwins", source: "active-defense", channel: "security",
            title: "[NEEDS DECISION] Tighten storefront rate limit for inc_ad_80253249",
            body: "Lower /catalog threshold from 300 to 120 req/m for entity:subnet:qwins-80.253.249?",
            dedupeKey: "ad-qwins-dec-rate", priority: "high", decision: "dec_add_rate_rule", revision: 4
        )
        add(
            id: "qwins-5", truth: "sit_qwins", source: "active-defense", channel: "security",
            title: "QWINS telemetry delta for 80.253.249.0/24",
            body: "Updated dossier attached.",
            fullContent: makeDossier(
                header: "QWINS inc_ad_80253249 baseline for 80.253.249.0/24",
                rowCount: 38,
                extraLines: ["DELTA: 403 block ratio climbed from 12% to 88%", "DELTA: peak 640 req/m on /search"]
            ),
            dedupeKey: "ad-qwins-delta", priority: "high", revision: 5
        )
        add(
            id: "qwins-6", truth: "sit_qwins", source: "active-defense", channel: "security",
            title: "QWINS telemetry delta for 80.253.249.0/24",
            body: "Updated dossier attached.",
            fullContent: makeDossier(
                header: "QWINS inc_ad_80253249 baseline for 80.253.249.0/24",
                rowCount: 38,
                extraLines: ["DELTA: 403 block ratio climbed from 12% to 88%", "DELTA: peak 640 req/m on /search"]
            ),
            dedupeKey: "ad-qwins-delta", priority: "info", revision: 6
        )

        // 2. Active Defense Incident #2 (5 events — shares waf-prod-storefront with #1, MUST NOT MERGE)
        add(
            id: "tor-1", truth: "sit_tor_login", source: "active-defense", channel: "security",
            title: "Login probe inc_ad_185220101 on waf-prod-storefront",
            body: "185.220.101.0/24 probing /account/login at 190 req/m.",
            dedupeKey: "ad-tor-open", priority: "info", revision: 1, isRead: true
        )
        add(
            id: "tor-2", truth: "sit_tor_login", source: "active-defense", channel: "security",
            title: "Login probe inc_ad_185220101 on waf-prod-storefront",
            body: "185.220.101.0/24 probing /account/login at 190 req/m.",
            dedupeKey: "ad-tor-hb", priority: "info", revision: 2
        )
        add(
            id: "tor-3", truth: "sit_tor_login", source: "active-defense", channel: "security",
            title: "Escalation inc_ad_185220101 credential stuffing confirmed",
            body: "185.220.101.33/32 triggered 42 failed logins/min.",
            dedupeKey: "ad-tor-escalate", priority: "breaking", revision: 3
        )
        add(
            id: "tor-4", truth: "sit_tor_login", source: "active-defense", channel: "security",
            title: "[NEEDS DECISION] Challenge 185.220.101.0/24 on waf-prod-storefront",
            body: "Enable Managed Challenge for inc_ad_185220101?",
            dedupeKey: "ad-tor-decision", priority: "high", decision: "dec_challenge_tor_exit", revision: 4
        )
        add(
            id: "tor-5", truth: "sit_tor_login", source: "active-defense", channel: "security",
            title: "Escalation inc_ad_185220101 credential stuffing confirmed",
            body: "185.220.101.33/32 triggered 42 failed logins/min.",
            dedupeKey: "ad-tor-hb2", priority: "info", revision: 5
        )

        // 3. Active Defense Incident #3 (4 events — /32 joins /24, 2 folded repeats)
        add(
            id: "cred-1", truth: "sit_cred_45", source: "active-defense", channel: "security",
            title: "Botnet wave inc_ad_45142212 from 45.142.212.0/24",
            body: "Actor entity:actor:stuffer-45 probing API tokens at 10:00 UTC.",
            priority: "medium", revision: 1, isRead: true
        )
        add(
            id: "cred-2", truth: "sit_cred_45", source: "active-defense", channel: "security",
            title: "Botnet wave inc_ad_45142212 from 45.142.212.0/24",
            body: "Actor entity:actor:stuffer-45 probing API tokens at 10:15 UTC.",
            priority: "info", revision: 2
        )
        add(
            id: "cred-3", truth: "sit_cred_45", source: "active-defense", channel: "security",
            title: "Single host 45.142.212.19/32 auto-throttled",
            body: "Rate cap engaged on 45.142.212.19/32.",
            priority: "medium", revision: 3
        )
        add(
            id: "cred-4", truth: "sit_cred_45", source: "active-defense", channel: "security",
            title: "Botnet wave inc_ad_45142212 from 45.142.212.0/24",
            body: "Actor entity:actor:stuffer-45 probing API tokens at 10:45 UTC.",
            priority: "info", revision: 4
        )

        // 4. WebACL Coverage Audit (4 events — 36-line audit table + 2 folded repeats + 1 small delta)
        let auditBase = makeDossier(header: "WebACL: waf-checkout-api coverage audit", webACL: "waf-checkout-api", rowCount: 34)
        add(
            id: "audit-1", truth: "sit_waf_audit", source: "waf-auditor", channel: "security",
            title: "Coverage audit WebACL: waf-checkout-api at 09:00 UTC",
            body: "Baseline coverage snapshot.",
            fullContent: auditBase, dedupeKey: "webacl-audit-checkout", priority: "info", revision: 1, isRead: true
        )
        add(
            id: "audit-2", truth: "sit_waf_audit", source: "waf-auditor", channel: "security",
            title: "Coverage audit WebACL: waf-checkout-api at 10:00 UTC",
            body: "Baseline coverage snapshot.",
            fullContent: auditBase, dedupeKey: "webacl-audit-checkout", priority: "info", revision: 2
        )
        add(
            id: "audit-3", truth: "sit_waf_audit", source: "waf-auditor", channel: "security",
            title: "Coverage audit WebACL: waf-checkout-api at 11:00 UTC",
            body: "Baseline coverage snapshot.",
            fullContent: auditBase, dedupeKey: "webacl-audit-checkout", priority: "info", revision: 3
        )
        add(
            id: "audit-4", truth: "sit_waf_audit", source: "waf-auditor", channel: "security",
            title: "Coverage audit WebACL: waf-checkout-api at 12:00 UTC",
            body: "Baseline coverage snapshot.",
            fullContent: makeDossier(
                header: "WebACL: waf-checkout-api coverage audit",
                webACL: "waf-checkout-api",
                rowCount: 34,
                extraLines: ["GAP: /api/v2/refunds missing rate-limit rule"]
            ),
            dedupeKey: "webacl-audit-checkout", priority: "warning", revision: 4
        )

        // 5. brain-review PR Thread #1 (6 events, 2 independent pending decisions)
        let pr31Dossier = (1...24).map { "Check \($0): filterbuy/active-defense#31 rule-gate-\($0) PASS" }.joined(separator: "\n")
        add(
            id: "pr31-1", truth: "sit_pr31", source: "brain-review", channel: "code",
            title: "Review started on filterbuy/active-defense#31",
            body: "Inspecting 2-way approval handler.",
            fullContent: pr31Dossier, priority: "info", revision: 1, isRead: true
        )
        add(
            id: "pr31-2", truth: "sit_pr31", source: "brain-review", channel: "code",
            title: "Findings posted on filterbuy/active-defense#31",
            body: "Found 2 P1 signature validation items.",
            priority: "medium", revision: 2, isRead: true
        )
        add(
            id: "pr31-3", truth: "sit_pr31", source: "brain-review", channel: "code",
            title: "[NEEDS DECISION] Approve WAF gate on filterbuy/active-defense#31",
            body: "Confirm approver allowlist policy before merge?",
            priority: "high", decision: "dec_approve_pr31_waf_gate", revision: 3
        )
        add(
            id: "pr31-4", truth: "sit_pr31", source: "brain-review", channel: "code",
            title: "[NEEDS DECISION] Confirm ECS rollout path for filterbuy/active-defense#31",
            body: "Deploy directly to ECS or open Terraform PR?",
            priority: "high", decision: "dec_confirm_ecs_rollout", revision: 4
        )
        add(
            id: "pr31-5", truth: "sit_pr31", source: "brain-review", channel: "code",
            title: "CI green on filterbuy/active-defense#31",
            body: "All 313 unit tests passed.",
            fullContent: pr31Dossier + "\nNEW: 313/313 tests passed on commit a1b2c3d",
            priority: "info", revision: 5
        )
        add(
            id: "pr31-6", truth: "sit_pr31", source: "brain-review", channel: "code",
            title: "CI green on filterbuy/active-defense#31",
            body: "All 313 unit tests passed.",
            fullContent: pr31Dossier + "\nNEW: 313/313 tests passed on commit a1b2c3d",
            priority: "info", revision: 6
        )

        // 6. brain-review PR Thread #2 (3 events, SAME source & repo, MUST NOT MERGE with #31)
        add(
            id: "pr32-1", truth: "sit_pr32", source: "brain-review", channel: "code",
            title: "Review started on filterbuy/active-defense#32",
            body: "Inspecting IPv6 CIDR parser.", priority: "info", revision: 1, isRead: true
        )
        add(
            id: "pr32-2", truth: "sit_pr32", source: "brain-review", channel: "code",
            title: "Lint clean on filterbuy/active-defense#32",
            body: "Zero warnings in parser module.", priority: "info", revision: 2
        )
        add(
            id: "pr32-3", truth: "sit_pr32", source: "brain-review", channel: "code",
            title: "Lint clean on filterbuy/active-defense#32",
            body: "Zero warnings in parser module.", priority: "info", revision: 3
        )

        // 7. MiniBox PR #15 Stream (5 events, 1 pending decision)
        let pr15Dossier = (1...22).map { "Gate \($0): tyagow/minibox#15 check-\($0) green" }.joined(separator: "\n")
        add(
            id: "mb15-1", truth: "sit_mb15", source: "codex-ci", channel: "code",
            title: "Build started for tyagow/minibox#15",
            body: "Compiling Swift 6 release targets.",
            fullContent: pr15Dossier, priority: "info", revision: 1, isRead: true
        )
        add(
            id: "mb15-2", truth: "sit_mb15", source: "codex-ci", channel: "code",
            title: "Adversarial audit clean on tyagow/minibox#15",
            body: "0 P0 findings remaining.", priority: "info", revision: 2, isRead: true
        )
        add(
            id: "mb15-3", truth: "sit_mb15", source: "codex-ci", channel: "code",
            title: "Screenshot pack rendered for tyagow/minibox#15",
            body: "All 7 obsidian previews verified.", priority: "info", revision: 3
        )
        add(
            id: "mb15-4", truth: "sit_mb15", source: "codex-ci", channel: "code",
            title: "[NEEDS DECISION] Ship v5.2.9 from tyagow/minibox#15",
            body: "Ready to tag and publish GitHub release?",
            priority: "high", decision: "dec_ship_v529", revision: 4
        )
        add(
            id: "mb15-5", truth: "sit_mb15", source: "codex-ci", channel: "code",
            title: "Smoke check green on tyagow/minibox#15",
            body: "Idle CPU measured at 0.4%.",
            fullContent: pr15Dossier + "\nNEW: Live signed smoke check passed at 0.4% idle CPU",
            priority: "info", revision: 5
        )

        // 8. CI Alert Stream (4 events, 1 folded repeat, 1 pending decision)
        add(
            id: "ci-1", truth: "sit_ecs_pipeline", source: "ci-runner", channel: "deploy",
            title: "Canary warning on entity:pipeline:deploy-prod-ecs",
            body: "Error rate 1.4% on canary task at 11:00 UTC.", priority: "warning", revision: 1, isRead: true
        )
        add(
            id: "ci-2", truth: "sit_ecs_pipeline", source: "ci-runner", channel: "deploy",
            title: "Canary warning on entity:pipeline:deploy-prod-ecs",
            body: "Error rate 1.4% on canary task at 11:05 UTC.", priority: "info", revision: 2
        )
        add(
            id: "ci-3", truth: "sit_ecs_pipeline", source: "ci-runner", channel: "deploy",
            title: "Canary stabilized on entity:pipeline:deploy-prod-ecs",
            body: "Error rate dropped to 0.1% after warm-up.", priority: "info", revision: 3
        )
        add(
            id: "ci-4", truth: "sit_ecs_pipeline", source: "ci-runner", channel: "deploy",
            title: "[NEEDS DECISION] Promote entity:pipeline:deploy-prod-ecs to 100%",
            body: "Promote canary or hold traffic at 10%?",
            priority: "high", decision: "dec_hold_canary", revision: 4
        )

        // 9. Anchorless Sensor Heartbeats (6 events -> folds into 1 row, 5 noise folded)
        for idx in 1...6 {
            let hh = 9 + (idx / 4)
            let mm = (idx * 15) % 60
            add(
                id: "sensor-hb-\(idx)",
                truth: "sit_sensor_hb",
                source: "sensor-watch",
                channel: "ops",
                title: "Heartbeat #\(idx) nominal at \(String(format: "%02d:%02d", hh, mm)) UTC",
                body: "All 14 edge sensors green (checked \(idx)m ago, uptime 18h \(String(format: "%02d", mm))m).",
                priority: "info",
                revision: idx,
                isRead: idx == 1
            )
        }

        // 10. Multi-Incident Daily Ops Digest (3 repeated digests citing inc_ad_80253249 AND inc_ad_185220101 -> 1 digest row, 2 folded)
        for idx in 1...3 {
            add(
                id: "digest-\(idx)",
                truth: "sit_ops_digest",
                source: "active-defense",
                channel: "digest",
                title: "Active Defense Hourly Digest at 1\(idx):00 UTC",
                body: "Tracking inc_ad_80253249 and inc_ad_185220101 across production edge.",
                dedupeKey: "hourly-ad-digest",
                priority: "info",
                revision: idx,
                isRead: idx == 1
            )
        }

        // 11. 14 Unrelated Independent Solo Events & Decisions (ZERO false merges!)
        let solos: [(String, String, String, String, String, String?)] = [
            ("solo-1", "midas", "finance", "Treasury bond yield crossed 4.65%", "10Y US Treasury moved +9 bps today.", nil),
            ("solo-2", "midas", "finance", "Monthly AWS invoice forecast updated", "Projected spend is $4,120 vs $4,000 budget.", nil),
            ("solo-3", "vita", "health", "Whoop recovery score 84% (green)", "HRV 71ms, RHR 49 bpm, sleep efficiency 93%.", nil),
            ("solo-4", "vita", "health", "High strain reminder after dirt jump session", "Hydrate and target 8h sleep tonight.", nil),
            ("solo-5", "ops-agent", "alerts", "Redis eviction counter ticked to 12", "Cache shard redis-cart-02 hit 82% memory.", nil),
            ("solo-6", "ops-agent", "alerts", "Postgres autovacuum completed on orders", "Reclaimed 1.8 GB dead tuples in 44 seconds.", nil),
            ("solo-7", "ops-agent", "alerts", "Stripe webhook delivery latency normal", "Median callback latency 180ms across 1,240 events.", nil),
            ("solo-8", "ops-agent", "alerts", "S3 lifecycle archival job finished", "Moved 42 GB access logs to Glacier Instant Retrieval.", nil),
            ("solo-9", "ops-agent", "alerts", "CloudFront cache hit ratio 96.2%", "Static asset hit rate up +1.1 pp week-over-week.", nil),
            ("solo-10", "brain-review", "code", "Weekly dependency audit summary", "Zero critical CVEs across 18 Swift and Python repos.", nil),
            ("solo-11", "ci-runner", "deploy", "macOS runner disk usage at 64%", "Xcode DerivedData cleanup freed 19 GB.", nil),
            ("solo-12", "ops-agent", "decisions", "[NEEDS DECISION] Renew filterbuy-internal.net domain", "Auto-renew expires in 14 days ($18/yr).", "dec_renew_domain"),
            ("solo-13", "ci-runner", "decisions", "[NEEDS DECISION] Upgrade GitHub macOS runner to 15.4", "New image adds Swift 6.1 preinstalled.", "dec_upgrade_runner"),
            ("solo-14", "security-bot", "decisions", "[NEEDS DECISION] Rotate Slack webhook signing secret", "Scheduled 90-day rotation window is open.", "dec_rotate_webhook_secret")
        ]

        for (id, source, channel, title, body, decision) in solos {
            add(
                id: id,
                truth: "sit_\(id)",
                source: source,
                channel: channel,
                title: title,
                body: body,
                priority: decision != nil ? "high" : "info",
                decision: decision,
                revision: 1
            )
        }

        return items
    }
}
