import SwiftUI

// Controls that grow with the text size (docs/DESIGN_SYSTEM.md §4, "Controls").
//
// The macOS push button, pop-up, segmented control, switch and bordered text field are AppKit views. They keep the system
// size whatever `.font` says, so at 1.44× they sat small beside scaled text. These are drawn by SwiftUI instead: at 1.0×
// each keeps the height of the native control it replaces (±2 pt) and its place; at any other text size it grows by
// `metrics.text`. Colors come from `MiniBoxTheme.actionToken(for:)`, so every label keeps R18 contrast.

// MARK: - Push button

/// A push button (Cancelar, Enviar, Salvar) that grows with the text size, in place of `.bordered`,
/// `.borderedProminent` or an unstyled `Button`. Use `.buttonStyle(.miniBoxSecondary)`, `.miniBoxPrimary` or
/// `.miniBoxDestructive`.
///
/// - The fill and ink are an R18 pair from `MiniBoxTheme.actionToken(for:)`: secondary 12.1:1, primary 5.4:1,
///   destructive 7.2:1. Never tint it with a place accent: white on coral or mint fails the contrast floor.
/// - Height at 1.0× matches the native control size it replaces (`.regular` 24 pt, `.small` 20 pt, `.mini` 16 pt,
///   `.large` 30 pt, measured on macOS 26); the label, the padding and the height all scale with `metrics.text`. `.controlSize(_:)` still works.
/// - It is a `ButtonStyle`, so `.keyboardShortcut(.defaultAction)`, `.cancelAction`, `.disabled(_:)` and the accessibility
///   label of the `Button` keep working unchanged. A disabled button fades to 45%, like `MiniAppActionButton`.
public struct MiniBoxPushButtonStyle: ButtonStyle {
    public let role: MiniBoxTheme.ActionRole
    /// Stretch the label to the width offered (a full-width button in a narrow column).
    public let fillsWidth: Bool

    public init(role: MiniBoxTheme.ActionRole = .secondary, fillsWidth: Bool = false) {
        self.role = role
        self.fillsWidth = fillsWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        MiniBoxPushButtonFace(role: role, fillsWidth: fillsWidth, configuration: configuration)
    }

    /// Height, label size and side padding at 1.0× for a native control size (measured on the macOS push button).
    nonisolated static func geometry(for size: ControlSize) -> (height: CGFloat, font: CGFloat, padding: CGFloat) {
        switch size {
        case .mini: (16, 9.5, 6)
        case .small: (20, 11, 8)
        case .large, .extraLarge: (30, 13, 14)
        default: (24, 13, 11)
        }
    }
}

public extension ButtonStyle where Self == MiniBoxPushButtonStyle {
    /// Neutral push button: `actionToken(for: .secondary)`.
    static var miniBoxSecondary: MiniBoxPushButtonStyle { MiniBoxPushButtonStyle(role: .secondary) }
    /// The one main action of a sheet or form: `actionToken(for: .primary)`.
    static var miniBoxPrimary: MiniBoxPushButtonStyle { MiniBoxPushButtonStyle(role: .primary) }
    /// Delete, revoke, reject: `actionToken(for: .destructive)`.
    static var miniBoxDestructive: MiniBoxPushButtonStyle { MiniBoxPushButtonStyle(role: .destructive) }
}

