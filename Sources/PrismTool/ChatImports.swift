import AppKit
import MiniBoxCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - What enters and leaves a conversation: files, links, instructions, audio, Radar

extension ChatView {
    var sourceLabel: String {
        let source = session.ingested
        let name = ["", "Quick Chat", "Scratchpad"].contains(source.sourceAppName) ? "texto" : source.sourceAppName
        return source.hasImage ? "\(name) · imagem" : "\(name) · \(source.wordCount) palavras"
    }

    func openDocumentFromCard() {
        let panel = NSOpenPanel()
        panel.title = "Abrir arquivo no Chat"
        panel.prompt = "Abrir"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = PrismDocumentLoader.allowedContentTypes

        MiniBoxFilePicker.open(panel) { urls in
            guard let url = urls.first else { return }
            loadDroppedFileURL(url)
        }
    }

    func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }

        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL?
                if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolvedURL = url
                } else {
                    resolvedURL = nil
                }
                guard let fileURL = resolvedURL, fileURL.isFileURL else { return }
                Task { @MainActor in
                    loadDroppedFileURL(fileURL)
                }
            }
            return true
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                let resolvedString: String?
                if let url = item as? URL {
                    resolvedString = url.absoluteString
                } else if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    resolvedString = url.absoluteString
                } else {
                    resolvedString = nil
                }
                guard let raw = resolvedString else { return }
                Task { @MainActor in
                    loadDroppedTextOrYouTube(raw)
                }
            }
            return true
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                let raw: String?
                if let str = item as? String {
                    raw = str
                } else if let data = item as? Data {
                    raw = String(data: data, encoding: .utf8)
                } else {
                    raw = nil
                }
                guard let text = raw else { return }
                Task { @MainActor in
                    loadDroppedTextOrYouTube(text)
                }
            }
            return true
        }

        return false
    }

    func loadDroppedFileURL(_ url: URL) {
        do {
            let ingested = try PrismDocumentLoader.loadIngestedText(from: url)
            guard !ingested.text.isEmpty else { return }
            open(ingested, from: session)
        } catch {
            ToastHUD.shared.show(
                title: "Não consegui ler o arquivo",
                subtitle: error.localizedDescription,
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalAmber
            )
        }
    }

    func loadDroppedTextOrYouTube(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let videoID = PrismYouTubeTranscriptFetcher.extractVideoID(from: trimmed) {
            ToastHUD.shared.show(
                title: "Buscando a transcrição do YouTube…",
                subtitle: videoID,
                symbolName: "play.rectangle.fill",
                accent: Color(red: 0.92, green: 0.24, blue: 0.22)
            )
            let origin = session
            Task { @MainActor in
                do {
                    let transcript = try await PrismYouTubeTranscriptFetcher.fetchTranscript(for: videoID, isSaved: !origin.isEphemeral)
                    let sourceLabel = transcript.author.map { "YouTube · \($0)" } ?? "YouTube"
                    open(IngestedText(text: transcript.formattedForPrism, sourceAppName: sourceLabel, method: "YouTube Transcript"),
                         from: origin)
                } catch {
                    ToastHUD.shared.show(
                        title: "Vídeo sem transcrição",
                        subtitle: error.localizedDescription,
                        symbolName: "exclamationmark.triangle.fill",
                        accent: MiniBoxTheme.signalAmber
                    )
                }
            }
        } else {
            open(IngestedText(text: trimmed, sourceAppName: "Texto solto", method: "Drag & Drop"), from: session)
        }
    }

    /// Listening saves an audio file, so an anonymous conversation does not offer it.
    var canListen: Bool { chat.speak != nil && !session.isEphemeral }

    func triggerAudioBrief(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, canListen else { return }
        chat.speak?(trimmed, session.ingested.sourceAppName, session.sessionID)
    }

    func broadcastToTicker(_ body: String) {
        guard !body.isEmpty else { return }
        let firstLine = body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "Resposta do Chat"
        let headline = firstLine
            .replacingOccurrences(of: #"^[#>*\-\s]+"#, with: "", options: .regularExpression)
            .prefix(120)
        let entity = MiniBoxEntity.text(
            String(headline),
            title: String(headline),
            details: body,
            sourceAppID: "prism",
            sourceName: "Chat"
        )
        let sent = MiniBoxHandoff.shared.broadcastToTicker(entity)
        if sent {
            ToastHUD.shared.show(
                title: "Mandado ao Radar",
                subtitle: String(headline.prefix(48)),
                symbolName: "dot.radiowaves.left.and.right",
                accent: prismAccent
            )
        }
    }

    func presentSystemFilePicker(for targetSession: PrismCardSession) {
        let openPanel = NSOpenPanel()
        openPanel.title = "Carregar instruções"
        openPanel.message = "Escolha um arquivo .md, .txt, .yaml ou .json"
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = false
        openPanel.canChooseFiles = true
        openPanel.level = .modalPanel

        var allowed: [UTType] = [.plainText, .text, .yaml, .json]
        if let mdType = UTType(filenameExtension: "md") {
            allowed.append(mdType)
        }
        if let markdownType = UTType(filenameExtension: "markdown") {
            allowed.append(markdownType)
        }
        openPanel.allowedContentTypes = allowed

        openPanel.begin { response in
            guard response == .OK, let url = openPanel.url else { return }
            Task { @MainActor in
                do {
                    let loaded = try PrismSystemContext.loadFromFile(url: url)
                    targetSession.applySystemContext(loaded)
                    ToastHUD.shared.show(
                        title: "Instruções carregadas",
                        subtitle: loaded.shortLabel,
                        symbolName: "cpu",
                        accent: prismAccent
                    )
                } catch {
                    ToastHUD.shared.show(
                        title: "Não consegui carregar o arquivo",
                        subtitle: error.localizedDescription,
                        symbolName: "exclamationmark.triangle.fill",
                        accent: MiniBoxTheme.signalAmber
                    )
                }
            }
        }
    }

}
