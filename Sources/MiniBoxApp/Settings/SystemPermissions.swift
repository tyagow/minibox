import AppKit
import AVFoundation
import MiniBoxCore
import Observation
import Speech

enum SystemPermission: String, CaseIterable {
    case screen, accessibility, microphone, speech

    var title: String {
        switch self {
        case .screen: "Gravar a tela"
        case .accessibility: "Acessibilidade"
        case .microphone: "Microfone"
        case .speech: "Reconhecimento de fala"
        }
    }

    var use: String {
        switch self {
        case .screen: "para capturar a tela"
        case .accessibility: "para ler o texto selecionado e colar em outros programas"
        case .microphone: "para você falar em vez de digitar"
        case .speech: "para transformar a sua fala em texto"
        }
    }

    fileprivate var settingsPage: String {
        switch self {
        case .screen: "Privacy_ScreenCapture"
        case .accessibility: "Privacy_Accessibility"
        case .microphone: "Privacy_Microphone"
        case .speech: "Privacy_SpeechRecognition"
        }
    }
}

@MainActor @Observable
final class SystemPermissions {
    private(set) var granted: Set<SystemPermission> = []
    /// The Mac settings are open for this one.
    private(set) var waiting: SystemPermission?
    /// The user came back and macOS still says no. Screen recording only changes when the app opens again.
    private(set) var needsReopen = false
    private let check: @MainActor (SystemPermission) -> Bool

    init(check: @escaping @MainActor (SystemPermission) -> Bool = SystemPermissions.isGranted) {
        self.check = check
        refresh()
    }

    /// Also runs when the app becomes active, because the user changes this in another app.
    func refresh() {
        granted = Set(SystemPermission.allCases.filter(check))
        guard let waiting, NSApp?.isActive == true || granted.contains(waiting) else { return }
        needsReopen = waiting == .screen && !granted.contains(.screen)
        self.waiting = nil
    }

    func request(_ permission: SystemPermission) async {
        waiting = permission
        needsReopen = false
        switch permission {
        case .screen: if !Permissions.requestScreenRecordingPermission() { open(permission) }
        case .accessibility: if !Permissions.requestAccessibilityPermission() { open(permission) }
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined { open(permission) }
            else { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        case .speech:
            if SFSpeechRecognizer.authorizationStatus() != .notDetermined { open(permission) }
            else { await Self.askSpeech() }
        }
        refresh()
    }

    func reopenApp() {
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        Task {
            _ = try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options)
            NSApp.terminate(nil)
        }
    }

    private func open(_ permission: SystemPermission) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(permission.settingsPage)") else { return }
        NSWorkspace.shared.open(url)
    }

    /// The answer arrives on another thread, so nothing here belongs to the main actor.
    private nonisolated static func askSpeech() async {
        await withCheckedContinuation { done in
            SFSpeechRecognizer.requestAuthorization { _ in done.resume() }
        }
    }

    private static func isGranted(_ permission: SystemPermission) -> Bool {
        switch permission {
        case .screen: Permissions.hasScreenRecordingPermission
        case .accessibility: Permissions.hasAccessibilityPermission
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .speech: SFSpeechRecognizer.authorizationStatus() == .authorized
        }
    }
}
