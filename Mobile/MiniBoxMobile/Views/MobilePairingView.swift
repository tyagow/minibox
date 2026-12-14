import AVFoundation
import SwiftUI
import UIKit

/// Pair once per device (plan §4): scan the Mac's QR (or type the Tailscale URL and code),
/// compare the 6-digit code on both screens, approve on the Mac. The token arrives only after approval.
struct MobilePairingView: View {
    @Environment(MobileRadarStore.self) private var store

    private enum Step: Equatable {
        case intro
        case scanning
        case manual
        case confirm(code: String, hubName: String, host: String)
        case failed(String)
    }

    @State private var step: Step = .intro
    @State private var manualOrigin = ""
    @State private var manualCode = ""
    @State private var pairingTask: Task<Void, Never>?
    @State private var cameraDenied = false

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Label("Veto", systemImage: "waveform")
                        .font(.title3.bold()).padding(.leading, 7)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    VStack(spacing: 20) {
                        Image(systemName: "macbook")
                            .font(.system(size: 44, weight: .light))
                            .overlay { Image(systemName: "apple.logo").font(.system(size: 13)).offset(y: -2) }
                            .frame(width: 80, height: 80)
                            .duskGlass(radius: 23, tint: .white.opacity(0.07))
                            .accessibilityHidden(true)
                        header
                        if let reason = store.banner {
                            Text(reason).font(.subheadline).foregroundStyle(Dusk.gold)
                        }
                        switch step {
                        case .intro, .scanning: scanner
                        case .manual: manualForm
                        case .confirm(let code, let hubName, let host):
                            confirmation(code: code, hubName: hubName, host: host)
                        case .failed(let message): failure(message)
                        }
                        Label("Conexão privada pela sua rede Tailscale", systemImage: "lock")
                            .font(.footnote).foregroundStyle(Dusk.muted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 27)
                    .frame(maxWidth: .infinity)
                    .duskGlass(radius: 24, tint: Dusk.navy.opacity(0.32))
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                .frame(maxWidth: 540)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(MobileDusk())
        .foregroundStyle(.white)
        .onDisappear { pairingTask?.cancel() }
        .onAppear { consumeLink() }
        .onChange(of: store.pendingPairingLink) { _, _ in consumeLink() }
    }

