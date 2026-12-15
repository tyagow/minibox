import MiniBoxCore
import SwiftUI

// MARK: - W16Z: origin and brief first on the Teatro stage

/// What the Teatro says first about the item on stage (W16Z). Tiago (2026-12-15): "não tenho contexto de quem mandou da
/// onde veio … eu abro e é um wall de texto desconectado". The stage opens on who sent it, from where and when, the
/// item's title and the W16X 60-word brief; the five Roteiro questions come after. Pure, so tests read it without a window.
struct TickerTheaterOpening: Equatable, Sendable {
    /// "Agente Exemplo · T3 Code · Projeto Horta · há 12 min", or "Origem desconhecida · agora".
    let origin: TickerOriginLine
    /// The item's own title, without Markdown.
    let title: String
    /// Step 1 of W16X: at most 60 words.
    let brief: TickerReadingBrief

    /// The words the top bar shows: the full origin line, "Teatro" in front.
    var barText: String { "Teatro · " + origin.text }
    /// The window's title (the Dock and Mission Control): who and where, without the time that ages.
    var windowTitle: String { "Teatro · " + origin.source }

    /// The item that leaves lifts and fades; the next one settles in from slightly smaller. Reduce Motion: fade only.
    static func swap(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.98)),
                           removal: .opacity.combined(with: .offset(y: -24)))
    }

    static func make(for item: TickerItem, title: String? = nil, reading: MiniBoxReading?, digest: TickerReportDigest?,
                     now: Date = Date(), calendar: Calendar = .current) -> TickerTheaterOpening {
        let clean = TickerReadingBrief.clean(title ?? item.text)
        return TickerTheaterOpening(origin: TickerCardOrigin.originLine(for: item, now: now, calendar: calendar),
                                    title: clean.isEmpty ? "Mensagem sem título" : clean,
                                    brief: TickerReadingBrief.make(for: item, reading: reading, digest: digest))
    }
}

extension TickerHUDController {
    /// The opening of `item` from this Radar's private reading and digest, as the opened card shows it (W16X).
    func theaterOpening(_ item: TickerItem, now: Date = Date()) -> TickerTheaterOpening {
        TickerTheaterOpening.make(for: item, title: engine.cleanLayer1Title(for: item, followsThread: false),
                                  reading: reader.reading(for: item), digest: reader.digest(for: item), now: now)
    }
}

/// How the Diretor's stage card places the brief and the current question. A tall stage stacks them; a short and wide
/// one (1024 × 700 at text 1.44) sets them side by side, so the question's answer stays in sight.
enum TheaterStageArrangement: Equatable, Sendable {
    case stacked, sideBySide

    /// Below this stage height (points at text 1.0) the brief and the question share one row.
    static let sideBySideBelow: CGFloat = 560
    /// …when each half keeps at least this width (points at text 1.0).
    static let minimumHalf: CGFloat = 270

    static func choose(width: CGFloat, height: CGFloat, text: CGFloat) -> Self {
        let scale = max(1, text)
        let short = height / scale < sideBySideBelow
        let wide = width / scale >= 2 * minimumHalf
        return short && wide ? .sideBySide : .stacked
    }
}

// MARK: - Views

/// The stage's first lines: who sent it, from where and when, then the item's title.
struct TickerTheaterStageHeader: View {
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(4)) {
            HStack(spacing: metrics.space(6)) {
                Image(systemName: "person.crop.circle").font(metrics.iconFont(13, weight: .semibold))
                    .foregroundStyle(RadarGlass.secondary).accessibilityHidden(true)
                TickerCardOriginView(item: item, size: 14, color: RadarGlass.secondary)
            }
            Text(title)
                .font(metrics.font(20, weight: .semibold)).foregroundStyle(RadarGlass.primary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .theaterLayer(TheaterLayer.origin)
    }
}

/// The header and the W16X brief together: the top of every stage that reads an item (decision sheets, local
/// prototypes and the Diretor).
struct TickerTheaterBriefBlock: View {
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let opening: TickerTheaterOpening

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(12)) {
            TickerTheaterStageHeader(item: item, title: opening.title)
            TickerReadingBriefView(brief: opening.brief)
                .theaterLayer(TheaterLayer.brief)
        }
    }
}

/// The brief in two lines over a visual review, where the picture needs the room: what happened, what it needs.
struct TickerTheaterBriefStrip: View {
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let opening: TickerTheaterOpening

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(4)) {
            TickerCardOriginView(item: item, size: 13, color: RadarGlass.secondary)
            (Text(opening.brief.happened).foregroundStyle(RadarGlass.primary)
                + Text("  ·  " + opening.brief.needs)
                .foregroundStyle(opening.brief.needsAction ? RadarGlass.amber : RadarGlass.secondary))
                .font(metrics.font(15, weight: .medium))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .theaterLayer(TheaterLayer.brief)
    }
}