private struct MiniBoxPushButtonFace: View {
    let role: MiniBoxTheme.ActionRole
    let fillsWidth: Bool
    let configuration: ButtonStyleConfiguration
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        let token = MiniBoxTheme.actionToken(for: role)
        let geometry = MiniBoxPushButtonStyle.geometry(for: controlSize)
        let height = geometry.height * metrics.text
        let radius = min(MiniBoxTheme.Radius.control * metrics.text, height / 2)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .font(metrics.font(geometry.font, weight: role == .secondary ? .medium : .semibold))
            .lineLimit(1)
            // A push button never truncates its words: the field beside it gives up the room (like the AppKit button).
            // A full-width button in a narrow column shrinks its words a little before it would cut them.
            .minimumScaleFactor(fillsWidth ? 0.85 : 1)
            .fixedSize(horizontal: !fillsWidth, vertical: false)
            .foregroundStyle(token.foregroundColor)
            .padding(.horizontal, geometry.padding * metrics.text)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(minWidth: height, minHeight: height)
            // `minWidth` alone let a parent squeeze the face to one square while its words stayed whole and spilled out
            // (the Estúdio composer's Editar, beside a field with layout priority). The face keeps its words' width.
            .fixedSize(horizontal: !fillsWidth, vertical: false)
            .background(token.backgroundColor, in: shape)
            .overlay(shape.strokeBorder(token.borderColor, lineWidth: 0.75))
            .overlay(shape.fill(Color.white.opacity(configuration.isPressed ? 0.10 : isHovering && isEnabled ? 0.06 : 0)))
            // Keyboard focus (Tab with keyboard navigation on); a mouse click never focuses a button, so it shows no ring.
            .miniBoxFocusRing(cornerRadius: radius)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.hover, value: isHovering)
            .onHover { isHovering = $0 }
    }
}

// MARK: - Text field

/// A one-line or growing text field that grows with the text size, in place of `.roundedBorder` or the default field.
/// Set the font at the call site with `metrics.font(_:)` as before; the style scales the padding and the minimum height
/// (24 pt at 1.0×, the native bordered field) and draws the fill and rim of an inset control (`Obsidian.pressed`,
/// `Obsidian.lineStrong`, `Radius.control`).
public struct MiniBoxTextFieldStyle: @preconcurrency TextFieldStyle {
    public init() {}

    // `_body` is the requirement of `TextFieldStyle`; SwiftUI offers no other spelling. SwiftUI calls it on the main actor.
    @MainActor public func _body(configuration: TextField<_Label>) -> some View {
        MiniBoxTextFieldFace(field: configuration)
    }
}

public extension TextFieldStyle where Self == MiniBoxTextFieldStyle {
    /// See `MiniBoxTextFieldStyle`.
    static var miniBoxField: MiniBoxTextFieldStyle { MiniBoxTextFieldStyle() }
}

private struct MiniBoxTextFieldFace<Field: View>: View {
    let field: Field
    @Environment(\.miniboxScale) private var metrics
    /// The field's own focus. A caller's `.focused($x)` on the styled field still moves focus in and out of it.
    @FocusState private var isFocused: Bool
    @Environment(\.miniBoxForcesFocusRing) private var forcesRing

    var body: some View {
        let radius = MiniBoxTheme.Radius.control * metrics.text
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        field
            .focused($isFocused)
            .textFieldStyle(.plain)
            .padding(.horizontal, 7 * metrics.text)
            .padding(.vertical, 3 * metrics.text)
            .frame(minHeight: 24 * metrics.text)
            .background(MiniBoxTheme.Obsidian.pressed, in: shape)
            .overlay(shape.strokeBorder(MiniBoxTheme.Obsidian.lineStrong, lineWidth: 0.8))
            // Like the native field, the ring shows whenever the field takes the cursor, by Tab or by click.
            .miniBoxFocusRing(isFocused || forcesRing, cornerRadius: radius)
    }
}

// MARK: - Switch

/// A switch that grows with the text size, in place of `.toggleStyle(.switch)`, whose AppKit knob keeps one size.
/// `showsLabel: false` (`.miniBoxSwitch`) draws only the switch, for a row that already shows its words (the old
/// `.labelsHidden()`); `showsLabel: true` (`.miniBoxLabeledSwitch`) draws the label before it, in the font the caller
/// sets with `metrics.font(_:)`.
/// On is `actionToken(for: .primaryMint)` with a dark knob (10.8:1), off is `Obsidian.lineStrong`. VoiceOver reads a
/// real toggle through `accessibilityRepresentation`.
public struct MiniBoxSwitchStyle: ToggleStyle {
    public let showsLabel: Bool

    public init(showsLabel: Bool = false) {
        self.showsLabel = showsLabel
    }

