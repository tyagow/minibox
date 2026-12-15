import AppKit
import MiniBoxCore
import SwiftUI

/// Renders a distilled `DeSlopReport` as 3 crisp studio cards:
/// Decisions Needed (Signal Vermilion/Amber), Hard Facts & Numbers (Electric Indigo),
/// and Hidden Risks & Blind Spots (Rose/Orange) — each with native selectable text and Copy.
public struct PrismDeSlopView: View {
    @Environment(\.miniboxScale) private var metrics
    public let report: DeSlopReport

    private let indigo = PrismMiniApp.indigoSRGB.color
    private let indigoNS = PrismMiniApp.indigoSRGB.nsColor

    private let vermilionAmberNS = NSColor(srgbRed: 0.93, green: 0.44, blue: 0.16, alpha: 1)

    private static let roseOrangeSRGB = MiniBoxTheme.SRGB(r: 0.95, g: 0.35, b: 0.40)
    private let roseOrange = Self.roseOrangeSRGB.color
    private let roseOrangeNS = Self.roseOrangeSRGB.nsColor

    public init(report: DeSlopReport) {
        self.report = report
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !report.tldr.isEmpty {
                tldrHeader(report.tldr)
            }

            sectionCard(
                title: "Decisions Needed",
                symbol: "signpost.right.fill",
                items: report.decisions,
                emptyLabel: "No immediate decisions required.",
                accent: MiniBoxTheme.vermilion,
                secondaryAccent: MiniBoxTheme.signalAmber,
                accentNS: vermilionAmberNS
            )

            sectionCard(
                title: "Hard Facts & Numbers",
                symbol: "chart.bar.doc.horizontal.fill",
                items: report.facts,
                emptyLabel: "No hard facts or metrics extracted.",
                accent: indigo,
                secondaryAccent: indigo.opacity(0.75),
                accentNS: indigoNS
            )

            sectionCard(
                title: "Hidden Risks & Blind Spots",
                symbol: "exclamationmark.shield.fill",
                items: report.risks,
                emptyLabel: "No hidden risks or caveats flagged.",
                accent: roseOrange,
                secondaryAccent: MiniBoxTheme.signalAmber,
                accentNS: roseOrangeNS
            )
        }
    }

    private func tldrHeader(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("DE-SLOP")
                .font(metrics.font(9.5, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill(
                        LinearGradient(
                            colors: [MiniBoxTheme.vermilion, MiniBoxTheme.signalAmber],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                )
                .padding(.top, 2)

            SelectableMarkdownView(markdown: "**\(text)**", accent: indigoNS)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.75)
        )
    }

    private func sectionCard(
        title: String,
        symbol: String,
        items: [String],
        emptyLabel: String,
        accent: Color,
        secondaryAccent: Color,
        accentNS: NSColor
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(metrics.font(11, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [accent, secondaryAccent],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                Text(title)
                    .font(metrics.font(10.5, weight: .bold))
                    .tracking(0.65)
                    .textCase(.uppercase)
                    .foregroundStyle(accent.opacity(0.96))

                Text("\(items.count)")
                    .font(metrics.font(10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.76))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(accent.opacity(0.22)))

                Spacer()

                if !items.isEmpty {
                    Button {
                        let markdown = "## \(title)\n" + items.map { "- \($0)" }.joined(separator: "\n")
                        copySection(markdown, title: "Copied \(title)")
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "doc.on.doc")
                                .font(metrics.font(9.5, weight: .semibold))
                            Text("Copy")
                                .font(metrics.font(10, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.74))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.07)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .help("Copy \(title)")
                }
            }

            if items.isEmpty {
                Text(emptyLabel)
                    .font(metrics.font(12))
                    .italic()
                    .foregroundStyle(.white.opacity(0.42))
                    .padding(.vertical, 2)
            } else {
                let bulletMarkdown = items.map { "- \($0)" }.joined(separator: "\n")
                SelectableMarkdownView(markdown: bulletMarkdown, accent: accentNS)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .fill(accent.opacity(0.085))
        )
        .overlay(alignment: .leading) {
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accent, secondaryAccent],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 3)
                .padding(.vertical, 8)
                .padding(.leading, 3)
        }
        .overlay(
            RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .strokeBorder(accent.opacity(0.26), lineWidth: 0.8)
        )
    }

    private func copySection(_ text: String, title: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        ToastHUD.shared.show(
            title: title,
            symbolName: "doc.on.clipboard.fill",
            accent: MiniBoxTheme.signalGreen
        )
    }
}
