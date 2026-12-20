import XCTest
@testable import Dashlink

final class FakePasteboard: PasteboardReading {
    var contents: String?
    var denied = false
    var reads = 0
    var clears = 0
    var changeCount = 1

    init(_ contents: String? = nil) {
        self.contents = contents
    }

    var hasStrings: Bool { contents != nil }

    var string: String? {
        reads += 1
        return denied ? nil : contents
    }

    func clear() {
        clears += 1
        contents = nil
        changeCount += 1
    }

    func overwrite(_ text: String) {
        contents = text
        changeCount += 1
    }
}

final class FakeResolver: ResolveFetching {
    enum Reply {
        case ok
        case status(Int)
        case network
        case hang
    }

    var replies: [Reply] = []
    var requests: [URL] = []
    var onFetch: (() -> Void)?
    var held: [(Result<[String: String], Error>) -> Void] = []

    func fetch(_ url: URL, apiKey: String, completion: @escaping (Result<[String: String], Error>) -> Void) {
        requests.append(url)
        onFetch?()
        let reply = replies.isEmpty ? .ok : replies.removeFirst()
        switch reply {
        case .ok:
            completion(.success(["app_url": "https://example.com/item/1", "is_deferred": "1", "outcome": "deferred_open"]))
        case .status(let code):
            completion(.failure(DashlinkError.httpStatus(code)))
        case .network:
            completion(.failure(URLError(.notConnectedToInternet)))
        case .hang:
            held.append(completion)
        }
    }
}

final class FakeMissSender: MissSending {
    var sent: [URL] = []
    func sendMiss(_ url: URL, apiKey: String) {
        sent.append(url)
    }
}

final class TestClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
}

final class DeferredCheckTests: XCTestCase {
    let link = "https://demo.dshl.in/Ab12Cd?dl_cid=cid-1"
    var defaults: UserDefaults!
    var suite: String!
    var pasteboard: FakePasteboard!
    var resolver: FakeResolver!
    var misses: FakeMissSender!
    var clock: TestClock!

