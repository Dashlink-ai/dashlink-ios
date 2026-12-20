import Foundation
import XCTest
@testable import Dashlink

/// Thread-safe URLProtocol stub for G3 network tests.
final class G3StubURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var _handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    private static var _recordedRequests: [URLRequest] = []

    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _handler
        }
        set {
            lock.lock()
            _handler = newValue
            lock.unlock()
        }
    }

    static var recordedRequests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _recordedRequests
    }

    static func reset() {
        lock.lock()
        _handler = nil
        _recordedRequests = []
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self._recordedRequests.append(request)
        let currentHandler = Self._handler
        Self.lock.unlock()

        guard let currentHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try currentHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private final class G3MockPasteboard: PasteboardReading {
    var string: String?
    var changeCount: Int = 1
    var hasStrings: Bool { string != nil }
    init(string: String? = nil) { self.string = string }
    func clear() { string = nil; changeCount += 1 }
}

final class Phase2G3DiagnosticsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private var session: URLSession!
    private let testHost = "staging.dshl.in"
    private let testBundleID = "ai.dashlink.sample"
    private let fullSecretKey = "dlk_sdk_secret9876543210"
    /// Released in tearDown so a deliberately blocking logHandler never holds the test run.
    private var releaseBlockingHandler: (() -> Void)?

    override func setUp() {
        super.setUp()
        suite = "dashlink-g3-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
        G3StubURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [G3StubURLProtocol.self]
        session = URLSession(configuration: config)
        DynamicLinks.enableLogging(.none)
        DynamicLinks.logHandler = nil
    }

    override func tearDown() {
        releaseBlockingHandler?()
        releaseBlockingHandler = nil
        DashlinkLogger.waitForPendingHandlerCallbacks()
        DynamicLinks.enableLogging(.none)
        DynamicLinks.logHandler = nil
        G3StubURLProtocol.reset()
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func makeSDK(
        apiKey: String? = "dlk_sdk_secret9876543210",
        hosts: Set<String> = ["staging.dshl.in"],
        bundleID: String? = "ai.dashlink.sample",
        pasteboard: PasteboardReading = G3MockPasteboard()
    ) -> DynamicLinks {
        if let apiKey {
            defaults.set(apiKey, forKey: DynamicLinks.apiKeyDefaultsKey)
        }
        let client = ResolveClient(session: session, retryCount: 0)
        let sdk = DynamicLinks(
            defaults: defaults,
            resolve: client,
            missSender: client,
            pasteboard: pasteboard,
            validationSession: session,
            bundleIdentifier: { bundleID }
        )
        sdk.dynamicLinkHosts = hosts
        return sdk
    }

    private func httpResponse(
        url: URL,
        status: Int = 200,
        contentType: String = "application/json"
    ) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": contentType]
        )!
    }

    private func validAASAData(appIDs: [String] = ["TEAM123456.ai.dashlink.sample"]) -> Data {
        let obj: [String: Any] = [
            "applinks": [
                "details": [
                    ["appIDs": appIDs, "components": [["/": "/*"]]]
                ]
            ]
        ]
        return try! JSONSerialization.data(withJSONObject: obj)
    }

    private func validValidateData(
        ok: Bool = true,
        orgMatched: Bool = true,
        keyStatus: String = "active",
        domainIsDynamicLink: Bool = true,
        createEnabled: Bool = false,
        probEnabled: Bool = false,
        probWindow: Int = 3600
    ) -> Data {
        let obj: [String: Any] = [
            "ok": ok,
            "organization_matched": orgMatched,
            "key_status": keyStatus,
            "domain_is_dynamic_link": domainIsDynamicLink,
            "create_enabled": createEnabled,
            "probabilistic": ["enabled": probEnabled, "window_s": probWindow],
            "test_seams_enabled": false,
        ]
        return try! JSONSerialization.data(withJSONObject: obj)
    }

    private func stubHealthyEdge() {
        let aasaData = validAASAData()
        let valData = validValidateData()
        G3StubURLProtocol.handler = { [self] request in
            let url = request.url!
            if url.path == "/.well-known/apple-app-site-association" {
                return (httpResponse(url: url, status: 200), aasaData)
            }
            if url.path == "/_dl/validate" {
                return (httpResponse(url: url, status: 200), valData)
            }
            let resolveJSON = try JSONSerialization.data(withJSONObject: [
                "app_url": "https://example.com/item/42",
                "outcome": "app_open",
                "match_type": "direct",
                "click_id": "clk_abc123",
            ])
            return (httpResponse(url: url, status: 200), resolveJSON)
        }
    }

    private func runValidation(_ sdk: DynamicLinks) -> ValidationReport {
        let exp = expectation(description: "validateIntegration")
        var captured: ValidationReport?
        sdk.validateIntegration { report in
            XCTAssertTrue(Thread.isMainThread)
            captured = report
            exp.fulfill()
        }
        wait(for: [exp], timeout: 5.0)
        return captured!
    }

    private func check(_ report: ValidationReport, id: String) -> ValidationCheck {
        guard let found = report.checks.first(where: { $0.id == id }) else {
            XCTFail("Missing check id \(id)")
            return ValidationCheck(id: id, status: .fail, message: "missing", fix: "missing")
        }
        return found
    }

    // MARK: AC-G3-1 — Logging off vs on, ordering, key masking, pasteboard privacy

    func testLoggingOffProducesZeroLines() {
        stubHealthyEdge()
        let lock = NSLock()
        var lines: [(LogLevel, String)] = []
        DynamicLinks.enableLogging(.none)
        DynamicLinks.logHandler = { level, msg in
            lock.lock()
            lines.append((level, msg))
            lock.unlock()
        }

        let sdk = makeSDK()
        let exp = expectation(description: "resolve")
        sdk.handleUniversalLink(URL(string: "https://staging.dshl.in/Ab12Cd")!) { _, _ in
            exp.fulfill()
        }
        wait(for: [exp], timeout: 5.0)
        _ = runValidation(sdk)
        DashlinkLogger.waitForPendingHandlerCallbacks()

        lock.lock()
        let count = lines.count
        lock.unlock()
        XCTAssertEqual(count, 0, "Logging off must emit zero lines")
    }

    func testLoggingOnEmitsOrderedLinesAndMasksKeyAndPasteboard() {
        stubHealthyEdge()
        let lock = NSLock()
        var lines: [(LogLevel, String)] = []
        DynamicLinks.logHandler = { level, msg in
            lock.lock()
            lines.append((level, msg))
            lock.unlock()
        }
        DynamicLinks.enableLogging()

        // Configure masks key
        XCTAssertEqual(DashlinkLogger.maskAPIKey(fullSecretKey), "dlk_sdk_secr***")
        XCTAssertEqual(DashlinkLogger.maskAPIKey("dlk_sdk_test"), "<redacted>")
        XCTAssertEqual(DashlinkLogger.maskAPIKey("bad_key_123456"), "<redacted>")
        XCTAssertEqual(DashlinkLogger.maskAPIKey(nil), "<redacted>")

        // Non-Dashlink pasteboard content must never be logged
        let secretClipboard = "private-otp-998877-do-not-log"
        let sdk = makeSDK(apiKey: fullSecretKey, pasteboard: G3MockPasteboard(string: secretClipboard))

        let defExp = expectation(description: "deferred empty")
        sdk.performDeferredCheckIfNeeded { _, _ in defExp.fulfill() }
        wait(for: [defExp], timeout: 5.0)

        let ulExp = expectation(description: "universal link")
        sdk.handleUniversalLink(URL(string: "https://staging.dshl.in/Ab12Cd?dl_cid=clk_abc123")!) { link, err in
            XCTAssertNotNil(link)
            XCTAssertNil(err)
            ulExp.fulfill()
        }
        wait(for: [ulExp], timeout: 5.0)

        _ = runValidation(sdk)
        DashlinkLogger.waitForPendingHandlerCallbacks()

        lock.lock()
        let captured = lines
        lock.unlock()

        let messages = captured.map { $0.1 }
        XCTAssertFalse(messages.isEmpty)
        for msg in messages {
            XCTAssertFalse(msg.contains(fullSecretKey), "Full API key must never appear in logs: \(msg)")
            XCTAssertFalse(msg.contains(secretClipboard), "Non-Dashlink pasteboard text must never appear in logs: \(msg)")
        }

        // Verify ordered events: hosts set -> deferred path=none -> resolve start -> resolve finish -> validateIntegration start -> finish
        let idxHosts = messages.firstIndex { $0.contains("hosts set") }
        let idxDefPath = messages.firstIndex { $0.contains("deferred path=none") }
        let idxResStart = messages.firstIndex { $0.contains("resolve start") }
        let idxResFinish = messages.firstIndex { $0.contains("resolve finish") && $0.contains("status=200") && $0.contains("click_id=clk_abc123") }
        let idxValStart = messages.firstIndex { $0.contains("validateIntegration start") }
        let idxValFinish = messages.firstIndex { $0.contains("validateIntegration finish") }

        XCTAssertNotNil(idxHosts)
        XCTAssertNotNil(idxDefPath)
        XCTAssertNotNil(idxResStart)
        XCTAssertNotNil(idxResFinish)
        XCTAssertNotNil(idxValStart)
        XCTAssertNotNil(idxValFinish)
        if let a = idxHosts, let b = idxDefPath, let c = idxResStart, let d = idxResFinish, let e = idxValStart, let f = idxValFinish {
            XCTAssertLessThan(a, b)
            XCTAssertLessThan(b, c)
            XCTAssertLessThan(c, d)
            XCTAssertLessThan(d, e)
            XCTAssertLessThan(e, f)
        }
    }

    func testLogLevelFilteringRespectsErrorLevel() {
        stubHealthyEdge()
        var levels: [LogLevel] = []
        DynamicLinks.enableLogging(.error)
        DynamicLinks.logHandler = { level, _ in levels.append(level) }

        let sdk = makeSDK()
        _ = runValidation(sdk)
        DashlinkLogger.waitForPendingHandlerCallbacks()
        XCTAssertTrue(levels.allSatisfy { $0 == .error })
    }

    // MARK: AC-G3-2 & AC-G3-5 — Valid config passes with exact check IDs

    func testValidConfigPassesWithExactCheckIDs() {
        stubHealthyEdge()
        let sdk = makeSDK()
        let report = runValidation(sdk)

        XCTAssertTrue(report.passed)
        XCTAssertEqual(report.checks.map { $0.id }, [
            "key.present",
            "hosts.set",
            "entitlement.associatedDomains",
            "association.file",
            "server.key",
            "server.features",
            "network",
        ])

        XCTAssertEqual(check(report, id: "key.present").status, .pass)
        XCTAssertEqual(check(report, id: "hosts.set").status, .pass)
        XCTAssertEqual(check(report, id: "entitlement.associatedDomains").status, .info)
        XCTAssertEqual(check(report, id: "association.file").status, .pass)
        XCTAssertEqual(check(report, id: "server.key").status, .pass)
        XCTAssertEqual(check(report, id: "server.features").status, .info)
        XCTAssertEqual(check(report, id: "network").status, .pass)

        // Every non-pass check has a non-empty one-line fix
        for item in report.checks where item.status != .pass {
            XCTAssertNotNil(item.fix, "Non-pass check \(item.id) must have a fix")
            XCTAssertFalse((item.fix ?? "").isEmpty, "Non-pass check \(item.id) must have a non-empty fix")
        }

        // Key message never exposes full secret
        XCTAssertFalse(check(report, id: "key.present").message.contains(fullSecretKey))
    }

    // MARK: AC-G3-4 — Zero analytics calls

    func testValidateIntegrationEmitsZeroAnalyticsRequests() {
        stubHealthyEdge()
        let sdk = makeSDK()
        let report = runValidation(sdk)
        XCTAssertTrue(report.passed)

        let requests = G3StubURLProtocol.recordedRequests
        XCTAssertEqual(requests.count, 2)
        let paths = Set(requests.compactMap { $0.url?.path })
        XCTAssertEqual(paths, ["/.well-known/apple-app-site-association", "/_dl/validate"])
        for req in requests {
            let query = req.url?.query ?? ""
            XCTAssertFalse(query.contains("format=json"))
            XCTAssertFalse(query.contains("app_open"))
            XCTAssertFalse(query.contains("deferred_open"))
            XCTAssertNotEqual(req.url?.path, "/_dl/deferred-miss")
        }
        // X-API-Key header sent on /_dl/validate
        let valReq = requests.first { $0.url?.path == "/_dl/validate" }
        XCTAssertEqual(valReq?.value(forHTTPHeaderField: "X-API-Key"), fullSecretKey)
    }

    // MARK: AC-G3-3 — Individual failure injections

    func testMissingAndWrongPrefixKeyFailKeyPresent() {
        stubHealthyEdge()

        let noKeySDK = makeSDK(apiKey: nil)
        let r1 = runValidation(noKeySDK)
        XCTAssertFalse(r1.passed)
        XCTAssertEqual(check(r1, id: "key.present").status, .fail)
        XCTAssertFalse((check(r1, id: "key.present").fix ?? "").isEmpty)
        assertServerKeyNotRunAndOnlyKeyPresentFails(r1)
        XCTAssertFalse(
            G3StubURLProtocol.recordedRequests.contains { $0.url?.path == "/_dl/validate" },
            "Missing key must not be sent to /_dl/validate"
        )

        G3StubURLProtocol.reset()
        stubHealthyEdge()
        // Wrong-prefix key injected through the stored UserDefaults key (QA fault path).
        let badPrefixSDK = makeSDK(apiKey: "wrong_prefix_123456")
        let r2 = runValidation(badPrefixSDK)
        XCTAssertFalse(r2.passed)
        XCTAssertEqual(check(r2, id: "key.present").status, .fail)
        XCTAssertFalse((check(r2, id: "key.present").fix ?? "").isEmpty)
        XCTAssertEqual(check(r2, id: "hosts.set").status, .pass)
        XCTAssertEqual(check(r2, id: "association.file").status, .pass)
        assertServerKeyNotRunAndOnlyKeyPresentFails(r2)
        XCTAssertFalse(
            G3StubURLProtocol.recordedRequests.contains { $0.url?.path == "/_dl/validate" },
            "Wrong-prefix key must not be sent to /_dl/validate"
        )
    }

    /// AC-G3-3: a missing / wrong-prefix key makes server.key "not run" (INFO, never FAIL),
    /// and key.present is the only FAIL in the report.
    private func assertServerKeyNotRunAndOnlyKeyPresentFails(
        _ report: ValidationReport,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let serverKey = check(report, id: "server.key")
        XCTAssertEqual(serverKey.status, .info, file: file, line: line)
        XCTAssertNotEqual(serverKey.status, .fail, file: file, line: line)
        XCTAssertTrue(serverKey.message.contains("key.present"), serverKey.message, file: file, line: line)
        let failed = report.checks.filter { $0.status == .fail }.map { $0.id }
        XCTAssertEqual(failed, ["key.present"], "0 false FAIL elsewhere", file: file, line: line)
    }

    func testEmptyHostsWarnsWhenServerFeaturesOffAndFailsWhenCreateEnabled() {
        let offData = validValidateData(createEnabled: false, probEnabled: false)
        G3StubURLProtocol.handler = { [self] request in
            (httpResponse(url: request.url!, status: 200), offData)
        }
        let sdkWarn = makeSDK(hosts: [])
        let reportWarn = runValidation(sdkWarn)
        XCTAssertEqual(check(reportWarn, id: "hosts.set").status, .warn)
        XCTAssertFalse((check(reportWarn, id: "hosts.set").fix ?? "").isEmpty)
        XCTAssertTrue(reportWarn.passed)

        let onData = validValidateData(createEnabled: true, probEnabled: false)
        G3StubURLProtocol.handler = { [self] request in
            (httpResponse(url: request.url!, status: 200), onData)
        }
        let sdkFail = makeSDK(hosts: [])
        let reportFail = runValidation(sdkFail)
        XCTAssertEqual(check(reportFail, id: "hosts.set").status, .fail)
        XCTAssertFalse((check(reportFail, id: "hosts.set").fix ?? "").isEmpty)
        XCTAssertFalse(reportFail.passed)
    }

    func testWrongOrgKeyAnd401FailServerKey() {
        let aasaData = validAASAData()
        let mismatchData = validValidateData(ok: false, orgMatched: false)
        G3StubURLProtocol.handler = { [self] request in
            let url = request.url!
            if url.path == "/.well-known/apple-app-site-association" {
                return (httpResponse(url: url, status: 200), aasaData)
            }
            return (httpResponse(url: url, status: 200), mismatchData)
        }
        let sdk = makeSDK()
        let rMismatch = runValidation(sdk)
        XCTAssertFalse(rMismatch.passed)
        XCTAssertEqual(check(rMismatch, id: "server.key").status, .fail)
        XCTAssertFalse((check(rMismatch, id: "server.key").fix ?? "").isEmpty)
        XCTAssertEqual(check(rMismatch, id: "association.file").status, .pass)

        G3StubURLProtocol.handler = { [self] request in
            let url = request.url!
            if url.path == "/.well-known/apple-app-site-association" {
                return (httpResponse(url: url, status: 200), aasaData)
            }
            return (httpResponse(url: url, status: 401), Data("{}".utf8))
        }
        let r401 = runValidation(sdk)
        XCTAssertFalse(r401.passed)
        XCTAssertEqual(check(r401, id: "server.key").status, .fail)
        XCTAssertFalse((check(r401, id: "server.key").fix ?? "").isEmpty)
    }

    func testAASABundleIDMatchLegacyAndMismatch() {
        // Legacy AASA format with single `appID`
        let legacyAASA = try! JSONSerialization.data(withJSONObject: [
            "applinks": ["apps": [], "details": [["appID": "TEAM123456.ai.dashlink.sample", "paths": ["*"]]]]
        ])
        XCTAssertTrue(IntegrationValidator.aasaContainsBundleID(data: legacyAASA, bundleID: testBundleID))
        XCTAssertFalse(IntegrationValidator.aasaContainsBundleID(data: legacyAASA, bundleID: "ai.dashlink.other"))

        // Prefix/suffix collision must not false-positive
        let collisionAASA = validAASAData(appIDs: ["TEAM123456.ai.dashlink.sample.staging", "TEAM123456.other.ai.dashlink.sample"])
        let valData = validValidateData()
        G3StubURLProtocol.handler = { [self] request in
            let url = request.url!
            if url.path == "/.well-known/apple-app-site-association" {
                return (httpResponse(url: url, status: 200), collisionAASA)
            }
            return (httpResponse(url: url, status: 200), valData)
        }
        let sdk = makeSDK()
        let report = runValidation(sdk)
        XCTAssertFalse(report.passed)
        XCTAssertEqual(check(report, id: "association.file").status, .fail)
        XCTAssertFalse((check(report, id: "association.file").fix ?? "").isEmpty)
        XCTAssertEqual(check(report, id: "server.key").status, .pass)
    }

    func testHostUnreachableWarnsNetworkAndAssociation() {
        G3StubURLProtocol.handler = { _ in
            throw URLError(.cannotFindHost)
        }
        let sdk = makeSDK()
        let report = runValidation(sdk)
        XCTAssertTrue(report.passed, "Unreachable host produces WARN, not FAIL")
        XCTAssertEqual(check(report, id: "network").status, .warn)
        XCTAssertEqual(check(report, id: "association.file").status, .warn)
        XCTAssertEqual(check(report, id: "server.key").status, .warn)
        XCTAssertFalse((check(report, id: "network").fix ?? "").isEmpty)
    }

    func testOldEdgeHTML404TreatedAsInfoNotFail() {
        let aasaData = validAASAData()
        G3StubURLProtocol.handler = { [self] request in
            let url = request.url!
            if url.path == "/.well-known/apple-app-site-association" {
                return (httpResponse(url: url, status: 200), aasaData)
            }
            return (
                httpResponse(url: url, status: 404, contentType: "text/html; charset=utf-8"),
                Data("<html><body>404 Not Found</body></html>".utf8)
            )
        }
        let sdk = makeSDK()
        let report = runValidation(sdk)
        XCTAssertTrue(report.passed)
        let serverKey = check(report, id: "server.key")
        XCTAssertEqual(serverKey.status, .info)
        XCTAssertTrue(serverKey.message.lowercased().contains("unsupported"))
        XCTAssertFalse((serverKey.fix ?? "").isEmpty)
        XCTAssertEqual(check(report, id: "network").status, .pass)
    }

    // MARK: AC-G3-7 — Blocking logHandler never stalls resolve

    func testBlockingLogHandlerDoesNotStallResolveOrDeferredResolve() {
        stubHealthyEdge()
        // Gate stays closed until the test (or tearDown) opens it; once open it stays open,
        // so every queued handler callback returns immediately afterwards.
        let gate = DispatchSemaphore(value: 0)
        let gateLock = NSLock()
        var gateOpen = false
        let openGate: () -> Void = {
            gateLock.lock()
            let wasOpen = gateOpen
            gateOpen = true
            gateLock.unlock()
            if !wasOpen {
                for _ in 0..<1000 { gate.signal() }
            }
        }
        releaseBlockingHandler = openGate

        let entered = expectation(description: "handler entered")
        entered.assertForOverFulfill = false
        let stateLock = NSLock()
        var handlerCalls = 0
        var handlerReturned = 0

        DynamicLinks.enableLogging(.debug)
        DynamicLinks.logHandler = { _, _ in
            stateLock.lock(); handlerCalls += 1; stateLock.unlock()
            entered.fulfill()
            // Simulates a handler that blocks (bounded at 30 s so a regression cannot hang CI).
            _ = gate.wait(timeout: .now() + 30)
            stateLock.lock(); handlerReturned += 1; stateLock.unlock()
        }

        let sdk = makeSDK(pasteboard: G3MockPasteboard())

        let started = Date()
        let ulExp = expectation(description: "universal link resolve")
        sdk.handleUniversalLink(URL(string: "https://staging.dshl.in/Ab12Cd?dl_cid=clk_abc123")!) { link, err in
            XCTAssertNotNil(link)
            XCTAssertNil(err)
            ulExp.fulfill()
        }
        wait(for: [ulExp], timeout: 5.0)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5.0, "Resolve must not wait on a blocking logHandler")

        let defStarted = Date()
        let defExp = expectation(description: "deferred check")
        sdk.performDeferredCheckIfNeeded { _, _ in defExp.fulfill() }
        wait(for: [defExp], timeout: 5.0)
        XCTAssertLessThan(Date().timeIntervalSince(defStarted), 5.0, "Deferred resolve must not wait on a blocking logHandler")

        // The handler really was invoked and is still blocked while resolve completed.
        wait(for: [entered], timeout: 5.0)
        stateLock.lock()
        XCTAssertGreaterThan(handlerCalls, 0)
        XCTAssertEqual(handlerReturned, 0, "Handler should still be blocked")
        stateLock.unlock()

        openGate()
        releaseBlockingHandler = nil
        DashlinkLogger.waitForPendingHandlerCallbacks()
        stateLock.lock()
        XCTAssertEqual(handlerReturned, handlerCalls, "Queued callbacks are delivered in order once unblocked")
        stateLock.unlock()
    }
}
