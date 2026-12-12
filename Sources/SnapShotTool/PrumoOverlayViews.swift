import AppKit
import MiniBoxCore
import SwiftUI

struct PrumoDraft: Identifiable {
    let id = UUID()
    let crop: CGImage
    let scale: CGFloat
    let anchor: PrumoAnchor?
    let source: CGImage
    let pixels: CGRect
    let includeMiniBox: (@MainActor () -> Void)?
    let onSeal: @MainActor (PrumoRule, PrumoAnchor) -> Void
}

/// Coordinates are window-local points, independent of display origin and Retina scale.
struct PrumoAnchor: Sendable {
    let window: PrumoWindow
    let windowSize: CGSize
    let rect: CGRect
    var text: String?
    var edge: MiniBoxPrumoEngine.Edge?

    func crop(in image: CGImage, scale: CGFloat, metric: PrumoMetric) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var region = rect.applying(.init(scaleX: scale, y: scale)).integral
        if rect.width == windowSize.width { region.size.width = bounds.width }
        if rect.height == windowSize.height { region.size.height = bounds.height }
        switch metric {
        case .minContrast: break
        case .maxHeightPt where rect.height != windowSize.height:
            region.size.height = bounds.height - region.minY
            guard let height = edge?.extent(in: image, search: region) else { return nil }
            region.size.height = CGFloat(height)
        case .minWidthPt, .maxWidthPt:
            if rect.width != windowSize.width {
                region.size.width = bounds.width - region.minX
                guard let width = edge?.extent(in: image, search: region) else { return nil }
                region.size.width = CGFloat(width)
            }
        default: break
        }
        guard !region.isEmpty, bounds.contains(region), let crop = image.cropping(to: region) else { return nil }
        if let text, !MiniBoxPrumoEngine.textBoxes(in: crop).contains(where: { $0.text == text }) { return nil }
        return crop
    }
}

private enum MeasureKind: String, CaseIterable {
    case contrast = "Contraste ≥", height = "Altura ≤", minWidth = "Largura ≥", maxWidth = "Largura ≤"
}

struct PrumoEditor: View {
    let draft: PrumoDraft
    @Environment(\.miniboxScale) private var scale
    @Environment(\.dismiss) private var dismiss
    @State private var kind = MeasureKind.contrast
    @State private var target = "4,5"
    @State private var note = ""
    @State private var contrast: Double?
    @State private var size: (widthPt: Double, heightPt: Double)?
    @State private var text: String?
    @State private var reading = true
    @State private var error: String?

    private var metric: PrumoMetric {
        let value = Double(target.replacingOccurrences(of: ",", with: ".")) ?? 0
        switch kind {
        case .contrast: return .minContrast(targetRatio: value)
        case .height: return .maxHeightPt(value)
        case .minWidth: return .minWidthPt(value)
        case .maxWidth: return .maxWidthPt(value)
        }
    }

    private var result: PrumoEvaluationResult {
        switch kind {
        case .contrast: metric.compare(contrast)
        case .height: metric.compare(size?.heightPt)
        case .minWidth, .maxWidth: metric.compare(size?.widthPt)
        }
    }

