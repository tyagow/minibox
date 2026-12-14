import MiniBoxCore

extension SettingEntry {
    static let imageStudioID = "ai-image-studio"

    static var imageStudio: SettingEntry {
        .init(id: imageStudioID, pane: .ai, group: "Estúdio de Imagem · Gemini & Higgsfield",
              title: "Estúdio de Imagem",
              words: "google gemini higgsfield nano banana soul flux pro recraft ideogram openai gpt image modelo proporção resolução chave api",
              state: .plain("Escolha o modelo e teste as conexões."))
    }
}
