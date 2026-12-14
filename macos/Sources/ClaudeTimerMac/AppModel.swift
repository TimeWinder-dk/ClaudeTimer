import ClaudeTimerCore
import Foundation
import Observation
import ServiceManagement

/// En konto (Claude eller ChatGPT) med de logins, der hører til den, og det senest hentede forbrug.
struct AccountState: Identifiable {
    let id: String
    var identity: AccountIdentity?
    var credentials: [FoundCredential]
    var displayName = ""
    var shortName = ""
    var subtitle = ""
    var windows: [UsageWindow] = []
    var errorText: String?
    var lastUpdated: Date?
    var hasData = false

    var isChatGpt: Bool { credentials.contains { $0.source == .codex } }
}

@MainActor
@Observable
final class AppModel {
    private static let refreshInterval: TimeInterval = 5 * 60
    private static let selectedAccountKey = "selectedAccount"

    private(set) var accounts: [AccountState] = []
    private(set) var expiredLogins: [String] = []
    private(set) var now = Date()
    private(set) var isRefreshing = false
    private(set) var statusText = "Henter forbrug…"
    private(set) var launchAtLoginError: String?

    var selectedAccountId: String? {
        didSet { UserDefaults.standard.set(selectedAccountId, forKey: Self.selectedAccountKey) }
    }

    private let client = UsageClient()
    private let reader = CredentialReader()
    private var identityCache: [String: AccountIdentity] = [:]
    private var lastRefresh = Date.distantPast
    private var handledBoundaries: Set<Date> = []
    private var loop: Task<Void, Never>?

    init() {
        selectedAccountId = UserDefaults.standard.string(forKey: Self.selectedAccountKey)
        loop = Task { [weak self] in
            await self?.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                await self?.tick()
            }
        }
    }

    var selectedAccount: AccountState? {
        accounts.first { $0.id == selectedAccountId } ?? accounts.first
    }

    // MARK: Menulinje

    /// Kort tekst til menulinjen, fx "42% · 3t12m", for den valgte kontos første grænse.
    var menuBarText: String {
        guard let account = selectedAccount, let window = account.windows.first else {
            return accounts.isEmpty ? "" : "—"
        }
        let percent = "\(Int(window.utilization.rounded()))%"
        guard window.resetsAt != nil else { return percent }
        return "\(percent) · \(Labels.compactCountdown(until: window.resetsAt, now: now))"
    }

    var menuBarLevel: UsageLevel {
        UsageLevel.of(selectedAccount?.windows.map(\.utilization).max() ?? 0)
    }

    // MARK: Opdatering

    private func tick() async {
        now = Date()
        if now.timeIntervalSince(lastRefresh) >= Self.refreshInterval {
            await refresh()
            return
        }

        // Ved et passeret resets_at hentes det nye vindue efter få sekunder.
        let passed = accounts.flatMap(\.windows).compactMap(\.resetsAt).filter { $0.addingTimeInterval(5) <= now }
        if let boundary = passed.max(), !handledBoundaries.contains(boundary) {
            handledBoundaries.insert(boundary)
            await refresh()
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        lastRefresh = Date()
        defer {
            isRefreshing = false
            now = Date()
        }

        let reader = self.reader
        let found = await Task.detached { reader.readAll() }.value
        await discover(found)

        for index in accounts.indices {
            await refreshAccount(at: index)
        }

        if accounts.isEmpty {
            statusText = expiredLogins.isEmpty
                ? "Ingen konti fundet. Log ind i Claude Code (claude) eller Codex."
                : "Alle logins er udløbet. Brug Claude Code, så fornyes de."
        } else {
            statusText = "Opdateret \(Date().formatted(date: .omitted, time: .standard))"
        }
    }

    private func discover(_ found: [FoundCredential]) async {
        var groups: [(key: String, identity: AccountIdentity?, credentials: [FoundCredential])] = []
        var expired: [String] = []

        for credential in found {
            guard let token = credential.token else {
                expired.append(credential.label)
                continue
            }
            let identity = await identity(for: credential, token: token)
            let key = identity?.key ?? "source:\(credential.label)"
            if let index = groups.firstIndex(where: { $0.key == key }) {
                groups[index].credentials.append(credential)
            } else {
                groups.append((key, identity, [credential]))
            }
        }

        accounts = groups.map { group in
            var account = accounts.first { $0.id == group.key } ?? AccountState(id: group.key, identity: nil, credentials: [])
            account.identity = group.identity
            account.credentials = group.credentials
            return account
        }
        Self.applyNames(&accounts)
        expiredLogins = expired
    }

    private func identity(for credential: FoundCredential, token: String) async -> AccountIdentity? {
        if let identity = credential.identity { return identity }
        if let cached = identityCache[token] { return cached }
        guard let identity = try? await client.claudeProfile(token: token) else { return nil }
        identityCache[token] = identity
        return identity
    }

    private func refreshAccount(at index: Int) async {
        let account = accounts[index]
        var lastError: UsageError?
        for credential in account.credentials {
            guard let token = credential.token else { continue }
            do {
                let windows = credential.source == .codex
                    ? try await client.codexUsage(token: token, workspaceId: credential.identity?.organizationId)
                    : try await client.claudeUsage(token: token)
                guard accounts.indices.contains(index), accounts[index].id == account.id else { return }
                accounts[index].windows = windows
                accounts[index].hasData = !windows.isEmpty
                accounts[index].errorText = windows.isEmpty ? "Ingen forbrugsgrænser fundet." : nil
                accounts[index].lastUpdated = Date()
                return
            } catch let error as UsageError {
                lastError = error
                // Prøv kontoens næste login, hvis dette token er afvist.
                if !error.isAuthError { break }
            } catch {
                lastError = UsageError(error.localizedDescription)
                break
            }
        }
        guard accounts.indices.contains(index), accounts[index].id == account.id else { return }
        accounts[index].errorText = lastError?.message
    }

    /// Samme navngivning som Windows-appen: e-mail, og organisationen når samme e-mail optræder flere gange.
    static func applyNames(_ accounts: inout [AccountState]) {
        let emails = accounts.compactMap { $0.identity?.email?.lowercased() }
        let duplicates = Set(emails.filter { email in emails.filter { $0 == email }.count > 1 })

        for index in accounts.indices {
            let account = accounts[index]
            var labels: [String] = []
            for label in account.credentials.map(\.label) where !labels.contains(label) { labels.append(label) }
            let sources = labels.joined(separator: ", ")

            guard let identity = account.identity,
                  let email = identity.email ?? identity.displayName ?? Optional(identity.accountId)
            else {
                accounts[index].displayName = sources
                accounts[index].shortName = sources
                accounts[index].subtitle = "konto ukendt"
                continue
            }

            let isDuplicate = account.isChatGpt || duplicates.contains(identity.email?.lowercased() ?? "")
            let organization = identity.organizationName.flatMap { $0.isEmpty ? nil : $0 }
            accounts[index].displayName = isDuplicate && organization != nil ? "\(email) · \(organization!)" : email
            accounts[index].shortName = account.isChatGpt
                ? "ChatGPT"
                : isDuplicate && organization != nil ? organization! : String(email.split(separator: "@").first ?? Substring(email))
            accounts[index].subtitle = !account.isChatGpt && organization != nil ? "\(organization!) · \(sources)" : sources
        }
    }

    // MARK: Start ved login

    private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = "Kunne ikke ændre start ved login: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