    public func makeBody(configuration: Configuration) -> some View {
        MiniBoxSwitchFace(configuration: configuration, showsLabel: showsLabel)
    }
}

public extension ToggleStyle where Self == MiniBoxSwitchStyle {
    /// The switch alone (the row shows the words).
    static var miniBoxSwitch: MiniBoxSwitchStyle { MiniBoxSwitchStyle(showsLabel: false) }
    /// The label (in the caller's `metrics.font`), then the switch.
    static var miniBoxLabeledSwitch: MiniBoxSwitchStyle { MiniBoxSwitchStyle(showsLabel: true) }
}

private struct MiniBoxSwitchFace: View {
    let configuration: ToggleStyleConfiguration
    let showsLabel: Bool
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The native switch sits in a 24 pt box at the regular size, 20 at small, 16 at mini; its track is a little shorter.
        let box = (controlSize == .mini ? 16 : controlSize == .small ? 20 : 24) * metrics.text
        let height = box - 4 * metrics.text
        let on = configuration.isOn
        let token = MiniBoxTheme.actionToken(for: .primaryMint)
        let knob = Capsule(style: .circular)
            .fill(on ? token.backgroundColor : MiniBoxTheme.Obsidian.lineStrong)
            .overlay(Capsule(style: .circular).strokeBorder(MiniBoxTheme.Obsidian.lineStrong, lineWidth: 0.75))
            .frame(width: height * 1.75, height: height)
            .overlay(alignment: on ? .trailing : .leading) {
                Circle().fill(on ? token.foregroundColor : MiniBoxTheme.Obsidian.ink).padding(height * 0.12)
            }
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: on)
            // The track is the label of the button below: it reads that button's keyboard focus; Space toggles it.
            .miniBoxFocusRing(cornerRadius: height / 2)
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: metrics.space(8)) {
                // The caller sets the label's font with `metrics.font(_:)`, as for any Text.
                if showsLabel { configuration.label.multilineTextAlignment(.leading) }
                knob
            }
            .frame(minHeight: box)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

// MARK: - Menu picker

/// A pop-up menu picker that grows with the text size, in place of `Picker` with the `.menu` style (a system pop-up keeps
/// 13 pt whatever `.font` says). The closed state is `MiniBoxMenuField`: the chosen value and one ↕ glyph on an inset
/// fill, 24 pt tall at 1.0× like the native pop-up; the open menu is the system menu with a check on the chosen row. With a `title`, the words
/// sit before the field as in a native form row. VoiceOver reads the title and the chosen value.
public struct MiniBoxMenuPicker<Value: Hashable>: View {
    @Environment(\.miniboxScale) private var metrics
    private let title: String
    private let showsTitle: Bool
    @Binding private var selection: Value
    private let options: [Value]
    private let label: (Value) -> String

    public init(_ title: String, selection: Binding<Value>, options: [Value], showsTitle: Bool = true,
                label: @escaping (Value) -> String) {
        self.title = title
        self.showsTitle = showsTitle
        _selection = selection
        self.options = options
        self.label = label
    }

    public var body: some View {
        HStack(spacing: metrics.space(8)) {
            if showsTitle {
                Text(title).font(metrics.font(.callout)).lineLimit(1).layoutPriority(1)
            }
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.self) { Text(label($0)).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                MiniBoxMenuField(title: label(selection))
            }
            .miniBoxDrawnMenu()
            .fixedSize()
            .accessibilityLabel(title)
            .accessibilityValue(label(selection))
        }
    }
}

