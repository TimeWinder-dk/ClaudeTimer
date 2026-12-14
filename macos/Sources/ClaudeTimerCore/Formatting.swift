import Foundation

/// Overskrifter, nedtællinger og prognoser – en direkte oversættelse af Windows-appens
/// `UsageWindowLabels` og `UsageCardViewModel`, så begge udgaver viser det samme.
public enum Labels {
    static let danish = Locale(identifier: "da_DK")

    public static func eyebrow(_ window: UsageWindow) -> String {
        switch window.group {
        case "session":
            return "AKTUEL SESSION"
        case "weekly":
            if let model = window.scopeModelName, !model.isEmpty {
                return "UGENTLIG · \(model.uppercased(with: danish))"
            }
            return "UGENTLIG GRÆNSE"
        default:
            return humanize(window.kind).uppercased(with: danish)
        }
    }

    public static func title(_ window: UsageWindow) -> String {
        switch window.kind {
        case "session": return "5 timer"
        case "weekly_all": return "7 døgn"
        case "weekly_scoped":
            if let model = window.scopeModelName, !model.isEmpty { return "\(model) · 7 døgn" }
            return "7 døgn (afgrænset)"
        default: return humanize(window.kind)
        }
    }

    /// Kort navn til menulinjen, fx "5t" eller "Uge".
    public static func shortTitle(_ window: UsageWindow) -> String {
        switch window.kind {
        case "session": return "5t"
        case "weekly_all": return "Uge"
        case "weekly_scoped":
            if let model = window.scopeModelName, !model.isEmpty { return model }
            return "Uge*"
        default: return humanize(window.kind)
        }
    }

    /// Vinduets længde til prognosen. Ukendte grænsetyper får ingen.
    public static func windowLength(_ window: UsageWindow) -> TimeInterval? {
        switch window.kind {
        case "session": return 5 * 3600
        case "weekly_all", "weekly_scoped": return 7 * 86_400
        default: return nil
        }
    }

    static func humanize(_ kind: String) -> String {
        let trimmed = kind.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first else { return "Grænse" }
        return String(first).uppercased(with: danish) + trimmed.dropFirst().replacingOccurrences(of: "_", with: " ")
    }

    public static func percentage(_ utilization: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = danish
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        return "\(formatter.string(from: NSNumber(value: utilization)) ?? "\(utilization)") %"
    }

    public static func localResetTime(_ date: Date?) -> String {
        guard let date else { return "Intet nulstillingstidspunkt" }
        let formatter = DateFormatter()
        formatter.locale = danish
        formatter.dateFormat = "EEEE d. MMMM · HH:mm:ss"
        return formatter.string(from: date)
    }

    public static func countdown(until reset: Date?, now: Date) -> String {
        guard let reset else { return "—" }
        let remaining = Int(reset.timeIntervalSince(now))
        guard remaining > 0 else { return "00:00:00" }
        let days = remaining / 86_400
        let hours = (remaining % 86_400) / 3600
        let minutes = (remaining % 3600) / 60
        let seconds = remaining % 60
        if days >= 1 {
            return String(format: "%dd %02d:%02d:%02d", days, hours, minutes, seconds)
        }
        return String(format: "%02d:%02d:%02d", remaining / 3600, minutes, seconds)
    }

    /// Kompakt nedtælling til menulinjen, fx "1t12m" eller "3d4t".
    public static func compactCountdown(until reset: Date?, now: Date) -> String {
        guard let reset else { return "—" }
        let remaining = reset.timeIntervalSince(now)
        guard remaining > 0 else { return "0m" }
        let total = Int(remaining)
        if remaining >= 86_400 { return "\(total / 86_400)d\((total % 86_400) / 3600)t" }
        if remaining >= 3600 { return String(format: "%dt%02dm", total / 3600, (total % 3600) / 60) }
        return "\(max(1, Int((remaining / 60).rounded(.up))))m"
    }
}

public enum Forecast {
    /// Lineær fremskrivning til nulstilling ud fra den tid, der er gået af vinduet. Nil for tidligt
    /// i vinduet (første 5 %, mindst 10 min), under 1 % forbrug eller uden kendt vindueslængde.
    public static func projected(utilization: Double, resetsAt: Date?, windowLength: TimeInterval?, now: Date) -> Double? {
        if utilization >= 100 { return utilization }
        guard let reset = resetsAt, let length = windowLength, reset > now else { return nil }
        let elapsed = length - reset.timeIntervalSince(now)
        let minimumElapsed = max(length / 20, 600)
        guard elapsed >= minimumElapsed, utilization >= 1 else { return nil }
        return utilization * (length / elapsed)
    }

    /// Holder tempoet til nulstilling, eller hvornår rammes 100 %?
    public static func pace(utilization: Double, resetsAt: Date?, windowLength: TimeInterval?, now: Date,
                            calendar: Calendar = .current) -> (text: String, warning: Bool) {
        if utilization >= 100 { return ("Grænsen er nået", true) }
        guard let projected = projected(utilization: utilization, resetsAt: resetsAt, windowLength: windowLength, now: now),
              let reset = resetsAt, let length = windowLength
        else { return ("", false) }

        if projected < 100 {
            return ("Prognose ved nulstilling: \(Int(projected.rounded())) %", false)
        }

        let elapsed = length - reset.timeIntervalSince(now)
        let hitsLimitAt = now.addingTimeInterval(elapsed * ((100 - utilization) / utilization))
        let formatter = DateFormatter()
        formatter.locale = Labels.danish
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = calendar.isDate(hitsLimitAt, inSameDayAs: now) ? "'kl.' HH:mm" : "EEE 'kl.' HH:mm"
        return ("Med dette tempo: 100 % \(formatter.string(from: hitsLimitAt))", true)
    }
}
