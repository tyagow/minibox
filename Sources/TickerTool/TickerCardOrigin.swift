import Foundation
import MiniBoxCore
import SwiftUI

/// "Quem · de onde · quando" for one card (W16X). Tiago (2026-12-15): "não tenho contexto de quem mandou da onde
/// veio". Every card, side card and opened reading says it in the same words, built here and nowhere else.
/// Missing parts are left out, never shown as an empty slot.
struct TickerOriginLine: Equatable, Sendable {
    /// The agent's display name ("Agente Exemplo"), or nil when the card has none.
    let who: String?
    /// The app first, then the project or channel: ["T3 Code", "Projeto Horta"].
    let place: [String]
    /// "agora", "há 12 min", "há 3 h", "ontem 18:40", "12/12 09:05".
    let when: String

    static let unknown = "Origem desconhecida"

    /// One line: "Agente Exemplo · T3 Code · Projeto Horta · há 12 min".
    var text: String {
        let parts = ([who].compactMap { $0 } + place)
        return (parts.isEmpty ? [Self.unknown] : parts).joined(separator: " · ") + " · " + when
    }

    /// The line and its shorter forms, longest first, for a narrow place: whole parts leave, never half a word.
    /// Full; then without the app when a project remains; then the agent (or the project) and the time.
    var variants: [String] {
        var forms = [text]
        if place.count > 1 {
            forms.append((([who].compactMap { $0 } + place.dropFirst()) + [when]).joined(separator: " · "))
        }
        forms.append([who ?? place.last ?? Self.unknown, when].joined(separator: " · "))
        var seen = Set<String>()
        return forms.filter { seen.insert($0).inserted }
    }

    /// The line without the time, for a place that shows the time on its own.
    var source: String {
        let parts = ([who].compactMap { $0 } + place)
        return parts.isEmpty ? Self.unknown : parts.joined(separator: " · ")
    }

    /// What VoiceOver reads: "De Agente Exemplo, T3 Code, Projeto Horta, há 12 min".
    var spoken: String {
        let parts = ([who].compactMap { $0 } + place)
        return (parts.isEmpty ? Self.unknown : "De " + parts.joined(separator: ", ")) + ", " + when
    }
}

enum TickerCardOrigin {
    /// Channels every sender gets by default: they name no project, so the line leaves them out.
    static let genericChannels: Set<String> = ["general", "news", "geral", "default", "radar", "ticker"]
    /// Sender names that mean "nobody said": the item's fallbacks when the post had no source.
    static let anonymousSources: Set<String> = ["board", ""]

    /// Builds the origin line of `item` at `now`. Pure: the same card and clock give the same words.
    static func originLine(for item: TickerItem, now: Date = Date(), calendar: Calendar = .current) -> TickerOriginLine {
        let pieces = item.source.split(separator: "·", omittingEmptySubsequences: true)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
        let head = pieces.first
        let who = head.flatMap { anonymousSources.contains($0.lowercased()) ? nil : $0 }
        var place: [String] = []
        func add(_ value: String?) {
            guard let value, !value.isEmpty,
                  !place.contains(where: { fold($0) == fold(value) }), fold(value) != fold(who ?? "") else { return }
            place.append(value)
        }
        add(appName(item))
        // The sender's own words after "·" name the project best ("Codex · minibox").
        for piece in pieces.dropFirst().prefix(2) { add(piece) }
        if !genericChannels.contains(item.channel) { add(channelName(item.channel)) }
        return TickerOriginLine(who: who, place: place, when: relativeTime(item.updatedAt, now: now, calendar: calendar))
    }

    /// The app the card came from, from the MCP origin, the stream or the feed. Nil when nothing says.
    static func appName(_ item: TickerItem) -> String? {
        if let origin = item.origin {
            switch origin.app {
            case "t3code": return "T3 Code"
            case "claude", "claude-code", "claudecode": return "Claude Code"
            case "codex": return "Codex"
            case "cursor": return "Cursor"
            default:
                if let host = origin.link.host, !host.isEmpty {
                    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                }
                return origin.app
            }
        }
        if item.streamID != nil { return "Stream remoto" }
        if item.dedupeKey?.hasPrefix("feed:") == true { return "Feed" }
        return nil
    }

    /// "projeto-horta" → "Projeto horta": a channel is stored in kebab case; the line reads it as words.
    static func channelName(_ channel: String) -> String {
        let words = channel.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let first = words.first else { return "" }
        return first.uppercased() + words.dropFirst()
    }

    /// Plain Portuguese age: "agora", "há 12 min", "há 3 h", "ontem 18:40", then "12/12 09:05".
    static func relativeTime(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "agora" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "há \(minutes) min" }
        let clock = String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
        if calendar.isDate(date, inSameDayAs: now) { return "há \(minutes / 60) h" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "ontem " + clock
        }
        return String(format: "%02d/%02d ", calendar.component(.day, from: date), calendar.component(.month, from: date)) + clock
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }
}

/// The origin line as a view, for the Foco front card, the side cards and the opened reading. Teatro can adopt it as
/// is (W16X): it reads only the item and the clock. The time refreshes every 30 s without moving anything.
struct TickerCardOriginView: View {
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    var size: CGFloat = 13
    var color: Color = RadarGlass.secondary
    /// Words after the time, such as "· nova" or "· lendo…", kept on the same line.
    var trailing: Text? = nil

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let line = TickerCardOrigin.originLine(for: item, now: context.date)
            ViewThatFits(in: .horizontal) {
                ForEach(line.variants, id: \.self) { form in label(form).fixedSize() }
                label(line.variants.last ?? line.text)
            }
            .font(metrics.font(size, weight: .medium))
            .foregroundStyle(color)
            .lineLimit(1).truncationMode(.tail)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(line.spoken)
            .help(line.text)
        }
    }

    private func label(_ form: String) -> Text {
        let base = Text(verbatim: form)
        if let trailing { return Text("\(base)\(trailing)") }
        return base
    }
}
