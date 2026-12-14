import CryptoKit
import Foundation

public enum CredentialSource: String, Sendable {
    case claudeCode = "Claude Code"
    case codex = "Codex"
}

/// Et token fundet på maskinen. `token` er nil, når loginet findes, men er udløbet.
public struct FoundCredential: Sendable {
    public let source: CredentialSource
    /// Navnet på en Claude Code-kontoprofil i ~/.claude-accounts, eller nil for standardlogin.
    public let profile: String?
    public let token: String?
    /// Kendes allerede ud fra tokenet (ChatGPT); ellers hentes den fra Claudes profil-endpoint.
    public let identity: AccountIdentity?

    public var label: String {
        if let profile { return "\(source.rawValue) (\(profile))" }
        return source.rawValue
    }
}

/// Finder Claude Code- og Codex-logins. Læser kun – fornyer aldrig et token, for refresh-tokenet
/// roterer, og så ville Claude Code/Codex blive logget ud.
///
/// På macOS gemmer Claude Code loginet i nøgleringen under tjenesten "Claude Code-credentials";
/// bruges en anden konfigurationsmappe (CLAUDE_CONFIG_DIR, fx fra Multi-Account Switcher), får
/// tjenesten endelsen "-" + de første 8 hex-tegn af SHA-256 af mappens sti. Ældre installationer
/// har i stedet en .credentials.json i mappen.
public struct CredentialReader: Sendable {
    public let home: URL
    public let keychain: @Sendable (String) -> String?

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                keychain: @escaping @Sendable (String) -> String? = Keychain.readGenericPassword) {
        self.home = home
        self.keychain = keychain
    }

    public var profilesDirectory: URL { home.appendingPathComponent(".claude-accounts", isDirectory: true) }

    public func readAll(now: Date = Date()) -> [FoundCredential] {
        var found: [FoundCredential] = []

        let defaultDirectory = home.appendingPathComponent(".claude", isDirectory: true)
        if let json = keychain("Claude Code-credentials") ?? readFile(defaultDirectory.appendingPathComponent(".credentials.json")) {
            found.append(FoundCredential(source: .claudeCode, profile: nil,
                                         token: Self.parseClaudeToken(json, now: now), identity: nil))
        }

        let directories = (try? FileManager.default.contentsOfDirectory(
            at: profilesDirectory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        for directory in directories.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }) {
            guard (try? directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            // Stien bygges ud fra hjemmemappen (som CLAUDE_CONFIG_DIR), ikke ud fra den opløste sti.
            let configPath = profilesDirectory.appendingPathComponent(directory.lastPathComponent).path
            let service = "Claude Code-credentials-" + Self.configDirectoryHash(configPath)
            guard let json = keychain(service) ?? readFile(directory.appendingPathComponent(".credentials.json")) else { continue }
            found.append(FoundCredential(source: .claudeCode, profile: directory.lastPathComponent,
                                         token: Self.parseClaudeToken(json, now: now), identity: nil))
        }

        let codexHome = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".codex", isDirectory: true)
        if let json = readFile(codexHome.appendingPathComponent("auth.json")),
           let codex = Self.parseCodex(json, now: now) {
            found.append(codex)
        }

        return found
    }

    private func readFile(_ url: URL) -> String? {
        try? String(contentsOf: url, encoding: .utf8)
    }

    public static func configDirectoryHash(_ path: String) -> String {
        let digest = SHA256.hash(data: Data(path.utf8))
        return digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// Adgangstokenet fra Claude Codes login-JSON, eller nil hvis det mangler eller er udløbet.
    public static func parseClaudeToken(_ json: String, now: Date) -> String? {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any]
        else { return nil }
        if let expiresAt = (oauth["expiresAt"] as? NSNumber)?.doubleValue, expiresAt <= now.timeIntervalSince1970 * 1000 {
            return nil
        }
        guard let token = oauth["accessToken"] as? String, !token.isEmpty else { return nil }
        return token
    }

    /// ChatGPT-loginet fra Codex' auth.json. Nil hvis det mangler eller er en API-nøgle.
    public static func parseCodex(_ json: String, now: Date) -> FoundCredential? {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let accessToken = nonEmpty(tokens["access_token"])
        else { return nil }

        let access = decodeClaims(accessToken)
        let expired = (access?["exp"] as? NSNumber).map { $0.doubleValue <= now.timeIntervalSince1970 } ?? false

        let id = nonEmpty(tokens["id_token"]).flatMap(decodeClaims)
        let authClaim = "https://api.openai.com/auth"
        let auth = (id?[authClaim] as? [String: Any]) ?? (access?[authClaim] as? [String: Any])
        let workspaceId = nonEmpty(tokens["account_id"]) ?? nonEmpty(auth?["chatgpt_account_id"])
        let userId = nonEmpty(auth?["chatgpt_user_id"]) ?? nonEmpty(auth?["user_id"]) ?? nonEmpty(id?["sub"])
        let email = nonEmpty(id?["email"]) ?? nonEmpty((access?["https://api.openai.com/profile"] as? [String: Any])?["email"])
        guard userId != nil || email != nil else { return nil }

        let plan = nonEmpty((access?[authClaim] as? [String: Any])?["chatgpt_plan_type"]) ?? nonEmpty(auth?["chatgpt_plan_type"])
        let identity = AccountIdentity(
            accountId: "chatgpt:\(userId ?? email!)",
            email: email,
            displayName: nil,
            organizationId: workspaceId,
            organizationName: planName(plan))
        return FoundCredential(source: .codex, profile: nil, token: expired ? nil : accessToken, identity: identity)
    }

    static func planName(_ plan: String?) -> String {
        guard let plan, let first = plan.first else { return "ChatGPT" }
        return "ChatGPT " + first.uppercased() + plan.dropFirst()
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    /// Payload-delen af en JWT. Signaturen tjekkes ikke; tokenet bruges kun mod OpenAI selv.
    private static func decodeClaims(_ jwt: String) -> [String: Any]? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

public enum Keychain {
    /// Læser med /usr/bin/security, ligesom Claude Code selv skriver. Nøgleringens adgangsliste
    /// stoler derfor allerede på værktøjet, og macOS spørger ikke om lov hver gang.
    @Sendable public static func readGenericPassword(service: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", service, "-w"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else { return nil }
        return text
    }
}
