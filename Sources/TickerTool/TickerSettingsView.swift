import AppKit
import MiniBoxCore
import SwiftUI

@MainActor
public struct TickerSettingsView: View {
    @Bindable private var config: TickerConfigStore
    let server: TickerMCPServer
    let onLayoutChanged: () -> Void
    let onResetFloatingPosition: () -> Void
    let onRestartServer: () -> Void

    public init(
        config: TickerConfigStore = .shared,
        server: TickerMCPServer,
        onLayoutChanged: @escaping () -> Void,
        onResetFloatingPosition: @escaping () -> Void = {},
        onRestartServer: @escaping () -> Void
    ) {
        self.config = config
        self.server = server
        self.onLayoutChanged = onLayoutChanged
        self.onResetFloatingPosition = onResetFloatingPosition
        self.onRestartServer = onRestartServer
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MiniBoxTheme.spaceLG) {
                hudAppearanceSection
                mcpServerSection

                HStack {
                    Spacer()
                    MiniAppActionButton(
                        "Reset Ticker Defaults",
                        symbolName: "arrow.counterclockwise",
                        variant: .ghost,
                        size: .compact
                    ) {
                        config.resetDefaults()
                        onLayoutChanged()
                        onRestartServer()
                    }
                }
            }
            .padding(22)
        }
        .background(MiniBoxTheme.canvasBackground)
        .environment(\.miniAppAccent, TickerTheme.accent)
    }

    private var hudAppearanceSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Ticker HUD") {
                if config.hasCustomFrame {
                    MiniAppActionButton(
                        "Reset Drag Position",
                        symbolName: "arrow.uturn.backward",
                        variant: .ghost,
                        size: .compact
                    ) {
                        onResetFloatingPosition()
                    }
                }
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Appearance Theme")
                                .font(MiniBoxTheme.fontRowTitle)
                            Text(config.appearanceTheme.subtitle)
                                .font(MiniBoxTheme.fontRowSubtitle)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $config.appearanceTheme) {
                            ForEach(TickerAppearanceTheme.allCases) { theme in
                                Text(theme.displayName).tag(theme)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)
                    }

                    hairline

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("HUD Placement")
                                .font(MiniBoxTheme.fontRowTitle)
                            Text("Dock beneath menu bar, above Dock, or drag freely.")
                                .font(MiniBoxTheme.fontRowSubtitle)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: Binding(
                            get: { config.position },
                            set: { newPos in
                                config.position = newPos
                                onLayoutChanged()
                            }
                        )) {
                            ForEach(TickerPosition.allCases) { pos in
                                Text(pos.displayName).tag(pos)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 245)
                    }

                    hairline

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Bar Density")
                                .font(MiniBoxTheme.fontRowTitle)
                            Text("Strip height (\(Int(config.density.barHeight)) pt).")
                                .font(MiniBoxTheme.fontMonoCaption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: Binding(
                            get: { config.density },
                            set: { newDensity in
                                config.density = newDensity
                                onLayoutChanged()
                            }
                        )) {
                            ForEach(TickerDensity.allCases) { d in
                                Text(d.displayName).tag(d)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 245)
                    }

                    hairline

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Glass Opacity")
                                .font(MiniBoxTheme.fontRowTitle)
                            Spacer()
                            Text("\(Int(config.opacity * 100))%")
                                .font(MiniBoxTheme.fontMonoCaption)
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $config.opacity, in: 0.25...1.0, step: 0.05)
                            .tint(TickerTheme.accent)
                    }

                    hairline

                    Toggle("Automatically show HUD when an AI agent posts a new headline", isOn: $config.autoShowOnIncoming)
                        .font(MiniBoxTheme.fontRowTitle)
                }
            }
        }
    }

    private var mcpServerSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("MCP Server & External Access") {
                MiniAppActionButton(
                    "Apply & Restart",
                    symbolName: "arrow.clockwise",
                    variant: .secondary,
                    size: .compact
                ) {
                    onRestartServer()
                }
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Toggle("Enable Embedded MCP Board Server", isOn: Binding(
                            get: { config.mcpEnabled },
                            set: { val in
                                config.mcpEnabled = val
                                onRestartServer()
                            }
                        ))
                        .font(MiniBoxTheme.fontRowTitle)
                        Spacer()
                        Text(server.status.isRunning ? "ACTIVE" : "OFF")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(server.status.isRunning ? MiniBoxTheme.signalGreen : .secondary)
                    }

                    hairline

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Port")
                                .font(MiniBoxTheme.fontRowTitle)
                            Text("Endpoint: \(config.mcpEndpointURL)")
                                .font(MiniBoxTheme.fontMonoCaption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        TextField("4789", value: $config.mcpPort, format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder)
                            .font(MiniBoxTheme.fontMonoMeta)
                            .frame(width: 84)
                    }

                    hairline

                    Toggle("Allow external machines on LAN / Tailscale (bind 0.0.0.0)", isOn: Binding(
                        get: { config.allowExternalBind },
                        set: { val in
                            config.allowExternalBind = val
                            onRestartServer()
                        }
                    ))
                    .font(MiniBoxTheme.fontRowTitle)

                    Toggle("Require Authorization: Bearer token", isOn: $config.requireAuthToken)
                        .font(MiniBoxTheme.fontRowTitle)

                    if config.requireAuthToken {
                        HStack(spacing: 8) {
                            Text(config.authToken)
                                .font(MiniBoxTheme.fontMonoCaption)
                                .textSelection(.enabled)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 6).fill(MiniBoxTheme.subtleFill))
                            Spacer()
                            MiniAppActionButton("Copy", symbolName: "doc.on.doc", variant: .secondary, size: .compact) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(config.authToken, forType: .string)
                                ToastHUD.shared.show(title: "Bearer Token Copied", symbolName: "key.fill", accent: TickerTheme.accent)
                            }
                            MiniAppActionButton("Rotate", symbolName: "arrow.triangle.2.circlepath", variant: .ghost, size: .compact) {
                                config.regenerateToken()
                            }
                        }
                    }
                }
            }
        }
    }

    private var hairline: some View {
        Rectangle()
            .fill(MiniBoxTheme.hairline)
            .frame(height: 1)
    }
}
