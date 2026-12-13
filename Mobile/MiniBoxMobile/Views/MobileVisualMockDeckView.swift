import ImageIO
import SwiftUI
import UIKit
import WebKit

// Prototype Studio on the phone (plan §2):
// 1. Browse A/B/C/D in a page-style TabView at fit scale; "Escolher B" is separate from browsing.
// 2. "Comentar" switches to one zoomable variant: tap places a crosshair, press-and-drag fine-tunes it
//    under a 2× loupe 72 pt above the finger (moved below/sideways near an edge).
// 3. The touch is converted into unzoomed content coordinates once; taps in letterbox margins are rejected.
// 4. Pins keep `[Layout] `/`[Texto] `/`[Fluxo] `/`[Visual] ` prefixes exactly and live in a local draft
//    until an explicit send. Old pins never attach to a changed digest or revision.
// Markup renders in a non-persistent, script-free, network-blocked WKWebView with nil base URL.

struct MobileVisualMockDeckView: View {
    let card: MobileRadarCard
    let mock: MobileVisualMock

    @Environment(MobileRadarStore.self) private var store
    @State private var pageID: String = ""
    @State private var chosenID: String?
    @State private var commenting = false
    @State private var pins: [MobileVisualPin] = []
    @State private var editingPinID: String?
    @State private var assets: [String: Data] = [:]
    @State private var assetErrors: [String: String] = [:]
    @State private var restored = false
    @State private var draftWarning: String?
    @State private var frozenRevision: String?

    private var variants: [MobileVisualVariant] { mock.variants }
    private var current: MobileVisualVariant? { variants.first { $0.id == pageID } ?? variants.first }
    private var pinsAllowedRemotely: Bool { store.capabilities?.supports("visual_review.respond") == true }

