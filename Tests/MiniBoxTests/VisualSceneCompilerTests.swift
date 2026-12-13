import Foundation
import MiniBoxCore
import Testing

struct VisualSceneCompilerTests {
    private let praxis = """
    CPU 94%
    Swap: 5,187 / 6,144 MB (96%)
    VPS concurrent memory: unmeasured
    """

    private func check(_ scene: VisualSceneCompilationResult, marks: Int) {
        let metrics = scene.metrics
        #expect(metrics.totalMarks == marks)
        #expect(metrics.groundedMarks == marks)
        #expect(metrics.markTraceabilityRate == 1)
        #expect(metrics.quietSlopViolations == 0)
        #expect(metrics.passesAntiSlopGate)
        #expect(VisualSceneVerifier.verify(scene.spec, against: scene.document) == scene.spec)
    }

    @Test func praxisRefusesInventedMemoryAndRestoresPreviousLens() throws {
        let base = VisualSceneCompiler.compileTier0(title: "Praxis", body: praxis)
        check(base, marks: 2)
        #expect(base.tier == .tier0Instant)
        #expect(base.activeLens == .bars)
        #expect(base.metrics.contradictionsSurfaced == 1)
        #expect(base.spec.contradictions.first?.computed == "84.4%")
        #expect(base.metrics.unknownSlotsPreserved == 1)
        #expect(base.spec.suggestedLenses.map(\.id) == [.bars, .claims])
        var history = VisualSceneReframeHistory(current: base)
        history.selectLens(.claims)
        check(history.current, marks: 3)
        #expect(history.current.activeLens == .claims)
        #expect(history.current.document == base.document && history.current.evidence == base.evidence)
        #expect(history.canUndo)
        let restored = history.undo()
        #expect(restored && history.current == base && !history.canUndo)
    }

    @Test func coverageStartsWithExceptionsAndPreservesTheGap() {
        let origins = (1...25).map { "- origin-\($0)" }.joined(separator: "\n")
        let rules = (1...10).map { "WebACL:edge-\($0) | \($0 <= 8 ? "blind" : "covered")" }.joined(separator: "\n")
        let result = VisualSceneCompiler.compileTier0(title: "Active Defense", body: """
        8 blind WebACLs
        WebACL | Status
        --- | ---
        \(rules)
        30 unprotected public origins
        \(origins)
        +5 more
        """)
        check(result, marks: 10)
        #expect(result.activeLens == .matrix)
        #expect(result.metrics.partialListsSurfaced == 1)
        #expect(result.metrics.unknownSlotsPreserved == 5)
        #expect(result.spec.partialWarnings.first?.listedCount == 25)
        guard case .exceptionMatrix(let matrix) = result.spec.blocks.first?.kind else {
            Issue.record("Missing exception matrix")
            return
        }
        #expect(matrix.exceptions.count == 8 && result.spec.collapsedAgreementCount == 2)
    }

    @Test func sixModelsKeepTheirMeasuredAxesAndDistinctRanking() {
        let result = VisualSceneCompiler.compileTier0(title: "Modelos", body: """
        Model | Latency (ms) | Quality score | Cost ($/1M)
        ---|---:|---:|---:
        Cedar | 195 | 86 | 0.75
        Pine | 112 | 81 | 1.20
        Birch | 135 | 94 | 2.50
        Oak | 252 | 97 | 4.00
        Maple | 167 | 90 | 1.90
        Elm | 105 | 77 | 0.95
        """)
        let ranked = VisualSceneCompiler.reframeTier0(result, to: .bars)
        check(result, marks: 6)
        check(ranked, marks: 6)
        #expect(result.spec.suggestedLenses.map(\.id) == [.quadrant, .bars, .claims])
        guard case .quadrant2D(let chart) = result.spec.blocks.first?.kind,
              case .magnitudeBars(let bars) = ranked.spec.blocks.first?.kind else {
            Issue.record("Missing scatterplot or bars")
            return
        }
        #expect(chart.xAxis == "Cost ($/1M)" && chart.yAxis == "Latency (ms)")
        #expect(chart.points.map(\.x.span) == result.evidence.tables.first?.rows.map(\.span))
        #expect(chart.points.allSatisfy { $0.x.span == $0.y.span })
        #expect(bars.bars.map(\.label) == ["Oak", "Birch", "Maple", "Cedar", "Pine", "Elm"])
    }

    @Test func norteOffersOnlySourceClaims() {
        let body = """
        Posicione-se como líder que transforma problemas operacionais em produtos.
        Mostre o que mudou para a equipe antes de falar da tecnologia.
        """
        let result = VisualSceneCompiler.compileTier0(title: "Norte", body: body, preferredLens: .quadrant)
        check(result, marks: 2)
        #expect(result.activeLens == .claims)
        #expect(result.spec.suggestedLenses.map(\.id) == [.claims])
        #expect(result.spec.whisperCue?.contains("eixos") == true)
        guard case .evidenceClaims(let prose) = result.spec.blocks.first?.kind else {
            Issue.record("Missing source claims")
            return
        }
        #expect(prose.claims.map(\.quote).joined(separator: "\n") == body)
        let refused = VisualSceneCompiler.reframeTier0(result, to: .bars)
        check(refused, marks: 2)
        #expect(refused.spec.blocks == result.spec.blocks && refused.spec.whisperCue?.contains("barras") == true)
        let empty = VisualSceneCompiler.compileTier0(title: "Norte", body: "  ")
        #expect(!empty.metrics.passesAntiSlopGate && empty.spec.suggestedLenses.isEmpty)
    }

    @Test func tier1HighlightsOnlyIndexedEvidenceAndRejectsInvalidProposals() {
        let base = VisualSceneCompiler.compileTier0(title: "Praxis", body: praxis, preferredLens: .claims)
        #expect(base.activeLens == .claims)
        let prompt = VisualSceneCompiler.buildTier1UserMessage(document: base.document, evidence: base.evidence,
                                                               userInstruction: "Vale migrar?")
        #expect(prompt.contains("[0] CPU 94%") && prompt.contains("q: 94%") && prompt.contains("Vale migrar?"))
        let json = """
        {"headline":"CPU 94%","layout":"h+r","lens":"bars","focus_question":"Vale migrar?",
         "highlight_spans":[0,2],"whisper_cue":"Meça a memória concorrente."}
        """
        var history = VisualSceneReframeHistory(current: base)
        history.applyTier1JSON("<think>discard</think>\n```json\n\(json)\n```")
        let next = history.current
        check(next, marks: 4)
        #expect(next.tier == .tier1SemanticReframe && next.activeLens == .bars)
        #expect(next.focusQuestion == "Vale migrar?" && next.spec.layout == .heroPlusRail)
        #expect(next.highlightSpans.map(\.startLine) == [1, 3])
        #expect(next.metrics.unknownSlotsPreserved == 1)
        history.undo()
        for (original, replacement) in [
            ("CPU 94%", "VPS is 400% faster"), ("CPU 94%", "VPS 94%"), ("[0,2]", "[0,999]"),
            ("[0,2]", "[-1,2]"), ("bars", "quadrant"), ("bars", "imaginary"),
            ("Vale migrar?", "<script>alert()</script>"), ("Meça", "400%")
        ] {
            history.applyTier1JSON(json.replacingOccurrences(of: original, with: replacement))
            #expect(history.current == base && !history.canUndo)
        }
    }
}
