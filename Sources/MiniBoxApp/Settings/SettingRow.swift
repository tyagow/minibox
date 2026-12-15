import MiniBoxCore
import SwiftUI

enum SettingsLook {
    static let canvas = MiniBoxTheme.Obsidian.canvas
    static let card = Color(red: 0.086, green: 0.102, blue: 0.137)
    static let raised = Color(red: 0.15, green: 0.17, blue: 0.22)
    static let selected = Color(red: 0.176, green: 0.204, blue: 0.263)
    static let ink = MiniBoxTheme.Obsidian.ink
    static let muted = Color(red: 0.64, green: 0.675, blue: 0.735)
    static let line = Color.white.opacity(0.09)
    static let edge = Color.white.opacity(0.13)
    static let good = MiniBoxTheme.actionToken(for: .primaryMint).backgroundColor
    static let amber = Color(red: 0.961, green: 0.753, blue: 0.306)
    static let dark = MiniBoxTheme.Obsidian.darkInk
    @MainActor static let warning = MiniBoxTheme.actionToken(for: .warning).foregroundColor
}

struct SettingsButtonStyle: ButtonStyle {
    let kind: SettingButton.Style
    @Environment(\.miniboxScale) private var scale
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration, scale: scale, isEnabled: isEnabled) }

    private struct Face: View {
        let style: SettingsButtonStyle
        let configuration: ButtonStyleConfiguration
        let scale: MiniBoxScaleMetrics
        let isEnabled: Bool
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .font(scale.font(12.5, weight: .semibold)).lineLimit(1).fixedSize()
                .foregroundStyle(ink)
                .padding(.horizontal, 11)
                .frame(minWidth: 28 * scale.text, minHeight: max(28, 27 * scale.text))
                .background(fill, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
                .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control).strokeBorder(style.kind == .normal ? SettingsLook.edge : .clear))
                .brightness(configuration.isPressed ? -0.08 : isHovering && isEnabled ? 0.06 : 0)
                .opacity(isEnabled ? 1 : 0.5)
                .miniBoxFocusRing(cornerRadius: MiniBoxTheme.Radius.control)
                .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
                .onHover { isHovering = $0 }
        }

        private var ink: Color {
            switch style.kind {
            case .fix, .go: SettingsLook.dark
            case .quiet: isHovering ? SettingsLook.ink : SettingsLook.muted
            case .normal: SettingsLook.ink
            }
        }
        private var fill: Color {
            switch style.kind {
            case .fix: SettingsLook.amber
            case .go: SettingsLook.good
            case .normal: SettingsLook.raised
            case .quiet: isHovering ? SettingsLook.raised : .clear
            }
        }
    }
}

struct StateLine: View {
    let state: SettingState
    @Environment(\.miniboxScale) private var scale

    var body: some View {
        let textScale = scale.text
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            mark.alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 * textScale }
            Text(state.text).font(scale.font(12.5))
                .foregroundStyle(state.kind == .problem ? SettingsLook.warning : SettingsLook.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var mark: some View {
        let size = 7 * scale.text
        switch state.kind {
        case .plain: EmptyView()
        case .good: Circle().fill(SettingsLook.good).frame(width: size, height: size)
        case .off: Circle().strokeBorder(SettingsLook.muted, lineWidth: 1.5).frame(width: size, height: size)
        case .problem: Rectangle().fill(SettingsLook.amber).frame(width: size * 0.85, height: size * 0.85).rotationEffect(.degrees(45))
        case .busy: ProgressView().controlSize(.mini)
        }
    }
}

struct SettingRow: View {
    let entry: SettingEntry
    @Bindable var navigation: SettingsNavigationModel
    @Environment(\.miniboxScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = false

    private var isOpen: Bool { navigation.opened == entry.id }

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(10)) {
            if entry.isWide { stacked } else { ViewThatFits(in: .horizontal) { inline; stacked } }
            if isOpen, let details = entry.details {
                details().transition(.opacity)
            }
        }
        .padding(.horizontal, scale.space(16)).padding(.vertical, scale.space(11))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsLook.amber.opacity(glow ? 0.12 : 0))
        .onAppear(perform: lightUp)
        .onChange(of: navigation.target) { lightUp() }
        .accessibilityElement(children: .contain)
    }

    private var inline: some View {
        HStack(spacing: scale.space(14)) {
            // The ideal width decides when the controls go to a second line.
            words.frame(minWidth: 0, idealWidth: 210 * scale.text, maxWidth: .infinity, alignment: .leading)
            controls
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: scale.space(8)) {
            words
            if !entry.controls.isEmpty { controls }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(entry.title).font(scale.font(13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            if !entry.state.text.isEmpty { StateLine(state: entry.state) }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            ForEach(Array(entry.controls.enumerated()), id: \.offset) { _, control in
                SettingControlView(entry: entry, control: control, navigation: navigation)
            }
        }
    }

    private func lightUp() {
        guard navigation.target == entry.id else { return }
        glow = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 1.2).delay(0.8)) { glow = false }
    }
}

