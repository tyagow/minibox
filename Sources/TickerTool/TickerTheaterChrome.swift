import Foundation
import MiniBoxCore

/// When the Theater's reply box rests as one slim line, so the stage keeps its height.
enum TheaterComposer {
    /// Slim only on the Diretor view, while nothing in the box needs the user, and only when the
    /// decision dock above already carries the answer (or nothing is left to answer).
    static func isSlim(isDirector: Bool, decisionsInDock: Bool, canAnswer: Bool, isOpen: Bool, isBusy: Bool) -> Bool {
        isDirector && !isOpen && !isBusy && (decisionsInDock || !canAnswer)
    }

    static func prompt(sender: String, canReachSender: Bool) -> String {
        canReachSender ? "Escreva para sua IA ou para \(sender)…" : "Pergunte à sua IA sobre este relatório…"
    }
}

/// The age of a report in the Theater header: "agora", "há 12 min", "há 3 h", then the day.
enum TheaterAge {
    static func format(_ date: Date, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "agora" }
        let minutes = seconds / 60
        if minutes < 60 { return "há \(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return "há \(hours) h" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.timeZone = timeZone
        formatter.dateFormat = "dd/MM 'às' HH:mm"
        return "em " + formatter.string(from: date)
    }
}

/// What the Theater's speaker button says when the voice chosen in Ajustes › Voz could not read.
enum TheaterSpeech {
    static let help = "Ouvir a resposta"

    static func failureToast(_ reason: String) -> (title: String, subtitle: String) {
        ("A voz não leu", reason)
    }
}
