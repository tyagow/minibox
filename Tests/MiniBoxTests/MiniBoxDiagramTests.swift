import CoreGraphics
@testable import MiniBoxCore
import Testing

@Suite("Native diagrams")
struct MiniBoxDiagramTests {
    static let login = """
    flowchart TD
      A(["Abrir o app"]) --> B{"Já tem conta?"}
      B -->|"Sim"| C["Pedir senha (6 dígitos)"]
      B -- Não --> D[Criar conta]
      D --> C
      C --> E{Senha certa?}
      E -->|Não| C
      E -->|Sim| F([Entrar])
      A --> F
      style A fill:#fff
    """

    @Test("A flowchart becomes steps, decisions and named ways out")
    func flow() throws {
        let diagram = try #require(MiniBoxDiagram(mermaid: Self.login))
        #expect(diagram.nodes.map(\.label) == ["Abrir o app", "Já tem conta?", "Pedir senha (6 dígitos)", "Criar conta", "Senha certa?", "Entrar"])
        #expect(diagram.nodes[1].shape == .decision && diagram.nodes[0].shape == .terminal)
        #expect(diagram.edges.map(\.label) == ["", "Sim", "Não", "", "", "Não", "Sim", ""])
        // The way back does not move the step down, and the reading order respects every dependency.
        #expect(diagram.order == ["A", "B", "D", "C", "E", "F"] && diagram.backEdges.count == 1)
    }

    @Test("Chains, groups, dashes and one-line graphs are read", arguments: [
        ("graph LR; A-->B-->C", 3, 2), ("graph TD\nA & B --> C & D", 4, 4), ("flowchart LR\nA -.-> B ==> C --- D", 4, 3),
        ("flowchart TD\nsubgraph s1 [Loja]\nA[Pedido]\nend\nsubgraph Banco\nB[(Saldo)]\nend\nA -. consulta .-> B", 2, 1),
        ("stateDiagram-v2\n[*] --> Aberto\nAberto --> Fechado: pagar\nFechado --> [*]", 4, 3),
        ("flowchart TD\nA[\"Ir; voltar\"] --> B", 2, 1)
    ])
    func forms(_ source: String, _ nodes: Int, _ edges: Int) throws {
        let diagram = try #require(MiniBoxDiagram(mermaid: source))
        #expect(diagram.nodes.count == nodes && diagram.edges.count == edges)
    }

    @Test("Conversations, dates, topics and shares are read too")
    func otherKinds() throws {
        let talk = try #require(MiniBoxDiagram(mermaid: """
        sequenceDiagram
          participant L as Loja
          L->>Banco: Pede o saldo
          alt Tem saldo
            Banco-->>L: Aprovado
          else
            Banco-->>L: Negado
          end
        """))
        #expect(talk.groups == ["Loja", "Banco"] && talk.nodes.map(\.label) == ["Pede o saldo", "Aprovado", "Negado"])
        #expect(talk.nodes.map(\.detail) == ["para Banco", "Tem saldo · para Loja", "Senão · para Loja"])
        let dates = try #require(MiniBoxDiagram(mermaid: "timeline\n title Plano\n 2025 : Estudo : Teste\n 2026 : Obra"))
        #expect(dates.title == "Plano" && dates.groups == ["2025", "2026"] && dates.nodes.count == 3)
        let topics = try #require(MiniBoxDiagram(mermaid: "mindmap\n  root((Casa))\n    Água\n      Poço\n    Luz"))
        #expect(topics.nodes.map(\.depth) == [0, 1, 2, 1] && topics.edges.count == 3)
        let shares = try #require(MiniBoxDiagram(mermaid: "pie title Gasto\n \"Casa\" : 60\n \"Lazer\" : 40"))
        #expect(shares.title == "Gasto" && shares.nodes.compactMap(\.value) == [60, 40])
    }

    @Test("A line that is not understood gives no drawing instead of a wrong one",
          arguments: ["flowchart TD\nA[Aberto --> B", "gantt\n title X", "flowchart TD\nA ~~ B ??", "", "flowchart TD"])
    func refuses(_ source: String) { #expect(MiniBoxDiagram(mermaid: source) == nil) }

    @Test("No step covers another in any lens, and the drawing is always the same", arguments: [320, 560, 900] as [CGFloat])
    func layout(_ width: CGFloat) throws {
        let sources = [Self.login, "mindmap\n  root((Casa))\n    Água\n      Poço\n    Luz", "timeline\n 2025 : Estudo : Teste\n 2026 : Obra",
                       "sequenceDiagram\n A->>B: um\n B->>C: dois\n C-->>A: três", "pie\n \"a\" : 1\n \"b\" : 3"]
        for source in sources {
            let diagram = try #require(MiniBoxDiagram(mermaid: source))
            for lens in MiniBoxDiagramLens.all(for: diagram) {
                func make() -> MiniBoxDiagramLayout {
                    MiniBoxDiagramLayout(diagram, lens: lens, width: width, unit: 1.25) { text, width, _ in
                        (CGFloat(text.count) * 8 / width).rounded(.up) * 18
                    }
                }
                let layout = make()
                let frames = diagram.nodes.compactMap { layout.frames[$0.id] }
                #expect(frames.count == diagram.nodes.count && layout == make())
                let bounds = CGRect(origin: .zero, size: layout.size).insetBy(dx: -1, dy: -1)
                #expect(frames.allSatisfy(bounds.contains))
                for (index, frame) in frames.enumerated() {
                    #expect(frames[(index + 1)...].allSatisfy { !$0.insetBy(dx: 1, dy: 1).intersects(frame) })
                }
            }
        }
    }
}
