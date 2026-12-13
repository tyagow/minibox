import Foundation
import MiniBoxCore
import Testing

struct VisualSceneEngineTests {
    private func render(_ doc: IndexedSourceDocument, _ lens: VisualLensID) throws -> VisualSceneSpec {
        let result = VisualLensReprojector.reproject(document: doc, evidence: .extract(from: doc), to: lens)
        guard case .rendered(let scene) = result else {
            throw TestFailure.unsupported(result)
        }
        return scene
    }

    private enum TestFailure: Error { case unsupported(VisualReprojectionResult), unexpected(String) }

    @Test func praxisSwapAndUnmeasuredVPS() throws {
        let doc = IndexedSourceDocument(messages: [
            .init(index: 0, sourceLabel: "old", lines: ["entity:praxis inc_42 owner/repo#20"]),
            .init(index: 4, sourceLabel: "new", lines: [
                "Swap: 5,187 / 6,144 MB (96%)", "CPU 94%", "VPS concurrent memory: unmeasured",
                "10.20.30.40", "8 of 10 (80%)", "1 / 2 MB, CPU 94%"
            ], isAfterLastSeen: true)
        ])
        let evidence = EvidenceTable.extract(from: doc)
        let scene = try render(doc, .bars)
        let trap = try #require(scene.contradictions.first)
        #expect(scene.contradictions.count == 1)
        #expect(trap.claimed == "96%" && trap.computed == "84.4%" && trap.expression == "5,187 / 6,144")
        #expect(evidence.heatSpine.first(where: \.isNew)?.span == trap.span)
        #expect(evidence.heatSpine.first(where: \.isNew)?.signals.contains(.contradiction) == true)
        #expect(evidence.anchors.map(\.literal) == ["entity:praxis", "inc_42", "owner/repo#20", "10.20.30.40", "10.20.30.0/24"])
        guard case .magnitudeBars(let spec) = scene.blocks.first?.kind else { throw TestFailure.unexpected("Missing bars") }
        #expect(spec.bars.first?.quantity?.value == 94)
        let vps = try #require(spec.bars.first { $0.label.contains("VPS") })
        #expect(vps.isUnknown && vps.quantity == nil)
        guard case .unsupported = VisualLensReprojector.reproject(document: doc, evidence: evidence, to: .quadrant)
        else { throw TestFailure.unexpected("VPS has no second measurement") }
    }

    @Test func activeDefenseCoverage() throws {
        let origins = (1...25).map { "- origin-\($0)" }.joined(separator: "\n")
        let webACLs = (1...10).map { "| WebACL:edge-\($0) | \($0 <= 8 ? "blind" : "covered") |" }.joined(separator: "\n")
        let doc = IndexedSourceDocument(text: """
        30 unprotected public origins
        \(origins)
        +5 more
        8 blind WebACLs
        | WebACL | Status |
        |:---|---:|
        \(webACLs)
        """)
        let scene = try render(doc, .matrix)
        let warning = try #require(scene.partialWarnings.first)
        #expect(scene.partialWarnings.count == 1)
        #expect(warning.statedTotal == 30 && warning.listedCount == 25 && warning.unknownCount == 5)
        guard case .exceptionMatrix(let matrix) = scene.blocks.first?.kind else { throw TestFailure.unexpected("Missing matrix") }
        #expect(matrix.exceptions.count == 8 && matrix.unknownCount == 5)
        #expect(scene.collapsedAgreementCount == 2 && matrix.rows.last?.isException == false)
        let noFooter = IndexedSourceDocument(text: "30 unprotected public origins\n\(origins)")
        #expect(EvidenceTable.extract(from: noFooter).partialWarnings == [warning])
        #expect(EvidenceTable.extract(from: .init(text: "\(origins)\n+5 outros")).partialWarnings.first?.statedTotal == 30)
    }

    @Test func benchmarkAxesAndQualityAreGrounded() throws {
        let doc = IndexedSourceDocument(text: """
        Model | Quality (%) | Cost ($/M) | Latency (ms)
        ---|---:|---:|---:
        A | 92 | 3.5 | 110
        B | 88 | 1.0 | 184
        C | 96 | 4.0 | 230
        D | 78 | 1.5 | 200
        E | 85 | 2.2 | 138
        F | 90 | 2.8 | 170
        """)
        let scatter = try render(doc, .quadrant)
        let ranked = try render(doc, .bars)
        guard case .quadrant2D(let chart) = scatter.blocks.first?.kind,
              case .magnitudeBars(let bars) = ranked.blocks.first?.kind else { throw TestFailure.unexpected("Missing chart") }
        #expect(chart.xAxis == "Cost ($/M)" && chart.yAxis == "Latency (ms)")
        #expect(chart.points.count == 6)
        #expect(chart.points.filter(\.isPareto).map(\.x.label) == ["A", "B", "E"])
        #expect(bars.bars.map(\.label) == ["C", "A", "F", "B", "E", "D"])
        let values = chart.points.flatMap { [$0.x, $0.y] } + bars.bars.compactMap(\.quantity)
        #expect(values.count == 18)
        for q in values {
            let row = try #require(doc.slice(for: q.span))
            #expect(row.hasPrefix(q.label) && row.contains(q.token))
        }
        let one = Quadrant2DSpec(xAxis: chart.xAxis, yAxis: chart.yAxis, points: [chart.points[0], chart.points[0]])
        #expect(VisualSceneVerifier.verify(.init(headline: "", blocks: [.init(kind: .quadrant2D(one))]), against: doc) == nil)
        #expect(try JSONDecoder().decode(VisualSceneSpec.self, from: JSONEncoder().encode(scatter)) == scatter)
    }

