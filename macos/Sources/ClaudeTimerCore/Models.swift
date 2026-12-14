import Foundation

/// Én forbrugsgrænse (5 timer, 7 døgn, model-afgrænset uge …). Samme model som Windows-appens `UsageWindow`.
public struct UsageWindow: Equatable, Sendable {
    public let kind: String
    public let group: String
    public let utilization: Double
    public let resetsAt: Date?
    public let scopeModelName: String?

    public init(kind: String, group: String, utilization: Double, resetsAt: Date?, scopeModelName: String?) {
        self.kind = kind
        self.group = group
        self.utilization = utilization
        self.resetsAt = resetsAt
        self.scopeModelName = scopeModelName
    }

    /// Stabil identitet: flere vinduer kan dele `kind` (fx flere `weekly_scoped`), så modelnavnet indgår.
    public var key: String {
        if let model = scopeModelName, !model.isEmpty { return "\(kind)|\(model)" }
        return kind
    }
}

/// Identiteten bag et token, fra Claudes profil-endpoint (eller ChatGPT-tokenets claims).
public struct AccountIdentity: Equatable, Sendable {
    public let accountId: String
    public let email: String?
    public let displayName: String?
    public let organizationId: String?
    public let organizationName: String?

    public init(accountId: String, email: String?, displayName: String?, organizationId: String?, organizationName: String?) {
        self.accountId = accountId
        self.email = email
        self.displayName = displayName
        self.organizationId = organizationId
        self.organizationName = organizationName
    }

    /// Forbrug gælder pr. konto og organisation, så begge indgår.
    public var key: String { "\(accountId)|\(organizationId ?? "")" }
}

public enum UsageLevel: Sendable {
    case good, warning, critical

    public static let warningFrom = 50.0
    public static let criticalFrom = 80.0

    public static func of(_ utilization: Double) -> UsageLevel {
        utilization >= criticalFrom ? .critical : utilization >= warningFrom ? .warning : .good
    }
}

public struct UsageError: Error, LocalizedError, Sendable {
    public let message: String
    public let statusCode: Int?

    public init(_ message: String, statusCode: Int? = nil) {
        self.message = message
        self.statusCode = statusCode
    }

    public var isAuthError: Bool { statusCode == 401 || statusCode == 403 }
    public var errorDescription: String? { message }
}