/// The closed state of a drawn menu: the chosen value, then one ↕ glyph, on an inset fill. 24 pt tall at 1.0× (the
/// native pop-up), growing with `metrics.text`. Use inside `Menu { } label: { }` with `.miniBoxDrawnMenu()`.
public struct MiniBoxMenuField: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.isEnabled) private var isEnabled
    private let title: String

    public init(title: String) {
        self.title = title
    }

    public var body: some View {
        let radius = MiniBoxTheme.Radius.small * metrics.text
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        HStack(spacing: 5 * metrics.text) {
            Text(title).font(metrics.font(.callout)).lineLimit(1).truncationMode(.tail)
            Image(systemName: "chevron.up.chevron.down")
                .font(metrics.font(9, weight: .semibold))
                .accessibilityHidden(true)
        }
        .foregroundStyle(MiniBoxTheme.Obsidian.ink.opacity(isEnabled ? 1 : 0.45))
        .padding(.leading, 9 * metrics.text)
        .padding(.trailing, 7 * metrics.text)
        .frame(minHeight: 24 * metrics.text)
        .background(MiniBoxTheme.Obsidian.pressed, in: shape)
        .overlay(shape.strokeBorder(MiniBoxTheme.Obsidian.lineStrong, lineWidth: 0.75))
        // The field is the label of its `Menu`: it reads the menu button's keyboard focus; Space opens the menu.
        .miniBoxFocusRing(cornerRadius: radius)
        .contentShape(shape)
    }
}

public extension View {
    /// A `Menu` that shows its SwiftUI label as drawn, with no system bezel and no extra arrow
    /// (the system `.borderlessButton` style adds its own arrow and keeps the system font).
    func miniBoxDrawnMenu() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }
}

// MARK: - Segmented picker

