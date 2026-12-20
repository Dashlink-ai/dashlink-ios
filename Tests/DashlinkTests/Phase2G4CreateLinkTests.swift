import Foundation
import XCTest
@testable import Dashlink

/// Thread-safe URLProtocol stub for G4 createLink tests. Records request bodies
/// (URLSession moves `httpBody` into `httpBodyStream`).
final class G4StubURLProtocol: URLProtocol {
    struct Recorded {
        let request: URLRequest
        let body: Data?
    }

    private static let lock = NSLock()
    private static var _handler: ((URLRequest, Int) throws -> (HTTPURLResponse, Data))?
    private static var _recorded: [Recorded] = []

    static var handler: ((URLRequest, Int) throws -> (HTTPURLResponse, Data))? {
        get { lock.lock(); defer { lock.unlock() }; return _handler }
        set { lock.lock(); _handler = newValue; lock.unlock() }
    }

    static var recorded: [Recorded] {
        lock.lock(); defer { lock.unlock() }; return _recorded
    }

    static func reset() {
        lock.lock(); _handler = nil; _recorded = []; lock.unlock()
    }

    static func bodyData(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self._recorded.append(Recorded(request: request, body: Self.bodyData(of: request)))
        let index = Self._recorded.count - 1
        let currentHandler = Self._handler
        Self.lock.unlock()

        guard let currentHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try currentHandler(request, index)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class Phase2G4CreateLinkTests: XCTestCase {
    private let testKey = "dlk_sdk_abcdef1234567890secret"
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        G4StubURLProtocol.reset()
        suiteName = "ai.dashlink.g4.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.set(testKey, forKey: DynamicLinks.apiKeyDefaultsKey)
        DynamicLinks.setApiBaseUrl(URL(string: "https://api.dashlink.ai")!)
        DashlinkLogger.level = .none
        DashlinkLogger.handler = nil
    }

    override func tearDown() {
        G4StubURLProtocol.reset()
        DynamicLinks.setApiBaseUrl(URL(string: "https://api.dashlink.ai")!)
        DashlinkLogger.level = .none
        DashlinkLogger.handler = nil
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeSDK(delays: [TimeInterval] = [0, 0]) -> DynamicLinks {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [G4StubURLProtocol.self]
        let sdk = DynamicLinks(defaults: defaults, createLinkSession: URLSession(configuration: config))
        sdk.createLinkClient.retryDelays = delays
        return sdk
    }

    private func response(_ status: Int, url: URL, headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    private func run(_ sdk: DynamicLinks, _ options: CreateLinkOptions) -> Result<CreatedLink, DashlinkError> {
        let exp = expectation(description: "createLink")
        var out: Result<CreatedLink, DashlinkError>?
        sdk.createLink(options) { result in
            XCTAssertTrue(Thread.isMainThread, "completion must be delivered on the main queue")
            out = result
            exp.fulfill()
        }
        wait(for: [exp], timeout: 10)
        return out!
    }

    private let okBody = Data(#"{"url":"https://yourbrand.dshl.in/Ab12Cd","back_half":"Ab12Cd","domain":"yourbrand.dshl.in","reused":false}"#.utf8)

    private func errorBody(_ code: String) -> Data {
        Data(#"{"error":{"code":"\#(code)","message":"server message"}}"#.utf8)
    }

    private var basicOptions: CreateLinkOptions {
        CreateLinkOptions(destinationUrl: URL(string: "https://example.com/p/42")!)
    }

    // MARK: Serialization

    func testRequestSerializationUsesSnakeCaseContract() throws {
        let options = CreateLinkOptions(
            destinationUrl: URL(string: "https://example.com/p/42")!,
            templateId: "TPL-0001",
            deepLinkValue: "product/42",
            params: ["promo": "SPRING"],
            utmSource: "app", utmMedium: "share", utmCampaign: "invite", utmTerm: "t", utmContent: "c",
            backHalf: "promo1", title: "Product 42", dedupeKey: "user-123:product-42", expiresInSeconds: 3600
        )
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: options.jsonBody()) as? [String: Any])
        XCTAssertEqual(Set(obj.keys), ["destination_url", "template_id", "deep_link_value", "params", "utm", "back_half", "title", "dedupe_key", "expires_in_seconds"])
        XCTAssertEqual(obj["destination_url"] as? String, "https://example.com/p/42")
        XCTAssertEqual(obj["template_id"] as? String, "TPL-0001")
        XCTAssertEqual(obj["deep_link_value"] as? String, "product/42")
        XCTAssertEqual(obj["params"] as? [String: String], ["promo": "SPRING"])
        XCTAssertEqual(obj["utm"] as? [String: String], ["source": "app", "medium": "share", "campaign": "invite", "term": "t", "content": "c"])
        XCTAssertEqual(obj["back_half"] as? String, "promo1")
        XCTAssertEqual(obj["title"] as? String, "Product 42")
        XCTAssertEqual(obj["dedupe_key"] as? String, "user-123:product-42")
        XCTAssertEqual(obj["expires_in_seconds"] as? Int, 3600)
    }

    func testRequestSerializationOmitsNilAndEmptyOptionals() throws {
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: basicOptions.jsonBody()) as? [String: Any])
        XCTAssertEqual(Set(obj.keys), ["destination_url"])
    }

    func testTemplateOnlyOptionsOmitDestinationUrlAndSucceed() throws {
        let options = CreateLinkOptions(templateId: "dlt_123")
        XCTAssertNil(options.destinationUrl)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: options.jsonBody()) as? [String: Any])
        XCTAssertEqual(Set(obj.keys), ["template_id"])
        XCTAssertNil(obj["destination_url"])
        XCTAssertEqual(obj["template_id"] as? String, "dlt_123")

