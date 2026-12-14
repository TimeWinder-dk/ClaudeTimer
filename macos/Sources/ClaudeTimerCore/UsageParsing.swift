import Foundation

/// Fortolker svarene fra Claudes og ChatGPTs usage-endpoints. Ren funktion, så den kan testes.
public enum UsageParsing {
    // MARK: Claude

    private struct ClaudeResponse: Decodable {
        struct Window: Decodable {
            let utilization: Double?
            let resets_at: String?
        }

        struct Limit: Decodable {
            struct Scope: Decodable {
                struct Model: Decodable { let display_name: String? }
                let model: Model?
            }

            let kind: String?
            let group: String?
            let percent: Double?
            let resets_at: String?
            let scope: Scope?
        }

        let five_hour: Window?
        let seven_day: Window?
        let limits: [Limit?]?
    }

    public static func claudeWindows(from data: Data) throws -> [UsageWindow] {
        let response = try JSONDecoder().decode(ClaudeResponse.self, from: data)

        // Foretræk den moderne limits-liste, så nye grænser dukker op uden kodeændringer.
        let modern: [UsageWindow] = (response.limits ?? []).compactMap { limit in
            guard let limit, let kind = limit.kind, !kind.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return UsageWindow(
                kind: kind,
                group: limit.group ?? kind,
                utilization: limit.percent ?? 0,
                resetsAt: parseDate(limit.resets_at),
                scopeModelName: limit.scope?.model?.display_name)
        }
        if !modern.isEmpty { return modern }

        // Fallback for ældre svar uden limits-array.
        var legacy: [UsageWindow] = []
        if let window = response.five_hour {
            legacy.append(UsageWindow(kind: "session", group: "session", utilization: window.utilization ?? 0,
                                      resetsAt: parseDate(window.resets_at), scopeModelName: nil))
        }
        if let window = response.seven_day {
            legacy.append(UsageWindow(kind: "weekly_all", group: "weekly", utilization: window.utilization ?? 0,
                                      resetsAt: parseDate(window.resets_at), scopeModelName: nil))
        }
        return legacy
    }

    private struct ProfileResponse: Decodable {
        struct Account: Decodable {
            let uuid: String?
            let email: String?
            let display_name: String?
            let full_name: String?
        }

        struct Organization: Decodable {
            let uuid: String?
            let name: String?
        }

        let account: Account?
        let organization: Organization?
    }

    public static func claudeProfile(from data: Data) throws -> AccountIdentity {
        let response = try JSONDecoder().decode(ProfileResponse.self, from: data)
        guard let id = response.account?.uuid, !id.isEmpty else {
            throw UsageError("Claude returnerede en profil uden konto.")
        }
        return AccountIdentity(
            accountId: id,
            email: response.account?.email,
            displayName: response.account?.display_name ?? response.account?.full_name,
            organizationId: response.organization?.uuid,
            organizationName: response.organization?.name)
    }

    // MARK: ChatGPT / Codex

    private struct CodexResponse: Decodable {
        struct RateLimit: Decodable {
            let primary_window: Window?
            let secondary_window: Window?
        }

        struct Window: Decodable {
            let used_percent: Double?
            let limit_window_seconds: Int64?
            let reset_at: Int64?
        }

        let rate_limit: RateLimit?
    }

    public static func codexWindows(from data: Data) throws -> [UsageWindow] {
        let response = try JSONDecoder().decode(CodexResponse.self, from: data)
        return [response.rate_limit?.primary_window, response.rate_limit?.secondary_window].compactMap { window in
            guard let window else { return nil }
            let (kind, group) = classify(window.limit_window_seconds)
            return UsageWindow(
                kind: kind,
                group: group,
                utilization: window.used_percent ?? 0,
                resetsAt: window.reset_at.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                scopeModelName: nil)
        }
    }

    /// De kendte længder får samme typer som Claudes grænser, så overskrifter og prognose genbruges.
    static func classify(_ seconds: Int64?) -> (String, String) {
        guard let seconds else { return ("limit", "other") }
        switch seconds {
        case 18_000: return ("session", "session")
        case 604_800: return ("weekly_all", "weekly")
        case let other where other % 86_400 == 0: return ("limit_\(other / 86_400)d", "other")
        default: return ("limit_\(Int((Double(seconds) / 3600).rounded()))h", "other")
        }
    }

    // MARK: Datoer

    /// ISO 8601 med vilkårligt mange decimaler på sekunderne (API'et sender op til mikrosekunder).
    public static func parseDate(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }

        // Fjern decimalerne og læg dem til bagefter.
        guard let regex = try? NSRegularExpression(pattern: #"\.(\d+)"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text),
              let digitsRange = Range(match.range(at: 1), in: text)
        else { return nil }
        var stripped = text
        stripped.removeSubrange(range)
        guard let whole = formatter.date(from: stripped) else { return nil }
        let fraction = Double("0." + text[digitsRange]) ?? 0
        return whole.addingTimeInterval(fraction)
    }
}