    private var cameraInstruction: String {
        #if DEBUG
        if store.fixtureMode { return "Aponte a câmera para o QR no MiniBox do Mac" }
        #endif
        return step == .intro ? "Toque para escanear o QR no MiniBox do Mac" : "Aponte a câmera para o QR no MiniBox do Mac"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Circle().fill(Dusk.amber).frame(width: 8, height: 8)
                Text("Parear com o Mac").font(.title2.bold()).dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            if step == .intro || step == .scanning {
                Text(cameraInstruction)
                    .font(.footnote).foregroundStyle(Dusk.secondary)
            }
        }
        .padding(.leading, 15).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) { Capsule().fill(Dusk.amber).frame(width: 5) }
    }

    @ViewBuilder private var scanner: some View {
        if cameraDenied && step == .scanning {
            Text("O Veto não tem acesso à câmera. Libere em Ajustes ou digite o endereço.")
                .foregroundStyle(Dusk.gold)
            Button("Abrir Ajustes") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }.buttonStyle(DuskButtonStyle())
        } else {
            ZStack {
                if step == .scanning {
                    MobileQRScannerRepresentable(onPayload: handleScanned)
                        .accessibilityLabel("Câmera procurando o QR do Mac")
                } else {
                    Button(action: startScanning) {
                        Image(systemName: "qrcode")
                            .font(.system(size: 74, weight: .regular))
                            .foregroundStyle(Dusk.secondary.opacity(0.86))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Escanear QR do Mac")
                }
                Image(systemName: "viewfinder")
                    .resizable().scaledToFit()
                    .fontWeight(.ultraLight)
                    .foregroundStyle(Color(hex: 0xFFF4DA))
                    .shadow(color: Dusk.amber, radius: 3)
                    .shadow(color: Dusk.amber, radius: 7)
                    .padding(.vertical, 36)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .aspectRatio(1.36, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .duskGlass(radius: 24, tint: .clear)
            .padding(.horizontal, 18)
            VStack(spacing: 4) {
                Text("Código no Mac").font(.body).foregroundStyle(Dusk.secondary)
                #if DEBUG
                if store.fixtureMode { digits("482913") } else { digits("••••••") }
                #else
                digits("••••••")
                #endif
            }
        }
        Button("Digitar endereço Tailscale") { step = .manual }
            .buttonStyle(DuskButtonStyle())
            .padding(.horizontal, 6)
        if step == .scanning {
            Button("Voltar") { step = .intro }.buttonStyle(DuskButtonStyle())
        }
    }

    private func digits(_ code: String) -> some View {
        Text(Self.grouped(code))
            .font(.system(size: 36, weight: .medium, design: .monospaced))
            .tracking(2)
            .foregroundStyle(Dusk.mint)
            .accessibilityLabel(code.contains("•") ? "Aguardando leitura do QR" : "Código \(code.map(String.init).joined(separator: " "))")
    }

    private var manualForm: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.md) {
            Text("Endereço do Mac")
                .font(.headline)
                .foregroundStyle(MobileObsidian.ink)
            TextField("https://seu-mac.tailnet.ts.net:8443", text: $manualOrigin)
                .textContentType(.URL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(MobileObsidian.Spacing.sm)
                .frame(minHeight: MobileObsidian.minTouch)
                .duskGlass()
                .foregroundStyle(MobileObsidian.ink)
            Text("Código de pareamento (abaixo do QR no Mac)")
                .font(.headline)
                .foregroundStyle(MobileObsidian.ink)
            TextField("abcd efgh ijkl …", text: $manualCode)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body.monospaced())
                .padding(MobileObsidian.Spacing.sm)
                .frame(minHeight: MobileObsidian.minTouch)
                .duskGlass()
                .foregroundStyle(MobileObsidian.ink)
            Text("Só endereços HTTPS terminados em .ts.net são aceitos.")
                .font(.footnote)
                .foregroundStyle(Dusk.muted)
            Button("Continuar") { submitManual() }
                .buttonStyle(DuskButtonStyle(primary: true))
                .disabled(manualOrigin.isEmpty || manualCode.isEmpty)
            Button("Voltar") { step = .intro }
                .buttonStyle(DuskButtonStyle())
        }
    }

    private func confirmation(code: String, hubName: String, host: String) -> some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.md) {
            Text("Confira no Mac")
                .font(.title2.weight(.semibold))
                .foregroundStyle(MobileObsidian.ink)
            Text("\(hubName) · \(host)")
                .font(.subheadline)
                .foregroundStyle(Dusk.muted)
            digits(code).frame(maxWidth: .infinity)
            Text("Se o Mac mostra o mesmo código, aprove lá. Se for diferente, cancele: alguém pode estar no meio.")
                .font(.body)
                .foregroundStyle(MobileObsidian.ink)
            HStack(spacing: MobileObsidian.Spacing.sm) {
                ProgressView().tint(MobileObsidian.emerald)
                Text("Aguardando aprovação no Mac…")
                    .font(.subheadline)
                    .foregroundStyle(Dusk.muted)
            }
            Button("Cancelar") {
                pairingTask?.cancel()
                step = .intro
            }
            .buttonStyle(DuskButtonStyle())
        }
    }

    private func failure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.md) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(MobileObsidian.amber)
                .padding(MobileObsidian.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MobileObsidian.ActionRole.warning.surface,
                            in: RoundedRectangle(cornerRadius: MobileObsidian.Radius.md, style: .continuous))
            Button("Tentar de novo") { step = .intro }
                .buttonStyle(DuskButtonStyle())
        }
    }

    // MARK: Actions

    private func startScanning() {
        #if DEBUG
        if store.fixtureMode { return }
        #endif
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraDenied = false
            step = .scanning
        case .notDetermined:
            Task {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                cameraDenied = !granted
                step = .scanning
            }
        default:
            cameraDenied = true
            step = .scanning
        }
    }

    /// The iPhone camera opened this app with the Mac's QR link.
    private func consumeLink() {
        guard let link = store.pendingPairingLink else { return }
        store.pendingPairingLink = nil
        do {
            begin(try MobileWireBridge.pairingOffer(fromQR: link))
        } catch {
            step = .failed(Self.message(for: error))
        }
    }

    private func handleScanned(_ payload: String) {
        guard step == .scanning else { return }
        do {
            begin(try MobileWireBridge.pairingOffer(fromQR: payload))
        } catch {
            step = .failed(Self.message(for: error))
        }
    }

    private func submitManual() {
        do {
            begin(try MobileWireBridge.pairingOffer(manualOrigin: manualOrigin, manualCode: manualCode))
        } catch {
            step = .failed(Self.message(for: error))
        }
    }

    private func begin(_ offer: MobilePairingOffer) {
        let publicKey: Data
        do {
            publicKey = try store.devicePublicKey(for: offer)
        } catch {
            step = .failed("Não foi possível criar a chave segura neste aparelho. Confira se há um código de bloqueio definido.")
            return
        }
        let code = store.shortCode(for: offer, publicKey: publicKey)
        step = .confirm(code: code, hubName: offer.hubName, host: offer.origin.host ?? "")
        UIAccessibility.post(notification: .announcement, argument: "Código \(code). Confira no Mac.")
        pairingTask?.cancel()
        pairingTask = Task {
            do {
                try await store.completePairing(offer: offer, publicKey: publicKey, deviceName: UIDevice.current.name)
            } catch is CancellationError {
                return
            } catch let error as MobileHubError {
                step = .failed(error == .forbidden ? "O Mac recusou o pareamento." :
                               error == .gone ? "O QR expirou. Gere um novo no Mac." : error.message)
            } catch {
                step = .failed("Não foi possível parear. Gere um novo QR no Mac.")
            }
        }
    }

    private static func grouped(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }

    private static func message(for error: any Error) -> String {
        switch error as? MobilePairingOfferError {
        case .unreadable?: return "Este QR não é de pareamento do Veto."
        case .unsupportedVersion?: return "Versão de pareamento incompatível. Atualize o Veto no Mac e no iPhone."
        case .badOrigin(.notTailnetHost)?: return "Use o endereço MagicDNS da sua tailnet (termina em .ts.net)."
        case .badOrigin?: return "Endereço inválido. Use só https://host[:porta], sem caminho nem parâmetros."
        case .badSecret?: return "Código de pareamento inválido."
        case .expired?: return "O QR expirou. Gere um novo no Mac."
        case nil: return "Não foi possível ler o pareamento."
        }
    }
}

