import Foundation
import Testing
@testable import MiniBoxCore
@testable import PrismTool
@testable import TickerTool

/// A speaker that says nothing about where its text goes and has no offline voice.
@MainActor
private final class SilentSpeaker: MiniBoxVoiceSpeaker {
    func voiceName(for language: String) -> String { "Teste" }
    func speak(text: String, language: String, completion: @escaping @MainActor (MiniBoxVoiceOutcome) -> Void) { completion(.finished) }
    func stop() {}
}

/// An online speaker that records which path read the text. It never touches audio.
@MainActor
private final class OnlineSpeaker: MiniBoxVoiceSpeaker {
    var online: [String] = []
    var onDevice: [String] = []
    func voiceName(for language: String) -> String { "Thalita (natural, Edge)" }
    func sendsTextOnline(for language: String) -> Bool { true }
    func speak(text: String, language: String, completion: @escaping @MainActor (MiniBoxVoiceOutcome) -> Void) {
        online.append(text); completion(.finished)
    }
    func speakOnDevice(text: String, language: String, completion: @escaping @MainActor (MiniBoxVoiceOutcome) -> Void) {
        onDevice.append(text); completion(.finished)
    }
    func stop() {}
}

@Suite("Theater chrome")
@MainActor
struct TheaterChromeTests {
    @Test func anOnlineVoiceNeverReadsTheRadarTheMacDoes() throws {
        let suite = "minibox.test.theater-voice.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = AudioBriefConfigStore(defaults: defaults)
        let voice = PrismSharedVoice(engine: SpeechEngine(), config: config)

        config.voiceProvider = .edgeNeural
        #expect(voice.sendsTextOnline(for: "pt-BR"))
        let edge = TheaterSpeechRoute.pick(chosenVoiceIsOnline: voice.sendsTextOnline(for: "pt-BR"))
        #expect(edge == .macVoice)
        #expect(edge.help == "Ouvir (voz do Mac, offline)")

        config.voiceProvider = .openAI
        #expect(TheaterSpeechRoute.pick(chosenVoiceIsOnline: voice.sendsTextOnline(for: "pt-BR")) == .macVoice)

        config.voiceProvider = .macOSNative
        let mac = TheaterSpeechRoute.pick(chosenVoiceIsOnline: voice.sendsTextOnline(for: "pt-BR"))
        #expect(mac == .chosenVoice)
        #expect(mac.help == "Ouvir a resposta")
    }

    @Test func theTheaterSpeakerSendsNothingToTheOnlineVoice() async {
        let voice = MiniBoxVoice()
        let speaker = OnlineSpeaker()
        voice.register(speaker)
        let route = TheaterSpeechRoute.pick(chosenVoiceIsOnline: voice.sendsTextOnline(for: "pt-BR"))
        let outcome = await voice.speak(text: "Três provas conferidas.", language: "pt-BR", onDeviceOnly: route == .macVoice)
        #expect(outcome == .finished)
        #expect(speaker.onDevice == ["Três provas conferidas."])
        #expect(speaker.online.isEmpty)
        #expect(!voice.isSpeaking)
    }

    @Test func aVoiceThatDoesNotSayCountsAsOnlineAndReadsNothing() async {
        #expect(SilentSpeaker().sendsTextOnline(for: "pt-BR"))
        // Before the Chat registers its voice, the Theater still treats it as online.
        #expect(MiniBoxVoice().sendsTextOnline(for: "pt-BR"))
        let voice = MiniBoxVoice()
        voice.register(SilentSpeaker())
        let outcome = await voice.speak(text: "x", language: "pt-BR", onDeviceOnly: true)
        #expect(outcome == .failed(MiniBoxVoice.noOfflineVoiceMessage))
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
