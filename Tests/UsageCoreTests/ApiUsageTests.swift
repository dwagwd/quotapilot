import XCTest
@testable import UsageCore
@testable import UsageTransport

final class StubHTTP: ApiHTTP {
    var requests: [URLRequest] = []
    var responder: (URLRequest) -> (status: Int, body: Data)? = { _ in nil }
    func perform(_ request: URLRequest) -> (status: Int, body: Data)? { requests.append(request); return responder(request) }
}

final class ApiUsageTests: XCTestCase {
    // Built from parts so the repository never contains a key-shaped string.
    let key = "sk" + "-admin-" + "TESTKEYMATERIAL0123456789abcdef"
    let now: Double = 1_796_000_000   // a day at 2026-11-30 UTC
    var todayStart: Double { floor(now / 86400) * 86400 }

    func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    var openAIUsage: Data { json(["object": "page", "data": [
        ["start_time": todayStart - 86400, "end_time": todayStart, "results": [["input_tokens": 1000, "output_tokens": 200, "input_cached_tokens": 300, "num_model_requests": 5]]],
        ["start_time": todayStart, "end_time": todayStart + 86400, "results": [["input_tokens": 400, "output_tokens": 100, "input_cached_tokens": 0, "num_model_requests": 2], ["input_tokens": 10, "output_tokens": 5, "num_model_requests": 1]]]]]) }
    var openAICosts: Data { json(["data": [
        ["start_time": todayStart - 86400, "results": [["amount": ["value": 1.5, "currency": "usd"]]]],
        ["start_time": todayStart, "results": [["amount": ["value": 0.25, "currency": "usd"]], ["amount": ["value": 9, "currency": "eur"]]]]]]) }
    var anthropicUsage: Data { json(["data": [
        ["starting_at": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: todayStart - 86400)), "results": [["uncached_input_tokens": 100, "cache_read_input_tokens": 50, "output_tokens": 20, "cache_creation": ["ephemeral_1h_input_tokens": 10, "ephemeral_5m_input_tokens": 5]]]],
        ["starting_at": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: todayStart)), "results": [["uncached_input_tokens": 7, "cache_read_input_tokens": 3, "output_tokens": 2]]]]]) }
    var anthropicCosts: Data { json(["data": [
        ["starting_at": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: todayStart - 86400)), "results": [["amount": "250.5", "currency": "USD"]]],
        ["starting_at": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: todayStart)), "results": [["amount": "100", "currency": "USD"]]]]]) }

    func service(store: SecretStore = InMemorySecretStore(), http: StubHTTP = StubHTTP()) -> ApiUsageService { ApiUsageService(store: store, http: http) }

    func testOpenAIParsing() throws {
        let usage = try XCTUnwrap(ApiUsageParser.openAIUsage(openAIUsage, todayStart: todayStart))
        XCTAssertEqual(usage.week.inputTokens, 1410); XCTAssertEqual(usage.week.outputTokens, 305); XCTAssertEqual(usage.week.cachedTokens, 300); XCTAssertEqual(usage.week.requests, 8)
        XCTAssertEqual(usage.today.inputTokens, 410); XCTAssertEqual(usage.today.requests, 3)
        let cost = try XCTUnwrap(ApiUsageParser.openAICost(openAICosts, todayStart: todayStart))
        XCTAssertEqual(cost.week, 1.75, accuracy: 1e-9); XCTAssertEqual(cost.today, 0.25, accuracy: 1e-9)   // the euro line is ignored
        XCTAssertNil(ApiUsageParser.openAIUsage(Data("nope".utf8), todayStart: 0))
    }

    func testAnthropicParsingTreatsCostAmountAsCents() throws {
        let usage = try XCTUnwrap(ApiUsageParser.anthropicUsage(anthropicUsage, todayStart: todayStart))
        XCTAssertEqual(usage.week.inputTokens, 100 + 15 + 50 + 7 + 3); XCTAssertEqual(usage.week.outputTokens, 22)
        XCTAssertEqual(usage.today.inputTokens, 10); XCTAssertEqual(usage.today.cachedTokens, 3)
        let cost = try XCTUnwrap(ApiUsageParser.anthropicCost(anthropicCosts, todayStart: todayStart))
        XCTAssertEqual(cost.week, 3.505, accuracy: 1e-9); XCTAssertEqual(cost.today, 1.0, accuracy: 1e-9)
    }

    func testRequestsGoOnlyToTheOfficialHostsWithTheRightHeaders() throws {
        let s = service()
        let o = try XCTUnwrap(s.request("usage", provider: .openai, key: key, since: todayStart))
        XCTAssertEqual(o.url?.host, "api.openai.com"); XCTAssertEqual(o.url?.scheme, "https"); XCTAssertEqual(o.url?.path, "/v1/organization/usage/completions")
        XCTAssertEqual(o.value(forHTTPHeaderField: "Authorization"), "Bearer " + key)
        XCTAssertEqual(try XCTUnwrap(s.request("cost", provider: .openai, key: key, since: 0)).url?.path, "/v1/organization/costs")
        let a = try XCTUnwrap(s.request("usage", provider: .anthropic, key: key, since: todayStart))
        XCTAssertEqual(a.url?.host, "api.anthropic.com"); XCTAssertEqual(a.url?.path, "/v1/organizations/usage_report/messages")
        XCTAssertEqual(a.value(forHTTPHeaderField: "x-api-key"), key); XCTAssertNil(a.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(try XCTUnwrap(s.request("cost", provider: .anthropic, key: key, since: 0)).url?.path, "/v1/organizations/cost_report")
        XCTAssertEqual(Set(ApiUsageProvider.allCases.map(\.host)), ["api.openai.com", "api.anthropic.com"])
    }

    func testRedirectsAreRefused() {
        let http = OfficialHostHTTP()
        var followed: URLRequest? = URLRequest(url: URL(string: "https://example.com")!)
        let response = HTTPURLResponse(url: URL(string: "https://api.openai.com/x")!, statusCode: 302, httpVersion: nil, headerFields: nil)!
        http.urlSession(URLSession.shared, task: URLSession.shared.dataTask(with: URL(string: "https://api.openai.com")!), willPerformHTTPRedirection: response,
                        newRequest: URLRequest(url: URL(string: "https://evil.example")!)) { followed = $0 }
        XCTAssertNil(followed)
    }

    func testOffByDefaultAndNothingIsFetchedWithoutAKey() {
        XCTAssertFalse(WidgetSettings().apiUsageEnabled)
        XCTAssertNil(WidgetSettings().apiUsage)
        let http = StubHTTP()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qp-api-" + UUID().uuidString)
        let cache = ApiUsageCache(directory: dir)
        XCTAssertEqual(cache.refresh(service: service(http: http), now: now), [])
        XCTAssertTrue(http.requests.isEmpty)
    }

    func testKeyIsRefusedWithoutASecretStoreAndNothingIsKept() {
        let store = InMemorySecretStore(available: false)
        XCTAssertEqual(service(store: store).setKey(key, for: .openai), .storeUnavailable)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(SecretToolStore(tool: nil).isAvailable)
        XCTAssertFalse(SecretToolStore(tool: nil).write("a", value: key))
        XCTAssertFalse(UnavailableSecretStore().write("a", value: key))
    }

    func testBadKeysAreRejectedWithoutRepeatingThem() {
        let s = service()
        for bad in ["", "   ", "short", "has space inside the key value 123456", "ключ-ключ-ключ-ключ-ключ-ключ"] {
            let result = s.setKey(bad, for: .anthropic)
            XCTAssertTrue(result == .invalid, "\(bad)")
        }
        XCTAssertFalse(s.hasKey(for: .anthropic))
        XCTAssertEqual(s.setKey("  " + key + "\n", for: .anthropic), .stored)
        XCTAssertEqual(s.maskedKey(for: .anthropic), "••••cdef")
    }

    func testFetchBuildsASummaryAndNeverLetsTheKeyOut() throws {
        let store = InMemorySecretStore(), http = StubHTTP()
        let s = service(store: store, http: http)
        XCTAssertEqual(s.setKey(key, for: .openai), .stored)
        http.responder = { request in
            let path = request.url?.path ?? ""
            return (200, path.hasSuffix("costs") ? self.openAICosts : self.openAIUsage)
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qp-api-" + UUID().uuidString)
        let cache = ApiUsageCache(directory: dir)
        let summaries = cache.refresh(service: s, now: now)
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].last7Days.costUSD ?? 0, 1.75, accuracy: 1e-9)
        XCTAssertEqual(http.requests.count, 2)
        // Throttled: a second refresh inside the interval makes no request.
        _ = cache.refresh(service: s, now: now + 60)
        XCTAssertEqual(http.requests.count, 2)
        _ = cache.refresh(service: s, now: now + 1000)
        XCTAssertEqual(http.requests.count, 4)

        // Failure modes: each gives a fixed short code, whatever the server sends back (even the key itself).
        var outputs: [String] = []
        for (status, body) in [(401, Data(key.utf8)), (403, Data("Bearer ".utf8) + Data(key.utf8)), (429, Data()), (500, Data(key.utf8))] {
            http.responder = { _ in (status, body) }
            let failed = s.fetch(.openai, now: now)
            XCTAssertNotNil(failed.error)
            outputs.append(failed.line()); outputs.append(String(decoding: try JSONSerialization.data(withJSONObject: failed.jsonObject()), as: UTF8.self))
        }
        http.responder = { _ in nil }
        XCTAssertEqual(s.fetch(.openai, now: now).error, "network")

        // Everything that can leave the program: summaries, lines, the cache file, the settings, the doctor text, redacted error text.
        outputs += summaries.map { $0.line() }
        outputs += summaries.map { String(decoding: try! JSONSerialization.data(withJSONObject: $0.jsonObject()), as: UTF8.self) }
        outputs.append((try? String(contentsOf: cache.url, encoding: .utf8)) ?? "")
        var settings = WidgetSettings(); settings.apiUsageEnabled = true
        outputs.append(String(decoding: try JSONEncoder().encode(settings), as: UTF8.self))
        let report = DoctorReport.make(version: "1", environment: ["OPENAI_ADMIN_KEY": key], home: "/nonexistent", overrides: AgentOverrides(), platform: "test")
        outputs.append(report.text()); outputs.append(String(decoding: try JSONSerialization.data(withJSONObject: report.json()), as: UTF8.self))
        outputs.append(Redactor.clean("failed with \(key) and Bearer \(key)", secrets: [key]))
        outputs.append(Redactor.clean("request failed: " + key))   // by shape alone, without being told the key

        for output in outputs { XCTAssertFalse(containsKeyMaterial(output, key), "key material in: \(output.prefix(120))") }
        // Only the masked form may show the last four characters.
        XCTAssertEqual(s.maskedKey(for: .openai), "••••cdef")
        XCTAssertFalse(containsKeyMaterial(s.maskedKey(for: .openai) ?? "", key))
    }

    /// True when any 8 consecutive characters of the key appear in the text (so a partial leak counts too).
    private func containsKeyMaterial(_ text: String, _ key: String) -> Bool {
        let chars = Array(key)
        for i in 0...(chars.count - 8) where text.contains(String(chars[i..<(i + 8)])) { return true }
        return false
    }

    func testDeletingAKeyAlsoRemovesItsNumbers() {
        let store = InMemorySecretStore(), http = StubHTTP()
        let s = service(store: store, http: http)
        _ = s.setKey(key, for: .anthropic)
        http.responder = { request in (200, (request.url?.path ?? "").contains("cost") ? self.anthropicCosts : self.anthropicUsage) }
        let cache = ApiUsageCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("qp-api-" + UUID().uuidString))
        XCTAssertEqual(cache.refresh(service: s, now: now).count, 1)
        XCTAssertTrue(s.deleteKey(for: .anthropic))
        XCTAssertFalse(s.hasKey(for: .anthropic))
        XCTAssertEqual(cache.refresh(service: s, now: now + 5000), [])
        XCTAssertEqual(cache.load(), [])
    }

    func testRedactorRemovesKeyShapedText() {
        XCTAssertFalse(Redactor.clean("token " + key).contains("TESTKEYMATERIAL"))
        XCTAssertEqual(Redactor.clean("plain words only"), "plain words only")
    }

    func testSummaryLineIsShortAndNamesTheProvider() {
        var summary = ApiUsageSummary(provider: "openai", fetchedAt: 0, today: ApiUsageTotals(), last7Days: ApiUsageTotals(), error: nil)
        summary.today.costUSD = 1.234; summary.last7Days.costUSD = 8.9
        XCTAssertEqual(summary.line(), "OpenAI $1.23 today · $8.90 7 d")
    }
}
