import MiniBoxCore

extension SettingEntry {
    static let imageStudioID = "ai-image"
    static let styleID = "style-transparency"

    static var imageStudio: SettingEntry {
        .init(id: imageStudioID, pane: .ai, group: "Fontes de imagem",
              title: "Estúdio de Imagem",
              words: "ai-image antigravity agy google gemini higgsfield nano banana soul flux pro recraft ideogram openai gpt image modelo proporção resolução chave api",
              state: .plain("Escolha o modelo e teste as conexões."))
    }
}

extension SettingEntry {
    static var replay: SettingEntry {
        .init(id: "replay", pane: .snapshot, group: "Veto Replay", title: "Voltar no tempo",
              words: "replay voltar no tempo gravacao gravação tela monitor privacidade buffer retenção minutos busca buscar procurar texto ocr índice",
              state: .plain("Guarde os últimos minutos de cada tela neste Mac."))
    }
}
