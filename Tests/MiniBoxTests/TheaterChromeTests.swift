import Foundation
import Testing
@testable import MiniBoxCore
@testable import PrismTool
@testable import TickerTool

/// An online speaker (like Edge) that records what it read. It never touches audio.
@MainActor
private final class OnlineSpeaker: MiniBoxVoiceSpeaker {
    var online: [String] = []
    var failWith: String?
    func voiceName(for language: String) -> String { "Thalita (natural, Edge)" }
    func sendsTextOnline(for language: String) -> Bool { true }
    func speak(text: String, language: String, completion: @escaping @MainActor (MiniBoxVoiceOutcome) -> Void) {
        online.append(text)
        completion(failWith.map { .failed($0) } ?? .finished)
    }
    func stop() {}
}

@Suite("Theater chrome")
@MainActor
struct TheaterChromeTests {
    /// Tiago, 2026-12-14: no feature reads with the Mac's robotic voice unless he chose it in Ajustes › Voz.
    @Test func theTheaterReadsWithTheChosenVoice() async {
        let voice = MiniBoxVoice()
        let speaker = OnlineSpeaker()
        voice.register(speaker)
        let outcome = await voice.speak(text: "Três provas conferidas.", language: "pt-BR")
        #expect(outcome == .finished)
        #expect(speaker.online == ["Três provas conferidas."])
        #expect(!voice.isSpeaking)
        #expect(TheaterSpeech.help == "Ouvir a resposta")
    }

    @Test func aFailedVoiceSaysWhyAndNothingElseReads() async {
        let voice = MiniBoxVoice()
        let speaker = OnlineSpeaker()
        speaker.failWith = "Sem internet: a voz Edge não respondeu."
        voice.register(speaker)
        let outcome = await voice.speak(text: "x", language: "pt-BR")
        #expect(outcome == .failed("Sem internet: a voz Edge não respondeu."))
        #expect(voice.lastFailure == "Sem internet: a voz Edge não respondeu.")
        let toast = TheaterSpeech.failureToast("Sem internet: a voz Edge não respondeu.")
        #expect(toast.title == "A voz não leu")
        #expect(toast.subtitle.contains("Edge"))
    }

    /// The Mac voice is reached only through the engine's own `.macOSNative` branch, which runs when Ajustes › Voz
    /// chooses it. No caller may force it again.
    @Test func noCallerForcesTheMacVoice() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            for (number, line) in text.components(separatedBy: .newlines).enumerated() {
                let code = line.trimmingCharacters(in: .whitespaces)
                if code.hasPrefix("//") { continue }
                let forced = code.contains("speakOnDevice") || code.contains("provider: .macOSNative")
                    || (code.contains("speakWithMacOSNative(") && !code.contains("func speakWithMacOSNative")
                        && url.lastPathComponent != "SpeechEngine.swift")
                if forced { offenders.append("\(url.lastPathComponent):\(number + 1)") }
            }
        }
        #expect(offenders.isEmpty, "the Mac voice is forced at \(offenders)")
        let engine = try String(contentsOf: sources.appendingPathComponent("PrismTool/SpeechEngine.swift"), encoding: .utf8)
        #expect(engine.components(separatedBy: "speakWithMacOSNative(text:").count - 1 == 1,
                "the engine reads with the Mac voice from one place: its .macOSNative branch")
    }

    @Test func theHeaderSaysTheRealAge() {
        let now = Date(timeIntervalSince1970: 1_797_268_260)
        #expect(TheaterAge.format(now.addingTimeInterval(-20), now: now) == "agora")
        #expect(TheaterAge.format(now.addingTimeInterval(-12 * 60), now: now) == "há 12 min")
        #expect(TheaterAge.format(now.addingTimeInterval(-3 * 3600 - 5), now: now) == "há 3 h")
        let utc = TimeZone(identifier: "UTC")!
        #expect(TheaterAge.format(now.addingTimeInterval(-2 * 86_400), now: now, timeZone: utc) == "em 12/12 às 17:11")
    }

    @Test func theReplyBoxRestsAsOneLineOnlyWhenTheDockCarriesTheAnswer() {
        // Diretor view with the decision dock: one slim line.
        #expect(TheaterComposer.isSlim(isDirector: true, decisionsInDock: true, canAnswer: true, isOpen: false, isBusy: false))
        // Answered: nothing left to answer, still slim until a reply arrives or the user opens it.
        #expect(TheaterComposer.isSlim(isDirector: true, decisionsInDock: false, canAnswer: false, isOpen: false, isBusy: false))
        // A pending card with no parsed decisions keeps the full box, or its buttons would hide.
        #expect(!TheaterComposer.isSlim(isDirector: true, decisionsInDock: false, canAnswer: true, isOpen: false, isBusy: false))
        // Opened, a draft in progress, or the Tudo view: the full box.
        #expect(!TheaterComposer.isSlim(isDirector: true, decisionsInDock: true, canAnswer: true, isOpen: true, isBusy: false))
        #expect(!TheaterComposer.isSlim(isDirector: true, decisionsInDock: true, canAnswer: true, isOpen: false, isBusy: true))
        #expect(!TheaterComposer.isSlim(isDirector: false, decisionsInDock: true, canAnswer: true, isOpen: false, isBusy: false))
        #expect(TheaterComposer.prompt(sender: "Opus driver", canReachSender: true) == "Escreva para sua IA ou para Opus driver…")
    }
}
