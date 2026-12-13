import AppKit
import CoreImage.CIFilterBuiltins
import MiniBoxCore
import SwiftUI
import TickerTool

/// A section of the Settings host. Opening it is independent of enabling the listener.
struct MobileSettingsView: View {
    @Environment(\.miniboxScale) private var scale
    @State private var presenting = false
    @State private var readOnly = false
    @State private var message: String?
    @AppStorage(TickerMobileOperatorServer.enabledKey) private var enabled = false
    @AppStorage(TickerMobileOperatorServer.portKey) private var port = 4790
    @AppStorage("minibox.ticker.mobile.origin") private var origin = ""
    private let hub = TickerMobileOperatorServer.shared
    private var command: String { "tailscale serve --bg --https=8443 http://127.0.0.1:\(port)" }

    var body: some View {
        HStack {
            Button { presenting = true } label: {
                Label("Mobile (iPhone / iPad)", systemImage: "iphone")
            }
            .buttonStyle(SettingsButtonStyle(kind: .normal))
            Spacer()
            badge
        }
        .padding(.horizontal, scale.space(16)).padding(.vertical, scale.space(8))
        .background(SettingsLook.card)
        .sheet(isPresented: $presenting) { settings }
    }

    private var badge: some View {
        let token = MiniBoxTheme.actionToken(for: hub.status.isRunning ? .positive : enabled ? .warning : .secondary)
        let text: String = switch hub.status {
        case .stopped: "Desligado"
        case .starting: "Iniciando…"
        case .running(let port, _): "Ativo · 127.0.0.1:\(port)"
        case .failed(let reason): reason
        }
        return Text(text).font(scale.font(.caption)).foregroundStyle(token.foregroundColor)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(token.backgroundColor, in: Capsule())
    }

    private var settings: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Mobile (iPhone / iPad)", systemImage: "iphone").font(scale.font(.headline))
                Spacer()
                Button("Concluir") { presenting = false }.keyboardShortcut(.cancelAction)
            }
            .padding(scale.space(16)).miniBoxWindowDragHandle()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: scale.space(16)) {
                    HStack {
                        Toggle("Servidor do Radar", isOn: $enabled).toggleStyle(.switch)
                            .onChange(of: enabled) { _, value in
                                message = nil
                                if value { hub.start(port: port) } else { hub.stop() }
                            }
                        Spacer()
                        badge
                    }
                    if let session = hub.pairing.session {
                        pairing(session)
                    } else {
                        HStack {
                            Text("Porta local")
                            TextField("Porta", value: $port, format: .number.grouping(.never))
                                .frame(width: 90).disabled(enabled)
                            if enabled { Text("Desligue para alterar.").foregroundStyle(SettingsLook.muted) }
                        }
                        if hub.status.isRunning {
                            setup
                        } else {
                            Text("Ligue o servidor para configurar o Tailscale e gerar o QR Code.")
                                .foregroundStyle(SettingsLook.muted)
                        }
                    }
                    if let message { Text(message).foregroundStyle(SettingsLook.warning) }
                    Divider()
                    Text("Dispositivos pareados").font(scale.font(.headline))
                    if hub.pairing.devices.isEmpty { Text("Nenhum dispositivo pareado.").foregroundStyle(SettingsLook.muted) }
                    ForEach(hub.pairing.devices) { device in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(device.name)
                                Text(device.expiresAt > Date() ? "Expira em \(device.expiresAt.formatted(date: .numeric, time: .omitted))" : "Expirado")
                                    .font(scale.font(.caption)).foregroundStyle(SettingsLook.muted)
                            }
                            Spacer()
                            let token = MiniBoxTheme.actionToken(for: .destructive)
                            Button {
                                do { try hub.revoke(device.id); message = nil }
                                catch { message = "Falha ao revogar. Desligue o servidor e tente novamente." }
                            } label: {
                                Text("Revogar").padding(.horizontal, 12).frame(minHeight: 30)
                                    .foregroundStyle(token.foregroundColor)
                                    .background(token.backgroundColor, in: RoundedRectangle(cornerRadius: 7))
                            }.buttonStyle(.plain).accessibilityLabel("Revogar \(device.name)")
                        }
                    }
                }
                .padding(scale.space(22))
            }
        }
        .font(scale.font(.body)).foregroundStyle(SettingsLook.ink)
        .buttonStyle(SettingsButtonStyle(kind: .normal))
        .background(SettingsLook.canvas).environment(\.colorScheme, .dark)
        .frame(width: min(680 * scale.text, 820), height: 590)
        .onDisappear { hub.pairing.cancelPairing(); message = nil }
    }

    @ViewBuilder private var setup: some View {
        Text("Conexão pelo Tailscale").font(scale.font(.headline))
        Text("Execute no Terminal e cole o endereço HTTPS exibido pelo Tailscale. Restrinja o acesso aos seus dispositivos.")
            .foregroundStyle(SettingsLook.muted).fixedSize(horizontal: false, vertical: true)
        Text(command).font(scale.font(.caption).monospaced()).textSelection(.enabled)
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsLook.card, in: RoundedRectangle(cornerRadius: 7))
        Button("Copiar comando", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            message = "Comando copiado."
        }
        TextField("", text: $origin, prompt: Text(verbatim: "https://meu-mac.exemplo.ts.net:8443")
            .foregroundColor(SettingsLook.muted))
            .textFieldStyle(.roundedBorder)
            .accessibilityLabel("Endereço HTTPS do Mac")
        Toggle("Somente leitura", isOn: $readOnly)
        Text(readOnly ? "Permite ler o Radar e ver prévias." : "Permite ler todo o Radar, ver prévias, arquivar e enviar decisões assinadas.")
            .foregroundStyle(SettingsLook.muted)
        Button("Gerar QR Code", systemImage: "qrcode") {
            message = nil
            do { try hub.pairing.beginPairing(origin: origin, readOnly: readOnly) }
            catch { message = "Confira o endereço HTTPS do Tailscale. Use apenas o nome e a porta." }
        }
        .buttonStyle(SettingsButtonStyle(kind: .go))
    }

    private func pairing(_ session: TickerMobilePairingStore.Session) -> some View {
        VStack(spacing: 10) {
            if let image = qr(session.qr) {
                Image(nsImage: image).interpolation(.none).resizable().scaledToFit().frame(width: 240, height: 240)
                    .padding(16).background(Color.white).accessibilityLabel("QR Code de pareamento")
            }
            Text("Confira o código nos dois dispositivos").foregroundStyle(SettingsLook.muted)
            Text(session.code).font(scale.font(24, weight: .bold).monospacedDigit())
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text("Expira em \(max(0, Int(ceil(session.expiresAt.timeIntervalSince(context.date))))) s")
                    .monospacedDigit()
            }
            Button("Cancelar") { hub.pairing.cancelPairing() }
        }
        .frame(maxWidth: .infinity)
        .task(id: session.expiresAt) {
            do { try await Task.sleep(for: .seconds(max(0, session.expiresAt.timeIntervalSinceNow))) } catch { return }
            if hub.pairing.session?.expiresAt == session.expiresAt { hub.pairing.cancelPairing() }
        }
    }

    private func qr(_ data: Data) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let image = filter.outputImage,
              let cg = CIContext().createCGImage(image, from: image.extent) else { return nil }
        return NSImage(cgImage: cg, size: image.extent.size)
    }
}