// MARK: - QR scanner

/// Native AVFoundation QR scanner. Reports the first QR payload once, then stops the session.
struct MobileQRScannerRepresentable: UIViewControllerRepresentable {
    let onPayload: (String) -> Void

    func makeUIViewController(context: Context) -> MobileQRScannerController {
        let controller = MobileQRScannerController()
        controller.onPayload = onPayload
        return controller
    }

    func updateUIViewController(_ controller: MobileQRScannerController, context: Context) {
        controller.onPayload = onPayload
    }

    static func dismantleUIViewController(_ controller: MobileQRScannerController, coordinator: ()) {
        controller.stop()
    }
}

/// AVCaptureSession start/stop block, so they run on a private serial queue. Apple documents the
/// session as safe to drive from such a queue; the box carries it there without sharing mutable state.
private final class MobileCaptureSessionBox: @unchecked Sendable {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "com.tiago.minibox.mobile.qr-session")
}

final class MobileQRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onPayload: ((String) -> Void)?
    private let box = MobileCaptureSessionBox()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var delivered = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        configure()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let box = self.box
        box.queue.async { if !box.session.isRunning { box.session.startRunning() } }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stop()
    }

    func stop() {
        let box = self.box
        box.queue.async { if box.session.isRunning { box.session.stopRunning() } }
    }

    private func configure() {
        let session = box.session
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        previewLayer = layer
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                                    from connection: AVCaptureConnection) {
        guard let code = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              code.type == .qr, let payload = code.stringValue, payload.utf8.count <= 2_048 else { return }
        // The delegate queue is `.main`.
        MainActor.assumeIsolated {
            guard !delivered else { return }
            delivered = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            stop()
            onPayload?(payload)
        }
    }
}
