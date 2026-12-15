import MiniBoxCore
import SnapShotTool
import SwiftUI

struct ReplaySettingsView: View {
    @Environment(\.miniboxScale) private var scale
    private let replay = ReplayCoordinator.shared
    @State private var clearError: String?

    private func binding<T>(_ path: WritableKeyPath<ReplaySettings, T>) -> Binding<T> {
        Binding(get: { replay.settings[keyPath: path] }, set: { value in
            var settings = replay.settings
            settings[keyPath: path] = value
            replay.apply(settings)
        })
    }

    private var status: String {
        switch replay.state {
        case .off: "Desligado"
        case .starting: "Iniciando…"
        case .recording: replay.displays.count == 1 ? "Gravando uma tela" : "Gravando \(replay.displays.count) telas"
        case .paused(let reason): "Em pausa · \(reason)"
        case .failed(let reason): reason
        }
    }

    var body: some View {
        let count = max(1, replay.displays.isEmpty ? NSScreen.screens.count : replay.displays.count)
        let estimate = replay.settings.estimatedMegabytes(displayCount: count)
        VStack(alignment: .leading, spacing: scale.space(10)) {
            Toggle("Gravar todas as telas neste Mac, sem áudio", isOn: binding(\.enabled))
                .toggleStyle(.switch)
            Text(status).foregroundStyle(SettingsLook.muted)
            if case .failed = replay.state, !CGPreflightScreenCaptureAccess() {
                Button("Permitir gravação da tela") {
                    if CGRequestScreenCaptureAccess() {
                        replay.apply(replay.settings)
                    } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }.buttonStyle(SettingsButtonStyle(kind: .normal))
            }
            HStack {
                Stepper("\(replay.settings.minutes) min", value: binding(\.minutes), in: 1...60)
                    .fixedSize().monospacedDigit()
                Slider(value: Binding(get: { Double(replay.settings.minutes) },
                                      set: { binding(\.minutes).wrappedValue = Int($0) }), in: 1...60, step: 1)
                    .accessibilityLabel("Minutos de gravação")
            }
            Text("~\(estimate) MB estimados · \(ByteCountFormatter.string(fromByteCount: replay.bytesOnDisk, countStyle: .file)) em disco")
                .foregroundStyle(SettingsLook.muted)
            Divider()
            DisclosureGroup("Apps privados · \(replay.settings.blockedBundleIDs.count)") {
                VStack(alignment: .leading, spacing: scale.space(6)) {
                    Text("As janelas destes apps ficam de fora. Ao usá-los, a gravação pausa em todas as telas.")
                        .foregroundStyle(SettingsLook.muted)
                    ForEach(replay.settings.blockedBundleIDs.sorted(), id: \.self) { id in
                        HStack {
                            Text(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id)
                                .help(id).textSelection(.enabled)
                            Spacer()
                            Button("Remover") {
                                var settings = replay.settings
                                settings.blockedBundleIDs.remove(id)
                                replay.apply(settings)
                            }.buttonStyle(SettingsButtonStyle(kind: .quiet))
                        }
                    }
                    Button("Adicionar app…") { addApp() }.buttonStyle(SettingsButtonStyle(kind: .normal))
                }.padding(.top, scale.space(6))
            }
            Toggle("Busca no Replay", isOn: Binding(get: { replay.isSearchEnabled }, set: { replay.setSearchEnabled($0) }))
            Text("Lê o texto das telas neste Mac para achar um momento com ⌘F. Nada sai do Mac. Desligar apaga o índice.")
                .foregroundStyle(SettingsLook.muted)
            Toggle("Apagar ao entrar em repouso", isOn: binding(\.wipeOnSleep))
            Toggle("Apagar ao sair do Veto", isOn: binding(\.wipeOnQuit))
            Button {
                Task {
                    do { try await replay.clear(); clearError = nil }
                    catch { clearError = error.localizedDescription }
                }
            } label: {
                let token = MiniBoxTheme.actionToken(for: .destructive)
                Label("Limpar buffer agora", systemImage: "trash")
                    .foregroundStyle(token.foregroundColor)
                    .padding(.horizontal, scale.space(10)).frame(minHeight: 30 * scale.text)
                    .background(token.backgroundColor, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
            }.buttonStyle(.plain)
            if let clearError { Text(clearError) }
        }
        .font(scale.font(13)).padding(scale.space(16))
        .onAppear { replay.bootstrap() }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        var settings = replay.settings
        settings.blockedBundleIDs.insert(id)
        replay.apply(settings)
    }
}