    @Test func norteProse() throws {
        let doc = IndexedSourceDocument(text: "Escolha o posicionamento antes de escrever.\nOuça o cliente e teste a proposta.")
        let scene = try render(doc, .auto)
        guard case .evidenceClaims(let prose) = scene.blocks.first?.kind else { throw TestFailure.unexpected("Expected prose") }
        #expect(prose.claims.map(\.quote) == doc.messages[0].lines)
        let evidence = EvidenceTable.extract(from: doc)
        #expect(VisualLensReprojector.reproject(document: doc, evidence: evidence, to: .quadrant)
            == .unsupported(reason: "Faltam 2 eixos numéricos medidos no texto para o gráfico 2D."))
        guard case .unsupported = VisualLensReprojector.reproject(document: doc, evidence: evidence, to: .bars)
        else { throw TestFailure.unexpected("No numbers to plot") }
    }

    @Test func comparisonRescueAndRejection() throws {
        let doc = IndexedSourceDocument(text: """
        Métrica | Antes | Agora
        --- | --- | ---
        Tempo | 184 ms | 122 ms
        Fila | 1,890 | 24
        Carga | 84,4% | 80%
        """)
        let off = SpanRef(msg: 0, startLine: 4)
        let actual = SpanRef(msg: 0, startLine: 3)
        #expect(doc.formattedPromptText(maxChars: 16) == "[M0:L01] Métrica")
        #expect(doc.slice(for: .init(msg: 0, startLine: 0)) == nil)
        #expect(doc.findVerifiedSpan(matching: "184ms", preferred: off) == actual)
        #expect(doc.findVerifiedSpan(matching: "84ms", preferred: off) == nil)
        #expect(doc.findVerifiedSpan(matching: "1890") == off)
        #expect(doc.findVerifiedSpan(matching: "84.4%", preferred: actual)?.startLine == 5)
        #expect(doc.findVerifiedSpan(matching: "metrica", preferred: off)?.startLine == 1)
        let scene = try render(doc, .compare)
        guard case .deltaStrip(let strip) = scene.blocks.first?.kind else { throw TestFailure.unexpected("Missing comparison") }
        let baseline = try #require(strip.tiles.first?.baseline)
        func verified(_ value: Int) -> VisualSceneSpec? {
            let now = ExtractedQuantity(label: "Tempo", token: "\(value)ms", value: Double(value), unit: "ms", column: "Agora", span: off)
            let proposal = DeltaStripSpec(tiles: [.init(baseline: baseline, now: now)])
            return VisualSceneVerifier.verify(.init(headline: "", blocks: [.init(kind: .deltaStrip(proposal))]), against: doc)
        }
        #expect(verified(999) == nil)
        #expect(verified(184) == nil)
        guard case .deltaStrip(let rescued) = verified(122)?.blocks.first?.kind else { throw TestFailure.unexpected("No rescue") }
        #expect(rescued.tiles.first?.now.span == actual && rescued.tiles.first?.delta == -62)
    }

    @Test func stagesAndDirectedEdgesRequireIndependentEvidence() throws {
        let doc = IndexedSourceDocument(text: """
        Stage | Load
        --- | ---
        Read | 30%
        Parse | 97%
        Save | —
        Read feeds Parse
        Parse feeds Save
        """)
        let scene = try render(doc, .spine)
        guard case .stageSpine(let spine) = scene.blocks.first?.kind else { throw TestFailure.unexpected("Missing stages") }
        #expect(spine.saturatedStage?.name == "Parse")
        let bars = try render(doc, .bars)
        guard case .magnitudeBars(let loads) = bars.blocks.first?.kind else { throw TestFailure.unexpected("Missing loads") }
        #expect(loads.bars.last?.label == "Save" && loads.bars.last?.isUnknown == true)
        let span = SpanRef(msg: 0, startLine: 6)
        let edges: [FlowGraphSpec.Edge] = [.init(from: "Read", verb: "feeds", to: "Parse", span: span),
                                          .init(from: "Parse", verb: "feeds", to: "Save", span: span)]
        func verify(_ kind: VisualBlockKind) -> VisualSceneSpec? {
            VisualSceneVerifier.verify(.init(headline: "", blocks: [.init(kind: kind)]), against: doc)
        }
        #expect(verify(.stageSpine(.init(stages: Array(spine.stages.prefix(2))))) == nil)
        #expect(verify(.stageSpine(.init(stages: spine.stages.map { .init(name: $0.name, span: $0.span) }))) == nil)
        let reverse = FlowGraphSpec.Edge(from: "Save", verb: "feeds", to: "Parse", span: span)
        #expect(verify(.flowGraph(.init(edges: [edges[0], reverse]))) == nil)
        guard case .flowGraph(let flow) = verify(.flowGraph(.init(edges: edges)))?.blocks.first?.kind
        else { throw TestFailure.unexpected("Missing flow") }
        #expect(flow.edges.last?.span.startLine == 7)
        #expect(flow.diagram?.edges.map(\.label) == ["feeds", "feeds"])
    }
}
