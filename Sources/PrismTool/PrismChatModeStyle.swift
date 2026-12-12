import MiniBoxCore
import SwiftUI

extension PrismChatMode {
    /// Each mode has one light color. The dock, the field border and the send button share it.
    var color: Color {
        switch self {
        case .fast: return Color(red: 1.0, green: 0.80, blue: 0.38)
        case .web: return Color(red: 0.46, green: 0.77, blue: 1.0)
        case .visual: return Color(red: 0.82, green: 0.66, blue: 1.0)
        case .deep: return Color(red: 0.42, green: 0.88, blue: 0.74)
        }
    }

    /// The field shows this while the pointer is on the icon, so the user sees what the mode does before the click.
    var promise: String {
        switch self {
        case .fast: return "Pergunte qualquer coisa…"
        case .web: return "Pesquisar na web, com fontes…"
        case .visual: return "O que você quer ver em um diagrama?"
        case .deep: return "Pergunte algo que precisa de análise…"
        }
    }

    /// Reads the draft on this Mac and points at a better mode. It never switches by itself.
    static func suggestion(for draft: String) -> PrismChatMode? {
        let text = draft.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
        let words = Set(text.split { !$0.isLetter && $0 != "-" }.map(String.init))
        let cues: [(PrismChatMode, Set<String>)] = [
            (.visual, ["diagrama", "fluxograma", "desenhe", "desenha", "organograma", "grafico", "diagram", "flowchart"]),
            (.web, ["noticia", "noticias", "preco", "precos", "cotacao", "lancamento", "pesquise", "pesquisa", "news", "price", "latest"]),
            (.deep, ["analise", "analisa", "compare", "compara", "estrategia", "planeje", "trade-off", "analyze"])
        ]
        return cues.first { !$0.1.isDisjoint(with: words) }?.0
    }
}
