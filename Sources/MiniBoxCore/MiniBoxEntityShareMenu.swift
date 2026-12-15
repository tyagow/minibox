import SwiftUI

/// Dynamic cross-app "Send To…" menu backed by `MiniBoxHandoff.shared.actions(for:excludingAppID:)`.
/// Any future mini-app that registers a `MiniBoxEntityAction` in `init()` automatically appears here
/// across SnapShot, Prism, Ticker, and all community mini-apps — zero cross-module imports (Rule R01).
@MainActor
public struct MiniAppEntityShareMenu: View {
    @Environment(\.miniboxScale) private var metrics
    public let entityProvider: @MainActor () -> MiniBoxEntity?
    public let kind: MiniBoxEntityKind
    public let excludingAppID: String
    public let label: String
    public let compact: Bool
    public let darkChrome: Bool

    public init(
        kind: MiniBoxEntityKind,
        excludingAppID: String,
        label: String = "Send To…",
        compact: Bool = false,
        darkChrome: Bool = false,
        entity: @escaping @MainActor () -> MiniBoxEntity?
    ) {
        self.kind = kind
        self.excludingAppID = excludingAppID
        self.label = label
        self.compact = compact
        self.darkChrome = darkChrome
        self.entityProvider = entity
    }

    public var body: some View {
        let actions = MiniBoxHandoff.shared.actions(for: kind, excludingAppID: excludingAppID)
        if !actions.isEmpty {
            Menu {
                ForEach(actions) { action in
                    Button {
                        guard let entity = entityProvider() else { return }
                        let dispatched = MiniBoxHandoff.shared.dispatch(entity: entity, toActionID: action.id)
                        if dispatched {
                            ToastHUD.shared.show(
                                title: action.title,
                                subtitle: entity.title ?? entity.sourceName,
                                symbolName: action.symbolName,
                                accent: MiniBoxTheme.vermilion
                            )
                        }
                    } label: {
                        Label(action.title, systemImage: action.symbolName)
                    }
                }
            } label: {
                if compact {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 11.5, weight: .medium))  // fixed: glyph fills a 26 pt button
                        .foregroundStyle(darkChrome ? .white.opacity(0.84) : .primary)
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.small, style: .continuous)
                                .fill(darkChrome ? Color.white.opacity(0.08) : MiniBoxTheme.subtleFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.small, style: .continuous)
                                .strokeBorder(darkChrome ? Color.white.opacity(0.14) : MiniBoxTheme.hairline, lineWidth: 0.7)
                        )
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.right.square")
                            .font(metrics.font(11, weight: .semibold))
                        Text(label)
                            .font(metrics.font(11.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(darkChrome ? .white.opacity(0.9) : .primary)
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM - 1, style: .continuous)
                            .fill(darkChrome ? Color.white.opacity(0.09) : MiniBoxTheme.subtleFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM - 1, style: .continuous)
                            .strokeBorder(darkChrome ? Color.white.opacity(0.16) : MiniBoxTheme.hairline, lineWidth: 0.75)
                    )
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: true, vertical: false)
            .miniBoxIconLabel(name: "Enviar para outro app")
        }
    }
}