    override func setUp() {
        super.setUp()
        suite = "dashlink-tests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
        defaults.set("dlk_sdk_test", forKey: DynamicLinks.apiKeyDefaultsKey)
        pasteboard = FakePasteboard()
        resolver = FakeResolver()
        misses = FakeMissSender()
        clock = TestClock()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    /// A fresh SDK instance on the same storage, like a new app launch.
    func launch(enabled: Bool = true) -> DynamicLinks {
        let clock = self.clock!
        let dl = DynamicLinks(defaults: defaults, resolve: resolver, missSender: misses, pasteboard: pasteboard, now: { clock.now })
        dl.dynamicLinkHosts = ["demo.dshl.in"]
        dl.pasteboardRetrievalEnabled = { enabled }
        return dl
    }

    @discardableResult
    func check(_ dl: DynamicLinks) -> (PendingDynamicLink?, Error?) {
        let done = expectation(description: "deferred check")
        var out: (PendingDynamicLink?, Error?) = (nil, nil)
        dl.performDeferredCheckIfNeeded { link, error in
            out = (link, error)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        return out
    }

    var consumed: Bool { defaults.bool(forKey: "ai.dashlink.sdk.deferredChecked") }

    // MARK: F1 outcome classes

    func testSuccessConsumesAndClearsOnlyAfterSuccess() {
        pasteboard.contents = link
        resolver.onFetch = { [unowned self] in
            XCTAssertEqual(self.pasteboard.contents, self.link, "pasteboard must not be cleared before the call")
            XCTAssertFalse(self.consumed, "flag must not be set before the call")
        }
        let (result, error) = check(launch())
        XCTAssertNil(error)
        XCTAssertEqual(result?.appUrl?.absoluteString, "https://example.com/item/1")
        XCTAssertTrue(consumed)
        XCTAssertNil(pasteboard.contents)
        XCTAssertNil(defaults.string(forKey: DynamicLinks.pendingURLKey))
        XCTAssertTrue(misses.sent.isEmpty)
        XCTAssertEqual(LinkParser.queryValue(resolver.requests[0], "click_id"), "cid-1")
        XCTAssertEqual(LinkParser.queryValue(resolver.requests[0], "match"), "pasteboard")
    }

    func testF1_1_networkErrorKeepsLinkThenResolvesOnceOnRelaunch() {
        pasteboard.contents = link
        resolver.replies = [.network, .ok]
        let (first, error) = check(launch())
        XCTAssertNil(first)
        XCTAssertNotNil(error)
        XCTAssertFalse(consumed)
        XCTAssertEqual(pasteboard.contents, link)
        let (second, secondError) = check(launch())
        XCTAssertNil(secondError)
        XCTAssertNotNil(second)
        XCTAssertTrue(consumed)
        XCTAssertNil(pasteboard.contents)
        XCTAssertEqual(resolver.requests.count, 2)
        XCTAssertNil(check(launch()).0)
        XCTAssertEqual(resolver.requests.count, 2)
        XCTAssertTrue(misses.sent.isEmpty)
    }

    func testRetryableClassesKeepLink() {
        for reply: FakeResolver.Reply in [.status(408), .status(429), .status(500), .status(502), .status(503), .network] {
            setUp()
            pasteboard.contents = link
            resolver.replies = [reply]
            let (result, error) = check(launch())
            XCTAssertNil(result)
            XCTAssertNotNil(error, "\(reply)")
            XCTAssertFalse(consumed, "\(reply) must be retryable")
            XCTAssertEqual(pasteboard.contents, link)
            XCTAssertEqual(defaults.string(forKey: DynamicLinks.pendingURLKey), link)
            XCTAssertTrue(misses.sent.isEmpty)
            tearDown()
        }
    }

    func testF1_3_permanent4xxConsumesWithoutRetry() {
        for code in [400, 401, 403, 404, 410, 422] {
            setUp()
            pasteboard.contents = link
            resolver.replies = [.status(code), .ok]
            let (result, error) = check(launch())
            XCTAssertNil(result)
            XCTAssertEqual(error as? DashlinkError, .httpStatus(code))
            XCTAssertTrue(consumed, "\(code) must be permanent")
            XCTAssertNil(pasteboard.contents)
            check(launch())
            XCTAssertEqual(resolver.requests.count, 1, "\(code) must not retry")
            XCTAssertTrue(misses.sent.isEmpty)
            tearDown()
        }
    }

    func testResolveFailureClassification() {
        XCTAssertTrue(ResolveFailure.isPermanent(DashlinkError.httpStatus(401)))
        XCTAssertTrue(ResolveFailure.isPermanent(DashlinkError.httpStatus(404)))
        XCTAssertFalse(ResolveFailure.isPermanent(DashlinkError.httpStatus(408)))
        XCTAssertFalse(ResolveFailure.isPermanent(DashlinkError.httpStatus(429)))
        XCTAssertFalse(ResolveFailure.isPermanent(DashlinkError.httpStatus(500)))
        XCTAssertFalse(ResolveFailure.isPermanent(URLError(.timedOut)))
        XCTAssertFalse(ResolveFailure.isPermanent(DashlinkError.decode))
    }

    // MARK: F1 counter and caps

    func testAttemptCounterIncrementedBeforeCall() {
        pasteboard.contents = link
        resolver.replies = [.hang]
        resolver.onFetch = { [unowned self] in
            XCTAssertEqual(self.defaults.integer(forKey: DynamicLinks.attemptsKey), 1)
        }
        let dl = launch()
        dl.performDeferredCheckIfNeeded { _, _ in }
        let deadline = Date().addingTimeInterval(5)
        while resolver.requests.isEmpty && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(resolver.requests.count, 1)
        // The app is killed mid-request: the attempt still counts on the next launch.
        resolver.onFetch = nil
        resolver.replies = [.status(500)]
        check(launch())
        XCTAssertEqual(defaults.integer(forKey: DynamicLinks.attemptsKey), 2)
        XCTAssertFalse(consumed)
    }

    func testF1_2_threeRetryableFailuresHitAttemptCap() {
        pasteboard.contents = link
        resolver.replies = [.status(500), .status(500), .status(500), .ok]
        check(launch())
        check(launch())
        XCTAssertFalse(consumed)
        check(launch())
        XCTAssertTrue(consumed)
        XCTAssertNil(pasteboard.contents)
        XCTAssertNil(defaults.string(forKey: DynamicLinks.pendingURLKey))
        check(launch())
        XCTAssertEqual(resolver.requests.count, 3)
        XCTAssertEqual(pasteboard.reads, 1)
        XCTAssertTrue(misses.sent.isEmpty, "a capped URL sends no miss")
    }

    func testF1_8_seventyTwoHourCapSettlesWithoutCalling() {
        pasteboard.contents = link
        resolver.replies = [.network, .ok]
        check(launch())
        XCTAssertFalse(consumed)
        clock.now = clock.now.addingTimeInterval(72 * 60 * 60)
        let (result, error) = check(launch())
        XCTAssertNil(result)
        XCTAssertNil(error)
        XCTAssertTrue(consumed)
        XCTAssertNil(pasteboard.contents)
        XCTAssertEqual(resolver.requests.count, 1)
        XCTAssertTrue(misses.sent.isEmpty, "a capped URL sends no miss")
    }

    func testRetryJustInsideWindowStillCalls() {
        pasteboard.contents = link
        resolver.replies = [.network, .ok]
        check(launch())
        clock.now = clock.now.addingTimeInterval(72 * 60 * 60 - 1)
        XCTAssertNotNil(check(launch()).0)
        XCTAssertEqual(resolver.requests.count, 2)
    }

    func testF1_4_concurrentChecksMakeOneRequest() {
        pasteboard.contents = link
        resolver.replies = [.hang]
        let dl = launch()
        let first = expectation(description: "first")
        let second = expectation(description: "second")
        var secondResult: (PendingDynamicLink?, Error?) = (nil, nil)
        dl.performDeferredCheckIfNeeded { _, _ in first.fulfill() }
        dl.performDeferredCheckIfNeeded { link, error in
            secondResult = (link, error)
            second.fulfill()
        }
        wait(for: [second], timeout: 5)
        XCTAssertNil(secondResult.0)
        XCTAssertNil(secondResult.1)
        XCTAssertEqual(resolver.requests.count, 1)
        resolver.held.first?(.success(["app_url": "https://example.com/item/1"]))
        wait(for: [first], timeout: 5)
        XCTAssertEqual(resolver.requests.count, 1)
    }

    func testF1_7_retryUsesSavedUrlWithoutReadingPasteboardAgain() {
        pasteboard.contents = link
        resolver.replies = [.network, .ok]
        check(launch())
        pasteboard.overwrite("unrelated text the user copied")
        let (result, _) = check(launch())
        XCTAssertNotNil(result)
        XCTAssertEqual(pasteboard.reads, 1)
        XCTAssertEqual(LinkParser.queryValue(resolver.requests[1], "click_id"), "cid-1")
        XCTAssertEqual(pasteboard.contents, "unrelated text the user copied", "only the link that was read is cleared")
        XCTAssertTrue(consumed)
    }

    // MARK: deferred_miss

    func testMissSentOnceWhenPasteboardEmpty() {
        let (result, error) = check(launch())
        XCTAssertNil(result)
        XCTAssertNil(error)
        XCTAssertTrue(consumed)
        XCTAssertEqual(pasteboard.reads, 0, "empty pasteboard is never read")
        XCTAssertEqual(misses.sent.count, 1)
        XCTAssertEqual(LinkParser.queryValue(misses.sent[0], "reason"), "pasteboard_empty")
        check(launch())
        check(launch())
        XCTAssertEqual(misses.sent.count, 1, "never on a later launch")
        XCTAssertTrue(resolver.requests.isEmpty)
    }

    func testMissSentWhenPasteboardHasNoDashlinkUrl() {
        pasteboard.contents = "https://other.example.com/promo"
        XCTAssertNil(check(launch()).0)
        XCTAssertEqual(misses.sent.count, 1)
        XCTAssertEqual(pasteboard.contents, "https://other.example.com/promo")
        XCTAssertTrue(consumed)
    }

    func testMissSentWhenPasteDenied() {
        pasteboard.contents = link
        pasteboard.denied = true
        XCTAssertNil(check(launch()).0)
        XCTAssertEqual(misses.sent.count, 1)
        XCTAssertTrue(consumed)
        check(launch())
        XCTAssertEqual(pasteboard.reads, 1, "no re-prompt")
        XCTAssertTrue(resolver.requests.isEmpty)
    }

    func testNoMissWhenPasteboardRetrievalDisabled() {
        check(launch(enabled: false))
        XCTAssertTrue(consumed)
        XCTAssertTrue(misses.sent.isEmpty)
        XCTAssertEqual(pasteboard.reads, 0)
    }

    func testNoMissWhenOpenedByUniversalLink() {
        let dl = launch()
        let opened = expectation(description: "universal link")
        dl.handleUniversalLink(URL(string: link)!) { _, _ in opened.fulfill() }
        wait(for: [opened], timeout: 5)
        check(dl)
        XCTAssertTrue(misses.sent.isEmpty)
        XCTAssertTrue(consumed)
    }

    func testNoMissOnSuccessfulRecoveryOrWhileRetrying() {
        pasteboard.contents = link
        resolver.replies = [.status(503), .ok]
        check(launch())
        XCTAssertTrue(misses.sent.isEmpty, "a retrying URL sends no miss")
        check(launch())
        check(launch())
        XCTAssertTrue(misses.sent.isEmpty, "a recovered URL sends no miss")
    }

    func testMissUrlContract() {
        let url = LinkParser.deferredMissURL(hosts: ["brand.dshl.in"], reason: "pasteboard_empty", sdkVersion: DynamicLinks.sdkVersion)!
        XCTAssertEqual(url.absoluteString, "https://brand.dshl.in/_dl/deferred-miss?platform=ios&reason=pasteboard_empty&sdk=ios&sdk_version=1.1.0")
        let fallback = LinkParser.deferredMissURL(hosts: [], reason: "pasteboard_empty", sdkVersion: "1.0.3")!
        XCTAssertEqual(fallback.host, "dshl.in")
        XCTAssertNil(LinkParser.queryValue(fallback, "click_id"))
        XCTAssertEqual(LinkParser.missHost([" HTTPS://Brand.dshl.in/ "]), "brand.dshl.in")
    }

    func testMissRequestIsPostWithKeyAndNoBody() {
        let url = URL(string: "https://dshl.in/_dl/deferred-miss?platform=ios&reason=pasteboard_empty&sdk=ios&sdk_version=1.0.3")!
        let request = ResolveClient.missRequest(url, apiKey: "dlk_sdk_test")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-API-Key"), "dlk_sdk_test")
        XCTAssertNil(request.httpBody)
    }
}