    var body: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.md) {
            header
            if commenting, let current {
                commentStage(current)
            } else {
                browseStage
            }
            pinList
            footer
        }
        .task(id: "\(card.id)|\(mock.revision)") { await restore() }
        .onChange(of: pageID) { _, _ in Task { await warmAssets() } }
        .onChange(of: pins) { _, _ in saveDraft() }
        .onChange(of: chosenID) { _, _ in saveDraft() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: MobileObsidian.Spacing.xs) {
            ForEach(variants) { variant in
                Button { pageID = variant.id } label: {
                    HStack(spacing: MobileObsidian.Spacing.xxs) {
                        Text(variant.label.isEmpty ? variant.id.uppercased() : variant.label)
                        if chosenID == variant.id { Image(systemName: "checkmark.seal.fill") }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(pageID == variant.id ? MobileObsidian.obsidianInk : MobileObsidian.ink)
                    .padding(.horizontal, MobileObsidian.Spacing.sm)
                    .frame(minWidth: MobileObsidian.minTouch, minHeight: MobileObsidian.minTouch)
                    .background(pageID == variant.id ? MobileObsidian.ActionRole.primaryMint.surface : MobileObsidian.inset,
                                in: RoundedRectangle(cornerRadius: MobileObsidian.Radius.sm, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Variante \(variant.label)" + (chosenID == variant.id ? ", escolhida" : ""))
            }
            Spacer()
            if mock.allowPins {
                Button {
                    commenting.toggle()
                    editingPinID = nil
                } label: {
                    Label(commenting ? "Navegar" : "Comentar", systemImage: commenting ? "hand.draw" : "mappin.and.ellipse")
                }
                .buttonStyle(MobileActionButtonStyle(commenting ? .positive : .secondary))
            }
        }
    }

    // MARK: Browse

    private var browseStage: some View {
        TabView(selection: $pageID) {
            ForEach(variants) { variant in
                variantSurface(variant, interactive: false)
                    .tag(variant.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .aspectRatio(mock.viewportWidth / max(mock.viewportHeight, 1), contentMode: .fit)
        .frame(maxHeight: 520)
        .mobileInsetSurface()
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { direction in
            guard let index = variants.firstIndex(where: { $0.id == pageID }) else { return }
            let next = direction == .increment ? min(index + 1, variants.count - 1) : max(index - 1, 0)
            pageID = variants[next].id
        }
    }

    // MARK: Comment

    private func commentStage(_ variant: MobileVisualVariant) -> some View {
        variantSurface(variant, interactive: true)
            .aspectRatio(mock.viewportWidth / max(mock.viewportHeight, 1), contentMode: .fit)
            .frame(maxHeight: 620)
            .mobileInsetSurface()
            .overlay(alignment: .topLeading) {
                Text("Toque para marcar · segure e arraste para ajustar · pinça para zoom")
                    .font(.caption)
                    .foregroundStyle(MobileObsidian.muted)
                    .padding(MobileObsidian.Spacing.xs)
                    .background(MobileObsidian.canvas.opacity(0.85), in: Capsule())
                    .padding(MobileObsidian.Spacing.xs)
                    .accessibilityHidden(true)
            }
    }

    @ViewBuilder
    private func variantSurface(_ variant: MobileVisualVariant, interactive: Bool) -> some View {
        if let data = assets[variant.id] {
            MobileZoomableMockView(
                variant: variant,
                data: data,
                viewport: CGSize(width: mock.viewportWidth, height: mock.viewportHeight),
                pins: pins.filter { $0.variantID == variant.id },
                commenting: interactive,
                onPlace: { x, y in placePin(variant: variant, x: x, y: y) },
                onMove: { id, x, y in movePin(id: id, x: x, y: y) }
            )
        } else if let error = assetErrors[variant.id] {
            ContentUnavailableView(error, systemImage: "exclamationmark.triangle")
        } else {
            ProgressView().tint(MobileObsidian.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Pins

    private var pinList: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.sm) {
            ForEach($pins) { $pin in
                if pin.variantID == current?.id {
                    MobilePinRow(pin: $pin,
                                 onNudge: { dx, dy in movePin(id: pin.id, x: pin.xPct + dx, y: pin.yPct + dy) },
                                 onDelete: { deletePin(pin.id) })
                }
            }
        }
    }

    private func placePin(variant: MobileVisualVariant, x: Double, y: Double) {
        let number = (pins.map(\.number).max() ?? 0) + 1
        let pin = MobileVisualPin(number: number, variantID: variant.id, xPct: x, yPct: y, comment: "")
        pins.append(pin)
        editingPinID = pin.id
    }

    private func movePin(id: String, x: Double, y: Double) {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return }
        pins[index].xPct = min(max(x, 0), 1)
        pins[index].yPct = min(max(y, 0), 1)
    }

    private func deletePin(_ id: String) {
        pins.removeAll { $0.id == id }
        for index in pins.indices { pins[index].number = index + 1 }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.xs) {
            if let current {
                Button {
                    chosenID = current.id
                } label: {
                    Label("Escolher \(current.label.isEmpty ? current.id.uppercased() : current.label)",
                          systemImage: chosenID == current.id ? "checkmark.seal.fill" : "checkmark.seal")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MobileActionButtonStyle(chosenID == current.id ? .positive : .secondary, fillWidth: true))
            }
            if pinsAllowedRemotely, let action = card.actions.first(where: { $0.role == .primary }) {
                MobileBiometricHoldButton(
                    title: "Enviar revisão (\(pins.count) pins)",
                    revision: card.revision,
                    requiresHold: action.requiresHold,
                    isEnabled: store.canDecide && chosenID != nil
                        && pins.allSatisfy { !MobileCategoryTag.parse($0.comment).body.trimmingCharacters(in: .whitespaces).isEmpty },
                    summary: "Variante \(chosenID ?? "-") · \(pins.count) comentário(s)",
                    onConfirmed: {
                        guard let frozenRevision else { return .refused("Revise as variantes primeiro.") }
                        return await store.submit(card: card, frozenRevision: frozenRevision, action: action,
                                                  selectedVariantID: chosenID, pins: pins)
                    }
                )
            } else {
                Text("O envio de pins pelo iPhone ainda está desligado no Mac. Sua escolha e os pins ficam salvos aqui como rascunho.")
                    .font(.footnote)
                    .foregroundStyle(MobileObsidian.muted)
            }
            if let draftWarning {
                Text(draftWarning).font(.footnote).foregroundStyle(MobileObsidian.amber)
            }
        }
    }

    // MARK: Assets and drafts

    private func restore() async {
        frozenRevision = card.revision
        pageID = variants.first?.id ?? ""
        if let draft = await store.loadDraft(for: card), draft.key.revision == card.revision {
            // Keep only pins placed on the same asset digest.
            let digests = Dictionary(uniqueKeysWithValues: variants.map { ($0.id, $0.sha256) })
            pins = draft.pins.filter { digests[$0.variantID] == draft.assetDigests[$0.variantID] }
            chosenID = draft.selectedVariantID.flatMap { id in digests[id] == draft.assetDigests[id] ? id : nil }
        }
        restored = true
        await warmAssets()
    }

    /// Current and adjacent previews stay warm; the rest is dropped.
    private func warmAssets() async {
        guard let index = variants.firstIndex(where: { $0.id == pageID }) else { return }
        let window = variants.indices.filter { abs($0 - index) <= 1 }.map { variants[$0] }
        let keep = Set(window.map(\.id))
        assets = assets.filter { keep.contains($0.key) }
        for variant in window where assets[variant.id] == nil {
            do {
                assets[variant.id] = try await store.previewAsset(card: card, variant: variant)
                assetErrors[variant.id] = nil
            } catch let error as MobileHubError {
                assetErrors[variant.id] = error.message
            } catch {
                assetErrors[variant.id] = "Prévia indisponível."
            }
        }
    }

    private func saveDraft() {
        guard restored, let key = store.draftKey(for: card) else { return }
        let draft = MobileDraft(key: key, savedAt: .now, selectedVariantID: chosenID, pins: pins,
                                assetDigests: Dictionary(uniqueKeysWithValues: variants.map { ($0.id, $0.sha256) }))
        Task { draftWarning = await store.saveDraft(draft) }
    }
}

// MARK: - Pin row

struct MobilePinRow: View {
    @Binding var pin: MobileVisualPin
    let onNudge: (Double, Double) -> Void
    let onDelete: () -> Void

    private static let nudge = 0.005

    var body: some View {
        let parsed = MobileCategoryTag.parse(pin.comment)
        VStack(alignment: .leading, spacing: MobileObsidian.Spacing.xs) {
            HStack(spacing: MobileObsidian.Spacing.xs) {
                Text("#\(pin.number)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(MobileObsidian.obsidianInk)
                    .frame(width: 34, height: 28)
                    .background(MobileObsidian.ActionRole.primaryMint.surface, in: Capsule())
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: MobileObsidian.Spacing.xxs) {
                        ForEach(MobileCategoryTag.allCases, id: \.self) { tag in
                            Button {
                                pin.comment = MobileCategoryTag.apply(parsed.tag == tag ? nil : tag, to: pin.comment)
                            } label: {
                                Text("[\(tag.rawValue)]")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(parsed.tag == tag ? MobileObsidian.obsidianInk : MobileObsidian.ink)
                                    .padding(.horizontal, MobileObsidian.Spacing.sm)
                                    .frame(minHeight: MobileObsidian.minTouch)
                                    .background(parsed.tag == tag ? MobileObsidian.ActionRole.primaryMint.surface : MobileObsidian.inset,
                                                in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(parsed.tag == tag ? .isSelected : [])
                        }
                    }
                }
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash").frame(width: MobileObsidian.minTouch, height: MobileObsidian.minTouch)
                }
                .foregroundStyle(MobileObsidian.coral)
                .accessibilityLabel("Apagar pin \(pin.number)")
            }
            TextField("Comentário do pin \(pin.number)", text: Binding(
                get: { parsed.body },
                set: { pin.comment = MobileCategoryTag.apply(parsed.tag, to: $0) }
            ), axis: .vertical)
            .lineLimit(1...4)
            .padding(MobileObsidian.Spacing.sm)
            .frame(minHeight: MobileObsidian.minTouch)
            .mobileInsetSurface()
            .foregroundStyle(MobileObsidian.ink)
            HStack(spacing: 0) {
                nudgeButton("arrow.left", "Mover para a esquerda") { onNudge(-Self.nudge, 0) }
                nudgeButton("arrow.up", "Mover para cima") { onNudge(0, -Self.nudge) }
                nudgeButton("arrow.down", "Mover para baixo") { onNudge(0, Self.nudge) }
                nudgeButton("arrow.right", "Mover para a direita") { onNudge(Self.nudge, 0) }
                Spacer()
                Text(String(format: "x %.1f%% · y %.1f%%", pin.xPct * 100, pin.yPct * 100))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(MobileObsidian.muted)
            }
        }
        .padding(MobileObsidian.Spacing.sm)
        .mobileCardSurface()
    }

    private func nudgeButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: MobileObsidian.minTouch, height: MobileObsidian.minTouch)
        }
        .foregroundStyle(MobileObsidian.ink)
        .accessibilityLabel(label)
    }
}

// MARK: - Zoomable surface (UIKit)

/// UIScrollView with one content view at the canonical viewport size. Pins and the loupe live in UIKit
/// so they track zoom exactly; coordinates leave this view as 0...1 wire percentages only.
struct MobileZoomableMockView: UIViewRepresentable {
    let variant: MobileVisualVariant
    let data: Data
    let viewport: CGSize
    let pins: [MobileVisualPin]
    let commenting: Bool
    let onPlace: (Double, Double) -> Void
    let onMove: (String, Double, Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MobileZoomScrollView {
        let coordinator = context.coordinator
        let scroll = MobileZoomScrollView()
        scroll.onLayout = { [weak coordinator] scroll in coordinator?.layoutContent(in: scroll) }
        scroll.backgroundColor = UIColor(red: 0x1A / 255, green: 0x1E / 255, blue: 0x28 / 255, alpha: 1)
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 4
        scroll.bouncesZoom = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.delegate = coordinator
        coordinator.install(in: scroll, variant: variant, data: data, viewport: viewport)

        let doubleTap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.require(toFail: doubleTap)
        scroll.addGestureRecognizer(tap)
        let press = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePress(_:)))
        press.minimumPressDuration = 0.18
        scroll.addGestureRecognizer(press)
        coordinator.tap = tap
        coordinator.press = press
        return scroll
    }

    func updateUIView(_ scroll: MobileZoomScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onPlace = onPlace
        coordinator.onMove = onMove
        coordinator.commenting = commenting
        coordinator.tap?.isEnabled = commenting
        coordinator.press?.isEnabled = commenting
        // Above 1× pan owns the drag; paging is only used in browse mode, where commenting is off.
        scroll.isScrollEnabled = commenting || scroll.zoomScale > 1
        coordinator.layoutContent(in: scroll)
        coordinator.render(pins: pins, in: scroll)
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        var onPlace: ((Double, Double) -> Void)?
        var onMove: ((String, Double, Double) -> Void)?
        var commenting = false
        weak var tap: UITapGestureRecognizer?
        weak var press: UILongPressGestureRecognizer?

        private let contentView = UIView()
        private let pinLayer = UIView()
        private var contentSize: CGSize = .zero      // natural size of the image or viewport
        private var badges: [String: UILabel] = [:]
        private var loupe: MobileLoupeView?
        private var crosshair: UIView?
        private var draggingPinID: String?
        private var webGuard: MobileMockNavigationGuard?
        private var laidOutSize: CGSize = .zero

        func install(in scroll: UIScrollView, variant: MobileVisualVariant, data: Data, viewport: CGSize) {
            contentView.backgroundColor = .clear
            scroll.addSubview(contentView)
            if variant.kind.isMarkup {
                contentSize = viewport
                let (web, guardDelegate) = MobileOfflineMockWebView.make(markup: String(decoding: data, as: UTF8.self),
                                                                         kind: variant.kind)
                webGuard = guardDelegate
                web.bounds = CGRect(origin: .zero, size: viewport)
                web.isUserInteractionEnabled = false
                contentView.addSubview(web)
            } else if let image = MobileImageDecoder.downsampled(data, maxPixel: 2_048) {
                contentSize = image.size
                let imageView = UIImageView(image: image)
                imageView.contentMode = .scaleAspectFit
                imageView.bounds = CGRect(origin: .zero, size: image.size)
                imageView.accessibilityIgnoresInvertColors = true
                contentView.addSubview(imageView)
            }
            pinLayer.isUserInteractionEnabled = false
            contentView.addSubview(pinLayer)
        }

        /// Fit the content into the scroll view's bounds at 1×; the content view keeps natural proportions.
        func layoutContent(in scroll: UIScrollView) {
            guard contentSize.width > 0, scroll.bounds.width > 0, scroll.zoomScale == 1,
                  scroll.bounds.size != laidOutSize else { return }
            laidOutSize = scroll.bounds.size
            let fit = MobilePinGeometry.aspectFitRect(content: contentSize, in: CGRect(origin: .zero, size: scroll.bounds.size))
            contentView.frame = fit
            let scale = fit.width / contentSize.width
            for subview in contentView.subviews where subview !== pinLayer {
                // Natural-size bounds, scaled to fit: the content rect equals the content view's bounds.
                subview.transform = CGAffineTransform(scaleX: scale, y: scale)
                subview.center = CGPoint(x: fit.width / 2, y: fit.height / 2)
            }
            pinLayer.frame = contentView.bounds
            scroll.contentSize = fit.size
        }

        func render(pins: [MobileVisualPin], in scroll: UIScrollView) {
            let ids = Set(pins.map(\.id))
            for (id, badge) in badges where !ids.contains(id) {
                badge.removeFromSuperview()
                badges[id] = nil
            }
            for pin in pins {
                let badge = badges[pin.id] ?? makeBadge()
                badges[pin.id] = badge
                badge.text = "\(pin.number)"
                badge.accessibilityLabel = "Pin \(pin.number): \(pin.comment)"
                if badge.superview == nil { pinLayer.addSubview(badge) }
                badge.center = MobilePinGeometry.point(forWire: pin.xPct, pin.yPct, in: pinLayer.bounds)
                badge.transform = CGAffineTransform(scaleX: 1 / scroll.zoomScale, y: 1 / scroll.zoomScale)
            }
        }

        private func makeBadge() -> UILabel {
            let label = UILabel(frame: CGRect(x: 0, y: 0, width: 28, height: 28))
            label.textAlignment = .center
            label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .bold)
            label.textColor = UIColor(red: 0x07 / 255, green: 0x10 / 255, blue: 0x13 / 255, alpha: 1)
            label.backgroundColor = UIColor(red: 0x34 / 255, green: 0xD3 / 255, blue: 0x99 / 255, alpha: 1)
            label.layer.cornerRadius = 14
            label.layer.masksToBounds = true
            label.isAccessibilityElement = true
            return label
        }

        // MARK: Gestures

        /// Converts once into unzoomed content coordinates, then to wire percentages.
        private func wire(for point: CGPoint) -> (x: Double, y: Double)? {
            MobilePinGeometry.wirePercent(for: point, in: pinLayer.bounds)
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard commenting, gesture.numberOfTouches <= 1 else { return }
            let point = gesture.location(in: pinLayer)
            guard let wire = wire(for: point) else { return }       // letterbox margin: rejected
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onPlace?(wire.x, wire.y)
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scroll = gesture.view as? UIScrollView else { return }
            scroll.setZoomScale(1, animated: !UIAccessibility.isReduceMotionEnabled)
        }

        @objc func handlePress(_ gesture: UILongPressGestureRecognizer) {
            guard commenting, let scroll = gesture.view as? UIScrollView else { return }
            // A second touch cancels placement (pinch belongs to zoom).
            if gesture.numberOfTouches > 1 {
                endLoupe()
                gesture.isEnabled = false   // the public way to cancel a recognizer in flight
                gesture.isEnabled = true
                return
            }
            let pointInContent = gesture.location(in: pinLayer)
            let pointInScroll = gesture.location(in: scroll.superview ?? scroll)
            switch gesture.state {
            case .began:
                draggingPinID = nearestBadge(to: pointInContent, zoom: scroll.zoomScale)
                showLoupe(finger: pointInScroll, content: pointInContent, host: scroll.superview ?? scroll)
            case .changed:
                showLoupe(finger: pointInScroll, content: pointInContent, host: scroll.superview ?? scroll)
                if let id = draggingPinID, let wire = wire(for: pointInContent) { onMove?(id, wire.x, wire.y) }
            case .ended:
                if draggingPinID == nil, let wire = wire(for: pointInContent) { onPlace?(wire.x, wire.y) }
                endLoupe()
            default:
                endLoupe()
            }
        }

        private func nearestBadge(to point: CGPoint, zoom: CGFloat) -> String? {
            let radius = 30 / zoom
            return badges.min { lhs, rhs in
                hypot(lhs.value.center.x - point.x, lhs.value.center.y - point.y)
                    < hypot(rhs.value.center.x - point.x, rhs.value.center.y - point.y)
            }.flatMap { hypot($0.value.center.x - point.x, $0.value.center.y - point.y) <= radius ? $0.key : nil }
        }

        private func showLoupe(finger: CGPoint, content: CGPoint, host: UIView) {
            let loupe = self.loupe ?? {
                let view = MobileLoupeView(frame: CGRect(x: 0, y: 0, width: 96, height: 96))
                host.addSubview(view)
                self.loupe = view
                return view
            }()
            loupe.target = contentView
            loupe.focus = pinLayer.convert(content, to: contentView)
            loupe.center = MobilePinGeometry.loupeCenter(finger: finger, bounds: host.bounds, diameter: 96, offset: 72)
            loupe.setNeedsDisplay()
            if crosshair == nil {
                let mark = UIView(frame: CGRect(x: 0, y: 0, width: 18, height: 18))
                mark.layer.borderColor = UIColor(red: 0x6E / 255, green: 0xE7 / 255, blue: 0xB7 / 255, alpha: 1).cgColor
                mark.layer.borderWidth = 2
                mark.layer.cornerRadius = 9
                mark.isUserInteractionEnabled = false
                pinLayer.addSubview(mark)
                crosshair = mark
            }
            crosshair?.center = content
        }

        private func endLoupe() {
            loupe?.removeFromSuperview()
            loupe = nil
            crosshair?.removeFromSuperview()
            crosshair = nil
            draggingPinID = nil
        }

        // MARK: UIScrollViewDelegate

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { contentView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            // Keep the content centered and badges at a constant on-screen size.
            let offsetX = max((scrollView.bounds.width - scrollView.contentSize.width) / 2, 0)
            let offsetY = max((scrollView.bounds.height - scrollView.contentSize.height) / 2, 0)
            scrollView.contentInset = UIEdgeInsets(top: offsetY, left: offsetX, bottom: 0, right: 0)
            for badge in badges.values {
                badge.transform = CGAffineTransform(scaleX: 1 / scrollView.zoomScale, y: 1 / scrollView.zoomScale)
            }
            scrollView.isScrollEnabled = commenting || scrollView.zoomScale > 1
        }
    }
}