/// A segmented picker that grows with the text size, in place of `.pickerStyle(.segmented)`. One rounded track on an
/// inset fill; the chosen segment is `actionToken(for: .secondary)` lifted on it. 24 pt tall at 1.0× (the native
/// segmented control). Each segment is a button with `.isSelected`, so ← → Tab and VoiceOver work.
public struct MiniBoxSegmentedPicker<Value: Hashable>: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let title: String
    @Binding private var selection: Value
    private let options: [Value]
    private let label: (Value) -> String
    private let fillsWidth: Bool
    private let baseHeight: CGFloat

    /// - Parameters:
    ///   - fillsWidth: stretch the track to the width offered and give every segment the same width (an inspector's tabs).
    ///     The words shrink to 80% before they would be cut.
    ///   - height: the height at 1.0×; 24 is the native segmented control, 28–30 a primary switcher (STYLE_GUIDE §6.3).
    public init(_ title: String, selection: Binding<Value>, options: [Value], fillsWidth: Bool = false, height: CGFloat = 24, label: @escaping (Value) -> String) {
        self.title = title
        _selection = selection
        self.options = options
        self.label = label
        self.fillsWidth = fillsWidth
        self.baseHeight = height
    }

    public var body: some View {
        let height = baseHeight * metrics.text
        let token = MiniBoxTheme.actionToken(for: .secondary)
        let outer = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control * metrics.text, style: .continuous)
        let inner = RoundedRectangle(cornerRadius: (MiniBoxTheme.Radius.control - 2) * metrics.text, style: .continuous)
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let chosen = option == selection
                Button {
                    withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.pop) { selection = option }
                } label: {
                    Text(label(option))
                        .font(metrics.font(.body, weight: chosen ? .semibold : .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(fillsWidth ? 0.8 : 1)
                        .fixedSize(horizontal: !fillsWidth, vertical: false)
                        .foregroundStyle(chosen ? token.foregroundColor : MiniBoxTheme.Obsidian.muted)
                        .padding(.horizontal, (fillsWidth ? 4 : 9) * metrics.text)
                        .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: height - 4)
                        .background { if chosen { inner.fill(token.backgroundColor).overlay(inner.strokeBorder(token.borderColor, lineWidth: 0.75)) } }
                        // Each segment is its own button; its ring sits on its own edge, inside the track.
                        .miniBoxFocusRing(cornerRadius: (MiniBoxTheme.Radius.control - 2) * metrics.text, outset: 0)
                        .contentShape(inner)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(2)
        .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: height)
        .background(MiniBoxTheme.Obsidian.pressed, in: outer)
        .overlay(outer.strokeBorder(MiniBoxTheme.Obsidian.lineStrong, lineWidth: 0.75))
        .fixedSize(horizontal: !fillsWidth, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

private extension MiniBoxScaleMetrics {
    func font(_ style: Style, weight: Font.Weight) -> Font { font(style.rawValue, weight: weight) }
}

// MARK: - Focus ring

public extension View {
    /// The keyboard focus ring of a drawn control, shown while the nearest focusable control around this view (the `Button`,
    /// `Menu` or switch it is the label or face of) has keyboard focus. Use it inside a `ButtonStyle` body or a button label.
    ///
    /// SwiftUI gives a button keyboard focus only when the user turned on keyboard navigation (System Settings › Keyboard),
    /// and never on a mouse click, so the ring shows for Tab and never for a click. Space and Return still press the
    /// button; `.keyboardShortcut(.defaultAction)` and `.cancelAction` are untouched.
    ///
    /// - Parameters:
    ///   - cornerRadius: the control's own corner radius, already scaled; the ring rounds `outset` more so it stays concentric.
    ///     Pass half the height or more for a capsule.
    ///   - outset: how far outside the control's edge the ring's outer side lies, at 1.0×. `nil` is
    ///     `Focus.gap + Focus.width`; `0` draws the ring on the control's own edge (a segment inside its track).
    func miniBoxFocusRing(cornerRadius: CGFloat, outset: CGFloat? = nil) -> some View {
        modifier(MiniBoxEnvironmentFocusRing(cornerRadius: cornerRadius, outset: outset))
    }

    /// The same ring for a control that tracks its own focus (a text field with `@FocusState`).
    func miniBoxFocusRing(_ isFocused: Bool, cornerRadius: CGFloat, outset: CGFloat? = nil) -> some View {
        modifier(MiniBoxFocusRingModifier(isFocused: isFocused, cornerRadius: cornerRadius, outset: outset))
    }
}

private struct MiniBoxEnvironmentFocusRing: ViewModifier {
    let cornerRadius: CGFloat
    let outset: CGFloat?
    @Environment(\.isFocused) private var isFocused
    @Environment(\.miniBoxForcesFocusRing) private var forced

    func body(content: Content) -> some View {
        content.miniBoxFocusRing(isFocused || forced, cornerRadius: cornerRadius, outset: outset)
    }
}

private struct MiniBoxForcesFocusRingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Draws every drawn control's focus ring as if it had keyboard focus. Tests and pictures only: a test process cannot
    /// turn on keyboard navigation, so a button there never takes focus by Tab.
    var miniBoxForcesFocusRing: Bool {
        get { self[MiniBoxForcesFocusRingKey.self] }
        set { self[MiniBoxForcesFocusRingKey.self] = newValue }
    }
}

struct MiniBoxFocusRingModifier: ViewModifier {
    let isFocused: Bool
    let cornerRadius: CGFloat
    let outset: CGFloat?
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Outer edge of the ring beyond the control's edge, scaled.
    nonisolated static func outset(_ outset: CGFloat?, text: CGFloat) -> CGFloat {
        (outset ?? (MiniBoxTheme.Focus.gap + MiniBoxTheme.Focus.width)) * text
    }

    func body(content: Content) -> some View {
        let out = Self.outset(outset, text: metrics.text)
        let width = MiniBoxTheme.Focus.width * metrics.text
        let halo = MiniBoxTheme.Focus.haloWidth * metrics.text
        let ring = RoundedRectangle(cornerRadius: max(0, cornerRadius + out), style: .continuous)
        let haloShape = RoundedRectangle(cornerRadius: max(0, cornerRadius + out + halo), style: .continuous)
        content
            .overlay {
                if isFocused {
                    ZStack {
                        // The halo sits outside the ring only when there is room outside the control (not on a segment).
                        if out > 0 {
                            haloShape.strokeBorder(MiniBoxTheme.Focus.halo, lineWidth: halo).padding(-(out + halo))
                        }
                        ring.strokeBorder(MiniBoxTheme.Focus.ring, lineWidth: width).padding(-out)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.hover, value: isFocused)
    }
}
