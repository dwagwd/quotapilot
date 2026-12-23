import Foundation

/// Sanitized snapshots, never credentials, transcripts, or context-window percentages.
public struct ProviderSnapshot: Codable {
    public let provider: String
    public let account: String
    public let updatedAt: Double
    public let limits: LimitsResponse
    public var quotaSchemaVersion: Int? = nil

    public static let antigravityQuotaSchema = 2

    public var routingVerified: Bool {
        provider != "antigravity" || quotaSchemaVersion == Self.antigravityQuotaSchema
    }

    public func windows() -> [WindowItem] {
        limits.windows().map { item in
            // The bridge file may have been written by a collector from before the rename to Grok Build.
            var observation = WindowItem(id: item.id, name: AgentCatalog.currentWindowName(item.name, windowID: item.id), window: item.window,
                                         planType: item.planType, limitReached: item.limitReached, isEstimate: item.isEstimate)
            observation.observedAt = updatedAt
            observation.bridgeRoutingVerified = routingVerified
            return observation
        }
    }

    public func isValid(now: Double, expectedProvider: String) -> Bool {
        provider == expectedProvider && ["claude", "antigravity", "cursor"].contains(provider)
        && !account.isEmpty && account.count <= 128
        && updatedAt.isFinite && updatedAt <= now + 5 && updatedAt >= now - 31 * 86400
        && (limits.rateLimitsByLimitId?.count ?? 0) <= 32
        && limits.windows().count <= 32
        && limits.windows().allSatisfy { $0.id.count <= 200 && $0.name.count <= 200 }
    }
}