private struct SettingControlView: View {
    let entry: SettingEntry
    let control: SettingControl
    @Bindable var navigation: SettingsNavigationModel
    @Environment(\.miniboxScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var context: SettingsContext { navigation.context }

    var body: some View {
        switch control {
        case .toggle(let isOn, let set): toggle(isOn, set)
        case .segments(let choice):
            ViewThatFits(in: .horizontal) {
                SettingSegments(choice: choice, label: entry.title) { change(choice, $0) }
                menu(choice)
            }
        case .menu(let choice): menu(choice)
        case .button(let button): press(button)
        case .field(let field): SettingTextField(field: field, label: entry.title)
        case .note(let text, let set): NoteField(text: text, label: entry.title, save: set)
        case .shortcut(let id): recorder(id)
        case .timing(let seconds): if let seconds { Timing(seconds: seconds) }
        case .caption(let text): Text(text).font(scale.font(12.5)).foregroundStyle(SettingsLook.muted).fixedSize()
        case .disclose(let open, let close): disclose(open, close)
        }
    }

    private func change(_ choice: SettingChoice, _ id: String) {
        guard id != choice.selected else { return }
        context.undo.perform(entry.title) { choice.set(id) } revert: { choice.set(choice.selected) }
    }

    private func toggle(_ isOn: Bool, _ set: @escaping @MainActor (Bool) -> Void) -> some View {
        let value = Binding(get: { isOn }, set: { next in
            context.undo.perform(entry.title) { set(next) } revert: { set(!next) }
        })
        return Toggle(entry.title, isOn: value).toggleStyle(SettingsSwitch()).labelsHidden()
    }

    private func menu(_ choice: SettingChoice) -> some View {
        Menu {
            ForEach(choice.options) { option in
                Button { change(choice, option.id) } label: {
                    if option.id == choice.selected { Label(option.title, systemImage: "checkmark") } else { Text(option.title) }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(choice.options.first { $0.id == choice.selected }?.title ?? "Escolher")
                Image(systemName: "chevron.up.chevron.down").font(scale.font(9.5, weight: .bold)).foregroundStyle(SettingsLook.muted)
            }
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(SettingsButtonStyle(kind: .normal)).fixedSize()
        .accessibilityLabel(entry.title)
    }

    private func press(_ button: SettingButton) -> some View {
        Button {
            let revert = button.perform()
            if let revert {
                context.undo.register(entry.title) { _ = button.perform() } revert: { revert() }
            } else { context.touch() }
        } label: {
            HStack(spacing: 6) {
                if let symbol = button.symbol { Image(systemName: symbol) }
                if !button.title.isEmpty { Text(button.title) }
            }
        }
        .buttonStyle(SettingsButtonStyle(kind: button.style))
        .disabled(!button.isEnabled)
        .miniBoxIconLabel(name: button.help ?? (button.title.isEmpty ? entry.title : button.title))
        .accessibilityValue(entry.title)
    }

    private func disclose(_ open: String, _ close: String) -> some View {
        let isOpen = navigation.opened == entry.id
        return Button {
            withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) { navigation.opened = isOpen ? nil : entry.id }
        } label: {
            // Both words keep their place, so the row does not move when the word changes.
            ZStack {
                Text(open).opacity(isOpen ? 0 : 1)
                Text(close).opacity(isOpen ? 1 : 0)
            }
        }
        .buttonStyle(SettingsButtonStyle(kind: .quiet))
        .accessibilityLabel("\(isOpen ? close : open), \(entry.title)")
    }

    private func recorder(_ id: String) -> some View {
        let shortcut = context.shortcuts.first { $0.id == id }
        let registry = context.registry
        return ShortcutRecorderView(
            hotkey: shortcut?.current, defaultHotkey: shortcut?.standard,
            conflictCheck: { registry.conflictingActionTitle(for: $0, excluding: id) },
            isRegisteredCheck: { context.shortcutWorks(id) },
            onChange: { keys in
                let revert = context.setShortcut(id, keys)
                context.undo.register(entry.title) { _ = context.setShortcut(id, keys) } revert: { revert() }
            },
            onReset: {
                let old = shortcut?.current
                context.undo.perform(entry.title) { registry.resetHotkey(for: id) } revert: { registry.setHotkey(old, for: id) }
            })
    }
}

/// One click on the word, not a menu and then a click.
struct SettingSegments: View {
    let choice: SettingChoice
    let label: String
    let pick: (String) -> Void
    @Environment(\.miniboxScale) private var scale
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choice.options) { option in
                let isSelected = option.id == choice.selected
                Button { pick(option.id) } label: {
                    Text(option.title).font(scale.font(12.5, weight: isSelected ? .semibold : .medium)).lineLimit(1).fixedSize()
                        .foregroundStyle(isSelected ? SettingsLook.ink : SettingsLook.muted)
                        .padding(.horizontal, 10)
                        .frame(minHeight: max(28, 25 * scale.text))
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.small).fill(Color(red: 0.24, green: 0.275, blue: 0.35))
                                    .matchedGeometryEffect(id: "selected", in: selection)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(SettingsLook.canvas, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control).strokeBorder(SettingsLook.line))
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: choice.selected)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// A switch that grows with the text. The one of macOS has a fixed size.
struct SettingsSwitch: ToggleStyle {
    @Environment(\.miniboxScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let height = 20 * scale.text
        return Button { configuration.isOn.toggle() } label: {
            Capsule().fill(configuration.isOn ? SettingsLook.good : Color.white.opacity(0.16))
                .frame(width: height * 1.75, height: height)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(configuration.isOn ? SettingsLook.dark : SettingsLook.ink).padding(height * 0.13)
                }
                .frame(minWidth: 40, minHeight: max(28, height))
                .contentShape(Rectangle())
                .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

private struct Timing: View {
    let seconds: Double
    @Environment(\.miniboxScale) private var scale

    var body: some View {
        let width = 74 * scale.text
        return VStack(alignment: .trailing, spacing: 4) {
            Text(seconds.shortSeconds).font(scale.font(12, weight: .semibold)).monospacedDigit()
            Capsule().fill(Color.white.opacity(0.1)).frame(width: width, height: 3)
                .overlay(alignment: .leading) {
                    Capsule().fill(seconds > 5 ? SettingsLook.amber : SettingsLook.good)
                        .frame(width: width * min(1, max(0.06, seconds / 5)), height: 3)
                }
        }
        .help("Tempo até a resposta, no último teste")
    }
}

struct SettingTextField: View {
    let field: SettingField
    let label: String
    @Environment(\.miniboxScale) private var scale
    @State private var text: String
    @State private var problem: String?
    @FocusState private var isFocused: Bool

    init(field: SettingField, label: String) {
        self.field = field
        self.label = label
        _text = State(initialValue: field.value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                TextField(label, text: $text, prompt: Text(field.placeholder).foregroundStyle(SettingsLook.muted.opacity(0.75)))
                    .modifier(FieldLook(isFocused: isFocused))
                    .frame(width: field.width * scale.text)
                    .focused($isFocused)
                    .onSubmit(save)
                    .accessibilityLabel(label)
                if text != field.value {
                    Button(field.button, action: save).buttonStyle(SettingsButtonStyle(kind: .normal))
                }
            }
            if let problem { Text(problem).font(scale.font(.caption)).foregroundStyle(SettingsLook.warning) }
        }
        .onChange(of: field.value) { text = field.value }
        .onChange(of: text) { problem = nil }
    }

    private func save() {
        problem = field.commit(text)
        if problem == nil { text = field.value; isFocused = false }
    }
}

struct FieldLook: ViewModifier {
    let isFocused: Bool
    @Environment(\.miniboxScale) private var scale

    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).labelsHidden().font(scale.font(12.5))
            .padding(.horizontal, 9).frame(minHeight: max(28, 27 * scale.text))
            .background(SettingsLook.canvas, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control).strokeBorder(isFocused ? SettingsLook.ink.opacity(0.5) : SettingsLook.edge))
    }
}

/// Saves while the user types, so there is no button to forget.
private struct NoteField: View {
    let label: String
    let save: @MainActor (String) -> Void
    @Environment(\.miniboxScale) private var scale
    @State private var text: String
    @FocusState private var isFocused: Bool

    init(text: String, label: String, save: @escaping @MainActor (String) -> Void) {
        self.label = label
        self.save = save
        _text = State(initialValue: text)
    }

    var body: some View {
        TextField(label, text: $text, prompt: Text("Por exemplo: responda em português, com a conclusão primeiro.").foregroundStyle(SettingsLook.muted.opacity(0.75)), axis: .vertical)
            .lineLimit(3...8)
            .textFieldStyle(.plain).font(scale.font(12.5)).focused($isFocused)
            .padding(10)
            .background(SettingsLook.canvas, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control).strokeBorder(isFocused ? SettingsLook.ink.opacity(0.5) : SettingsLook.edge))
            .onChange(of: text) { save(text) }
            .accessibilityLabel(label)
    }
}
