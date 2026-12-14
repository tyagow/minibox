import AppKit
import MiniBoxCore
import SwiftUI

/// Ajustes › Estilo e tema: one picture per step over the same invented desktop, one click to apply,
/// and a fine slider between them. Every open window changes at once, this one included.
struct StyleSettingsView: View {
    let context: SettingsContext
    @Environment(\.miniboxScale) private var scale
    @State private var dragStart: Double?

    private var appearance: MiniBoxAppearance { context.appearance }

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(14)) {
            VStack(alignment: .leading, spacing: scale.space(4)) {
                Text("Estilo das janelas").font(scale.font(14, weight: .semibold)).foregroundStyle(SettingsLook.ink)
                StateLine(state: context.entries.first { $0.id == SettingEntry.styleID }?.state ?? .plain(""))
            }
            // The three steps side by side at every width, so the difference is seen at a glance.
            HStack(alignment: .top, spacing: scale.space(10)) { cards }
            fineTuning
            if appearance.systemReducesTransparency { systemNote }
        }
        .padding(.horizontal, scale.space(16)).padding(.vertical, scale.space(14))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var cards: some View {
        ForEach(MiniBoxTransparency.allCases) { step in
            StylePreviewCard(step: step, isOn: !appearance.isFineTuned && appearance.preset == step) {
                context.setStyle(step.level)
            }
            .disabled(appearance.systemReducesTransparency)
        }
    }

    private var fineTuning: some View {
        HStack(spacing: scale.space(10)) {
            Text("Ajuste fino").font(scale.font(12.5, weight: .medium)).foregroundStyle(SettingsLook.muted)
            nudge("minus", "Mais vidro", by: -0.1)
            Text("Vidro").font(scale.font(12)).foregroundStyle(SettingsLook.muted)
            Slider(value: Binding(get: { appearance.level }, set: { appearance.level = $0 }), in: 0...1) { editing in
                if editing { dragStart = appearance.level; return }
                guard let start = dragStart else { return }
                dragStart = nil
                let end = appearance.level
                if abs(end - start) > 0.0001 {
                    context.undo.register("Trocar o estilo", apply: { [appearance] in appearance.level = end },
                                          revert: { [appearance] in appearance.level = start })
                    context.touch()
                }
            }
            .frame(minWidth: 160 * scale.text, maxWidth: 360 * scale.text)
            .accessibilityLabel("Transparência")
            .accessibilityValue("\(Int((appearance.level * 100).rounded()))% sólido")
            Text("Sólido").font(scale.font(12)).foregroundStyle(SettingsLook.muted)
            nudge("plus", "Mais sólido", by: 0.1)
        }
        .disabled(appearance.systemReducesTransparency)
    }

    private func nudge(_ symbol: String, _ name: String, by step: Double) -> some View {
        Button { context.setStyle(MiniBoxAppearanceMath.clamp(appearance.level + step)) } label: {
            Image(systemName: symbol).font(.system(size: scale.icon(12), weight: .semibold))
                .frame(width: scale.controlHeight(26), height: scale.controlHeight(26))
                .background(MiniBoxTheme.Obsidian.hover, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(SettingsLook.ink)
        .miniBoxIconLabel(name: name)
    }

    private var systemNote: some View {
        HStack(spacing: scale.space(10)) {
            Image(systemName: "accessibility").foregroundStyle(SettingsLook.amber)
            Text("Reduzir transparência está ligado nos Ajustes do Mac. Desligue lá para escolher aqui.")
                .font(scale.font(12.5)).foregroundStyle(SettingsLook.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Abrir Acessibilidade") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?Seeing_Display") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(SettingsButtonStyle(kind: .quiet))
        }
    }
}

/// One step as a small window over an invented desktop. It draws its own level, whatever the setting is.
struct StylePreviewCard: View {
    let step: MiniBoxTransparency
    let isOn: Bool
    let action: () -> Void
    @Environment(\.miniboxScale) private var scale
    @State private var isHovering = false

    /// Width to height of the picture.
    static let ratio: CGFloat = 232 / 150
    static let inset: CGFloat = 16

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: scale.space(8)) {
                Color.clear.aspectRatio(Self.ratio, contentMode: .fit)
                    .overlay { picture }
                    .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous)
                            .strokeBorder(isOn ? MiniBoxTheme.VetoGlass.metric : SettingsLook.line, lineWidth: isOn ? 2 : 1)
                    }
                HStack(spacing: scale.space(6)) {
                    Image(systemName: step.symbol).font(.system(size: scale.icon(12), weight: .semibold))
                    Text(step.title).font(scale.font(13.5, weight: .semibold))
                    if isOn { Text("em uso").font(scale.font(11.5)).foregroundStyle(MiniBoxTheme.VetoGlass.metric) }
                }
                .foregroundStyle(SettingsLook.ink)
                Text(step.detail).font(scale.font(12)).foregroundStyle(SettingsLook.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(scale.space(8))
            .frame(minWidth: 150, maxWidth: 300, alignment: .topLeading)
            .background(isHovering ? MiniBoxTheme.Obsidian.hover : .clear,
                        in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.panel, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel("Estilo \(step.title)")
        .accessibilityHint(step.detail)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    private var picture: some View {
        let window = RoundedRectangle(cornerRadius: MiniBoxTheme.GlassShell.windowRadius * 0.6, style: .continuous)
        return ZStack {
            StyleSampleDesktop()
            // The blur a real window takes from the desktop, drawn here because a picture cannot sample it.
            StyleSampleDesktop().blur(radius: 9).mask(window.padding(Self.inset))
            StyleSampleWindow()
                .miniBoxWindowShell()
                .environment(\.miniboxShellNativeBlur, false)
                .environment(\.miniboxAppearanceLevel, step.level)
                .padding(Self.inset)
        }
    }
}

/// An invented desktop with bright and dark areas, so the difference between the steps is plain to see.
struct StyleSampleDesktop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [MiniBoxTheme.PlaceAccent.snapshot.color, MiniBoxTheme.PlaceAccent.chat.color,
                                    MiniBoxTheme.PlaceAccent.radar.color], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(MiniBoxTheme.signalAmber).frame(width: 70, height: 70).offset(x: 62, y: -30)
            Capsule().fill(MiniBoxTheme.Obsidian.ink).frame(width: 120, height: 18).offset(x: -40, y: 34)
            Capsule().fill(MiniBoxTheme.Obsidian.void).frame(width: 90, height: 12).offset(x: -54, y: -40)
        }
    }
}

/// A Radar window in miniature: a title and two messages.
struct StyleSampleWindow: View {
    @Environment(\.miniboxScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(6)) {
            HStack(spacing: scale.space(5)) {
                Circle().fill(MiniBoxTheme.VetoGlass.amber).frame(width: 6, height: 6)
                Text("Radar").font(scale.font(11, weight: .semibold))
                Spacer(minLength: 0)
            }
            row("Publicar a versão 2.4?", "Claude Code · agora")
            row("O gasto com IA subiu 40%", "Gemini · 5 min")
        }
        .padding(scale.space(9))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ title: String, _ meta: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(scale.font(10.5, weight: .semibold)).lineLimit(1)
            Text(meta).font(scale.font(9.5)).foregroundStyle(MiniBoxTheme.VetoGlass.tertiary).lineLimit(1)
        }
        .padding(.horizontal, scale.space(7)).padding(.vertical, scale.space(5))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MiniBoxTheme.VetoGlass.row, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.small, style: .continuous))
    }
}
