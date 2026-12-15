import Foundation
import MiniBoxCore

/// Runs one image request. The engine is the real one; tests pass a stub, so no test ever reaches a provider.
public protocol ImageStudioImageRunning: Sendable {
    func run(_ request: MiniBoxImageEditRequest, profile: MiniBoxAIProfile?,
             onProgress: @escaping @Sendable (MiniBoxImageProgress) -> Void) async throws -> MiniBoxImageEditResult
}

extension MiniBoxImageGenerationEngine: ImageStudioImageRunning {
    public func run(_ request: MiniBoxImageEditRequest, profile: MiniBoxAIProfile?,
                    onProgress: @escaping @Sendable (MiniBoxImageProgress) -> Void) async throws -> MiniBoxImageEditResult {
        try await generateOrEdit(request, modelProfile: profile, onProgress: onProgress)
    }
}

/// The AI actions of the pro Estúdio. Each one says what it needs, and the router picks a connected engine that can do it.
public enum ImageStudioAIAction: String, CaseIterable, Identifiable, Sendable {
    case replace, erase, expand, variations, upscale, relight

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .replace: "Trocar"
        case .erase: "Apagar"
        case .expand: "Expandir"
        case .variations: "Variações"
        case .upscale: "Melhorar resolução"
        case .relight: "Reiluminar"
        }
    }

    public var symbol: String {
        switch self {
        case .replace: "wand.and.stars"
        case .erase: "eraser.line.dashed"
        case .expand: "arrow.up.left.and.arrow.down.right.rectangle"
        case .variations: "square.grid.2x2"
        case .upscale: "4k.tv"
        case .relight: "lightbulb.max"
        }
    }

    /// One line under the title.
    public var detail: String {
        switch self {
        case .replace: "A área selecionada vira o que você escrever"
        case .erase: "Tira o objeto selecionado e completa o fundo"
        case .expand: "Aumenta a cena para outra proporção"
        case .variations: "Uma nova versão com o mesmo assunto"
        case .upscale: "Mais pixels e detalhe, mesma imagem"
        case .relight: "Muda a luz da cena inteira"
        }
    }

    /// What the engine must be able to do.
    public enum Need: Equatable, Sendable {
        /// Edit inside a mask: only the selected area changes.
        case maskedEdit
        /// Edit the whole picture from the picture.
        case edit
        /// An edit that ends in 4K.
        case upscale4K
        /// Any engine: an edit, or a new picture with this one as reference.
        case any
    }

    public var need: Need {
        switch self {
        case .replace, .erase: .maskedEdit
        case .expand, .relight: .edit
        case .upscale: .upscale4K
        case .variations: .any
        }
    }

    public var needsSelection: Bool { self == .replace || self == .erase }
    public var needsPrompt: Bool { self == .replace }

    public static func supports(_ model: MiniBoxImageModel, _ need: Need) -> Bool {
        switch need {
        case .maskedEdit: model.supportsEdit && model.supportsMask
        case .edit: model.supportsEdit
        case .upscale4K: model.supportsEdit && model.maxResolution == .ultra4K
        case .any: true
        }
    }

    /// The instruction the engine reads. `prompt` is what the user wrote; `light` is the dial's light, when one is set.
    public func instruction(prompt: String, light: String?, aspect: String?) -> String {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .replace:
            return "Substitua somente a área marcada na máscara por: \(text). Combine luz, perspectiva, sombra e grão com o resto da foto. "
                + "Não mude nada fora da máscara (branco = editar, preto = manter)."
        case .erase:
            return "Remova por completo o objeto da área marcada na máscara e reconstrua o fundo atrás dele de forma natural, "
                + "continuando texturas, linhas e luz. Não mude nada fora da máscara (branco = editar, preto = manter)."
                + (text.isEmpty ? "" : " Observação: \(text).")
        case .expand:
            return "Expanda a cena para a proporção \(aspect ?? "nova"): a foto original está no centro, intacta. "
                + "Preencha as bordas novas continuando o cenário, a luz e a perspectiva, sem moldura e sem emenda visível."
                + (text.isEmpty ? "" : " Nas bordas novas: \(text).")
        case .variations:
            return "Crie uma variação desta imagem: o mesmo assunto, composição e estilo, com pequenas diferenças naturais de pose, "
                + "luz e detalhe." + (text.isEmpty ? "" : " Direção: \(text).")
        case .upscale:
            return "Aumente a resolução desta imagem para 4K: mais nitidez e detalhe fino, sem mudar o conteúdo, as cores, o enquadramento "
                + "ou as pessoas. Sem artefatos e sem textura falsa."
        case .relight:
            let direction = text.isEmpty ? (light ?? "luz suave de fim de tarde, natural e cinematográfica") : text
            return "Reilumine a cena inteira com: \(direction). Mantenha as pessoas, os objetos, o enquadramento e a composição; "
                + "mude só a luz, as sombras e o clima de cor."
        }
    }
}