    private var canSeal: Bool {
        guard draft.anchor != nil, !reading, case .failed = result else { return false }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(12)) {
            HStack {
                Label("Prumo", systemImage: "scope").font(scale.font(.title))
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let anchor = draft.anchor {
                Text([anchor.window.bundleID, anchor.window.title].filter { !$0.isEmpty }.joined(separator: " · "))
                    .lineLimit(1).truncationMode(.middle)
            } else {
                Text("Selecione uma região dentro de uma única janela visível.")
            }
            if let include = draft.includeMiniBox {
                Button("Selecionar de novo incluindo o MiniBox") {
                    dismiss()
                    include()
                }.buttonStyle(.plain).foregroundStyle(MiniBoxTheme.actionToken(for: .positive).foregroundColor)
            }
            Image(decorative: draft.crop, scale: draft.scale)
                .resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: scale.space(72))
            HStack {
                Picker("Métrica", selection: $kind) {
                    ForEach(MeasureKind.allCases, id: \.self) { option in Text(option.rawValue) }
                }.labelsHidden().fixedSize()
                TextField("Meta", text: $target).monospacedDigit().onSubmit(seal)
                Text(kind == .contrast ? ":1" : "pt")
                Stepper("Meta") { adjust(1) } onDecrement: { adjust(-1) }.labelsHidden()
            }
            .onChange(of: kind) {
                error = nil
                target = kind == .contrast ? "4,5" : kind == .height ? "44" : "120"
            }
            if reading && contrast == nil && size == nil {
                Text("Medindo a seleção…").frame(minHeight: scale.controlHeight(36))
            } else {
                PrumoReading(metric: metric, result: result, editing: true)
            }
            TextField("Nota opcional · digite ou use o ditado do Mac", text: $note).onSubmit(seal)
            if let error { Text(error).foregroundStyle(MiniBoxTheme.actionToken(for: .warning).foregroundColor) }
            PrumoButton(title: reading ? "Medindo…" : "Selar & Copiar para Agente", enabled: canSeal, action: seal)
                .keyboardShortcut(.defaultAction)
        }
        .font(scale.font(.body))
        .foregroundStyle(MiniBoxTheme.actionToken(for: .secondary).foregroundColor)
        .frame(width: MiniBoxPopoverSize.standard.width(for: scale))
        .padding(scale.space(16))
        .miniAppFloatingCard(showsDragHandle: false, darkChrome: true)
        .preferredColorScheme(.dark)
        .task {
            let image = draft.crop
            let region = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            let factor = draft.scale
            (contrast, size) = await Task.detached {
                (MiniBoxPrumoEngine.measureContrast(in: image, region: region),
                 MiniBoxPrumoEngine.measureSize(in: image, region: region, scaleFactor: factor))
            }.value
            text = await Task.detached {
                MiniBoxPrumoEngine.textBoxes(in: image).max { $0.pixels.width < $1.pixels.width }?.text
            }.value
            reading = false
        }
    }

    private func adjust(_ direction: Double) {
        let step = kind == .contrast ? 0.1 : 1.0
        target = max(step, metric.target + direction * step)
            .formatted(.number.locale(Locale(identifier: "pt_BR")).grouping(.never).precision(.fractionLength(0...2)))
    }

    private func seal() {
        guard canSeal, var anchor = draft.anchor else { return }
        let outcome = MiniBoxPrumoEngine.sealRule(window: anchor.window, metric: metric,
                                                  in: draft.crop, scaleFactor: draft.scale)
        guard case let .sealed(rule) = outcome, let png = AnnotationRenderer.pngData(from: draft.crop) else {
            error = "Não foi possível confirmar a falha e gerar o recorte."
            return
        }
        anchor.text = text
        let vertical = kind == .height
        let partial = vertical ? anchor.rect.height != anchor.windowSize.height : anchor.rect.width != anchor.windowSize.width
        if kind != .contrast && partial {
            // A fixed selection must not turn green because an unrelated edge
            // was already inside or outside it before the fix.
            var search = draft.pixels
            if vertical { search.size.height += 3 } else { search.size.width += 3 }
            guard let edge = MiniBoxPrumoEngine.Edge(crop: draft.crop, vertical: vertical),
                  edge.extent(in: draft.source, search: search) == (vertical ? draft.crop.height : draft.crop.width) else {
                error = "Ajuste a seleção às bordas do elemento para poder medi-lo de novo."
                return
            }
            anchor.edge = edge
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Prumo-\(rule.id).png")
        do {
            let payload = try rule.handoff(crop: draft.crop, png: png, url: url, note: note)
            try png.write(to: url, options: .atomic)
            let item = NSPasteboardItem()
            let board = NSPasteboard.general
            guard let brief = payload.initialInstruction, item.setString(brief, forType: .string),
                  item.setData(payload.pngData, forType: .png) else {
                try? FileManager.default.removeItem(at: url)
                error = "Não foi possível preparar a prova."
                return
            }
            board.clearContents()
            guard board.writeObjects([item]) else {
                try? FileManager.default.removeItem(at: url)
                error = "Não foi possível copiar a prova."
                return
            }
            dismiss()
            draft.onSeal(rule, anchor)
        } catch { self.error = error.localizedDescription }
    }
}