        G4StubURLProtocol.handler = { [self] req, _ in (response(200, url: req.url!), okBody) }
        guard case .success(let link) = run(makeSDK(), options) else { return XCTFail("expected success") }
        XCTAssertEqual(link.backHalf, "Ab12Cd")
        XCTAssertEqual(G4StubURLProtocol.recorded.count, 1)
        let body = try XCTUnwrap(G4StubURLProtocol.recorded.first?.body)
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertFalse(sent.keys.contains("destination_url"), "destination_url must be omitted when destinationUrl is nil")
        XCTAssertEqual(sent["template_id"] as? String, "dlt_123")
    }

    func testNonOptionalDestinationUrlStaysSourceCompatible() throws {
        let destination: URL = URL(string: "https://example.com/p/42")!
        let options = CreateLinkOptions(destinationUrl: destination)
        XCTAssertEqual(options.destinationUrl, destination)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: options.jsonBody()) as? [String: Any])
        XCTAssertEqual(obj["destination_url"] as? String, "https://example.com/p/42")
    }

    func testRequestHeadersURLAndMethod() throws {
        G4StubURLProtocol.handler = { [self] req, _ in (response(200, url: req.url!), okBody) }
        _ = run(makeSDK(), basicOptions)
        let rec = try XCTUnwrap(G4StubURLProtocol.recorded.first)
        XCTAssertEqual(rec.request.url?.absoluteString, "https://api.dashlink.ai/api/v1/sdk/create_link")
        XCTAssertEqual(rec.request.httpMethod, "POST")
        XCTAssertEqual(rec.request.value(forHTTPHeaderField: "X-API-Key"), testKey)
        XCTAssertEqual(rec.request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try XCTUnwrap(rec.body)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(obj["destination_url"] as? String, "https://example.com/p/42")
    }

    func testSetApiBaseUrlOverridesHostForStaging() throws {
        DynamicLinks.setApiBaseUrl(URL(string: "https://stagingapi.dashlink.ai/")!)
        G4StubURLProtocol.handler = { [self] req, _ in (response(200, url: req.url!), okBody) }
        _ = run(makeSDK(), basicOptions)
        XCTAssertEqual(G4StubURLProtocol.recorded.first?.request.url?.absoluteString, "https://stagingapi.dashlink.ai/api/v1/sdk/create_link")
    }

    func testIdempotencyKeyIsUUIDPerCallAndDiffersAcrossCalls() throws {
        G4StubURLProtocol.handler = { [self] req, _ in (response(200, url: req.url!), okBody) }
        let sdk = makeSDK()
        _ = run(sdk, basicOptions)
        _ = run(sdk, basicOptions)
        let keys = G4StubURLProtocol.recorded.compactMap { $0.request.value(forHTTPHeaderField: "Idempotency-Key") }
        XCTAssertEqual(keys.count, 2)
        for key in keys {
            XCTAssertNotNil(UUID(uuidString: key))
            XCTAssertLessThanOrEqual(key.count, 64)
        }
        XCTAssertNotEqual(keys[0], keys[1])
    }

    func testNotConfiguredFailsWithoutRequest() {
        defaults.removeObject(forKey: DynamicLinks.apiKeyDefaultsKey)
        let result = run(makeSDK(), basicOptions)
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertEqual(error, .notConfigured)
        XCTAssertTrue(G4StubURLProtocol.recorded.isEmpty)
    }

    // MARK: Success

    func testSuccess200ParsesCreatedLink() {
        G4StubURLProtocol.handler = { [self] req, _ in (response(200, url: req.url!), okBody) }
        guard case .success(let link) = run(makeSDK(), basicOptions) else { return XCTFail("expected success") }
        XCTAssertEqual(link, CreatedLink(url: URL(string: "https://yourbrand.dshl.in/Ab12Cd")!, backHalf: "Ab12Cd", domain: "yourbrand.dshl.in", reused: false))
    }

    func testSuccess201Accepted() {
        G4StubURLProtocol.handler = { [self] req, _ in (response(201, url: req.url!), okBody) }
        guard case .success(let link) = run(makeSDK(), basicOptions) else { return XCTFail("expected success") }
        XCTAssertEqual(link.backHalf, "Ab12Cd")
    }

    func testDeduplicatedReusedTrue() {
        let body = Data(#"{"url":"https://yourbrand.dshl.in/Ab12Cd","back_half":"Ab12Cd","domain":"yourbrand.dshl.in","reused":true}"#.utf8)
        G4StubURLProtocol.handler = { [self] req, _ in (response(200, url: req.url!), body) }
        guard case .success(let link) = run(makeSDK(), basicOptions) else { return XCTFail("expected success") }
        XCTAssertTrue(link.reused)
    }

    func testMalformedSuccessBodyIsDecodeError() {
        G4StubURLProtocol.handler = { [self] req, _ in (response(200, url: req.url!), Data(#"{"ok":true}"#.utf8)) }
        guard case .failure(let error) = run(makeSDK(), basicOptions) else { return XCTFail("expected failure") }
        XCTAssertEqual(error, .decode)
    }

    func testAsyncOverloadReturnsCreatedLink() async throws {
        G4StubURLProtocol.handler = { [self] req, _ in (response(200, url: req.url!), okBody) }
        let link = try await makeSDK().createLink(basicOptions)
        XCTAssertEqual(link.domain, "yourbrand.dshl.in")
    }

    func testAsyncOverloadThrowsMappedError() async {
        G4StubURLProtocol.handler = { [self] req, _ in (response(402, url: req.url!), errorBody("quota_exceeded")) }
        do {
            _ = try await makeSDK().createLink(basicOptions)
            XCTFail("expected throw")
        } catch {
            XCTAssertEqual(error as? DashlinkError, .quotaExceeded)
        }
    }

    // MARK: Errors

    private func assertError(status: Int, code: String, headers: [String: String] = [:], expected: DashlinkError, file: StaticString = #filePath, line: UInt = #line) {
        G4StubURLProtocol.reset()
        G4StubURLProtocol.handler = { [self] req, _ in (response(status, url: req.url!, headers: headers), errorBody(code)) }
        guard case .failure(let error) = run(makeSDK(), basicOptions) else { return XCTFail("expected failure", file: file, line: line) }
        XCTAssertEqual(error, expected, file: file, line: line)
        XCTAssertEqual(G4StubURLProtocol.recorded.count, 1, "4xx must not be retried", file: file, line: line)
    }

    func test401Unauthorized() {
        assertError(status: 401, code: "unauthorized", expected: .unauthorized)
    }

    func test402QuotaExceeded() {
        assertError(status: 402, code: "quota_exceeded", expected: .quotaExceeded)
    }

    func test403ScopeMissing() {
        assertError(status: 403, code: "scope_missing", expected: .scopeMissing)
    }

    func test403CreateDisabled() {
        assertError(status: 403, code: "sdk_create_disabled", expected: .createDisabled)
    }

    func test403KeyOwnerInvalid() {
        assertError(status: 403, code: "key_owner_invalid", expected: .keyOwnerInvalid)
    }

    func test403SubscriptionRequiredIsGenericAPIErrorCarryingCode() {
        assertError(status: 403, code: "subscription_required", expected: .apiError(status: 403, code: "subscription_required", message: "server message"))
    }

    func test422AllowListEmpty() {
        assertError(status: 422, code: "allow_list_empty", expected: .allowListEmpty)
    }

    func test422DomainNotAllowed() {
        assertError(status: 422, code: "domain_not_allowed", expected: .domainNotAllowed)
    }

    func test422InvalidDestination() {
        assertError(status: 422, code: "invalid_destination", expected: .invalidDestination)
    }

    func test422TemplateNotFound() {
        assertError(status: 422, code: "template_not_found", expected: .templateNotFound)
    }

    func test422BackHalfTaken() {
        assertError(status: 422, code: "back_half_taken", expected: .backHalfTaken)
    }

    func test422OtherValidationCodeKeepsCode() {
        assertError(status: 422, code: "deep_link_data_invalid", expected: .apiError(status: 422, code: "deep_link_data_invalid", message: "server message"))
        assertError(status: 422, code: "invalid_back_half", expected: .apiError(status: 422, code: "invalid_back_half", message: "server message"))
    }

    func test429RateLimitedParsesRetryAfter() {
        assertError(status: 429, code: "rate_limited", headers: ["Retry-After": "42"], expected: .rateLimited(retryAfter: 42))
    }

    func test429DailyCapParsesRetryAfter() {
        assertError(status: 429, code: "daily_cap_exceeded", headers: ["Retry-After": "3600"], expected: .rateLimited(retryAfter: 3600))
    }

    func test429WithoutRetryAfterIsNil() {
        assertError(status: 429, code: "rate_limited", expected: .rateLimited(retryAfter: nil))
    }

    func test429HTTPDateRetryAfterIsNil() {
        assertError(status: 429, code: "rate_limited", headers: ["Retry-After": "Wed, 21 Oct 2026 07:28:00 GMT"], expected: .rateLimited(retryAfter: nil))
    }

    func testErrorWithoutEnvelopeFallsBackToStatus() {
        G4StubURLProtocol.handler = { [self] req, _ in (response(401, url: req.url!), Data("<html>proxy</html>".utf8)) }
        guard case .failure(let error) = run(makeSDK(), basicOptions) else { return XCTFail("expected failure") }
        XCTAssertEqual(error, .unauthorized)
    }

    // MARK: Network / retries

    func testOfflineReturnsNetworkAfterAtMostTwoRetries() {
        G4StubURLProtocol.handler = { _, _ in throw URLError(.notConnectedToInternet) }
        guard case .failure(let error) = run(makeSDK(), basicOptions) else { return XCTFail("expected failure") }
        XCTAssertEqual(error, .network)
        XCTAssertEqual(G4StubURLProtocol.recorded.count, 3)
    }

    func testTimeoutReturnsNetwork() {
        G4StubURLProtocol.handler = { _, _ in throw URLError(.timedOut) }
        guard case .failure(let error) = run(makeSDK(), basicOptions) else { return XCTFail("expected failure") }
        XCTAssertEqual(error, .network)
    }

    func testRetryReusesSameIdempotencyKeyAndThenSucceeds() {
        let ok = okBody
        G4StubURLProtocol.handler = { [self] req, index in
            if index == 0 { throw URLError(.networkConnectionLost) }
            return (response(200, url: req.url!), ok)
        }
        guard case .success = run(makeSDK(), basicOptions) else { return XCTFail("expected success") }
        let keys = G4StubURLProtocol.recorded.compactMap { $0.request.value(forHTTPHeaderField: "Idempotency-Key") }
        XCTAssertEqual(keys.count, 2)
        XCTAssertEqual(keys[0], keys[1])
    }

    func testServerError5xxRetriedThenMapped() {
        G4StubURLProtocol.handler = { [self] req, _ in (response(500, url: req.url!), errorBody("internal_error")) }
        guard case .failure(let error) = run(makeSDK(), basicOptions) else { return XCTFail("expected failure") }
        XCTAssertEqual(error, .apiError(status: 500, code: "internal_error", message: "server message"))
        XCTAssertEqual(G4StubURLProtocol.recorded.count, 3)
    }

    func testDefaultRetryBackoffIsOneThenThreeSeconds() {
        XCTAssertEqual(CreateLinkClient.defaultRetryDelays, [1, 3])
    }

    func testCancelledRequestIsNotRetried() {
        G4StubURLProtocol.handler = { _, _ in throw URLError(.cancelled) }
        guard case .failure = run(makeSDK(), basicOptions) else { return XCTFail("expected failure") }
        XCTAssertEqual(G4StubURLProtocol.recorded.count, 1)
    }

    // MARK: Logging

    func testLogsNeverContainFullKeyOrResponseBody() {
        let lines = LogCollector()
        DashlinkLogger.level = .debug
        DashlinkLogger.handler = { _, line in lines.append(line) }
        let leaky = Data(#"{"error":{"code":"domain_not_allowed","message":"CANARY_BODY_TEXT \#(testKey)"}}"#.utf8)
        G4StubURLProtocol.handler = { [self] req, _ in (response(422, url: req.url!), leaky) }
        _ = run(makeSDK(), basicOptions)
        G4StubURLProtocol.handler = { [self] req, _ in (response(200, url: req.url!), okBody) }
        _ = run(makeSDK(), basicOptions)
        G4StubURLProtocol.handler = { _, _ in throw URLError(.notConnectedToInternet) }
        _ = run(makeSDK(), basicOptions)
        DashlinkLogger.waitForPendingHandlerCallbacks()

        let all = lines.all
        XCTAssertFalse(all.isEmpty)
        for line in all {
            XCTAssertFalse(line.contains(testKey), "full key leaked: \(line)")
            XCTAssertFalse(line.contains("CANARY_BODY_TEXT"), "response body leaked: \(line)")
            XCTAssertFalse(line.contains("server message"), "response body leaked: \(line)")
        }
        XCTAssertTrue(all.contains { $0.contains("createLink start") && $0.contains("dlk_sdk_abcd***") }, "\(all)")
        XCTAssertTrue(all.contains { $0.contains("createLink finish status=422 error=domain_not_allowed") }, "\(all)")
        XCTAssertTrue(all.contains { $0.contains("createLink finish status=200") }, "\(all)")
        XCTAssertTrue(all.contains { $0.contains("createLink finish status=0 error=network") }, "\(all)")
    }
}

final class LogCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}
