import AppKit
import MiniBoxCore
import SwiftUI

extension TickerRadarLayout {
    /// The detached Radar shows each message as one line (Tiago, 2026-12-15), so 6 to 8 fit at its first size; a click
    /// or Return opens the message in place with its whole summary and every answer, and Esc goes back.
    /// The main window keeps the full rows, and a list beside an open message keeps its sidebar rows.
    static func usesLineRows(place: TickerRadarPlace, view: TickerHUDPresentation, beside: Bool) -> Bool {
        place == .floating && view == .list && !beside
    }
}

/// One message as one line: dot, title, source · time, and one small answer. Used by the detached Radar's Lista.
/// A message that needs the user keeps the amber edge of the full row.
struct TickerRadarLineRow: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    let item: TickerItem
    /// Inside a group of one AI, its name would only repeat the heading.
    var hidesSource = false
    @State private var isHovered = false

    /// The amber edge, as wide as the full row's at 1.0×.
    static let edgeWidth: CGFloat = 3

    private var current: TickerItem { controller.store.items.first { $0.id == item.id } ?? item }

    var body: some View {
        let place = controller.listPlacement(item)
        let current = current
        let unread = !current.isRead || controller.incomingDecisionID == item.id
        let selected = controller.state.selectedItemID == item.id
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
        let title = title(place)
        HStack(spacing: metrics.space(9)) {
            Circle().fill(unread ? RadarGlass.orange : place.color)
                .frame(width: metrics.icon(7), height: metrics.icon(7))
                .accessibilityLabel(unread ? "Não lida" : place.label(1))
            if place == .filtered, item.priority != .normal {
                Image(systemName: "exclamationmark.triangle").font(metrics.font(12)).foregroundStyle(RadarGlass.amber)
                    .accessibilityLabel("Marcada urgente pela fonte")
            }
            let name = Text(title)
                .font(metrics.font(14, weight: place == .needsYou || unread ? .semibold : .medium,
                                   design: controller.config.fontStyle.fontDesign))
                .foregroundStyle(place == .filtered ? RadarGlass.tertiary : RadarGlass.primary)
                .lineLimit(1)
            let age = TickerRelativeAge.format(item.updatedAt)
            // The whole title first: the source goes before the title is cut.
            ViewThatFits(in: .horizontal) {
                line(name.fixedSize(), meta: hidesSource ? age : item.source + " · " + age, current)
                line(name.fixedSize(), meta: age, current)
                line(name.truncationMode(.tail), meta: age, current)
            }
            .help(title)
        }
        .padding(.leading, metrics.space(12)).padding(.trailing, metrics.space(6))
        .padding(.vertical, metrics.space(5))
        .frame(minHeight: metrics.controlHeight(38))
        .background {
            shape.fill(place == .needsYou ? AnyShapeStyle(RadarGlass.surface) : AnyShapeStyle(Color.clear))
            shape.fill(Color.white.opacity(selected ? 0.10 : isHovered ? 0.05 : 0))
        }
        .overlay(alignment: .leading) {
            if place == .needsYou {
                Capsule().fill(RadarGlass.edge).frame(width: metrics.space(Self.edgeWidth))
                    .padding(.vertical, metrics.space(7)).accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottom) {
            if place != .needsYou {
                Rectangle().fill(MiniBoxTheme.GlassShell.specularRim).frame(height: 0.5).padding(.horizontal, metrics.space(8))
            }
        }
        .miniBoxFocusRing(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control))
        .contentShape(Rectangle())
        .onTapGesture { controller.open(item) }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.return) { controller.open(item); return .handled }
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.hover) { isHovered = hovering }
        }
        .padding(.bottom, metrics.space(place == .needsYou ? 4 : 0))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("radar.line")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction { controller.open(item) }
        .accessibilityAction(named: "Arquivar") { controller.archiveItem(item) }
    }

    private func title(_ place: TickerPlacement) -> String {
        // A row answered from the list keeps its question while it says it was sent.
        let line = controller.inlineSends[item.id] == .sent
            ? controller.engine.cleanLayer1Title(for: item, followsThread: false)
            : controller.line(item)
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? item.text : trimmed
    }

    private func line(_ name: some View, meta: String, _ current: TickerItem) -> some View {
        HStack(spacing: metrics.space(9)) {
            name
            Spacer(minLength: metrics.space(8))
            Text(meta).font(metrics.font(.caption)).foregroundStyle(RadarGlass.tertiary).lineLimit(1).fixedSize()
            action(current)
        }
    }

    /// The primary answer, or "Responder" when the message needs the open card. Sent answers say so for the
    /// 1.6 s the row stays in "Precisa de você", through the same inline send as the full row.
    @ViewBuilder private func action(_ current: TickerItem) -> some View {
        let send = controller.inlineSends[item.id]
        let waiting = controller.choiceUndo.pending[item.id]
        Group {
            if let waiting {
                // One short line: the sending label and Desfazer (Esc), during the undo window.
                HStack(spacing: metrics.space(6)) {
                    Text(waiting.headline).font(metrics.font(12, weight: .semibold)).foregroundStyle(RadarGlass.amber)
                        .lineLimit(1)
                    pill("Desfazer", primary: true, help: "Desfazer: nada é enviado (Esc)") { controller.choiceUndo.cancel(item.id) }
                        .keyboardShortcut(.cancelAction)
                }
            } else if send == .sent, let receipt = TickerTheaterAnswerState.evaluate(current.interaction, sender: current.source) {
                let style = MiniBoxTheme.VetoGlass.deliveryToneStyle(for: receipt.evaluation.tone)
                Label(receipt.evaluation.shortLabel, systemImage: receipt.evaluation.symbolName)
                    .font(metrics.font(12, weight: .semibold)).foregroundStyle(style.inkColor)
                    .lineLimit(1).fixedSize()
            } else if send == .sending {
                Label("Enviando…", systemImage: "paperplane.fill")
                    .font(metrics.font(12, weight: .semibold)).foregroundStyle(RadarGlass.amber)
                    .lineLimit(1).fixedSize()
            } else if case .failed(let reason) = send {
                pill("Tentar no cartão", primary: false, help: "Não foi salvo. " + reason) { controller.open(item) }
            } else if controller.layout.details.contains(.answers), let answer = Self.answer(controller.listAnswers(current)) {
                pill(answer.label, primary: answer.kind == .send && answer.isPrimary,
                     help: answer.kind == .openCard ? "Abrir a mensagem para responder" : "Enviar “\(answer.label)” a \(item.source)") {
                    controller.answerInline(item, answer)
                }
            }
        }
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: send)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: waiting)
    }

    /// The one answer a line has room for: the primary one, else the first.
    static func answer(_ answers: [TickerListAnswer]) -> TickerListAnswer? {
        answers.first(where: \.isPrimary) ?? answers.first
    }

    private func pill(_ title: String, primary: Bool, help: String, action: @escaping () -> Void) -> some View {
        let token = MiniBoxTheme.actionToken(for: primary ? .primaryMint : .secondary)
        let height = metrics.controlHeight(28)
        return Button(action: action) {
            Text(title).font(metrics.font(13, weight: .semibold))
                .foregroundStyle(token.foregroundColor).lineLimit(1)
                .padding(.horizontal, metrics.space(12))
                .frame(minHeight: height)
                .background {
                    Capsule().fill(primary ? RadarGlass.pearl : RadarGlass.smoke)
                        .overlay(Capsule().strokeBorder(MiniBoxTheme.GlassShell.composerRim, lineWidth: 0.75))
                }
                .miniBoxFocusRing(cornerRadius: height / 2)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize()
        .help(help)
    }
}
