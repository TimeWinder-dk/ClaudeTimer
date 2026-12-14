import ClaudeTimerCore
import Foundation

// Fejlsøgning: viser hvilke logins ClaudeTimer finder, og forbruget for hvert. Skriver aldrig tokens ud.
let client = UsageClient()
let found = CredentialReader().readAll()
if found.isEmpty { print("Ingen logins fundet.") }
for credential in found {
    guard let token = credential.token else {
        print("\(credential.label): login udløbet")
        continue
    }
    do {
        let identity: AccountIdentity
        if let known = credential.identity {
            identity = known
        } else {
            identity = try await client.claudeProfile(token: token)
        }
        let windows = credential.source == .codex
            ? try await client.codexUsage(token: token, workspaceId: identity.organizationId)
            : try await client.claudeUsage(token: token)
        print("\(credential.label): \(identity.email ?? identity.accountId) · \(identity.organizationName ?? "-")")
        for window in windows {
            print("  \(Labels.title(window)): \(Labels.percentage(window.utilization)) · nulstilles \(Labels.localResetTime(window.resetsAt))")
        }
    } catch {
        print("\(credential.label): \(error.localizedDescription)")
    }
}