/// Calls back on layout so the content fits the final bounds, not the first (often zero) ones.
final class MobileZoomScrollView: UIScrollView {
    var onLayout: ((UIScrollView) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?(self)
    }
}

/// 2× magnifier that redraws the target hierarchy around `focus`.
final class MobileLoupeView: UIView {
    weak var target: UIView?
    var focus: CGPoint = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        layer.cornerRadius = frame.width / 2
        layer.masksToBounds = true
        layer.borderWidth = 2
        layer.borderColor = UIColor(red: 0x6E / 255, green: 0xE7 / 255, blue: 0xB7 / 255, alpha: 1).cgColor
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: CGRect) {
        guard let target, let context = UIGraphicsGetCurrentContext() else { return }
        context.setFillColor(UIColor(red: 0x0B / 255, green: 0x0D / 255, blue: 0x12 / 255, alpha: 1).cgColor)
        context.fill(rect)
        context.translateBy(x: rect.midX, y: rect.midY)
        context.scaleBy(x: 2, y: 2)
        context.translateBy(x: -focus.x, y: -focus.y)
        target.drawHierarchy(in: target.bounds, afterScreenUpdates: false)
        context.translateBy(x: focus.x, y: focus.y)
        context.setStrokeColor(UIColor(red: 0x6E / 255, green: 0xE7 / 255, blue: 0xB7 / 255, alpha: 1).cgColor)
        context.setLineWidth(1)
        context.move(to: CGPoint(x: -6, y: 0)); context.addLine(to: CGPoint(x: 6, y: 0))
        context.move(to: CGPoint(x: 0, y: -6)); context.addLine(to: CGPoint(x: 0, y: 6))
        context.strokePath()
    }
}

