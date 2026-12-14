import Foundation

/// Henter forbrug og profil fra Claude og ChatGPT – samme endpoints og headere som Windows-appen.
public struct UsageClient: Sendable {
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpAdditionalHeaders = ["User-Agent": "ClaudeTimer-macOS/1.0"]
        session = URLSession(configuration: configuration)
    }

    public func claudeUsage(token: String) async throws -> [UsageWindow] {
        let data = try await get("https://api.anthropic.com/api/oauth/usage", token: token, service: "Claude",
                                 headers: ["anthropic-beta": "oauth-2025-04-20"])
        return try decode("Claude") { try UsageParsing.claudeWindows(from: data) }
    }

    public func claudeProfile(token: String) async throws -> AccountIdentity {
        let data = try await get("https://api.anthropic.com/api/oauth/profile", token: token, service: "Claude",
                                 headers: ["anthropic-beta": "oauth-2025-04-20"])
        return try decode("Claude") { try UsageParsing.claudeProfile(from: data) }
    }

    public func codexUsage(token: String, workspaceId: String?) async throws -> [UsageWindow] {
        var headers: [String: String] = [:]
        if let workspaceId, !workspaceId.isEmpty { headers["ChatGPT-Account-Id"] = workspaceId }
        let data = try await get("https://chatgpt.com/backend-api/wham/usage", token: token, service: "ChatGPT", headers: headers)
        return try decode("ChatGPT") { try UsageParsing.codexWindows(from: data) }
    }

    private func decode<T>(_ service: String, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let error as UsageError {
            throw error
        } catch {
            throw UsageError("\(service) returnerede et ukendt svarformat.")
        }
    }

    private func get(_ url: String, token: String, service: String, headers: [String: String]) async throws -> Data {
        var request = URLRequest(url: URL(string: url)!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw UsageError("\(service) svarede ikke inden for tidsfristen.")
        } catch {
            throw UsageError("\(service) kunne ikke kontaktes. Kontrollér internetforbindelsen.")
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300:
            return data
        case 401, 403:
            let message = service == "ChatGPT"
                ? "ChatGPT-loginet er udløbet. Brug Codex, så fornyes det."
                : "OAuth-tokenet er udløbet eller har ikke adgang."
            throw UsageError(message, statusCode: status)
        case 429:
            throw UsageError("For mange forespørgsler til \(service). Prøv igen om lidt.", statusCode: status)
        default:
            throw UsageError("\(service) returnerede HTTP \(status).", statusCode: status)
        }
    }
}