/// Which engine runs an action, or why none can and which one to connect.
public enum ImageStudioAIRoute: Equatable, Sendable {
    case ready(MiniBoxImageModel)
    /// No connected engine can do it; `suggested` is the first engine that could, to connect.
    case needsProvider(suggested: MiniBoxImageModel)

    public var model: MiniBoxImageModel? {
        if case .ready(let model) = self { return model }
        return nil
    }
}

public enum ImageStudioAIRouter {
    /// The selected engine when it can do the action and is connected; else the first connected engine of the dial order
    /// that can; else the first engine that could, to connect.
    public static func route(_ action: ImageStudioAIAction, selected: MiniBoxImageModel, candidates: [MiniBoxImageModel],
                             isConnected: (MiniBoxImageProvider) -> Bool) -> ImageStudioAIRoute {
        let able = ([selected] + candidates.filter { $0.id != selected.id }).filter { ImageStudioAIAction.supports($0, action.need) }
        if let ready = able.first(where: { isConnected($0.provider) }) { return .ready(ready) }
        let fallback = able.first ?? MiniBoxImageModel.catalog.first { ImageStudioAIAction.supports($0, action.need) } ?? selected
        return .needsProvider(suggested: fallback)
    }

    /// What a run costs, in words. No price is invented: the bill is the provider's.
    public static func costNote(_ provider: MiniBoxImageProvider, usesHiggsfieldMCP: Bool) -> String {
        switch provider {
        case .antigravity: "Sem custo extra · sua conta Antigravity"
        case .higgsfield: usesHiggsfieldMCP ? "Créditos da sua conta Higgsfield" : "Cobrado na sua chave Higgsfield"
        case .gemini: "Cobrado na sua chave Gemini"
        case .openAI: "Cobrado na sua chave OpenAI"
        }
    }

    /// "~14 s" from what this engine took before on this Mac, or nil before the first run.
    public static func timeNote(seconds: Double?) -> String? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        return seconds < 60 ? "~\(Int(seconds.rounded())) s" : "~\(Int((seconds / 60).rounded())) min"
    }
}

/// How long each engine took on this Mac, averaged over its last runs. The only time the Estúdio shows is a measured one.
public struct ImageStudioTimingBook: @unchecked Sendable {
    public static let defaultsKey = "minibox.prism.studioTimings"
    /// UserDefaults is thread-safe; Foundation does not mark it Sendable.
    private let defaults: UserDefaults

    public init(defaults: UserDefaults) { self.defaults = defaults }

    public func average(_ modelID: String) -> Double? {
        guard let entry = (defaults.dictionary(forKey: Self.defaultsKey)?[modelID] as? [String: Double]),
              let average = entry["avg"], average > 0 else { return nil }
        return average
    }

    /// Adds one run: a running average that weighs the last runs most, so a slow first run fades.
    public func record(_ modelID: String, seconds: Double) {
        guard seconds.isFinite, seconds > 0 else { return }
        var all = defaults.dictionary(forKey: Self.defaultsKey) ?? [:]
        let previous = all[modelID] as? [String: Double]
        let count = (previous?["n"] ?? 0) + 1
        let average = previous?["avg"].map { $0 * 0.7 + seconds * 0.3 } ?? seconds
        all[modelID] = ["avg": average, "n": count]
        defaults.set(all, forKey: Self.defaultsKey)
    }
}