// MARK: - Image decoding

enum MobileImageDecoder {
    static let maxSourcePixels = 8_192

    /// ImageIO downsampling with decoded pixel bounds checked before any full decode.
    static func downsampled(_ data: Data, maxPixel: Int) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= maxSourcePixels, height <= maxSourcePixels else { return nil }
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else { return nil }
        return UIImage(cgImage: image)
    }
}

// MARK: - Offline sandboxed WebKit

/// Mirrors `MiniBoxVisualMockHTMLSanitizer.wrapOfflineDocument` (Mac) until the sanitizer moves to
/// MiniBoxSharedCore: same CSP, same stripping of scripts, links and meta tags.
enum MobileMockHTML {
    static let byteLimit = 256 * 1024

    static let obsidianCSSVariables = """
    :root { --mb-bg:#0B0D12; --mb-card:#13161E; --mb-inset:#1A1E28; --mb-fg:#EDF1F7; --mb-muted:#9AA3B2;
            --mb-emerald:#6EE7B7; --mb-amber:#FCD34D; --mb-coral:#FF8A93; }
    """

    static func wrap(_ markup: String, kind: MobileVisualMockKind) -> String {
        let body = markup.utf8.count <= byteLimit ? markup.replacingOccurrences(
            of: #"(?is)<script\b[^>]*?/>|<script\b[^>]*>.*?(?:</script\s*>|\z)|</?script\b[^>]*>|<(?:link|meta)\b[^>]*>"#,
            with: "", options: .regularExpression
        ) : ""
        return """
        <!doctype html><html><head>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src 'none'; script-src 'none'; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none';">
        <meta charset="utf-8"><meta http-equiv="x-dns-prefetch-control" content="off">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        \(obsidianCSSVariables)
        body { margin:0; font:14px -apple-system, sans-serif; color:var(--mb-fg); background:var(--mb-bg); }
        \(kind == .svg ? "body > svg { display:block; width:100vw; height:100vh; }" : "")
        </style></head><body>\(body)</body></html>
        """
    }
}

