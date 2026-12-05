import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security) && os(macOS)
import Security
#endif
#if os(Windows)
import WinSDK
#endif

// API usage and cost from the official OpenAI and Anthropic usage APIs (admin keys). See docs/PLAN-api-usage.md and docs/api-usage.md.
// Rules: keys only in the operating system's secret store; never in files, logs, status JSON, diagnostics or error text;
// only the official hosts; off by default.

public enum ApiUsageProvider: String, CaseIterable, Codable {
    case openai, anthropic
    public var displayName: String { self == .openai ? "OpenAI" : "Anthropic" }
    /// The only host a key for this provider is ever sent to.
    public var host: String { self == .openai ? "api.openai.com" : "api.anthropic.com" }
    var secretAccount: String { "api-usage-" + rawValue }
    /// macOS keychain service holding both keys (the uninstall removes it).
    public static let keychainService = "io.github.dwagwd.quotapilot.api-usage"
}

// MARK: Secret store

/// The operating system's secret store. `isAvailable` is false where there is none: a key is then refused, never kept elsewhere.
public protocol SecretStore {
    var isAvailable: Bool { get }
    func read(_ account: String) -> String?
    /// Returns false when the secret could not be stored.
    func write(_ account: String, value: String) -> Bool
    func delete(_ account: String) -> Bool
    /// Like `read`, but says whether a nil means "nothing stored" or "the store could not be asked".
    func lookup(_ account: String) -> SecretLookup
}

public enum SecretLookup: Equatable { case found(String), absent, failed }

extension SecretStore {
    public func lookup(_ account: String) -> SecretLookup { read(account).map { .found($0) } ?? .absent }
}

public final class InMemorySecretStore: SecretStore {
    public var items: [String: String] = [:]
    public var isAvailable: Bool
    public init(available: Bool = true) { isAvailable = available }
    public func read(_ account: String) -> String? { items[account] }
    public func write(_ account: String, value: String) -> Bool { guard isAvailable else { return false }; items[account] = value; return true }
    public func delete(_ account: String) -> Bool { items[account] = nil; return true }
}

public struct UnavailableSecretStore: SecretStore {
    public init() {}
    public var isAvailable: Bool { false }
    public func read(_ account: String) -> String? { nil }
    public func write(_ account: String, value: String) -> Bool { false }
    public func delete(_ account: String) -> Bool { true }
}

public enum SecretStores {
    /// The DeepSeek key. On macOS it is the same Keychain item the app uses (`io.github.dwagwd.quotapilot`, account `deepseek`), so the CLI
    /// and the app read, replace and delete one key; a copy an earlier CLI kept in the API-usage service is moved over on first read.
    public static func deepSeek() -> SecretStore {
        #if os(macOS)
        return DeepSeekKeychainStore()
        #else
        return platform()
        #endif
    }
    /// The store of this system: Keychain, Windows Credential Manager, or Secret Service through `secret-tool`.
    public static func platform() -> SecretStore {
        #if os(macOS)
        return KeychainStore()
        #elseif os(Windows)
        return WindowsCredentialStore()
        #else
        return SecretToolStore()
        #endif
    }
}