private struct PrumoReading: View {
    let metric: PrumoMetric
    let result: PrumoEvaluationResult
    var editing = false
    @Environment(\.miniboxScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(4)) {
            Text("Meta · \(metric.label) \(metric.formatted(metric.target))")
            switch result {
            case let .passed(value, _):
                Text(editing ? "Já passa (\(metric.formatted(value))) — ajuste a meta" : "Passou · \(metric.formatted(value))")
                    .foregroundStyle(MiniBoxTheme.actionToken(for: .positive).foregroundColor)
            case let .failed(value, _):
                Text("Reprova · Medido agora: \(metric.formatted(value))")
                    .foregroundStyle(MiniBoxTheme.actionToken(for: .warning).foregroundColor)
            case let .unmeasured(reason): Text("Não medido · \(reason)")
            }
        }.font(scale.font(.body)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
    }
}

private struct PrumoButton: View {
    let title: String
    let enabled: Bool
    let action: () -> Void
    @Environment(\.miniboxScale) private var scale

    var body: some View {
        let token = MiniBoxTheme.actionToken(for: enabled ? .primary : .secondary)
        Button(action: action) {
            Text(title).font(scale.font(.headline))
                .frame(maxWidth: .infinity, minHeight: scale.controlHeight(34))
                .foregroundStyle(token.foregroundColor)
                .background(token.backgroundColor, in: RoundedRectangle(cornerRadius: scale.corner(7)))
        }.buttonStyle(.plain).disabled(!enabled)
    }
}

@MainActor
final class PrumoWatch {
    static let shared = PrumoWatch()
    private let store = PrumoRuleStore()
    private var panels: [UUID: NSPanel] = [:]

    func show(_ rule: PrumoRule, anchor: PrumoAnchor, screen: NSScreen) {
        let previous = store.activeRules().first { $0.window.matches(rule.window) }
        let origin = previous.flatMap { panels[$0.id]?.frame.origin }
        store.replace(with: rule)
        let active = Set(store.activeRules().map(\.id))
        for id in panels.keys where !active.contains(id) { close(id) }
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: PrumoPill(rule: rule, anchor: anchor) { [weak self] in
            self?.close(rule.id)
        }.miniBoxDisplay(.global))
        panel.contentView = host
        MiniBoxWindowDragInstaller.install(on: panel)
        panel.setContentSize(host.fittingSize)
        let frame = screen.visibleFrame
        if let origin {
            panel.setFrameOrigin(origin)
        } else {
            panel.setFrameTopLeftPoint(CGPoint(x: frame.maxX - panel.frame.width - 18, y: frame.maxY - 18))
        }
        panels[rule.id] = panel
        panel.orderFrontRegardless()
    }

    private func close(_ id: UUID) {
        panels.removeValue(forKey: id)?.close()
        store.remove(id)
    }
}

private struct PrumoPill: View {
    let rule: PrumoRule
    let anchor: PrumoAnchor
    let close: () -> Void
    @Environment(\.miniboxScale) private var scale
    @State private var result: PrumoEvaluationResult?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(10)) {
            HStack {
                Label("Prumo · \(rule.window.title.isEmpty ? rule.window.bundleID : rule.window.title)", systemImage: "scope")
                    .font(scale.font(.headline)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .miniBoxWindowDragHandle()
                Button(action: close) { Image(systemName: "xmark") }.buttonStyle(.plain).help("Fechar")
            }
            PrumoReading(metric: rule.metric, result: result ?? .failed(measured: rule.measured, target: rule.metric.target))
            PrumoButton(title: busy ? "Medindo…" : "Re-medir agora", enabled: !busy) {
                busy = true
                Task { await remeasure() }
            }
        }
        .foregroundStyle(MiniBoxTheme.actionToken(for: .secondary).foregroundColor)
        .frame(width: MiniBoxPopoverSize.compact.width(for: scale))
        .padding(scale.space(12))
        .miniAppFloatingCard(showsDragHandle: false, darkChrome: true)
        .preferredColorScheme(.dark)
        .task {
            try? await Task.sleep(for: .seconds(max(0, rule.expiresAt.timeIntervalSinceNow)))
            if !Task.isCancelled { close() }
        }
    }

    private func remeasure() async {
        defer { busy = false }
        guard Date.now < rule.expiresAt else { close(); return }
        guard let capture = try? await ScreenCaptureService.captureWindow(rule.window, includeOwnAppWindows: true) else {
            result = .unmeasured(reason: "Janela indisponível.")
            return
        }
        let anchor = anchor, rule = rule
        result = await Task.detached {
            let crop = anchor.crop(in: capture.image, scale: capture.scale, metric: rule.metric)
            return MiniBoxPrumoEngine.evaluate(rule: rule, against: crop, scaleFactor: capture.scale)
        }.value
    }
}
