import AVFoundation
import Foundation
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool
@testable import TickerTool

/// A speaker that records what it was asked to read. It never touches audio.
@MainActor
private final class RecordingSpeaker: MiniBoxVoiceSpeaker {
    var calls: [(text: String, language: String)] = []
    var completion: (@MainActor (MiniBoxVoiceOutcome) -> Void)?
    var stopCount = 0

    func voiceName(for language: String) -> String { language.hasPrefix("pt") ? "Thalita" : "Andrew" }

    func speak(text: String, language: String, completion: @escaping @MainActor (MiniBoxVoiceOutcome) -> Void) {
        calls.append((text, language))
        self.completion = completion
    }

    func stop() { stopCount += 1 }
}

private final class Attempts: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; count += 1; return count }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

/// 50 ms of silence as a WAV file, so `AVAudioPlayer` accepts it.
private func silentWAV() -> Data {
    let rate: UInt32 = 8000, samples = 400
    var data = Data()
    func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + samples * 2))
    data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
    put(rate); put(rate * 2); put(UInt16(2)); put(UInt16(16))
    data.append(contentsOf: Array("data".utf8)); put(UInt32(samples * 2))
    data.append(Data(count: samples * 2))
    return data
}

@MainActor
private func freshConfig() throws -> (AudioBriefConfigStore, () -> Void) {
    let suite = "minibox.test.voice.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    return (AudioBriefConfigStore(defaults: defaults), { defaults.removePersistentDomain(forName: suite) })
}

@MainActor
private func outcome(of engine: SpeechEngine, _ speak: (@escaping @MainActor (MiniBoxVoiceOutcome) -> Void) -> Void) async -> MiniBoxVoiceOutcome {
    await withCheckedContinuation { continuation in
        speak { continuation.resume(returning: $0) }
    }
}

@MainActor
@Suite("Shared voice: one configured voice, no robotic fallback")
struct SharedVoiceTests {
    private func card(_ text: String = "Deploy da API terminou: 42 testes verdes") -> TickerItem {
        TickerItem(text: text, source: "CI", channel: "engineering")
    }

    @Test("The default voice is Edge neural: Thalita in Portuguese, Andrew in English")
    func defaultIsEdgeNeural() throws {
        let (config, cleanup) = try freshConfig()
        defer { cleanup() }
        #expect(config.voiceProvider == .edgeNeural)
        #expect(config.resolvedVoiceID(for: "pt-BR") == "pt-BR-ThalitaMultilingualNeural")
        #expect(config.resolvedVoiceID(for: "en-US") == "en-US-AndrewMultilingualNeural")
        #expect(config.spokenVoiceName(for: "pt-BR") == "Thalita (natural, Edge)")
        #expect(config.spokenVoiceName(for: "en-US") == "Andrew (natural, Edge)")
        config.voiceProvider = .macOSNative
        #expect(config.spokenVoiceName(for: "pt-BR") == "voz do Mac (robótica)")
    }

