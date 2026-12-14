import Foundation
import Testing
@testable import ClaudeTimerCore

@Suite struct ParsingTests {
    @Test func modernLimitsWin() throws {
        let json = """
        {"five_hour":{"utilization":1,"resets_at":"2026-12-14T15:00:00+00:00"},
         "limits":[
           {"kind":"session","group":"session","percent":42.5,"resets_at":"2026-12-14T15:00:00.123456+00:00"},
           {"kind":"weekly_scoped","group":"weekly","percent":10,"resets_at":null,"scope":{"model":{"display_name":"Fable"}}},
           null, {"kind":""}
         ]}
        """
        let windows = try UsageParsing.claudeWindows(from: Data(json.utf8))
        #expect(windows.count == 2)
        #expect(windows[0].utilization == 42.5)
        #expect(windows[0].resetsAt != nil)
        #expect(windows[1].key == "weekly_scoped|Fable")
        #expect(Labels.title(windows[1]) == "Fable · 7 døgn")
        #expect(Labels.eyebrow(windows[1]) == "UGENTLIG · FABLE")
    }

    @Test func legacyFallback() throws {
        let json = #"{"five_hour":{"utilization":12,"resets_at":"2026-12-14T15:00:00Z"},"seven_day":{"utilization":30}}"#
        let windows = try UsageParsing.claudeWindows(from: Data(json.utf8))
        #expect(windows.map(\.kind) == ["session", "weekly_all"])
    }

    @Test func codexWindowsAreClassifiedByLength() throws {
        let json = #"{"rate_limit":{"primary_window":{"used_percent":5,"limit_window_seconds":18000,"reset_at":1765720800},"secondary_window":{"used_percent":20,"limit_window_seconds":604800}}}"#
        let windows = try UsageParsing.codexWindows(from: Data(json.utf8))
        #expect(windows.map(\.kind) == ["session", "weekly_all"])
        #expect(windows[0].resetsAt == Date(timeIntervalSince1970: 1_765_720_800))
    }

    @Test func fractionalSecondsAreParsed() {
        let date = UsageParsing.parseDate("2026-12-14T15:00:00.5+00:00")
        #expect(date == UsageParsing.parseDate("2026-12-14T15:00:00Z")!.addingTimeInterval(0.5))
    }
}

@Suite struct CredentialTests {
    @Test func keychainServiceSuffixIsPathHash() {
        #expect(CredentialReader.configDirectoryHash("/Users/test/.claude-accounts/atp").count == 8)
    }

    @Test func expiredClaudeTokenIsIgnored() {
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(CredentialReader.parseClaudeToken(#"{"claudeAiOauth":{"accessToken":"a","expiresAt":999000}}"#, now: now) == nil)
        #expect(CredentialReader.parseClaudeToken(#"{"claudeAiOauth":{"accessToken":"a","expiresAt":1001000}}"#, now: now) == "a")
        #expect(CredentialReader.parseClaudeToken("ikke json", now: now) == nil)
    }

    @Test func readsProfilesFromKeychainAndFiles() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let profile = home.appendingPathComponent(".claude-accounts/arbejde")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }

        let service = "Claude Code-credentials-" + CredentialReader.configDirectoryHash(profile.path)
        let future = (Date().timeIntervalSince1970 + 3600) * 1000
        let reader = CredentialReader(home: home) { name in
            switch name {
            case "Claude Code-credentials": #"{"claudeAiOauth":{"accessToken":"main","expiresAt":\#(future)}}"#
            case service: #"{"claudeAiOauth":{"accessToken":"work","expiresAt":\#(future)}}"#
            default: nil
            }
        }
        let found = reader.readAll()
        #expect(found.map(\.token) == ["main", "work"])
        #expect(found[1].profile == "arbejde")
    }

    @Test func planName() {
        #expect(CredentialReader.planName("team") == "ChatGPT Team")
        #expect(CredentialReader.planName(nil) == "ChatGPT")
    }
}

@Suite struct ForecastTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func noForecastEarlyInWindow() {
        let reset = now.addingTimeInterval(5 * 3600 - 300) // 5 min inde i vinduet
        #expect(Forecast.projected(utilization: 10, resetsAt: reset, windowLength: 5 * 3600, now: now) == nil)
    }

    @Test func projectsLinearly() {
        let reset = now.addingTimeInterval(2.5 * 3600) // halvvejs
        #expect(Forecast.projected(utilization: 30, resetsAt: reset, windowLength: 5 * 3600, now: now) == 60)
        #expect(Forecast.pace(utilization: 30, resetsAt: reset, windowLength: 5 * 3600, now: now).text
            == "Prognose ved nulstilling: 60 %")
    }

    @Test func warnsWhenLimitWillBeHit() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let reset = now.addingTimeInterval(2.5 * 3600)
        let pace = Forecast.pace(utilization: 80, resetsAt: reset, windowLength: 5 * 3600, now: now, calendar: calendar)
        #expect(pace.warning)
        #expect(pace.text.hasPrefix("Med dette tempo: 100 %"))
        #expect(Forecast.pace(utilization: 100, resetsAt: reset, windowLength: 5 * 3600, now: now).text == "Grænsen er nået")
    }

    @Test func countdowns() {
        #expect(Labels.countdown(until: now.addingTimeInterval(3 * 86_400 + 3661), now: now) == "3d 01:01:01")
        #expect(Labels.countdown(until: now.addingTimeInterval(4321), now: now) == "01:12:01")
        #expect(Labels.compactCountdown(until: now.addingTimeInterval(4321), now: now) == "1t12m")
        #expect(Labels.compactCountdown(until: now.addingTimeInterval(30), now: now) == "1m")
        #expect(Labels.percentage(42.5) == "42,5 %")
    }
}
