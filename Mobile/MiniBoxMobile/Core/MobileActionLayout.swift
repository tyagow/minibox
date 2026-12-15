import Foundation

// How a decision's choices sit under the thumb. Foundation only, so the rules are tested without a view.
//
// - One primary choice, full width (the Mac's primary, else the first one).
// - Up to 3 other choices are all shown: side by side when every label fits on one line, else in two columns,
//   else one under the other. Never squeezed, never cut, never wrapped in the middle of a word.
// - More than 3 other choices: as many as fit in one row with "Mais" as the last slot (2 or 1); the rest go
//   behind "Mais". At accessibility sizes: one choice, then "Mais".
// - "Comentar" (the free-text answer) is never a button among the others: it is a quiet field that opens
//   a reply sheet.

public struct MobileActionLayout: Equatable, Sendable {
    public enum Axis: Equatable, Sendable {
        /// Other choices side by side, equal widths.
        case row
        /// Other choices in two equal columns; an odd last one takes the full width.
        case grid
        /// Other choices one under the other, full width.
        case stack
    }

    /// The full-width main choice. Nil only when the card has no choice besides Comentar.
    public let primary: MobileRadarAction?
    /// Other choices shown under the primary.
    public let inline: [MobileRadarAction]
    /// Other choices behind "Mais".
    public let overflow: [MobileRadarAction]
    /// The free-text answer, shown as the quiet "Comentar" field.
    public let comment: MobileRadarAction?
    public let axis: Axis

    public var showsMore: Bool { !overflow.isEmpty }
    /// The label of the "Mais" control, with the count so the hidden choices are never a surprise.
    public var moreLabel: String { Self.moreText(overflow.count) }
    /// Words only, no icon: the button says what it opens.
    public static func moreText(_ count: Int) -> String { "Mais \(count) opções" }

    /// Text sizes as a factor of the Large default (Apple's body sizes 14…53 pt over 17 pt).
    public enum TextSize: Int, CaseIterable, Comparable, Sendable {
        case xSmall, small, medium, large, xLarge, xxLarge, xxxLarge
        case accessibility1, accessibility2, accessibility3, accessibility4, accessibility5

        public var scale: Double {
            switch self {
            case .xSmall: 14.0 / 17
            case .small: 15.0 / 17
            case .medium: 16.0 / 17
            case .large: 1
            case .xLarge: 19.0 / 17
            case .xxLarge: 21.0 / 17
            case .xxxLarge: 23.0 / 17
            case .accessibility1: 28.0 / 17
            case .accessibility2: 33.0 / 17
            case .accessibility3: 40.0 / 17
            case .accessibility4: 47.0 / 17
            case .accessibility5: 53.0 / 17
            }
        }

        public var isAccessibility: Bool { self >= .accessibility1 }

        public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Spacing between choices (`Veto.Spacing.sm`).
    public static let spacing: Double = 10
    /// Horizontal padding inside a choice button, both sides together (`VetoButtonStyle`).
    public static let buttonPadding: Double = 28
    /// The most other choices shown side by side, "Mais" included.
    public static let rowSlots = 3
    /// The most other choices shown at all before "Mais" takes over.
    public static let visibleLimit = 3

    public static func isComment(_ action: MobileRadarAction) -> Bool {
        action.id == "need_more_context" || (action.requiresInput && action.role != .primary)
    }

    /// - Parameters:
    ///   - actions: the card's choices, as the Mac sent them.
    ///   - width: the width the choices get, in points.
    ///   - textSize: the current Dynamic Type size, clamped the way the view clamps it.
    public static func make(actions: [MobileRadarAction], width: Double, textSize: TextSize) -> MobileActionLayout {
        let comment = actions.first(where: isComment)
        let choices = actions.filter { $0 != comment }
        let primary = choices.first { $0.role == .primary } ?? choices.first
        let others = choices.filter { $0 != primary }
        func layout(_ shown: Int, _ axis: Axis) -> MobileActionLayout {
            MobileActionLayout(primary: primary, inline: Array(others.prefix(shown)),
                               overflow: Array(others.dropFirst(shown)), comment: comment, axis: axis)
        }
        func labels(_ shown: Int) -> [String] {
            others.prefix(shown).map(\.label) + (shown < others.count ? [moreText(others.count - shown)] : [])
        }

        if others.isEmpty { return layout(0, .row) }
        if textSize.isAccessibility {
            return layout(others.count == 1 ? 1 : 0, .stack)
        }
        if others.count <= visibleLimit {
            if fitsInRow(labels(others.count), width: width, textSize: textSize) { return layout(others.count, .row) }
            if others.count > 1, fitsInColumns(labels(others.count), width: width, textSize: textSize) {
                return layout(others.count, .grid)
            }
            return layout(others.count, .stack)
        }
        // More than 3: one row whose last slot is "Mais", with as many choices as fit before it.
        for shown in stride(from: rowSlots - 1, through: 1, by: -1)
        where fitsInRow(labels(shown), width: width, textSize: textSize) {
            return layout(shown, .row)
        }
        return layout(1, .stack)
    }

    /// Every label fits on one line in half the width (the two-column grid).
    public static func fitsInColumns(_ labels: [String], width: Double, textSize: TextSize) -> Bool {
        labels.allSatisfy { estimatedWidth(of: $0, textSize: textSize) + buttonPadding <= (width - spacing) / 2 }
    }

    /// Every label fits on one line in an equal share of the width.
    public static func fitsInRow(_ labels: [String], width: Double, textSize: TextSize) -> Bool {
        let count = Double(labels.count)
        let slot = (width - spacing * (count - 1)) / count
        return labels.allSatisfy { estimatedWidth(of: $0, textSize: textSize) + buttonPadding <= slot }
    }

    /// A generous estimate of a semibold headline label: 0.56 em per character at 17 pt × scale (SF Pro averages
    /// about 0.5 em). It errs toward stacking; the view still falls back to a stack if a row does not fit.
    public static func estimatedWidth(of label: String, textSize: TextSize) -> Double {
        Double(label.count) * 17 * 0.56 * textSize.scale
    }
}
