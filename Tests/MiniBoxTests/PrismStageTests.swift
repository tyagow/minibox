import AppKit
import Carbon.HIToolbox
import Foundation
import MiniBoxCore
import PrismTool
import QuartzCore
import Testing

@Suite("Prism Spatial Stage — 3D geometry, connectors, parser, procedural sound & wiring")
struct PrismStageTests {

    // MARK: - Fixtures

    /// Visible frames from a 1024×600 netbook up to 5K/6K ultrawides, including offset secondary displays.
    static let screens: [CGRect] = [
        CGRect(x: 0, y: 0, width: 1024, height: 600),
        CGRect(x: 0, y: 25, width: 1280, height: 695),
        CGRect(x: 0, y: 70, width: 1440, height: 805),
        CGRect(x: 0, y: 0, width: 1512, height: 944),
        CGRect(x: 0, y: 0, width: 1728, height: 1079),
        CGRect(x: 0, y: 0, width: 2560, height: 1415),
        CGRect(x: -3440, y: 120, width: 3440, height: 1415),
        CGRect(x: 0, y: 0, width: 3008, height: 1667),
        CGRect(x: 1920, y: -1080, width: 5120, height: 2135),
        CGRect(x: 0, y: 0, width: 6016, height: 3361)
    ]

    private static func overlapArea(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        return i.isNull ? 0 : i.width * i.height
    }

    private static func layout(
        _ mode: PrismStageLayoutMode,
        _ screen: CGRect,
        context: Bool = true,
        expanded: Bool = false
    ) -> PrismStageLayout {
        PrismStageGeometryCalculator.layout(
            mode: mode,
            visibleFrame: screen,
            hasContextSatellite: context,
            isAssistantExpanded: expanded
        )
    }

    // MARK: - Layout modes & preferences

    @Test("Layout modes expose unique 1–4 keys, lenient decoding and a cycling order")
    func layoutModeMetadata() {
        let keys = PrismStageLayoutMode.allCases.map(\.keyNumber)
        #expect(keys == [1, 2, 3, 4])
        for mode in PrismStageLayoutMode.allCases {
            #expect(PrismStageLayoutMode(keyNumber: mode.keyNumber) == mode)
            #expect(PrismStageLayoutMode(lenient: mode.rawValue.uppercased()) == mode)
            #expect(!mode.title.isEmpty && !mode.tagline.isEmpty)
        }
        #expect(PrismStageLayoutMode(keyNumber: 5) == nil)
        #expect(PrismStageLayoutMode(lenient: "3D Deck") == .deck)
        #expect(PrismStageLayoutMode(lenient: "Focus Rail") == .rail)
        #expect(PrismStageLayoutMode(lenient: "theatre") == .theater)
        #expect(PrismStageLayoutMode(lenient: "2") == .deck)
        #expect(PrismStageLayoutMode(lenient: "spaceship") == nil)
        #expect(PrismStageLayoutMode(lenient: nil) == nil)
        #expect(PrismStageLayoutMode.theater.next == .orbit)
    }

    @Test("Preferences use minibox.prism.* keys (Rule R06) with safe defaults and round-trip")
    func preferencesAreScopedAndDefaulted() throws {
        let suite = "com.tiago.minibox.stage-tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        for key in PrismStagePreferences.allKeys {
            #expect(key.hasPrefix("minibox.prism."), "Key \(key) must be scoped to minibox.prism.*")
        }
        #expect(PrismStagePreferences.layoutModeKey == "minibox.prism.stageLayoutMode")
        #expect(PrismStagePreferences.soundEnabledKey == "minibox.prism.stageSoundEnabled")
        #expect(PrismStagePreferences.autoNarrateKey == "minibox.prism.stageAutoNarrate")
        #expect(PrismStagePreferences.showConnectorsKey == "minibox.prism.stageShowConnectors")
        #expect(PrismStagePreferences.savedFramesKey == "minibox.prism.stageSavedFrames")
        #expect(PrismStagePreferences.zenDimmerKey == "minibox.prism.stageZenDimmer")

        #expect(PrismStagePreferences.layoutMode(defaults: defaults) == .orbit)
        #expect(PrismStagePreferences.soundEnabled(defaults: defaults))
        #expect(PrismStagePreferences.showConnectors(defaults: defaults))
        #expect(PrismStagePreferences.zenDimmerEnabled(defaults: defaults))
        #expect(!PrismStagePreferences.autoNarrate(defaults: defaults))
        #expect(!PrismStagePreferences.locked(defaults: defaults))