    @Test("The Radar's default reader is the shared voice, never the Mac synthesizer")
    func radarDefaultsToSharedVoice() throws {
        let player = TickerAudioBriefWhisperPlayer()
        #expect(player.engine is SharedVoiceWhisperSpeechEngine)
        let coordinator = TickerHandsFreeCoordinator(defaults: UserDefaults(suiteName: "minibox.test.voice.\(UUID())")!)
        #expect(coordinator.whisperPlayer.engine is SharedVoiceWhisperSpeechEngine)

        // No Radar source file reaches the macOS synthesizer any more.
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/TickerTool")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for banned in ["AVSpeechSynthesizer", "NSSpeechSynthesizer", "/usr/bin/say"] {
                #expect(!source.contains(banned), "\(file.lastPathComponent) uses \(banned)")
            }
        }
    }

    @Test("A Radar card is read by the configured engine, in the card's language")
    func radarReadsWithConfiguredEngine() throws {
        let voice = MiniBoxVoice(), speaker = RecordingSpeaker()
        voice.register(speaker)
        let engine = SharedVoiceWhisperSpeechEngine(voice: voice, suppressRealAudioProvider: { false })
        let player = TickerAudioBriefWhisperPlayer(engine: engine, language: "pt-BR")
        let item = card()

        let script = try #require(player.toggleWhisper(for: item))
        #expect(speaker.calls.count == 1)
        #expect(speaker.calls.first?.text == script.text)
        #expect(speaker.calls.first?.language == "pt-BR")
        #expect(engine.didReachSharedVoice)
        #expect(player.isActive)

        speaker.completion?(.finished)
        #expect(player.phase == .completed(itemID: item.id.uuidString))
        #expect(player.lastFailure == nil)

        _ = player.toggleWhisper(for: item)
        player.cancelImmediately()
        #expect(speaker.stopCount == 1)
    }

    @Test("When the voice fails the Radar keeps the reason and reads nothing with another voice")
    func radarFailureIsVisible() throws {
        let voice = MiniBoxVoice(), speaker = RecordingSpeaker()
        voice.register(speaker)
        let player = TickerAudioBriefWhisperPlayer(engine: SharedVoiceWhisperSpeechEngine(voice: voice, suppressRealAudioProvider: { false }))
        _ = try #require(player.toggleWhisper(for: card()))
        speaker.completion?(.failed("A voz Thalita (Edge Neural) não respondeu: sem internet."))
        #expect(player.lastFailure == "A voz Thalita (Edge Neural) não respondeu: sem internet.")
        #expect(!player.isActive)
        #expect(voice.lastFailure == player.lastFailure)
        #expect(speaker.calls.count == 1, "no second voice was asked")
    }

    @Test("Without a registered engine the shared voice says so instead of speaking")
    func notReadyFails() async {
        let voice = MiniBoxVoice()
        let result = await voice.speak(text: "Oi", language: "pt-BR")
        #expect(result == .failed(MiniBoxVoice.notReadyMessage))
        #expect(voice.lastFailure == MiniBoxVoice.notReadyMessage)
    }

    @Test("The Chat registers its neural engine as the voice of the whole suite")
    func chatRegistersTheSharedVoice() throws {
        let (config, cleanup) = try freshConfig()
        defer { cleanup() }
        _ = PrismMiniApp(audioConfig: config)
        #expect(MiniBoxVoice.shared.isReady)
        #expect(MiniBoxVoice.shared.voiceName(for: "pt-BR") == "Thalita (natural, Edge)")
        #expect(MiniBoxVoice.shared.voiceName(for: "en-US") == "Andrew (natural, Edge)")
    }

    @Test("Edge failing twice ends in a visible error, never in the Mac voice")
    func edgeFailureHasNoMacFallback() async throws {
        let (config, cleanup) = try freshConfig()
        defer { cleanup() }
        let attempts = Attempts()
        let engine = SpeechEngine(synthesize: { _ in
            _ = attempts.next()
            throw NeuralVoiceError.edgeTTSUnavailable
        }, retryDelay: .milliseconds(1))
        let result = await outcome(of: engine) { engine.speak(text: "Card do Radar", language: "pt-BR", config: config, completion: $0) }

        guard case .failed(let reason) = result else { Issue.record("expected a failure, got \(result)"); return }
        #expect(reason.contains("Thalita") && reason.contains("edge-tts"))
        #expect(attempts.value == 2, "one retry before giving up")
        #expect(engine.neuralAttemptCount == 2)
        #expect(engine.macVoiceUseCount == 0)
        #expect(engine.activeProvider == .edgeNeural)
        #expect(engine.lastError == reason)
        #expect(engine.state == .idle)
    }

    @Test("A retry that works reads with the neural voice, and the second reading comes from the cache")
    func retryThenCache() async throws {
        #expect(SpeechEngine.isSilencedForTests)
        let (config, cleanup) = try freshConfig()
        defer { cleanup() }
        let attempts = Attempts(), wav = silentWAV()
        let engine = SpeechEngine(synthesize: { request in
            #expect(request.provider == .edgeNeural && request.voiceID == "en-US-AndrewMultilingualNeural")
            if attempts.next() == 1 { throw NeuralVoiceError.synthesisFailed("timeout") }
            return wav
        }, retryDelay: .milliseconds(1))
        let first = await outcome(of: engine) { engine.speak(text: "Build is green", language: "en-US", config: config, ownerID: "test", completion: $0) }
        #expect(first == .finished)
        #expect(attempts.value == 2)
        #expect(engine.lastError == nil && engine.macVoiceUseCount == 0)

        let second = await outcome(of: engine) { engine.speak(text: "Build is green", language: "en-US", config: config, ownerID: "test", completion: $0) }
        #expect(second == .finished)
        #expect(attempts.value == 2, "the cached audio needs no network")
    }

    @Test("OpenAI without a key fails at once with the reason, and nothing else speaks")
    func openAIWithoutKey() async {
        let engine = SpeechEngine(synthesize: { _ in Issue.record("no request without a key"); return Data() })
        let result = await outcome(of: engine) {
            engine.speak(text: "Oi", language: "pt-BR", provider: .openAI, voiceID: "marin", openAIAPIKey: nil, completion: $0)
        }
        guard case .failed(let reason) = result else { Issue.record("expected a failure"); return }
        #expect(reason.contains("chave da OpenAI"))
        #expect(engine.macVoiceUseCount == 0 && engine.neuralAttemptCount == 0)
    }

    @Test("The Mac voice speaks only when the user picks it")
    func macVoiceOnlyWhenChosen() throws {
        let engine = SpeechEngine(synthesize: { _ in throw NeuralVoiceError.emptyAudio })
        engine.speak(text: "Oi", language: "pt-BR", provider: .macOSNative, voiceID: "")
        #expect(engine.macVoiceUseCount == 1)
        engine.stop()
    }

    // MARK: Ajustes › Voz

    @Test("Voz is its own place in Settings, and search finds it")
    func voicePaneIsRegisteredAndSearchable() throws {
        let desk = SettingsDesk()
        #expect(SettingsPane.veto.contains(.voice) && SettingsPane.voice.title == "Voz")
        let ids = desk.navigation.entries.filter { $0.pane == .voice }.map(\.id)
        #expect(ids.starts(with: ["voice-status", "voice-source", "voice-pt", "voice-en", "voice-speed"]))
        for (query, id) in [("voz", "voice-status"), ("robotica", "voice-source"), ("thalita", "voice-pt"),
                            ("andrew", "voice-en"), ("ouvir exemplo", "voice-pt"), ("velocidade", "voice-speed")] {
            let found = desk.navigation.results(query).map(\.id)
            #expect(found.contains(id), "\(query) found \(found)")
        }
    }

    @Test("The provider picker ends with the Mac voice, clearly called robotic")
    func providerPickerLabels() throws {
        let desk = SettingsDesk()
        let control = try desk.entry("voice-source").controls.first
        guard case .segments(let choice) = control else { Issue.record("no picker"); return }
        #expect(choice.options.map(\.title) == ["Natural (Edge)", "OpenAI", "Voz do Mac (robótica)"])
        #expect(choice.selected == AudioBriefVoiceProvider.edgeNeural.rawValue)
        for id in ["voice-pt", "voice-en"] {
            let hasSample = try desk.entry(id).controls.contains { if case .button(let b) = $0 { b.title == "Ouvir exemplo" } else { false } }
            #expect(hasSample, "\(id)")
        }
    }

    @Test("The status line says which voice will read, and why")
    func statusSaysWhichVoice() throws {
        let desk = SettingsDesk(), voice = desk.context.voice
        var state = try desk.entry("voice-status").state
        #expect(state.kind == .good && state.text.contains("Thalita (natural, Edge)") && state.text.contains("Andrew (natural, Edge)"))
        #expect(state.text.contains("Radar"))

        voice.voiceProvider = .macOSNative
        desk.context.touch()
        state = try desk.entry("voice-status").state
        #expect(state.kind == .plain && state.text.contains("robótica") && state.text.contains("você a escolheu"))

        voice.voiceProvider = .openAI
        desk.context.touch()
        state = try desk.entry("voice-status").state
        #expect(state.kind == .problem && state.text.contains("nada é lido"))
        let fixes = try desk.entry("voice-status").controls.filter { if case .button(let b) = $0 { b.style == .fix } else { false } }
        #expect(fixes.count == 1)

        voice.voiceProvider = .edgeNeural
        desk.context.edgeVoiceProbe = { false }
        desk.context.touch()
        state = try desk.entry("voice-status").state
        #expect(state.kind == .problem && state.text.contains("edge-tts"))
    }
}