enum MobileOfflineMockWebView {
    /// Blocks every load except the initial in-memory document.
    static let denyAllRules = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]"#

    /// Returns the web view and its navigation guard; the caller keeps the guard alive.
    @MainActor
    static func make(markup: String, kind: MobileVisualMockKind) -> (WKWebView, MobileMockNavigationGuard) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.allowsInlineMediaPlayback = false
        configuration.dataDetectorTypes = []
        configuration.upgradeKnownHostsToHTTPS = false
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.allowsLinkPreview = false
        web.allowsBackForwardNavigationGestures = false
        let delegate = MobileMockNavigationGuard()
        web.navigationDelegate = delegate
        // Fail closed: load only after the deny-network rule list is installed.
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "minibox.mobile.deny-all",
                                                                 encodedContentRuleList: denyAllRules) { list, _ in
            MainActor.assumeIsolated {
                guard let list else {
                    web.loadHTMLString(MobileMockHTML.wrap("<p>Isolamento indisponível. Prévia bloqueada.</p>", kind: .html),
                                       baseURL: nil)
                    return
                }
                web.configuration.userContentController.add(list)
                delegate.allowInitialLoad = true
                web.loadHTMLString(MobileMockHTML.wrap(markup, kind: kind), baseURL: nil)
            }
        }
        return (web, delegate)
    }
}

@MainActor
final class MobileMockNavigationGuard: NSObject, WKNavigationDelegate {
    var allowInitialLoad = false

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard allowInitialLoad, action.navigationType == .other, action.targetFrame?.isMainFrame == true,
              action.request.url?.absoluteString == "about:blank" else {
            decisionHandler(.cancel)
            return
        }
        allowInitialLoad = false
        decisionHandler(.allow)
    }
}