        PrismStagePreferences.setLayoutMode(.theater, defaults: defaults)
        #expect(PrismStagePreferences.layoutMode(defaults: defaults) == .theater)
        defaults.set("garbage", forKey: PrismStagePreferences.layoutModeKey)
        #expect(PrismStagePreferences.layoutMode(defaults: defaults) == .orbit)
        defaults.set(false, forKey: PrismStagePreferences.soundEnabledKey)
        #expect(!PrismStagePreferences.soundEnabled(defaults: defaults))
    }

    @Test("Context satellite appears for screenshots, YouTube, transcripts and long sources only")
    func contextPolicy() {
        #expect(PrismStageContextPolicy.hasContextSatellite(hasImage: true, captureMethod: "SnapShot Vision", sourceAppName: "SnapShot", wordCount: 0))
        #expect(PrismStageContextPolicy.hasContextSatellite(hasImage: false, captureMethod: "YouTube Transcript", sourceAppName: "YouTube · Lex", wordCount: 120))
        #expect(PrismStageContextPolicy.hasContextSatellite(hasImage: false, captureMethod: "Transcript File", sourceAppName: "Finder", wordCount: 80))
        #expect(PrismStageContextPolicy.hasContextSatellite(hasImage: false, captureMethod: "Accessibility", sourceAppName: "Safari", wordCount: 2000))
        #expect(!PrismStageContextPolicy.hasContextSatellite(hasImage: false, captureMethod: "Accessibility", sourceAppName: "Slack", wordCount: 60))
    }

    // MARK: - Geometry

    @Test("Every formation is in-bounds, non-overlapping and usable on every screen size")
    func geometryInBoundsNonOverlapping() {
        for screen in Self.screens {
            for mode in PrismStageLayoutMode.allCases {
                for context in [false, true] {
                    for expanded in [false, true] {
                        let layout = Self.layout(mode, screen, context: context, expanded: expanded)
                        let label = "\(mode.rawValue) ctx=\(context) expanded=\(expanded) on \(screen)"
                        #expect(layout.placements.count >= 3, "\(label)")
                        for placement in layout.placements {
                            let f = placement.frame
                            #expect(screen.contains(f), "\(placement.role) out of bounds — \(label): \(f)")
                            #expect(f.width >= 140, "\(placement.role) too narrow — \(label): \(f)")
                            #expect(f.height >= 60, "\(placement.role) too short — \(label): \(f)")
                            #expect(f.origin.x == f.origin.x.rounded() && f.width == f.width.rounded(), "\(placement.role) not pixel-snapped — \(label)")
                        }
                        for i in 0..<layout.placements.count {
                            for j in (i + 1)..<layout.placements.count {
                                let a = layout.placements[i]
                                let b = layout.placements[j]
                                #expect(
                                    Self.overlapArea(a.frame, b.frame) == 0,
                                    "\(a.role) overlaps \(b.role) — \(label): \(a.frame) vs \(b.frame)"
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    @Test("Geometry is pure & deterministic, ordered by the choreographed entrance wave")
    func geometryDeterministic() {
        for mode in PrismStageLayoutMode.allCases {
            let a = Self.layout(mode, Self.screens[2])
            let b = Self.layout(mode, Self.screens[2])
            #expect(a == b)
            let orders = a.placements.map(\.role.entranceOrder)
            #expect(orders == orders.sorted())
        }
    }

    @Test("Orbit leaves the live workspace center clear and drops the satellite when not needed")
    func orbitKeepsCenterClear() {
        for screen in Self.screens {
            for expanded in [false, true] {
                let layout = Self.layout(.orbit, screen, context: true, expanded: expanded)
                let center = CGPoint(x: layout.stageFrame.midX, y: layout.stageFrame.midY)
                for placement in layout.placements {
                    #expect(!placement.frame.contains(center), "\(placement.role) covers the center on \(screen) expanded=\(expanded)")
                }
                if let signal = layout.frame(for: .signal), let insights = layout.frame(for: .insights) {
                    #expect(signal.midX < center.x && insights.midX > center.x)
                } else {
                    Issue.record("Orbit must always place signal and insights wings")
                }
            }
            let bare = Self.layout(.orbit, screen, context: false)
            #expect(!bare.roles.contains(.context))
            #expect(!bare.connectors.contains(where: { $0.involves(.context) }))
            let withSatellite = Self.layout(.orbit, screen, context: true)
            if let ctx = withSatellite.frame(for: .context), let insights = withSatellite.frame(for: .insights) {
                #expect(ctx.minY > insights.maxY, "Satellite should float above the right wing")
            }
        }
    }

    @Test("Resting 3D angles match each formation's choreography")
    func restingAngles() {
        let screen = Self.screens[3]
        let orbit = Self.layout(.orbit, screen)
        #expect(orbit.placement(for: .signal)?.yawDegrees == 5)
        #expect(orbit.placement(for: .insights)?.yawDegrees == -5)
        #expect(orbit.placement(for: .dock)?.pitchDegrees == 2.5)
        #expect(orbit.placement(for: .context)?.yawDegrees == -4)

        let deck = Self.layout(.deck, screen, context: false)
        #expect(deck.roles.contains(.context), "Deck always shows its Context & Evidence wing")
        #expect(deck.placement(for: .signal)?.yawDegrees == 0)
        #expect(deck.placement(for: .context)?.yawDegrees == 8)
        #expect(deck.placement(for: .insights)?.yawDegrees == -8)
        if let hero = deck.frame(for: .signal), let left = deck.frame(for: .context), let right = deck.frame(for: .insights), let dock = deck.frame(for: .dock) {
            #expect(left.maxX < hero.minX && hero.maxX < right.minX)
            #expect(hero.minY >= left.minY, "Center hero sits at the highest elevation")
            #expect(dock.maxY < hero.minY, "Dock sits neatly underneath the hero")
            #expect(abs(dock.midX - hero.midX) <= 1)
        }

        let theater = Self.layout(.theater, screen)
        #expect(theater.placement(for: .signal)?.entrancePitchDegrees == -4)
        #expect(theater.placement(for: .signal)?.pitchDegrees == 0)
        #expect(theater.placement(for: .context)?.yawDegrees == 4)
        #expect(theater.placement(for: .insights)?.yawDegrees == -4)
        if let banner = theater.frame(for: .signal), let ctx = theater.frame(for: .context), let ins = theater.frame(for: .insights), let dock = theater.frame(for: .dock) {
            #expect(banner.minY > ctx.maxY && banner.minY > ins.maxY)
            #expect(ctx.maxX < ins.minX)
            #expect(abs((banner.midX - ctx.midX) - (ins.midX - banner.midX)) <= 2, "Wings flank the banner symmetrically")
            #expect(dock.maxY < ctx.minY)
        }

        for placement in Self.layout(.rail, screen).placements {
            #expect(placement.yawDegrees <= 0, "Rail hinges inward toward the workspace")
            #expect(abs(placement.entranceYawDegrees) == 14)
        }
    }

    @Test("Focus Rail keeps ~72% of the screen untouched and stacks along the right edge")
    func railHugsRightEdge() {
        for screen in Self.screens where screen.width >= 1440 {
            let layout = Self.layout(.rail, screen, context: true)
            #expect(layout.roles == [.signal, .insights, .context, .dock])
            for placement in layout.placements {
                #expect(placement.frame.minX >= screen.minX + screen.width * 0.70, "\(placement.role) intrudes into the deep-work area on \(screen)")
                #expect(placement.frame.maxX >= screen.maxX - 60)
            }
            if let ctx = layout.frame(for: .context), let signal = layout.frame(for: .signal),
               let insights = layout.frame(for: .insights), let dock = layout.frame(for: .dock) {
                #expect(ctx.minY > signal.maxY && signal.minY > insights.maxY && insights.minY > dock.maxY)
            }
        }
    }

    @Test("Expanding the assistant grows the dock in every mode; ultrawides keep a centered stage")
    func expandedDockAndUltrawideCrop() {
        for screen in Self.screens {
            for mode in PrismStageLayoutMode.allCases {
                let collapsed = Self.layout(mode, screen).frame(for: .dock)?.height ?? 0
                let expanded = Self.layout(mode, screen, expanded: true).frame(for: .dock)?.height ?? 0
                #expect(expanded > collapsed, "\(mode) dock must grow on \(screen)")
            }
        }
        let ultrawide = CGRect(x: 0, y: 0, width: 5120, height: 2135)
        let orbit = Self.layout(.orbit, ultrawide)
        #expect(orbit.stageFrame.width <= PrismStageGeometryCalculator.maxStageWidth)
        #expect(abs(orbit.stageFrame.midX - ultrawide.midX) < 1)
        for placement in orbit.placements {
            #expect(placement.frame.minX >= orbit.stageFrame.minX - 1 && placement.frame.maxX <= orbit.stageFrame.maxX + 1)
        }
    }

    @Test("Dock collapsed heights track the compact two-row control layout")
    func dockMetrics() {
        #expect(PrismStageMetrics.isCompactDock(width: 320))
        #expect(!PrismStageMetrics.isCompactDock(width: 560))
        #expect(PrismStageMetrics.dockCollapsedHeight(forWidth: 320) > PrismStageMetrics.dockCollapsedHeight(forWidth: 600))
        let card = CGRect(x: 100, y: 100, width: 400, height: 300)
        let window = PrismStageMetrics.windowFrame(forCardFrame: card)
        #expect(window.width == card.width + PrismStageMetrics.windowPadding * 2)
        #expect(PrismStageMetrics.cardFrame(forWindowFrame: window) == card)
    }

    // MARK: - Connectors & 3D transforms

    @Test("Connector router anchors on facing edges, bows arcs upward and builds a leading-edge spine")
    func connectorRouting() {
        let left = CGRect(x: 0, y: 200, width: 300, height: 400)
        let right = CGRect(x: 1000, y: 180, width: 300, height: 420)
        let facing = PrismStageConnectorRouter.curve(from: left, to: right, style: .facing)
        #expect(facing.start == CGPoint(x: left.maxX, y: left.midY))
        #expect(facing.end == CGPoint(x: right.minX, y: right.midY))
        #expect(facing.point(at: 0) == facing.start)
        #expect(facing.point(at: 1) == facing.end)

        let arc = PrismStageConnectorRouter.curve(from: left, to: right, style: .arc)
        #expect(arc.control1.y > arc.start.y && arc.control2.y > arc.end.y)
        #expect(arc.approximateLength > abs(arc.end.x - arc.start.x))

        let below = CGRect(x: 400, y: 0, width: 500, height: 150)
        let above = CGRect(x: 420, y: 600, width: 400, height: 200)
        let up = PrismStageConnectorRouter.curve(from: below, to: above, style: .facing)
        #expect(up.start.y == below.maxY && up.end.y == above.minY, "Stacked cards connect top/bottom")
        #expect(up.start.x > below.minX && up.start.x < below.maxX)
        #expect(up.end.x > above.minX && up.end.x < above.maxX)

        // Theater: a wide banner above a left wing must route from its bottom edge, never loop out its sides.
        let banner = CGRect(x: 300, y: 700, width: 900, height: 220)
        let wing = CGRect(x: 280, y: 300, width: 420, height: 380)
        let tether = PrismStageConnectorRouter.curve(from: banner, to: wing, style: .facing)
        #expect(tether.start.y == banner.minY && tether.end.y == wing.maxY)
        #expect(tether.start.x < banner.midX, "Anchor leans toward the wing it feeds")

        let top = CGRect(x: 1100, y: 700, width: 340, height: 200)
        let bottom = CGRect(x: 1100, y: 400, width: 340, height: 260)
        let spine = PrismStageConnectorRouter.curve(from: top, to: bottom, style: .spine)
        #expect(spine.start.x == top.minX && spine.end.x == bottom.minX)
        #expect(spine.control1.x < top.minX && spine.control2.x < bottom.minX)
        let mid = spine.point(at: 0.5)
        #expect(mid.y < spine.start.y && mid.y > spine.end.y)
    }

    @Test("Every formation declares tethers only between panels it actually shows")
    func layoutConnectorsAreConsistent() {
        for mode in PrismStageLayoutMode.allCases {
            for context in [false, true] {
                let layout = Self.layout(mode, Self.screens[4], context: context)
                let roles = Set(layout.roles)
                #expect(!layout.connectors.isEmpty)
                for connector in layout.connectors {
                    #expect(roles.contains(connector.from) && roles.contains(connector.to), "\(mode) \(connector.id)")
                }
            }
        }
        let rail = Self.layout(.rail, Self.screens[4], context: true)
        #expect(rail.connectors.allSatisfy { $0.style == .spine })
    }

    @Test("3D transform: exact identity when flat, m34 = -1/900 perspective, and covered-blur insets")
    func transformMath() {
        let flat = PrismStageTransform.make(yawDegrees: 0, pitchDegrees: 0)
        #expect(CATransform3DIsIdentity(flat))

        // Base perspective is exactly m34 = -1/900; composing a yaw rotation scales it by cos(yaw).
        let recessed = PrismStageTransform.make(yawDegrees: 0, pitchDegrees: 0, translateZ: -80)
        #expect(abs(Double(recessed.m34) - (-1.0 / 900.0)) < 1e-12)
        let tilted = PrismStageTransform.make(yawDegrees: 8, pitchDegrees: 0)
        #expect(abs(Double(tilted.m34) - (-cos(8 * Double.pi / 180) / 900.0)) < 1e-12)

        let size = CGSize(width: 420, height: 520)
        let flatInsets = PrismStageTransform.coveredInsets(size: size, transform: flat)
        #expect(flatInsets.left < 0.001 && flatInsets.right < 0.001 && flatInsets.top < 0.001 && flatInsets.bottom < 0.001)

        // Positive yaw turns the card to face right: the right edge recedes (shrinks), the left edge comes forward.
        let yawInsets = PrismStageTransform.coveredInsets(size: size, transform: tilted)
        #expect(yawInsets.right > yawInsets.left)
        #expect(yawInsets.right > 1 && yawInsets.right < 30)
        #expect(yawInsets.top > 0.5 && yawInsets.bottom > 0.5)

        // Positive pitch = top edge recedes (faces upward).
        let pitched = PrismStageTransform.make(yawDegrees: 0, pitchDegrees: 6)
        let projectedTop = PrismStageTransform.project(CGPoint(x: size.width / 2, y: size.height / 2), through: pitched)
        let projectedBottom = PrismStageTransform.project(CGPoint(x: size.width / 2, y: -size.height / 2), through: pitched)
        #expect(projectedTop.x < size.width / 2, "Receding top edge must narrow")
        #expect(projectedBottom.x > size.width / 2, "Approaching bottom edge must widen")

        let entrance = PrismStageTransform.make(yawDegrees: 14, pitchDegrees: 0, scale: 0.88, translateZ: -80)
        let corner = PrismStageTransform.project(CGPoint(x: 100, y: 100), through: entrance)
        #expect(abs(corner.x) < 100 && abs(corner.y) < 100, "Entrance starts recessed & scaled down")
    }

    // MARK: - Parser

    @Test("Parser decodes fenced JSON with think blocks, sanitizes symbols, tiers, kinds and loose values")
    func parserDecodesStructuredJSON() throws {
        let raw = """
        <think>Planning the stage payload…</think>
        ```json
        {
          "needs_you": "true",
          "status_label": "Precisa de você · 1 decisão",
          "headline": "Migração concluída, mas a memória dos workers subiu",
          "core_takeaway": "A latência p99 caiu 42% sem downtime; falta decidir o ajuste do pool de conexões até sexta.",
          "what_you_can_ignore": "Detalhes do cronograma da janela de manutenção.",
          "ignored_percent": "80%",
          "suggested_reply": null,
          "spoken_brief": "A migração foi concluída com sucesso e a latência caiu quarenta e dois por cento.",
          "cards": [
            {"kind": "decisão", "title": "Ajustar pool de conexões", "body": "Infra precisa do seu ok até sexta.", "badge": "P0", "follow_up_prompt": "Quais são as opções de tamanho do pool?"},
            {"kind": "risco", "title": "Memória +18%", "body": "Workers de fila no pico da manhã.", "badge": null},
            {"kind": "fact", "title": "p99 −42%", "body": "", "badge": "42%"},
            {"kind": "citação", "title": "", "body": "zero tempo de inatividade para os clientes"},
            {"kind": "", "title": "", "body": ""}
          ],
          "quick_options": [
            {"label": "Plano de ação", "symbol": "checklist", "prompt": "Monte o plano de ajuste do pool.", "tier": "summary"},
            {"label": "Diagrama", "symbol": "definitely.not.a.symbol", "prompt": "Desenhe o fluxo da migração.", "tier": "visual"},
            {"label": "Executar", "symbol": "bolt.fill", "prompt": "Abra um ticket.", "tier": "L3"},
            {"label": "", "symbol": "sparkles", "prompt": "sem label", "tier": "summary"}
          ]
        }
        ```
        """
        let plan = PrismStageParser.parse(from: raw, fallbackSource: "source")
        #expect(!plan.synthesizedFromMarkdown)
        #expect(plan.needsYou)
        #expect(plan.isPortuguese)
        #expect(plan.statusLabel == "Precisa de você · 1 decisão")
        #expect(plan.headline.hasPrefix("Migração concluída"))
        #expect(plan.ignoredPercent == 80)
        #expect(plan.suggestedReply == nil)
        #expect(plan.cards.count == 4, "Empty cards are dropped")
        #expect(plan.cards.map(\.kind) == [.decision, .risk, .fact, .quote])
        #expect(plan.cards[0].badge == "P0")
        #expect(plan.cards[1].badge == nil)
        #expect(plan.cards[1].followUpPrompt.contains("Memória +18%"), "Missing follow-ups get a tailored default")
        #expect(plan.cards[3].title.isEmpty == false, "Quote titles are derived from the body")
        #expect(plan.insightCards.count == 3 && plan.quoteCards.count == 1)

        #expect(plan.quickOptions.count == 3, "Options without labels are dropped")
        #expect(plan.quickOptions[0].symbolName == "checklist")
        #expect(plan.quickOptions[1].tier == .visualCanvas)
        #expect(plan.quickOptions[1].symbolName == "wand.and.stars", "Unknown symbols fall back to the tier default")
        #expect(plan.quickOptions[2].tier == .quickSummary, "Model-authored quick chips are restricted to L1/L2 (never silent L3)")
        #expect(plan.quickOptions[2].symbolName == "sparkles", "Unverified .fill variants fall back cleanly to verified allowlist")

        let markdown = plan.formattedMarkdown
        #expect(markdown.hasPrefix("### Migração concluída"))
        #expect(markdown.contains("Decisão · Ajustar pool de conexões"))
        #expect(markdown.contains("Pode ignorar (80%)"))
        #expect(plan.tickerDetails.contains("• Ajustar pool de conexões"))
        #expect(plan.narrationScript.hasPrefix("A migração foi concluída"))
    }

    @Test("Parser accepts camelCase keys, trailing commas and fills spoken brief / status defaults (EN)")
    func parserLenientCamelCase() {
        let raw = """
        Sure! Here is the payload:
        {"headline": "Ship the Postgres upgrade Friday", "coreTakeaway": "Latency fell 42% with zero downtime.", "cards": [{"type": "todo", "label": "Tune pool size", "text": "Owner: SRE",},], "quickOptions": [],}
        """
        let plan = PrismStageParser.parse(from: raw, fallbackSource: "")
        #expect(!plan.synthesizedFromMarkdown)
        #expect(!plan.isPortuguese)
        #expect(plan.headline == "Ship the Postgres upgrade Friday")
        #expect(plan.cards.first?.kind == .action)
        #expect(plan.cards.first?.title == "Tune pool size")
        #expect(plan.needsYou, "Action cards imply the reader needs to act")
        #expect(plan.statusLabel == "Needs you · 1 action")
        #expect(plan.quickOptions == PrismStageParser.defaultQuickOptions(isPortuguese: false))
        #expect(plan.spokenBrief.contains("Ship the Postgres upgrade Friday."))
        #expect(plan.spokenBrief.contains("Latency fell 42%"))
    }

    @Test("Parser salvages truncated streaming JSON instead of showing raw braces")
    func parserSalvagesTruncatedJSON() {
        let truncated = """
        {"needs_you": true, "status_label": "Needs you", "headline": "Approve the Q3 budget", "core_takeaway": "Finance needs a yes by Monday.", "cards": [{"kind": "decision", "title": "Approve budget", "body": "Due Monday", "badge": "P0", "follow_up_prompt": "What
        """
        let plan = PrismStageParser.parse(from: truncated, fallbackSource: "")
        #expect(plan.synthesizedFromMarkdown)
        #expect(plan.headline == "Approve the Q3 budget")
        #expect(plan.coreTakeaway == "Finance needs a yes by Monday.")
        #expect(plan.needsYou)
        #expect(plan.cards.first?.title == "Approve budget")
        #expect(!plan.quickOptions.isEmpty)
        #expect(!plan.formattedMarkdown.contains("{"))
    }

    @Test("Markdown fallback synthesizes headline, TL;DR and typed cards from small-model bullets")
    func parserSynthesizesFromMarkdown() {
        let markdown = """
        # Release 2.4 Review
        **TL;DR:** The release is ready, but one migration needs a decision.

        - **Decision:** choose between blue/green or rolling deploy
        - Risk: memory regression on workers under peak load
        - Next step: update the runbook before Friday
        - p99 latency improved by 42%
        > "zero downtime for customers"
        """
        let plan = PrismStageParser.parse(from: markdown, fallbackSource: "")
        #expect(plan.synthesizedFromMarkdown)
        #expect(plan.headline == "Release 2.4 Review")
        #expect(plan.coreTakeaway == "The release is ready, but one migration needs a decision.")
        #expect(plan.cards.count == 5)
        #expect(plan.cards[0].kind == .decision && plan.cards[0].title == "Decision")
        #expect(plan.cards[1].kind == .risk)
        #expect(plan.cards[2].kind == .action)
        #expect(plan.cards[3].kind == .fact)
        #expect(plan.cards[4].kind == .quote)
        #expect(plan.needsYou)
        #expect(plan.statusLabel.hasPrefix("Needs you"))
    }

    @Test("Empty model output still yields a stunning plan from the original source")
    func parserFallsBackToSource() {
        let plan = PrismStageParser.parse(
            from: "<think>unfinished reasoning",
            fallbackSource: "O deploy de sexta foi adiado para segunda. A equipe precisa revisar os testes."
        )
        #expect(plan.isPortuguese)
        #expect(plan.coreTakeaway == "O deploy de sexta foi adiado para segunda.")
        #expect(!plan.headline.isEmpty)
        #expect(plan.statusLabel == "Resumo parcial")
        #expect(plan.quickOptions == PrismStageParser.defaultQuickOptions(isPortuguese: true))
        #expect(!plan.narrationScript.isEmpty)
    }

    @Test("Prompt builder requests same-language compact JSON with the full schema")
    func promptBuilderSchema() {
        let prompt = PrismStagePromptBuilder.instruction(hasImage: false)
        for key in ["needs_you", "status_label", "headline", "core_takeaway", "what_you_can_ignore", "ignored_percent",
                    "suggested_reply", "spoken_brief", "cards", "follow_up_prompt", "quick_options", "tier"] {
            #expect(prompt.contains("\"\(key)\""), "Prompt is missing \(key)")
        }
        #expect(prompt.contains("SAME language"))
        #expect(PrismStagePromptBuilder.instruction(hasImage: true).contains("screenshot"))
    }

    @Test("Language heuristic, kind normalization and tier mapping are robust")
    func heuristicsAndNormalization() {
        #expect(PrismStageLanguageHeuristic.isPortuguese("Você precisa decidir até sexta se o projeto vai continuar com a equipe atual."))
        #expect(!PrismStageLanguageHeuristic.isPortuguese("You need to decide by Friday whether the project continues with the current team."))
        #expect(!PrismStageLanguageHeuristic.isPortuguese(""))

        #expect(PrismStageCardKind.normalized("Decisão") == .decision)
        #expect(PrismStageCardKind.normalized("RISK") == .risk)
        #expect(PrismStageCardKind.normalized("ação") == .action)
        #expect(PrismStageCardKind.normalized("evidence") == .quote)
        #expect(PrismStageCardKind.normalized("metric") == .fact)
        #expect(PrismStageCardKind.normalized(nil) == .fact)

        #expect(PrismStageSymbolSanitizer.tier(from: "visual") == .visualCanvas)
        #expect(PrismStageSymbolSanitizer.tier(from: "L2") == .visualCanvas)
        #expect(PrismStageSymbolSanitizer.tier(from: "agent") == .agentAction)
        #expect(PrismStageSymbolSanitizer.tier(from: "whatever") == .quickSummary)
        #expect(PrismStageSymbolSanitizer.sanitize("  SPARKLES ", tier: .quickSummary) == "sparkles")
        #expect(PrismStageSymbolSanitizer.sanitize("rm -rf /", tier: .agentAction) == "bolt")
        #expect(PrismStageSymbolSanitizer.sanitize(nil, tier: .visualCanvas) == "wand.and.stars")

        // P0-1 regression: huge/non-finite ignored_percent numbers must never trap or crash
        let overflowJSON = #"{"headline": "Overflow test", "core_takeaway": "Safe parsing.", "ignored_percent": 1e100}"#
        let overflowPlan = PrismStageParser.parse(from: overflowJSON, fallbackSource: "")
        #expect(overflowPlan.ignoredPercent == 98)

        let infiniteStringJSON = #"{"headline": "Infinite string test", "core_takeaway": "Safe parsing.", "ignored_percent": "1e500"}"#
        let infiniteStringPlan = PrismStageParser.parse(from: infiniteStringJSON, fallbackSource: "")
        #expect(infiniteStringPlan.ignoredPercent == nil)
    }

    @MainActor
    @Test("Every SF Symbol the Stage can render exists on this macOS (allowlist, modes, kinds, roles, chrome)")
    func allStageSymbolsExist() {
        var symbols = Set(PrismStageSymbolSanitizer.allowlist)
        symbols.formUnion(PrismStageLayoutMode.allCases.map(\.symbolName))
        symbols.formUnion(PrismStageCardKind.allCases.map(\.symbolName))
        symbols.formUnion(PrismStagePanelRole.allCases.map(\.symbolName))
        symbols.formUnion([
            "cube.transparent", "megaphone", "megaphone.fill", "rectangle.3.group", "lock.fill", "lock.open",
            "speaker.wave.2", "speaker.wave.2.fill", "speaker.slash", "dot.radiowaves.left.and.right",
            "arrow.up.left.and.arrow.down.right", "arrow.up.forward.square", "waveform", "pause.fill", "play.fill",
            "diamond.fill", "leaf", "arrowshape.turn.up.left", "doc.on.doc", "chevron.down", "play.rectangle.fill",
            "text.alignleft", "photo", "doc.text", "scope", "square.stack.3d.up", "doc.text.magnifyingglass",
            "moon", "moon.fill", "eye.slash"
        ])
        for symbol in symbols {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "Missing SF Symbol: \(symbol)")
        }
    }

    // MARK: - Procedural sound

    @Test("Procedural sounds render exact-length, click-free, gain-normalized stereo buffers deterministically")
    func soundSynthesis() {
        for effect in PrismStageSoundEffect.allCases {
            let rendered = PrismStageSoundSynth.render(effect)
            let expectedFrames = Int((effect.duration * PrismStageSoundSynth.defaultSampleRate).rounded())
            #expect(rendered.frameCount == expectedFrames, "\(effect) length")
            #expect(rendered.left.count == rendered.right.count)
            #expect(abs(rendered.peak - effect.gain) < 1e-4, "\(effect) peak \(rendered.peak) ≠ gain \(effect.gain)")
            #expect(rendered.left.allSatisfy(\.isFinite) && rendered.right.allSatisfy(\.isFinite))
            #expect(abs(rendered.left[0]) < 1e-4 && abs(rendered.right[0]) < 1e-4, "\(effect) must start silent (no click)")
            #expect(abs(rendered.left[rendered.frameCount - 1]) < 1e-3 && abs(rendered.right[rendered.frameCount - 1]) < 1e-3, "\(effect) must end silent")
            #expect(rendered == PrismStageSoundSynth.render(effect), "\(effect) must be deterministic")
        }
        let open = PrismStageSoundSynth.render(.stageOpen)
        #expect(zip(open.left, open.right).contains(where: { abs($0 - $1) > 1e-4 }), "Stage open chord has stereo spread")
        let whoosh = PrismStageSoundSynth.render(.modeSwitch)
        let firstHalfLeft = whoosh.left.prefix(whoosh.frameCount / 3).reduce(0) { $0 + abs($1) }
        let firstHalfRight = whoosh.right.prefix(whoosh.frameCount / 3).reduce(0) { $0 + abs($1) }
        #expect(firstHalfLeft > firstHalfRight, "Mode-switch whoosh sweeps left → right")
        #expect(PrismStageSoundEffect.cardSelect.duration < PrismStageSoundEffect.stageOpen.duration)
    }

    @MainActor
    @Test("Sound engine never starts under tests / headless, still pre-renders buffers, and tears down cleanly")
    func soundEngineIsSafeHeadless() {
        #expect(PrismStageSoundEngine.isRunningUnderTests)
        let engine = PrismStageSoundEngine(isEnabled: true)
        engine.prewarm()
        #expect(engine.bufferedEffectCount == PrismStageSoundEffect.allCases.count)
        #expect(engine.play(.stageOpen) == false)
        #expect(engine.lastPlayedEffect == nil)

        let muted = PrismStageSoundEngine(isEnabled: false, allowsPlayback: true)
        #expect(muted.play(.cardSelect) == false)
        engine.isEnabled = false
        engine.shutdown()
        muted.shutdown()
    }

    // MARK: - MiniBox wiring

    @MainActor
    @Test("PrismMiniApp registers ⌥⇧E Spatial Stage shortcut + menu item with zero hotkey collisions")
    func miniAppShortcutWiring() throws {
        let app = PrismMiniApp()
        #expect(MiniAppContractValidator.validate([app]).isEmpty)

        let stage = try #require(app.additionalShortcuts.first(where: { $0.id == PrismMiniApp.spatialStageActionID }))
        #expect(PrismMiniApp.spatialStageActionID == "prism.spatial-stage")
        let hotkey = try #require(stage.defaultHotkey)
        #expect(hotkey.keyCode == UInt32(kVK_ANSI_E))
        #expect(hotkey.carbonModifiers == UInt32(optionKey | shiftKey))
        #expect(hotkey.displayString == "⌥⇧E")

        var all: [HotkeyDescriptor] = app.additionalShortcuts.compactMap(\.defaultHotkey)
        if let primary = app.defaultHotkey { all.append(primary) }
        all.append(contentsOf: [.cmdShiftX, .cmdShiftK, .cmdShiftD, MiniAppRegistry.defaultOpenHubHotkey])
        all.append(HotkeyDescriptor(keyCode: UInt32(kVK_ANSI_T), carbonModifiers: UInt32(cmdKey | optionKey | shiftKey)))
        #expect(Set(all).count == all.count, "⌥⇧E must not collide with any MiniBox shortcut")

        let menu = try #require(app.menuActions.first(where: { $0.id == PrismMiniApp.spatialStageActionID }))
        #expect(menu.title == "Spatial Stage (3D) — Selected Text")
        #expect(menu.shortcutHint == "⌥⇧E")
        #expect(app.stageController.isPresented == false)
    }

    @MainActor
    @Test("prism_stage_open MCP tool is registered and validates text/layout arguments")
    func stageMCPTool() async {
        _ = PrismMiniApp()
        let tool = MiniBoxMCPRegistry.shared.tool(named: "prism_stage_open")
        #expect(tool != nil)
        #expect(tool?.inputSchemaJSON.contains("\"layout\"") == true)
        #expect(tool?.inputSchemaJSON.contains("theater") == true)

        let missing = await MiniBoxMCPRegistry.shared.invoke(name: "prism_stage_open", arguments: ["source": "Test"])
        #expect(missing?.isError == true)

        let badLayout = await MiniBoxMCPRegistry.shared.invoke(name: "prism_stage_open", arguments: ["text": "hello", "layout": "hologram"])
        #expect(badLayout?.isError == true)
        #expect(badLayout?.text.contains("orbit") == true)
    }

    @Test("Content-aware sizing adapts container heights cleanly without overlaps across all screens and modes")
    func contentAwareContainerSizing() {
        let shortPlan = PrismStagePlan(
            needsYou: false,
            statusLabel: "Só ciência",
            headline: "Build green",
            coreTakeaway: "All checks passed with zero regressions.",
            whatYouCanIgnore: "Verbose build logs.",
            ignoredPercent: 80,
            suggestedReply: nil,
            spokenBrief: "Build passou sem problemas.",
            cards: [
                PrismStageInsightCard(id: "c0", kind: .fact, title: "122 tests green", body: "Zero warnings.", badge: nil, followUpPrompt: "Details")
            ],
            quickOptions: [],
            isPortuguese: true,
            synthesizedFromMarkdown: false
        )
        let richCards = (0..<6).map { i in
            PrismStageInsightCard(
                id: "r\(i)",
                kind: i == 0 ? .decision : .action,
                title: "Action item \(i + 1) requiring attention",
                body: "Detailed explanation of impact, timeline, and recommended next step for item \(i + 1).",
                badge: "P\(i)",
                followUpPrompt: "Explain item \(i + 1)"
            )
        }
        let richPlan = PrismStagePlan(
            needsYou: true,
            statusLabel: "Precisa de você · 2 decisões",
            headline: "Approve Q3 rollout plan and confirm partner budget allocation before Friday",
            coreTakeaway: "Two decisions block launch: finalizing vendor tier and signing off on staging cutover window.",
            whatYouCanIgnore: "Historical appendix tables and routine weekly status notes.",
            ignoredPercent: 60,
            suggestedReply: "Approved on Tier B — let's lock the Thursday 18:00 cutover window and share the checklist.",
            spokenBrief: "Você precisa aprovar dois pontos até sexta.",
            cards: richCards,
            quickOptions: [],
            isPortuguese: true,
            synthesizedFromMarkdown: false
        )

        let shortHints = PrismStageContentHints.estimated(for: shortPlan)
        let richHints = PrismStageContentHints.estimated(for: richPlan, hasImage: true, sourceTextLength: 1400)
        #expect((shortHints.idealSignalHeight ?? 0) < (richHints.idealSignalHeight ?? 0))
        #expect((shortHints.idealInsightsHeight ?? 0) < (richHints.idealInsightsHeight ?? 0))

        let screen = Self.screens[3] // 1512x944 MacBook Pro
        let shortOrbit = PrismStageGeometryCalculator.layout(mode: .orbit, visibleFrame: screen, hasContextSatellite: false, isAssistantExpanded: false, contentHints: shortHints)
        let richOrbit = PrismStageGeometryCalculator.layout(mode: .orbit, visibleFrame: screen, hasContextSatellite: false, isAssistantExpanded: false, contentHints: richHints)
        #expect((shortOrbit.frame(for: .signal)?.height ?? 0) < (richOrbit.frame(for: .signal)?.height ?? 0))
        #expect((shortOrbit.frame(for: .insights)?.height ?? 0) < (richOrbit.frame(for: .insights)?.height ?? 0))

        for s in Self.screens {
            for mode in PrismStageLayoutMode.allCases {
                for hints in [shortHints, richHints] {
                    let layout = PrismStageGeometryCalculator.layout(
                        mode: mode,
                        visibleFrame: s,
                        hasContextSatellite: true,
                        isAssistantExpanded: false,
                        contentHints: hints
                    )
                    for i in 0..<layout.placements.count {
                        #expect(s.contains(layout.placements[i].frame))
                        for j in (i + 1)..<layout.placements.count {
                            #expect(Self.overlapArea(layout.placements[i].frame, layout.placements[j].frame) == 0)
                        }
                    }
                }
            }
        }

        for role in PrismStagePanelRole.allCases {
            let minS = PrismStageMetrics.minCardSize(for: role)
            let maxS = PrismStageMetrics.maxCardSize(for: role)
            #expect(minS.width < maxS.width && minS.height < maxS.height)
        }
    }

    @Test("Stage prompt builder and parser honor user's saved default language mode (PT-BR / EN / Auto)")
    func stageLanguageModeDirectiveAndParsing() {
        let ptPrompt = PrismStagePromptBuilder.instruction(hasImage: false, languageMode: .portugueseBR)
        #expect(ptPrompt.contains("Brazilian Portuguese (PT-BR)"))
        #expect(ptPrompt.contains("Precisa de você"))

        let enPrompt = PrismStagePromptBuilder.instruction(hasImage: false, languageMode: .englishUS)
        #expect(enPrompt.contains("natural English (EN-US)"))
        #expect(enPrompt.contains("Needs you · 1 decision"))

        let autoPrompt = PrismStagePromptBuilder.instruction(hasImage: false, languageMode: .auto)
        #expect(autoPrompt.contains("SAME language as the input"))

        let json = """
        {"needs_you": false, "headline": "Release complete", "core_takeaway": "Everything deployed smoothly.", "what_you_can_ignore": "Logs", "cards": []}
        """
        let forcedPT = PrismStageParser.parse(from: json, fallbackSource: "Release complete", preferredLanguageMode: .portugueseBR)
        #expect(forcedPT.isPortuguese == true)
        #expect(forcedPT.statusLabel == "Só ciência")

        let forcedEN = PrismStageParser.parse(from: json, fallbackSource: "Tudo pronto", preferredLanguageMode: .englishUS)
        #expect(forcedEN.isPortuguese == false)
        #expect(forcedEN.statusLabel == "FYI only")
    }

    @MainActor
    @Test("PrismMiniApp registers ⌥⌘E Toggle Prism Window Visibility shortcut with zero collisions")
    func toggleVisibilityShortcutWiring() throws {
        let app = PrismMiniApp()
        #expect(MiniAppContractValidator.validate([app]).isEmpty)

        let toggle = try #require(app.additionalShortcuts.first(where: { $0.id == PrismMiniApp.toggleVisibilityActionID }))
        let hotkey = try #require(toggle.defaultHotkey)
        #expect(hotkey.keyCode == UInt32(kVK_ANSI_E))
        #expect(hotkey.carbonModifiers == UInt32(optionKey | cmdKey))
        #expect(hotkey.displayString == "⌥⌘E")

        let menu = try #require(app.menuActions.first(where: { $0.id == PrismMiniApp.toggleVisibilityActionID }))
        #expect(menu.shortcutHint == "⌥⌘E")
        #expect(app.stageController.isHidden == false)
        #expect(app.stageController.toggleVisibility() == false)
    }

    @Test("Per-layout frame memory round-trips under minibox.prism.* keys and clears per layout/display")
    func perLayoutFrameMemoryRoundTrip() throws {
        let suite = "com.tiago.minibox.stage-frames-tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(PrismStagePreferences.allKeys.contains(PrismStagePreferences.savedFramesKey))
        #expect(PrismStagePreferences.allKeys.contains(PrismStagePreferences.zenDimmerKey))
        #expect(PrismStagePreferences.savedFramesKey.hasPrefix("minibox.prism."))
        #expect(PrismStagePreferences.zenDimmerKey.hasPrefix("minibox.prism."))

        #expect(PrismStagePreferences.savedFrames(for: .orbit, displayKey: "1512x944", defaults: defaults).isEmpty)

        let orbitSignal = CGRect(x: 42, y: 210, width: 390, height: 480)
        let orbitInsights = CGRect(x: 1060, y: 190, width: 410, height: 520)
        let theaterSignal = CGRect(x: 310, y: 660, width: 880, height: 220)
        let wideOrbitSignal = CGRect(x: 120, y: 300, width: 440, height: 560)

        PrismStagePreferences.saveFrame(orbitSignal, for: .signal, mode: .orbit, displayKey: "1512x944", defaults: defaults)
        PrismStagePreferences.saveFrame(orbitInsights, for: .insights, mode: .orbit, displayKey: "1512x944", defaults: defaults)
        PrismStagePreferences.saveFrame(theaterSignal, for: .signal, mode: .theater, displayKey: "1512x944", defaults: defaults)
        PrismStagePreferences.saveFrame(wideOrbitSignal, for: .signal, mode: .orbit, displayKey: "2560x1415", defaults: defaults)
        // Degenerate frames must be ignored rather than corrupting storage.
        PrismStagePreferences.saveFrame(CGRect(x: 10, y: 10, width: 0, height: 200), for: .context, mode: .orbit, displayKey: "1512x944", defaults: defaults)

        let loadedOrbit = PrismStagePreferences.savedFrames(for: .orbit, displayKey: "1512x944", defaults: defaults)
        #expect(loadedOrbit.count == 2)
        #expect(loadedOrbit[.signal] == orbitSignal)
        #expect(loadedOrbit[.insights] == orbitInsights)
        #expect(loadedOrbit[.context] == nil)

        #expect(PrismStagePreferences.savedFrames(for: .theater, displayKey: "1512x944", defaults: defaults)[.signal] == theaterSignal)
        #expect(PrismStagePreferences.savedFrames(for: .orbit, displayKey: "2560x1415", defaults: defaults)[.signal] == wideOrbitSignal)

        PrismStagePreferences.clearSavedFrames(for: .orbit, displayKey: "1512x944", defaults: defaults)
        #expect(PrismStagePreferences.savedFrames(for: .orbit, displayKey: "1512x944", defaults: defaults).isEmpty)
        #expect(PrismStagePreferences.savedFrames(for: .theater, displayKey: "1512x944", defaults: defaults)[.signal] == theaterSignal)
        #expect(PrismStagePreferences.savedFrames(for: .orbit, displayKey: "2560x1415", defaults: defaults)[.signal] == wideOrbitSignal)

        #expect(PrismStagePreferences.zenDimmerEnabled(defaults: defaults) == true)
        defaults.set(false, forKey: PrismStagePreferences.zenDimmerKey)
        #expect(PrismStagePreferences.zenDimmerEnabled(defaults: defaults) == false)
    }

    @Test("Zen focus backdrop dimmer is supported only for Theater and Deck modes")
    func zenDimmerSupportedModes() {
        #expect(PrismStageLayoutMode.theater.supportsZenDimmer == true)
        #expect(PrismStageLayoutMode.deck.supportsZenDimmer == true)
        #expect(PrismStageLayoutMode.orbit.supportsZenDimmer == false)
        #expect(PrismStageLayoutMode.rail.supportsZenDimmer == false)
    }
}
