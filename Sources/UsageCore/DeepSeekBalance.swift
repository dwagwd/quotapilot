import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// DeepSeek's prepaid API balance (`GET https://api.deepseek.com/user/balance`). DeepSeek has no plan quota
/// or reset window, so the balance is shown as an amount, never as a percentage.
public struct DeepSeekBalance: Equatable {
    public let currency: String
    public let total: Double
    public let granted: Double?
    public let toppedUp: Double?

    public static let endpoint = URL(string: "https://api.deepseek.com/user/balance")!

    public static func parse(_ data: Data) -> (available: Bool, balances: [DeepSeekBalance])? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let infos = object["balance_infos"] as? [[String: Any]] else { return nil }
        func amount(_ value: Any?) -> Double? {
            if let text = value as? String, let number = Double(text), number.isFinite { return number }
            if let number = value as? NSNumber, number.doubleValue.isFinite { return number.doubleValue }
            return nil
        }
        let balances = infos.compactMap { info -> DeepSeekBalance? in
            guard let currency = info["currency"] as? String, !currency.isEmpty, let total = amount(info["total_balance"]) else { return nil }
            return DeepSeekBalance(currency: currency, total: total, granted: amount(info["granted_balance"]), toppedUp: amount(info["topped_up_balance"]))
        }
        return (object["is_available"] as? Bool ?? !balances.isEmpty, balances)
    }
}

extension DeepSeekBalance {
    /// The token Claude Code uses when its Anthropic-compatible base URL is DeepSeek's; nil for any other endpoint.
    public static func key(fromClaudeSettings data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let env = object["env"] as? [String: Any],
              let base = env["ANTHROPIC_BASE_URL"] as? String,
              let host = URL(string: base)?.host?.lowercased(),
              host == "deepseek.com" || host.hasSuffix(".deepseek.com") else { return nil }
        let key = (env["ANTHROPIC_AUTH_TOKEN"] as? String) ?? (env["ANTHROPIC_API_KEY"] as? String)
        return key?.isEmpty == false ? key : nil
    }
}

/// The DeepSeek balance for the CLI and the Windows/Linux tray: the key is kept only in the system secret store (Keychain, Windows
/// Credential Manager, Secret Service), is sent only to `api.deepseek.com/user/balance` over https (no redirect is followed) and never
/// leaves this type except as `••••abcd`. The answer is cached for ten minutes in the state folder (numbers only).
public struct DeepSeekService {
    public static let account = "deepseek"
    public static let host = "api.deepseek.com"
    public static let cacheLifetime: Double = 600
    public let store: SecretStore
    public let http: ApiHTTP
    public init(store: SecretStore, http: ApiHTTP) { self.store = store; self.http = http }

    public func setKey(_ raw: String) -> ApiUsageService.KeyResult {
        guard store.isAvailable else { return .storeUnavailable }
        guard let key = ApiKeyRules.normalize(raw).key else { return .invalid }
        return store.write(Self.account, value: key) ? .stored : .failed
    }
    public func deleteKey() -> Bool { store.delete(Self.account) }
    public var hasKey: Bool { store.read(Self.account) != nil }
    public var maskedKey: String? { store.read(Self.account).map(ApiKeyRules.masked) }

    /// The request for the official balance endpoint; nil for any other host or scheme. Used by the CLI and by the macOS app, which both
    /// send it through `OfficialHostHTTP` (a redirect is never followed).
    public static func balanceRequest(key: String) -> URLRequest? { DeepSeekService(store: UnavailableSecretStore(), http: OfficialHostHTTP()).request(key: key) }

    /// Which key a reading was made with: eight hex characters of a hash, never the key.
    static func fingerprint(_ key: String) -> String { String(Portable.sha256Hex("deepseek-key|" + key).prefix(8)) }

    func request(key: String) -> URLRequest? {
        let url = DeepSeekBalance.endpoint
        guard url.scheme == "https", url.host == Self.host else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public struct Reading: Codable, Equatable {
        public struct Amount: Codable, Equatable { public let currency: String; public let total: Double }
        public var fetchedAt: Double
        public var balances: [Amount]
        /// `keyRejected`, `network` or `other`; nil on success.
        public var error: String?
        /// Fingerprint of the key the answer belongs to; a reading made with another key is never shown.
        public var keyId: String? = nil
    }

    public func fetch(now: Double = Date().timeIntervalSince1970) -> Reading? {
        guard let key = store.read(Self.account), let request = request(key: key) else { return nil }
        guard let answer = http.perform(request) else { return Reading(fetchedAt: now, balances: [], error: "network") }
        if answer.status == 401 || answer.status == 403 { return Reading(fetchedAt: now, balances: [], error: "keyRejected") }
        guard answer.status == 200, let parsed = DeepSeekBalance.parse(answer.body) else {
            return Reading(fetchedAt: now, balances: [], error: answer.status == 429 || answer.status >= 500 ? "network" : "other")
        }
        return Reading(fetchedAt: now, balances: parsed.balances.map { .init(currency: $0.currency, total: $0.total) }, error: nil, keyId: Self.fingerprint(key))
    }

    /// Cached reading, refreshed when older than ten minutes (or `force`). A deleted key removes the cache.
    public func current(cacheDirectory: URL, now: Double = Date().timeIntervalSince1970, force: Bool = false) -> Reading? {
        let url = cacheDirectory.appendingPathComponent("deepseek-balance.json")
        guard let key = store.read(Self.account) else { try? FileManager.default.removeItem(at: url); return nil }
        let id = Self.fingerprint(key)
        if !force, let data = try? Data(contentsOf: url), let cached = try? JSONDecoder().decode(Reading.self, from: data),
           cached.error == nil, cached.keyId == id, now - cached.fetchedAt < Self.cacheLifetime, cached.fetchedAt <= now { return cached }
        let fresh = fetch(now: now)
        // The key may have been replaced or deleted while the request was out: the answer then belongs to a key that is gone.
        guard store.read(Self.account).map(Self.fingerprint) == id else { try? FileManager.default.removeItem(at: url); return nil }
        if let fresh {
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(fresh) { try? data.write(to: url, options: .atomic) }
        }
        return fresh
    }

    public static func jsonObject(_ reading: Reading?, store: SecretStore) -> [String: Any] {
        let masked = store.read(account).map(ApiKeyRules.masked)
        var object: [String: Any] = ["storeAvailable": store.isAvailable, "hasKey": masked != nil, "masked": masked ?? NSNull()]
        if let reading {
            object["balances"] = reading.balances.map { ["currency": $0.currency, "total": $0.total] as [String: Any] }
            object["error"] = reading.error ?? NSNull(); object["fetchedAt"] = reading.fetchedAt
        }
        return object
    }
}
