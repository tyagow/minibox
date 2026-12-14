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
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: MobileObsidian.Spacing.lg) {
                    header
                    switch step {
                    case .intro: intro
                    case .scanning: scanner
                    case .manual: manualForm
                    case .confirm(let code, let hubName, let host): confirmation(code: code, hubName: hubName, host: host)
                    case .failed(let message): failure(message)
                    }
                }
                .padding(MobileObsidian.Spacing.lg)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(MobileObsidian.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .onDisappear { pairingTask?.cancel() }
        .onAppear { consumeLink() }
        .onChange(of: store.pendingPairingLink) { _, _ in consumeLink() }
    }

    // MARK: Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.sm) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(MobileObsidian.emerald)
                .accessibilityHidden(true)
            Text("Veto no iPhone")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(MobileObsidian.ink)
            Text("Veja o que precisa de você, confira a prova e responda uma vez. O Mac continua sendo o dono do Radar.")
                .font(.body)
                .foregroundStyle(MobileObsidian.muted)
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.md) {
            stepRow(number: 1, text: "No Mac, abra Ajustes → Mobile → Parear iPhone.")
            stepRow(number: 2, text: "Escaneie o QR. Ele vale por 90 segundos e uma única vez.")
            stepRow(number: 3, text: "Confira o código de 6 dígitos nas duas telas e aprove no Mac.")
            Button {
                startScanning()
            } label: {
                Label("Escanear QR do Mac", systemImage: "qrcode.viewfinder")
            }
            .buttonStyle(MobileActionButtonStyle(.primaryMint, fillWidth: true))
            Button {
                step = .manual
            } label: {
                Label("Digitar endereço Tailscale", systemImage: "keyboard")
            }
            .buttonStyle(MobileActionButtonStyle(.secondary, fillWidth: true))
            Text("A conexão usa só HTTPS dentro da sua tailnet. Nada passa por servidores públicos.")
                .font(.footnote)
                .foregroundStyle(MobileObsidian.muted)
        }
    }

    private func stepRow(number: Int, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MobileObsidian.Spacing.sm) {
            Text("\(number)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(MobileObsidian.emerald)
                .frame(width: 28, height: 28)
                .background(MobileObsidian.ActionRole.positive.surface, in: Circle())
            Text(text)
                .font(.body)
                .foregroundStyle(MobileObsidian.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var scanner: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.md) {
            if cameraDenied {
                Text("O Veto não tem acesso à câmera. Libere em Ajustes ou digite o endereço.")
                    .foregroundStyle(MobileObsidian.amber)
                Button("Abrir Ajustes") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(MobileActionButtonStyle(.warning, fillWidth: true))
            } else {
                MobileQRScannerRepresentable { payload in
                    handleScanned(payload)
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: MobileObsidian.Radius.lg, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: MobileObsidian.Radius.md, style: .continuous)
                        .strokeBorder(MobileObsidian.emerald, lineWidth: 3)
                        .padding(48)
                        .accessibilityHidden(true)
                }
                .accessibilityLabel("Câmera procurando o QR do Mac")
                Text("Aponte para o QR na tela do Mac.")
                    .font(.subheadline)
                    .foregroundStyle(MobileObsidian.muted)
            }
            Button("Digitar endereço") { step = .manual }
                .buttonStyle(MobileActionButtonStyle(.secondary, fillWidth: true))
            Button("Voltar") { step = .intro }
                .buttonStyle(MobileActionButtonStyle(.secondary, fillWidth: true))
        }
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
                .mobileInsetSurface()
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
                .mobileInsetSurface()
                .foregroundStyle(MobileObsidian.ink)
            Text("Só endereços HTTPS terminados em .ts.net são aceitos.")
                .font(.footnote)
                .foregroundStyle(MobileObsidian.muted)
            Button("Continuar") { submitManual() }
                .buttonStyle(MobileActionButtonStyle(.primaryMint, fillWidth: true))
                .disabled(manualOrigin.isEmpty || manualCode.isEmpty)
            Button("Voltar") { step = .intro }
                .buttonStyle(MobileActionButtonStyle(.secondary, fillWidth: true))
        }
    }

    private func confirmation(code: String, hubName: String, host: String) -> some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.md) {
            Text("Confira no Mac")
                .font(.title2.weight(.semibold))
                .foregroundStyle(MobileObsidian.ink)
            Text("\(hubName) · \(host)")
                .font(.subheadline)
                .foregroundStyle(MobileObsidian.muted)
            Text(Self.grouped(code))
                .font(.system(size: 48, weight: .bold, design: .monospaced))
                .foregroundStyle(MobileObsidian.emerald)
                .frame(maxWidth: .infinity)
                .padding(.vertical, MobileObsidian.Spacing.lg)
                .mobileCardSurface()
                .accessibilityLabel("Código \(code.map(String.init).joined(separator: " "))")
            Text("Se o Mac mostra o mesmo código, aprove lá. Se for diferente, cancele: alguém pode estar no meio.")
                .font(.body)
                .foregroundStyle(MobileObsidian.ink)
            HStack(spacing: MobileObsidian.Spacing.sm) {
                ProgressView().tint(MobileObsidian.emerald)
                Text("Aguardando aprovação no Mac…")
                    .font(.subheadline)
                    .foregroundStyle(MobileObsidian.muted)
            }
            Button("Cancelar") {
                pairingTask?.cancel()
                step = .intro
            }
            .buttonStyle(MobileActionButtonStyle(.destructive, fillWidth: true))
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
                .buttonStyle(MobileActionButtonStyle(.secondary, fillWidth: true))
        }
    }

    // MARK: Actions

    private func startScanning() {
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
        view.backgroundColor = UIColor(red: 0x0B / 255, green: 0x0D / 255, blue: 0x12 / 255, alpha: 1)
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
