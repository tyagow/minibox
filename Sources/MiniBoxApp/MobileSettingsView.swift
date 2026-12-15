import AppKit
import CoreImage.CIFilterBuiltins
import MiniBoxCore
import SwiftUI
import TickerTool

/// Zero-terminal Mobile (iPhone / iPad) pairing sheet inside Settings.
/// Auto-detects Tailscale MagicDNS, configures `tailscale serve` automatically on 1 click, and generates the 90s QR code.
struct MobileSettingsView: View {
    @Environment(\.miniboxScale) private var scale
    @State private var presenting = false
    @State private var readOnly = false
    @State private var message: String?
    @State private var messageIsError = false
    @State private var isConfiguringTailscale = false
    @State private var detectedDNSName: String?
    @State private var tailscaleRunning = false
    @State private var showAdvanced = false
    @AppStorage(TickerMobileOperatorServer.enabledKey) private var enabled = false
    @AppStorage(TickerMobileOperatorServer.portKey) private var port = 4790
    @AppStorage("minibox.ticker.mobile.origin") private var origin = ""
    private let hub = TickerMobileOperatorServer.shared

    private static let httpsPort = 8443
    private var command: String { "tailscale serve --bg --https=\(Self.httpsPort) http://127.0.0.1:\(port)" }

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
        case .running(let port, _): "Ativo · :\(port)"
        case .failed(let reason): reason
        }
        return Text(text).font(scale.font(.caption)).foregroundStyle(token.foregroundColor)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(token.backgroundColor, in: Capsule())
    }

    private var settings: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Veto no iPhone e iPad", systemImage: "iphone").font(scale.font(.headline))
                Spacer()
                badge
                Button("Concluir") { presenting = false }.keyboardShortcut(.cancelAction)
            }
            .padding(scale.space(16)).miniBoxWindowDragHandle()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: scale.space(16)) {
                    howItWorksCard

                    if let session = hub.pairing.session {
                        pairing(session)
                    } else {
                        oneClickConnectSection
                    }

                    if let message {
                        Text(message)
                            .font(scale.font(.callout))
                            .foregroundStyle(messageIsError ? SettingsLook.warning : MiniBoxTheme.signalGreen)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Divider()

                    pairedDevicesSection

                    DisclosureGroup("Opções avançadas e porta local", isExpanded: $showAdvanced) {
                        advancedSection
                            .padding(.top, scale.space(10))
                    }
                    .font(scale.font(.callout).weight(.medium))
                    .foregroundStyle(SettingsLook.muted)
                }
                .padding(scale.space(22))
            }
        }
        .font(scale.font(.body)).foregroundStyle(SettingsLook.ink)
        .buttonStyle(SettingsButtonStyle(kind: .normal))
        .miniBoxPopoverGlass()
        .frame(width: min(640 * scale.text, 780), height: 610)
        .task {
            await refreshTailscaleStatus()
        }
        .onDisappear {
            hub.pairing.cancelPairing()
            message = nil
        }
    }

    private var howItWorksCard: some View {
        VStack(alignment: .leading, spacing: scale.space(8)) {
            Text("Como funciona (sem configurar terminal)")
                .font(scale.font(.callout).weight(.semibold))
                .foregroundStyle(SettingsLook.ink)
            stepRow("1", "O Mac guarda o Radar e expõe um túnel privado só para seus aparelhos no Tailscale.")
            stepRow("2", "Clique em Conectar iPhone abaixo — o Veto liga o servidor, ativa o túnel HTTPS e gera o QR Code automaticamente.")
            stepRow("3", "Abra o app Veto no iPhone, escaneie o QR e confirme o código de 6 dígitos com Face ID.")
            Text("Primeira vez no iPhone? O projeto iOS nativo (Mobile/project.yml) já está pronto no repositório e só precisa ser instalado no iPhone uma vez via Xcode / TestFlight.")
                .font(scale.font(.caption))
                .foregroundStyle(SettingsLook.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .padding(scale.space(14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsLook.card, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
    }

    private func stepRow(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: scale.space(8)) {
            Text(number)
                .font(scale.font(11, weight: .bold))
                .foregroundStyle(MiniBoxTheme.Obsidian.darkInk)
                .frame(width: 18, height: 18)
                .background(MiniBoxTheme.signalGreen, in: Circle())
            Text(text)
                .font(scale.font(.callout))
                .foregroundStyle(SettingsLook.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var oneClickConnectSection: some View {
        VStack(alignment: .leading, spacing: scale.space(12)) {
            HStack(spacing: scale.space(8)) {
                Circle()
                    .fill(tailscaleRunning ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                    .frame(width: 8, height: 8)
                if let dns = detectedDNSName {
                    Text("Tailscale pronto · \(dns)")
                        .font(scale.font(.callout).weight(.medium))
                        .foregroundStyle(SettingsLook.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("Tailscale não detectado automaticamente (abra o app Tailscale ou informe o endereço em Opções avançadas).")
                        .font(scale.font(.callout))
                        .foregroundStyle(SettingsLook.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            Toggle("Modo somente leitura (iPhone só vê o Radar, sem aprovar)", isOn: $readOnly)
                .font(scale.font(.callout))
            Text(readOnly ? "As conversas privadas ficam fora da sincronização." :
                "O iPhone também poderá ler e salvar conversas privadas dos cartões.")
                .font(scale.font(.callout)).foregroundStyle(SettingsLook.muted)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: scale.space(10)) {
                Button {
                    Task { await connectOneClick() }
                } label: {
                    HStack(spacing: scale.space(8)) {
                        if isConfiguringTailscale {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "qrcode")
                        }
                        Text(isConfiguringTailscale ? "Configurando túnel privado…" : "Conectar iPhone (gerar QR Code)")
                    }
                }
                .buttonStyle(SettingsButtonStyle(kind: .go))
                .disabled(isConfiguringTailscale)

                if enabled || hub.status.isRunning {
                    Button("Desligar servidor") {
                        enabled = false
                        hub.stop()
                        message = "Servidor Mobile desligado."
                        messageIsError = false
                    }
                }
            }
        }
    }

    private var pairedDevicesSection: some View {
        VStack(alignment: .leading, spacing: scale.space(10)) {
            Text("Aparelhos pareados").font(scale.font(.headline))
            if hub.pairing.devices.isEmpty {
                Text("Nenhum iPhone ou iPad pareado ainda.")
                    .font(scale.font(.callout))
                    .foregroundStyle(SettingsLook.muted)
            }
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
                        catch { message = "Falha ao revogar. Desligue o servidor e tente novamente."; messageIsError = true }
                    } label: {
                        Text("Revogar").padding(.horizontal, 12).frame(minHeight: 30)
                            .foregroundStyle(token.foregroundColor)
                            .background(token.backgroundColor, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
                    }.buttonStyle(.plain).accessibilityLabel("Revogar \(device.name)")
                }
            }
        }
    }

    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: scale.space(10)) {
            HStack {
                Toggle("Servidor local ativo", isOn: $enabled).toggleStyle(.switch)
                    .onChange(of: enabled) { _, value in
                        message = nil
                        if value { hub.start(port: port) } else { hub.stop() }
                    }
                Spacer()
                Text("Porta")
                TextField("Porta", value: $port, format: .number.grouping(.never))
                    .frame(width: 80).disabled(enabled)
            }
            Text("Endereço HTTPS do Mac (preenchido automaticamente pelo Tailscale):")
                .font(scale.font(.caption)).foregroundStyle(SettingsLook.muted)
            TextField("", text: $origin, prompt: Text(verbatim: "https://meu-mac.tailnet.ts.net:8443")
                .foregroundColor(SettingsLook.muted))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Endereço HTTPS do Mac")
            HStack {
                Text(command).font(scale.font(.caption).monospaced()).textSelection(.enabled)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Copiar", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    message = "Comando copiado."
                    messageIsError = false
                }
            }
            .padding(8)
            .background(SettingsLook.card, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
        }
    }

    private func pairing(_ session: TickerMobilePairingStore.Session) -> some View {
        VStack(spacing: 10) {
            if let image = qr(Data(session.link.utf8)) {
                Image(nsImage: image).interpolation(.none).resizable().scaledToFit().frame(width: 228, height: 228)
                    .padding(14).background(Color.white, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
                    .accessibilityLabel("QR Code de pareamento")
            }
            Text("Aponte a câmera do app Veto no iPhone e confira este código:")
                .font(scale.font(.callout))
                .foregroundStyle(SettingsLook.muted)
            Text(session.code).font(scale.font(26, weight: .bold).monospacedDigit())
            manualPairing(session)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text("Expira em \(max(0, Int(ceil(session.expiresAt.timeIntervalSince(context.date))))) s")
                    .font(scale.font(.caption))
                    .foregroundStyle(SettingsLook.muted)
                    .monospacedDigit()
            }
            Button("Cancelar") { hub.pairing.cancelPairing() }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, scale.space(8))
        .task(id: session.expiresAt) {
            do { try await Task.sleep(for: .seconds(max(0, session.expiresAt.timeIntervalSinceNow))) } catch { return }
            if hub.pairing.session?.expiresAt == session.expiresAt { hub.pairing.cancelPairing() }
        }
    }

    /// For an iPhone without the camera path: the app's "Digitar endereço" screen takes these two values.
    private func manualPairing(_ session: TickerMobilePairingStore.Session) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Sem câmera? No app, toque em Digitar endereço Tailscale e cole:")
                .font(scale.font(.caption))
                .foregroundStyle(SettingsLook.muted)
            copyRow("Endereço", session.origin)
            copyRow("Código", session.manualCode)
        }
        .padding(8)
        .background(SettingsLook.card, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
    }

    private func copyRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(scale.font(.caption)).foregroundStyle(SettingsLook.muted)
            Text(verbatim: value).font(scale.font(.caption).monospaced()).textSelection(.enabled)
                .lineLimit(2).truncationMode(.middle)
            Spacer()
            Button("Copiar", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
                message = "\(label) copiado."
                messageIsError = false
            }
            .accessibilityLabel("Copiar \(label.lowercased())")
        }
    }

    // MARK: - Automatic Tailscale Discovery & One-Click Serve

    private func refreshTailscaleStatus() async {
        let info = await Self.probeTailscale()
        detectedDNSName = info.dnsName
        tailscaleRunning = info.running
        if let dns = info.dnsName, origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            origin = "https://\(dns):\(Self.httpsPort)"
        }
    }

    private func connectOneClick() async {
        message = nil
        messageIsError = false
        isConfiguringTailscale = true
        defer { isConfiguringTailscale = false }

        if !hub.status.isRunning {
            enabled = true
            hub.start(port: port)
            try? await Task.sleep(for: .milliseconds(200))
        }

        let info = await Self.probeTailscale()
        detectedDNSName = info.dnsName
        tailscaleRunning = info.running

        let resolvedOrigin: String
        if let dns = info.dnsName {
            resolvedOrigin = "https://\(dns):\(Self.httpsPort)"
            origin = resolvedOrigin
            let serveResult = await Self.configureTailscaleServe(localPort: port, httpsPort: Self.httpsPort)
            if !serveResult.ok {
                message = "Servidor local ligado, mas o Tailscale retornou: \(serveResult.detail). Abra o app Tailscale ou copie o comando em Opções avançadas."
                messageIsError = true
                showAdvanced = true
            }
        } else {
            resolvedOrigin = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard !resolvedOrigin.isEmpty else {
            message = "Abra o Tailscale neste Mac (ou informe seu endereço https://*.ts.net em Opções avançadas) para gerar o QR Code."
            messageIsError = true
            showAdvanced = true
            return
        }

        do {
            try hub.pairing.beginPairing(origin: resolvedOrigin, readOnly: readOnly)
            if !messageIsError {
                message = "Túnel privado pronto em \(resolvedOrigin). Escaneie o QR Code no iPhone."
                messageIsError = false
            }
        } catch {
            message = "Endereço Tailscale inválido (\(resolvedOrigin)). Verifique em Opções avançadas."
            messageIsError = true
            showAdvanced = true
        }
    }

    private nonisolated static func tailscaleBinaryPath() -> String? {
        let candidates = [
            "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
            "/opt/homebrew/bin/tailscale",
            "/usr/local/bin/tailscale"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private nonisolated static func probeTailscale() async -> (running: Bool, dnsName: String?) {
        guard let binary = tailscaleBinaryPath() else { return (false, nil) }
        return await Task.detached(priority: .utility) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: binary)
            proc.arguments = ["status", "--json"]
            let out = Pipe()
            proc.standardOutput = out
            proc.standardError = Pipe()
            do {
                try proc.run()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0 else { return (false, nil) }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let state = obj["BackendState"] as? String else { return (false, nil) }
                let running = (state == "Running")
                let selfNode = obj["Self"] as? [String: Any]
                let rawDNS = (selfNode?["DNSName"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    .lowercased()
                let validDNS = rawDNS.hasSuffix(".ts.net") ? rawDNS : nil
                return (running, validDNS)
            } catch {
                return (false, nil)
            }
        }.value
    }

    private nonisolated static func configureTailscaleServe(localPort: Int, httpsPort: Int) async -> (ok: Bool, detail: String) {
        guard let binary = tailscaleBinaryPath() else {
            return (false, "Tailscale não encontrado em /Applications/Tailscale.app")
        }
        return await Task.detached(priority: .utility) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: binary)
            proc.arguments = ["serve", "--bg", "--https=\(httpsPort)", "http://127.0.0.1:\(localPort)"]
            let out = Pipe()
            let err = Pipe()
            proc.standardOutput = out
            proc.standardError = err
            do {
                try proc.run()
                proc.waitUntilExit()
                let errText = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let outText = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if proc.terminationStatus == 0 {
                    return (true, outText)
                }
                return (false, errText.isEmpty ? (outText.isEmpty ? "erro \(proc.terminationStatus)" : outText) : errText)
            } catch {
                return (false, error.localizedDescription)
            }
        }.value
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
