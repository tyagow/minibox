import MiniBoxCore

extension SettingEntry {
    static let imageStudioID = "ai-image"

    static var imageStudio: SettingEntry {
        .init(id: imageStudioID, pane: .ai, group: "Estúdio de Imagem · Gemini & Higgsfield",
              title: "Estúdio de Imagem",
              words: "ai-image google gemini higgsfield nano banana soul flux pro recraft ideogram openai gpt image modelo proporção resolução chave api",
              state: .plain("Escolha o modelo e teste as conexões."))
    }
}

extension SettingEntry {
    static var replay: SettingEntry {
        .init(id: "replay", pane: .snapshot, group: "Veto Replay", title: "Voltar no tempo",
              words: "replay voltar no tempo gravacao gravação tela monitor privacidade buffer retenção minutos",
              state: .plain("Guarde os últimos minutos de cada tela neste Mac."))
    }
}