#if os(macOS)
public struct KeychainStore: SecretStore {
    let service: String
    public init(service: String = ApiUsageProvider.keychainService) { self.service = service }
    public var isAvailable: Bool { true }
    private func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    public func read(_ account: String) -> String? {
        var query = base(account); query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    public func write(_ account: String, value: String) -> Bool {
        // Update in place so a failed write never leaves the key deleted.
        let update = SecItemUpdate(base(account) as CFDictionary, [kSecValueData as String: Data(value.utf8)] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var add = base(account)
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
    public func delete(_ account: String) -> Bool {
        let status = SecItemDelete(base(account) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// The app's Keychain item for DeepSeek, with a one-time move of a key an older CLI stored in the API-usage service.
public struct DeepSeekKeychainStore: SecretStore {
    public static let appService = "io.github.dwagwd.quotapilot"
    let primary: KeychainStore, legacy: KeychainStore
    public init(primary: KeychainStore = KeychainStore(service: DeepSeekKeychainStore.appService), legacy: KeychainStore = KeychainStore()) {
        self.primary = primary; self.legacy = legacy
    }
    public var isAvailable: Bool { true }
    public func read(_ account: String) -> String? {
        if let value = primary.read(account) { return value }
        guard let old = legacy.read(account) else { return nil }
        if primary.write(account, value: old) { _ = legacy.delete(account) }
        return old
    }
    public func write(_ account: String, value: String) -> Bool { primary.write(account, value: value) && legacy.delete(account) }
    /// Gone from both places, or false.
    public func delete(_ account: String) -> Bool { let a = primary.delete(account), b = legacy.delete(account); return a && b }
}
#endif

#if os(Windows)
/// Windows Credential Manager (generic credentials; Windows protects the blob with the user's DPAPI key).
public struct WindowsCredentialStore: SecretStore {
    public init() {}
    public var isAvailable: Bool { true }
    private func target(_ account: String) -> String { "QuotaPilot/" + account }
    public func read(_ account: String) -> String? {
        var credential: PCREDENTIALW?
        let ok = target(account).withCString(encodedAs: UTF16.self) { CredReadW($0, DWORD(CRED_TYPE_GENERIC), 0, &credential) }
        guard ok, let credential else { return nil }
        defer { CredFree(credential) }
        let size = Int(credential.pointee.CredentialBlobSize)
        guard size > 0, let blob = credential.pointee.CredentialBlob else { return nil }
        return String(data: Data(bytes: blob, count: size), encoding: .utf8)
    }
    public func write(_ account: String, value: String) -> Bool {
        var bytes = Array(value.utf8)
        defer { for i in bytes.indices { bytes[i] = 0 } }
        return target(account).withCString(encodedAs: UTF16.self) { name in
            bytes.withUnsafeMutableBufferPointer { buffer in
                var credential = CREDENTIALW()
                credential.`Type` = DWORD(CRED_TYPE_GENERIC)
                credential.TargetName = UnsafeMutablePointer(mutating: name)
                credential.CredentialBlobSize = DWORD(buffer.count)
                credential.CredentialBlob = buffer.baseAddress
                credential.Persist = DWORD(CRED_PERSIST_LOCAL_MACHINE)
                return CredWriteW(&credential, 0)
            }
        }
    }
    public func delete(_ account: String) -> Bool {
        target(account).withCString(encodedAs: UTF16.self) { CredDeleteW($0, DWORD(CRED_TYPE_GENERIC), 0) } || GetLastError() == DWORD(ERROR_NOT_FOUND)
    }
}
#endif

/// Linux (and other Unix): the Secret Service through `secret-tool` (libsecret). The key is handed over on standard input only.
public struct SecretToolStore: SecretStore {
    let tool: String?
    public init(tool: String? = SecretToolStore.locate()) { self.tool = tool }
    /// The system's own `/usr/bin/secret-tool` first, so a program earlier on PATH cannot stand in for it and read the key.
    public static func locate() -> String? {
        var dirs = ["/usr/bin", "/bin", "/usr/local/bin"]
        dirs += (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in dirs {
            let path = dir + "/secret-tool"
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }
    public var isAvailable: Bool { tool != nil }
    private func run(_ args: [String], input: String? = nil) -> (ok: Bool, output: String, errorOutput: String, started: Bool, status: Int32) {
        guard let tool else { return (false, "", "", false, -1) }
        let process = Process(), out = Pipe(), err = Pipe(), inp = Pipe()
        process.executableURL = URL(fileURLWithPath: tool); process.arguments = args
        process.standardOutput = out; process.standardError = err; process.standardInput = inp
        do { try process.run() } catch { return (false, "", "", false, -1) }
        // A tool that exits early closes the pipe: a throwing write reports that instead of raising SIGPIPE.
        if let input { try? inp.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try? inp.fileHandleForWriting.close()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus == 0, String(decoding: data, as: UTF8.self), String(decoding: errData, as: UTF8.self), true, process.terminationStatus)
    }
    /// `secret-tool lookup` exits 1 with no output for "no such item"; anything printed on standard error (no D-Bus, locked or missing
    /// service) or any other failure means the store could not be asked, which is not the same as "nothing stored".
    public func lookup(_ account: String) -> SecretLookup {
        guard tool != nil else { return .failed }
        let r = run(["lookup", "service", "quotapilot", "account", account])
        if !r.started { return .failed }
        if r.ok { return r.output.isEmpty ? .absent : .found(r.output) }
        // Only the documented not-found answer (exit 1, nothing on either stream) is "absent"; any other silent failure is an error.
        return r.status == 1 && r.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && r.output.isEmpty ? .absent : .failed
    }
    public func read(_ account: String) -> String? {
        if case .found(let value) = lookup(account) { return value }
        return nil
    }
    public func write(_ account: String, value: String) -> Bool {
        run(["store", "--label=QuotaPilot API usage", "service", "quotapilot", "account", account], input: value).ok
    }
    /// True only when the key is really gone afterwards: confirmed absent before, or absent after `clear`. A missing `secret-tool` or a
    /// store that cannot be asked is a failure, never a confirmed absence.
    public func delete(_ account: String) -> Bool {
        switch lookup(account) {
        case .absent: return true
        case .failed, .found:
            // Deleting a missing item is fine, so a store that could not be asked is still told to clear; success needs a confirmed absence.
            guard tool != nil else { return false }
            _ = run(["clear", "service", "quotapilot", "account", account])
            return lookup(account) == .absent
        }
    }
}

// MARK: Keys

public enum ApiKeyRules {
    public enum Problem: Equatable { case empty, shape }
    /// Trims the key and checks its shape without ever repeating it: printable ASCII without spaces, 20 to 400 characters.
    public static func normalize(_ raw: String) -> (key: String?, problem: Problem?) {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty { return (nil, .empty) }
        guard key.count >= 20, key.count <= 400, key.unicodeScalars.allSatisfy({ $0.value > 32 && $0.value < 127 }) else { return (nil, .shape) }
        return (key, nil)
    }
    /// What the UI may show of a stored key: dots and the last four characters.
    public static func masked(_ key: String) -> String { "••••" + String(key.suffix(4)) }
}

/// Removes key material from any text that may be shown or logged: the keys in the store and anything shaped like an API key.
public enum Redactor {
    public static func clean(_ text: String, secrets: [String] = []) -> String {
        var result = text
        for secret in secrets where secret.count >= 8 { result = result.replacingOccurrences(of: secret, with: "[redacted]") }
        let pattern = "(sk|sk-ant|sk-admin|sk-proj)[-_][A-Za-z0-9_-]{8,}|[A-Za-z0-9_-]{32,}"
        if let regex = try? NSRegularExpression(pattern: pattern) {
            result = regex.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "[redacted]")
        }
        return result
    }
}

// MARK: Results

public struct ApiUsageTotals: Equatable, Codable {
    public var inputTokens: Double = 0
    public var outputTokens: Double = 0
    public var cachedTokens: Double = 0
    public var requests: Double = 0
    public var costUSD: Double? = nil
    public init() {}
    public var totalTokens: Double { inputTokens + outputTokens }
}

/// Numbers only. This is what is cached on disk and printed; it never holds a key.
public struct ApiUsageSummary: Equatable, Codable {
    public var provider: String
    public var fetchedAt: Double
    public var today: ApiUsageTotals
    public var last7Days: ApiUsageTotals
    public var error: String?
}

public enum ApiUsageParser {
    struct Bucket { var start: Double; var results: [[String: Any]] }

    static func number(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    static func buckets(_ data: Data, startKey: String) -> [Bucket]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = root["data"] as? [[String: Any]] else { return nil }
        return list.compactMap { bucket in
            let start: Double?
            if let n = number(bucket[startKey]) { start = n }
            else if let s = bucket[startKey] as? String { start = ISO8601DateFormatter().date(from: s)?.timeIntervalSince1970 }
            else { start = nil }
            guard let start else { return nil }
            return Bucket(start: start, results: (bucket["results"] as? [[String: Any]]) ?? [])
        }
    }

    /// Adds `value` to the day's bucket, and to today's total when the bucket starts on or after `todayStart`.
    private static func fill(_ buckets: [Bucket], todayStart: Double, _ add: (inout ApiUsageTotals, [String: Any]) -> Void) -> (today: ApiUsageTotals, week: ApiUsageTotals) {
        var today = ApiUsageTotals(), week = ApiUsageTotals()
        for bucket in buckets {
            for result in bucket.results {
                add(&week, result)
                if bucket.start >= todayStart { add(&today, result) }
            }
        }
        return (today, week)
    }

    /// OpenAI `GET /v1/organization/usage/completions` (bucket_width=1d).
    public static func openAIUsage(_ data: Data, todayStart: Double) -> (today: ApiUsageTotals, week: ApiUsageTotals)? {
        guard let b = buckets(data, startKey: "start_time") else { return nil }
        return fill(b, todayStart: todayStart) { totals, r in
            totals.inputTokens += number(r["input_tokens"]) ?? 0
            totals.outputTokens += number(r["output_tokens"]) ?? 0
            totals.cachedTokens += number(r["input_cached_tokens"]) ?? 0
            totals.requests += number(r["num_model_requests"]) ?? 0
        }
    }

    /// OpenAI `GET /v1/organization/costs`: `amount.value` in `amount.currency` (USD).
    public static func openAICost(_ data: Data, todayStart: Double) -> (today: Double, week: Double)? {
        guard let b = buckets(data, startKey: "start_time") else { return nil }
        var today = 0.0, week = 0.0
        for bucket in b { for r in bucket.results {
            guard let amount = r["amount"] as? [String: Any], let value = number(amount["value"]) else { continue }
            if let currency = amount["currency"] as? String, currency.lowercased() != "usd" { continue }
            week += value; if bucket.start >= todayStart { today += value }
        } }
        return (today, week)
    }

    /// Anthropic `GET /v1/organizations/usage_report/messages` (bucket_width=1d).
    public static func anthropicUsage(_ data: Data, todayStart: Double) -> (today: ApiUsageTotals, week: ApiUsageTotals)? {
        guard let b = buckets(data, startKey: "starting_at") else { return nil }
        return fill(b, todayStart: todayStart) { totals, r in
            let created = r["cache_creation"] as? [String: Any]
            let creation = (number(created?["ephemeral_1h_input_tokens"]) ?? 0) + (number(created?["ephemeral_5m_input_tokens"]) ?? 0)
            totals.inputTokens += (number(r["uncached_input_tokens"]) ?? 0) + creation + (number(r["cache_read_input_tokens"]) ?? 0)
            totals.cachedTokens += number(r["cache_read_input_tokens"]) ?? 0
            totals.outputTokens += number(r["output_tokens"]) ?? 0
        }
    }

    /// Anthropic `GET /v1/organizations/cost_report`: `amount` is a decimal string in cents (USD).
    public static func anthropicCost(_ data: Data, todayStart: Double) -> (today: Double, week: Double)? {
        guard let b = buckets(data, startKey: "starting_at") else { return nil }
        var today = 0.0, week = 0.0
        for bucket in b { for r in bucket.results {
            guard let cents = number(r["amount"]) else { continue }
            if let currency = r["currency"] as? String, currency.uppercased() != "USD" { continue }
            week += cents / 100; if bucket.start >= todayStart { today += cents / 100 }
        } }
        return (today, week)
    }
}

// MARK: Service

public protocol ApiHTTP {
    /// Performs the request. Must not follow redirects. Returns the status code and body.
    func perform(_ request: URLRequest) -> (status: Int, body: Data)?
}

/// URLSession without cache, cookies or credential storage, refusing every redirect so the key header never leaves the official host.
public final class OfficialHostHTTP: NSObject, ApiHTTP, URLSessionTaskDelegate {
    private lazy var session = URLSession(configuration: SecretSession.configuration, delegate: self, delegateQueue: nil)
    public override init() { super.init() }
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    public func perform(_ request: URLRequest) -> (status: Int, body: Data)? {
        var result: (Int, Data)?
        let done = DispatchSemaphore(value: 0)
        let task = session.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse { result = (http.statusCode, data ?? Data()) }
            done.signal()
        }
        task.resume()
        if done.wait(timeout: .now() + 20) == .timedOut { task.cancel(); return nil }
        return result
    }
}

public struct ApiUsageService {
    public static let minimumInterval: Double = 900
    public let store: SecretStore
    public let http: ApiHTTP
    public init(store: SecretStore, http: ApiHTTP) { self.store = store; self.http = http }

    public enum KeyResult: Equatable { case stored, invalid, storeUnavailable, failed }

    /// Stores a key after checking its shape. The text of a rejected key is never repeated.
    public func setKey(_ raw: String, for provider: ApiUsageProvider) -> KeyResult {
        guard store.isAvailable else { return .storeUnavailable }
        guard let key = ApiKeyRules.normalize(raw).key else { return .invalid }
        return store.write(provider.secretAccount, value: key) ? .stored : .failed
    }
    public func deleteKey(for provider: ApiUsageProvider) -> Bool { store.delete(provider.secretAccount) }
    public func hasKey(for provider: ApiUsageProvider) -> Bool { store.read(provider.secretAccount) != nil }
    /// `••••abcd`, the only form of a key that leaves this type.
    public func maskedKey(for provider: ApiUsageProvider) -> String? { store.read(provider.secretAccount).map(ApiKeyRules.masked) }

    static let allowedHosts: Set<String> = Set(ApiUsageProvider.allCases.map(\.host))

    /// A request to the provider's usage or cost endpoint; nil when the URL would not be on the official host over https.
    func request(_ endpoint: String, provider: ApiUsageProvider, key: String, since: Double) -> URLRequest? {
        var components = URLComponents()
        components.scheme = "https"; components.host = provider.host
        switch (provider, endpoint) {
        case (.openai, "usage"): components.path = "/v1/organization/usage/completions"
        case (.openai, _): components.path = "/v1/organization/costs"
        case (.anthropic, "usage"): components.path = "/v1/organizations/usage_report/messages"
        case (.anthropic, _): components.path = "/v1/organizations/cost_report"
        }
        let start = provider == .openai ? String(Int(since)) : ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: since))
        components.queryItems = [URLQueryItem(name: provider == .openai ? "start_time" : "starting_at", value: start),
                                 URLQueryItem(name: "bucket_width", value: "1d"), URLQueryItem(name: "limit", value: "8")]
        guard let url = components.url, url.scheme == "https", let host = url.host, Self.allowedHosts.contains(host), host == provider.host else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        if provider == .openai { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        else { request.setValue(key, forHTTPHeaderField: "x-api-key"); request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// Fetches today's and the last seven days' usage and cost. Errors are short, fixed phrases: they never contain the key or the response body.
    public func fetch(_ provider: ApiUsageProvider, now: Double = Date().timeIntervalSince1970) -> ApiUsageSummary {
        func failure(_ message: String) -> ApiUsageSummary {
            ApiUsageSummary(provider: provider.rawValue, fetchedAt: now, today: ApiUsageTotals(), last7Days: ApiUsageTotals(), error: message)
        }
        guard let key = store.read(provider.secretAccount) else { return failure("noKey") }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let todayStart = calendar.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        let since = todayStart - 6 * 86400
        func get(_ endpoint: String) -> (Data?, String?) {
            guard let request = request(endpoint, provider: provider, key: key, since: since) else { return (nil, "badHost") }
            guard let response = http.perform(request) else { return (nil, "network") }
            switch response.status {
            case 200: return (response.body, nil)
            case 401, 403: return (nil, "keyRejected")
            case 429: return (nil, "rateLimited")
            default: return (nil, "http\(response.status)")
            }
        }
        let usageResult = get("usage"), costResult = get("cost")
        if let error = usageResult.1 ?? costResult.1 { return failure(error) }
        guard let usageData = usageResult.0, let costData = costResult.0 else { return failure("network") }
        let usage: (today: ApiUsageTotals, week: ApiUsageTotals)?, cost: (today: Double, week: Double)?
        if provider == .openai { usage = ApiUsageParser.openAIUsage(usageData, todayStart: todayStart); cost = ApiUsageParser.openAICost(costData, todayStart: todayStart) }
        else { usage = ApiUsageParser.anthropicUsage(usageData, todayStart: todayStart); cost = ApiUsageParser.anthropicCost(costData, todayStart: todayStart) }
        guard let usage else { return failure("badResponse") }
        var summary = ApiUsageSummary(provider: provider.rawValue, fetchedAt: now, today: usage.today, last7Days: usage.week, error: nil)
        if let cost { summary.today.costUSD = cost.today; summary.last7Days.costUSD = cost.week }
        return summary
    }
}

/// The last summaries, kept as numbers only in the state folder.
public struct ApiUsageCache {
    public let url: URL
    public init(directory: URL) { url = directory.appendingPathComponent("api-usage.json") }
    public func load() -> [ApiUsageSummary] {
        guard let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([ApiUsageSummary].self, from: data) else { return [] }
        return list
    }
    public func save(_ summaries: [ApiUsageSummary]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(summaries) { try? data.write(to: url, options: .atomic) }
    }
    /// Drops one provider's cached numbers (a deleted key must not leave them behind, whether or not the feature is on).
    public func remove(provider: ApiUsageProvider) {
        var cached = load(); cached.removeAll { $0.provider == provider.rawValue }; save(cached)
    }
    public func isDue(provider: ApiUsageProvider, now: Double) -> Bool {
        guard let last = load().first(where: { $0.provider == provider.rawValue }) else { return true }
        return now - last.fetchedAt >= ApiUsageService.minimumInterval
    }
    /// Refreshes every provider that has a key and is due, keeping the other cached summaries.
    public func refresh(service: ApiUsageService, now: Double = Date().timeIntervalSince1970, force: Bool = false) -> [ApiUsageSummary] {
        var all = load()
        for provider in ApiUsageProvider.allCases where service.hasKey(for: provider) && (force || isDue(provider: provider, now: now)) {
            let summary = service.fetch(provider, now: now)
            all.removeAll { $0.provider == provider.rawValue }
            all.append(summary)
        }
        // A deleted key also removes its numbers.
        all.removeAll { summary in ApiUsageProvider(rawValue: summary.provider).map { !service.hasKey(for: $0) } ?? true }
        save(all)
        return all.sorted { $0.provider < $1.provider }
    }
}

/// What `status --json` and the status text print about API usage: numbers only. Shared with the tests so they can run it
/// against an in-memory secret store.
public enum ApiUsageStatus {
    public static func object(enabled: Bool, cache: ApiUsageCache, service: ApiUsageService) -> [String: Any]? {
        guard enabled else { return nil }
        return ["enabled": true, "providers": cache.refresh(service: service).map { $0.jsonObject() }]
    }
    public static func lines(enabled: Bool, cache: ApiUsageCache, service: ApiUsageService) -> [String] {
        guard enabled else { return [] }
        return cache.refresh(service: service).map { "API · " + $0.line() }
    }
}

extension ApiUsageSummary {
    /// Localization key for the fixed error codes of `ApiUsageService.fetch`.
    public static func errorKey(_ code: String) -> String {
        switch code {
        case "keyRejected": return "api.err.keyRejected"
        case "network", "rateLimited": return "api.err.network"
        default: return "api.err.other"
        }
    }

    public func jsonObject() -> [String: Any] {
        func totals(_ t: ApiUsageTotals) -> [String: Any] {
            ["inputTokens": t.inputTokens, "outputTokens": t.outputTokens, "cachedTokens": t.cachedTokens, "requests": t.requests, "costUSD": t.costUSD ?? NSNull()]
        }
        return ["provider": provider, "fetchedAt": fetchedAt, "today": totals(today), "last7Days": totals(last7Days), "error": error ?? NSNull()]
    }

    /// One short line: `OpenAI $1.23 today · $8.90 7 d` (the text is localised by the caller for errors).
    public func line() -> String {
        let name = ApiUsageProvider(rawValue: provider)?.displayName ?? provider
        func money(_ t: ApiUsageTotals) -> String { t.costUSD.map { String(format: "$%.2f", $0) } ?? "—" }
        if let error { return name + ": " + error }
        return name + " " + money(today) + " today · " + money(last7Days) + " 7 d"
    }
}

public struct ApiUsageSettings {
    /// Off unless the user turned it on.
    public static func isEnabled(_ settings: WidgetSettings) -> Bool { settings.apiUsage ?? false }
}
