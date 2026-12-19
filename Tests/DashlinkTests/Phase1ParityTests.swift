import Foundation
import XCTest
@testable import Dashlink

/// Records structured resolves and the headers passed with each request.
final class RecordingJSONResolver: ResolveFetching {
    var responses: [[String: Any]] = []
    var requests: [URL] = []
    var headers: [[String: String]] = []

    func fetch(_ url: URL, apiKey: String, completion: @escaping (Result<[String: String], Error>) -> Void) {
        completion(.success([:]))
    }

    func fetchJSON(
        _ url: URL,
        apiKey: String,
        headers: [String: String],
        completion: @escaping (Result<[String: Any], Error>) -> Void
    ) {
        requests.append(url)
        self.headers.append(headers)
        let body = responses.isEmpty ? ["app_url": "https://example.com/item/1"] : responses.removeFirst()
        completion(.success(body))
    }
}

final class Phase1ParityTests: XCTestCase {
    var defaults: UserDefaults!
    var suite: String!
    let shortUrl = URL(string: "https://demo.dshl.in/Ab12Cd")!

    override func setUp() {
        super.setUp()
        suite = "dashlink-phase1-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
        defaults.set("dlk_sdk_test", forKey: DynamicLinks.apiKeyDefaultsKey)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func json(_ text: String) throws -> [String: Any] {
        try ResolveClient.parseJSON(Data(text.utf8))
    }

    // MARK: 1.0.x initializer compatibility

    func testLegacyInitializerCallStillCompilesWithDefaults() {
        let legacy = PendingDynamicLink(
            appUrl: URL(string: "https://example.com/a"),
            destinationUrl: nil,
            fallbackUrl: nil,
            clickId: "cid",
            isDeferred: true,
            matchType: "pasteboard",
            outcome: "deferred_open",
            utmSource: "sms",
            utmMedium: "chat",
            utmCampaign: "launch",
            shortUrl: shortUrl
        )
        XCTAssertNil(legacy.utmTerm)
        XCTAssertNil(legacy.utmContent)
        XCTAssertNil(legacy.utmId)
        XCTAssertFalse(legacy.isFirstOpen)
        XCTAssertNil(legacy.deepLinkValue)
        XCTAssertEqual(legacy.params, [:])
        XCTAssertNil(legacy.matchConfidence)
        XCTAssertEqual(legacy.clickId, "cid")

        let minimal = PendingDynamicLink(appUrl: nil)
        XCTAssertNil(minimal.appUrl)
        XCTAssertEqual(minimal.params, [:])
    }

    func testLegacyFlatParserStillWorks() {
        let pending = PendingDynamicLink.from(
            fields: ["app_url": "https://example.com/article/1", "is_deferred": "1", "utm_source": "sms"],
            shortUrl: shortUrl
        )
        XCTAssertEqual(pending.appUrl?.absoluteString, "https://example.com/article/1")
        XCTAssertTrue(pending.isDeferred)
        XCTAssertEqual(pending.utmSource, "sms")
        XCTAssertEqual(pending.params, [:])
        XCTAssertFalse(pending.isFirstOpen)
    }

    // MARK: Old edge (missing fields)

    func testOldEdgeResponseDefaultsNewFields() throws {
        let obj = try json("""
        {"destination_url":"https://example.com/d","app_url":"https://example.com/a","fallback_url":"",
         "platform":"ios","outcome":"deferred_open","link_type":"dynamic","click_id":"cid-1",
         "is_deferred":"1","match_type":"pasteboard","utm_source":"sms"}
        """)
        let p = PendingDynamicLink.from(json: obj, shortUrl: shortUrl, isFirstOpen: true)
        XCTAssertEqual(p.appUrl?.absoluteString, "https://example.com/a")
        XCTAssertNil(p.fallbackUrl)
        XCTAssertTrue(p.isDeferred)
        XCTAssertEqual(p.utmSource, "sms")
        XCTAssertNil(p.utmTerm)
        XCTAssertNil(p.utmContent)
        XCTAssertNil(p.utmId)
        XCTAssertNil(p.deepLinkValue)
        XCTAssertEqual(p.params, [:])
        XCTAssertNil(p.matchConfidence)
        XCTAssertTrue(p.isFirstOpen)
    }

    func testNullNewFieldsDefault() throws {
        let obj = try json("""
        {"app_url":"https://example.com/a","deep_link_value":null,"params":null,"utm_term":null,
         "utm_content":"","utm_id":null,"match_confidence":null}
        """)
        let p = PendingDynamicLink.from(json: obj, shortUrl: shortUrl, isFirstOpen: false)
        XCTAssertNil(p.deepLinkValue)
        XCTAssertEqual(p.params, [:])
        XCTAssertNil(p.utmTerm)
        XCTAssertNil(p.utmContent)
        XCTAssertNil(p.utmId)
        XCTAssertNil(p.matchConfidence)
        XCTAssertFalse(p.isFirstOpen)
    }

    func testEmptyParamsObjectGivesEmptyDictionary() throws {
        let obj = try json(#"{"app_url":"https://example.com/a","params":{}}"#)
        XCTAssertEqual(PendingDynamicLink.from(json: obj, shortUrl: shortUrl, isFirstOpen: false).params, [:])
    }

    func testStructuredParseKeepsNestedParamsObject() throws {
        let data = Data(#"{"app_url":"a","params":{"screen":"product","id":"42"},"match_confidence":0.5}"#.utf8)
        let obj = try ResolveClient.parseJSON(data)
        XCTAssertNotNil(obj["params"] as? [String: Any])
        // Legacy flat parse is unchanged.
        let flat = try ResolveClient.parse(data)
        XCTAssertEqual(flat["app_url"], "a")
    }

    // MARK: G1

    func testG1DeepLinkValueAndParamsWithEmojiRoundTrip() throws {
        let obj = try json("""
        {"app_url":"https://example.com/a","deep_link_value":"product/👋🏽/日本",
         "params":{"title":"नमस्ते 🙏🏽","emoji":"👨‍👩‍👧‍👦","plain":"ok","nested":{"x":"y"},"num":3}}
        """)
        let p = PendingDynamicLink.from(json: obj, shortUrl: shortUrl, isFirstOpen: false)
        XCTAssertEqual(p.deepLinkValue, "product/👋🏽/日本")
        XCTAssertEqual(p.params, ["title": "नमस्ते 🙏🏽", "emoji": "👨‍👩‍👧‍👦", "plain": "ok"])

        let stored = try XCTUnwrap(p.storedJSONData())
        let restored = try XCTUnwrap(PendingDynamicLink.fromStoredJSONData(stored))
        XCTAssertEqual(restored, p)
        XCTAssertEqual(restored.deepLinkValue, "product/👋🏽/日本")
        XCTAssertEqual(restored.params["title"], "नमस्ते 🙏🏽")
    }

    // MARK: G2

    func testG2UtmFieldsFirstOpenAndMatchConfidence() throws {
        let obj = try json("""
        {"app_url":"https://example.com/a","utm_source":"s","utm_medium":"m","utm_campaign":"c",
         "utm_term":"t","utm_content":"co","utm_id":"id-1","match_confidence":0.87}
        """)
        let p = PendingDynamicLink.from(json: obj, shortUrl: shortUrl, isFirstOpen: true)
        XCTAssertEqual(p.utmSource, "s")
        XCTAssertEqual(p.utmMedium, "m")
        XCTAssertEqual(p.utmCampaign, "c")
        XCTAssertEqual(p.utmTerm, "t")
        XCTAssertEqual(p.utmContent, "co")
        XCTAssertEqual(p.utmId, "id-1")
        XCTAssertTrue(p.isFirstOpen)
        XCTAssertEqual(try XCTUnwrap(p.matchConfidence), 0.87, accuracy: 0.0001)

        let restored = try XCTUnwrap(PendingDynamicLink.fromStoredJSONData(try XCTUnwrap(p.storedJSONData())))
        XCTAssertEqual(restored, p)
        XCTAssertTrue(restored.isFirstOpen)
    }

    func testMatchConfidenceParsing() throws {
        XCTAssertNil(PendingDynamicLink.parseConfidence(nil))
        XCTAssertNil(PendingDynamicLink.parseConfidence(NSNull()))
        XCTAssertNil(PendingDynamicLink.parseConfidence(true))
        XCTAssertNil(PendingDynamicLink.parseConfidence("abc"))
        XCTAssertEqual(PendingDynamicLink.parseConfidence("0.25"), 0.25)
        XCTAssertEqual(PendingDynamicLink.parseConfidence(NSNumber(value: 1)), 1)
        XCTAssertNil(PendingDynamicLink.parseConfidence(Double.nan))
        XCTAssertNil(PendingDynamicLink.parseConfidence(Double.infinity))
    }

    // MARK: Stored links

    func makeSDK(_ resolver: ResolveFetching, pasteboard: PasteboardReading = FakePasteboard()) -> DynamicLinks {
        let dl = DynamicLinks(defaults: defaults, resolve: resolver, missSender: FakeMissSender(), pasteboard: pasteboard)
        dl.dynamicLinkHosts = ["demo.dshl.in"]
        dl.pasteboardRetrievalEnabled = { true }
        return dl
    }

    func openUniversal(_ dl: DynamicLinks, _ url: String) -> PendingDynamicLink? {
        let done = expectation(description: "universal link")
        var out: PendingDynamicLink?
        dl.handleUniversalLink(URL(string: url)!) { link, _ in
            out = link
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        return out
    }

    func deferred(_ dl: DynamicLinks) -> PendingDynamicLink? {
        let done = expectation(description: "deferred")
        var out: PendingDynamicLink?
        dl.performDeferredCheckIfNeeded { link, _ in
            out = link
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        return out
    }

    func testStoredLinksFirstWrittenOnceLatestUpdatedAndCleared() throws {
        let resolver = RecordingJSONResolver()
        resolver.responses = [
            ["app_url": "https://example.com/1", "deep_link_value": "one 👋🏽", "params": ["k": "v1"]],
            ["app_url": "https://example.com/2", "params": ["k": "v2"]],
        ]
        let dl = makeSDK(resolver)
        XCTAssertNil(dl.getFirstLink())
        XCTAssertNil(dl.getLatestLink())

        let first = try XCTUnwrap(openUniversal(dl, "https://demo.dshl.in/One111"))
        XCTAssertFalse(first.isFirstOpen)
        XCTAssertEqual(dl.getFirstLink(), first)
        XCTAssertEqual(dl.getLatestLink(), first)

        let second = try XCTUnwrap(openUniversal(dl, "https://demo.dshl.in/Two222"))
        XCTAssertEqual(dl.getFirstLink(), first, "first link is written once")
        XCTAssertEqual(dl.getFirstLink()?.deepLinkValue, "one 👋🏽")
        XCTAssertEqual(dl.getLatestLink(), second)

        // New instance on the same storage, like an app restart.
        let relaunched = makeSDK(RecordingJSONResolver())
        XCTAssertEqual(relaunched.getFirstLink(), first)
        XCTAssertEqual(relaunched.getLatestLink(), second)
        XCTAssertEqual(relaunched.getLatestLink()?.params, ["k": "v2"])

        relaunched.clearStoredLinks()
        XCTAssertNil(relaunched.getFirstLink())
        XCTAssertNil(relaunched.getLatestLink())
        XCTAssertNil(defaults.data(forKey: LinkStore.firstLinkKey))
        XCTAssertNil(defaults.data(forKey: LinkStore.latestLinkKey))

        resolver.responses = [["app_url": "https://example.com/3"]]
        let third = try XCTUnwrap(openUniversal(dl, "https://demo.dshl.in/Three3"))
        XCTAssertEqual(dl.getFirstLink(), third, "after clear the next resolve fills first again")
    }

    func testDeferredResolveStoresFirstOpenLink() throws {
        let resolver = RecordingJSONResolver()
        resolver.responses = [["app_url": "https://example.com/d", "is_deferred": "1", "utm_term": "t"]]
        let dl = makeSDK(resolver, pasteboard: FakePasteboard("https://demo.dshl.in/Ab12Cd?dl_cid=cid-1"))
        let link = try XCTUnwrap(deferred(dl))
        XCTAssertTrue(link.isFirstOpen)
        XCTAssertTrue(link.isDeferred)
        XCTAssertEqual(link.utmTerm, "t")
        XCTAssertEqual(dl.getFirstLink(), link)
        XCTAssertTrue(try XCTUnwrap(dl.getLatestLink()).isFirstOpen)
    }

    func testFailedResolveDoesNotStore() {
        let resolver = FakeResolver()
        resolver.replies = [.status(404)]
        let dl = makeSDK(resolver)
        XCTAssertNil(openUniversal(dl, "https://demo.dshl.in/None00"))
        XCTAssertNil(dl.getFirstLink())
        XCTAssertNil(dl.getLatestLink())
    }

    func testStoredLinkKeysAreDedicated() {
        XCTAssertEqual(LinkStore.firstLinkKey, "ai.dashlink.sdk.firstLink")
        XCTAssertEqual(LinkStore.latestLinkKey, "ai.dashlink.sdk.latestLink")
    }

    // MARK: First-open signal headers

    func testLanguageNormalization() {
        XCTAssertEqual(FirstOpenSignals.normalizeLanguageTag("en-IN"), "en")
        XCTAssertEqual(FirstOpenSignals.normalizeLanguageTag("HI_in"), "hi")
        XCTAssertEqual(FirstOpenSignals.normalizeLanguageTag("fr-FR,fr;q=0.9"), "fr")
        XCTAssertEqual(FirstOpenSignals.normalizeLanguageTag("iw"), "he")
        XCTAssertEqual(FirstOpenSignals.normalizeLanguageTag("iw-IL"), "he")
        XCTAssertEqual(FirstOpenSignals.normalizeLanguageTag("in"), "id")
        XCTAssertEqual(FirstOpenSignals.normalizeLanguageTag("ji"), "yi")
        XCTAssertEqual(FirstOpenSignals.normalizeLanguageTag(" pt-BR "), "pt")
        XCTAssertNil(FirstOpenSignals.normalizeLanguageTag(nil))
        XCTAssertNil(FirstOpenSignals.normalizeLanguageTag(""))
        XCTAssertNil(FirstOpenSignals.normalizeLanguageTag("   "))
        XCTAssertNil(FirstOpenSignals.normalizeLanguageTag("*"))
    }

    func testInstallAgeIsWholeMilliseconds() {
        XCTAssertEqual(FirstOpenSignals.installAgeValue(0), "0")
        XCTAssertEqual(FirstOpenSignals.installAgeValue(1_500), "1500")
        XCTAssertEqual(FirstOpenSignals.installAgeValue(90_061_234), "90061234")
        XCTAssertNil(FirstOpenSignals.installAgeValue(nil))
        XCTAssertNil(FirstOpenSignals.installAgeValue(-1))
    }

    func testHeaderConditions() {
        let both = FirstOpenSignals.buildHeaders(
            firstOpen: true, clickId: "cid", probabilisticMatchingEnabled: true,
            languageTag: "de-DE", elapsedSinceInstallMs: 4_321
        )
        XCTAssertEqual(both, ["Accept-Language": "de", "X-DL-Install-Age": "4321"])

        XCTAssertEqual(FirstOpenSignals.buildHeaders(
            firstOpen: false, clickId: "cid", probabilisticMatchingEnabled: true,
            languageTag: "de", elapsedSinceInstallMs: 1), [:])
        XCTAssertEqual(FirstOpenSignals.buildHeaders(
            firstOpen: true, clickId: nil, probabilisticMatchingEnabled: true,
            languageTag: "de", elapsedSinceInstallMs: 1), [:])
        XCTAssertEqual(FirstOpenSignals.buildHeaders(
            firstOpen: true, clickId: "", probabilisticMatchingEnabled: true,
            languageTag: "de", elapsedSinceInstallMs: 1), [:])
        XCTAssertEqual(FirstOpenSignals.buildHeaders(
            firstOpen: true, clickId: "cid", probabilisticMatchingEnabled: false,
            languageTag: "de", elapsedSinceInstallMs: 1), [:])

        XCTAssertEqual(FirstOpenSignals.buildHeaders(
            firstOpen: true, clickId: "cid", probabilisticMatchingEnabled: true,
            languageTag: "*", elapsedSinceInstallMs: 7), ["X-DL-Install-Age": "7"])
        XCTAssertEqual(FirstOpenSignals.buildHeaders(
            firstOpen: true, clickId: "cid", probabilisticMatchingEnabled: true,
            languageTag: "de", elapsedSinceInstallMs: -5), ["Accept-Language": "de"])
        XCTAssertEqual(FirstOpenSignals.buildHeaders(
            firstOpen: true, clickId: "cid", probabilisticMatchingEnabled: true,
            languageTag: "de", elapsedSinceInstallMs: nil), ["Accept-Language": "de"])
    }

    func testDeferredResolveSendsHeadersAndOptOutOmitsThem() {
        let resolver = RecordingJSONResolver()
        let dl = makeSDK(resolver, pasteboard: FakePasteboard("https://demo.dshl.in/Ab12Cd?dl_cid=cid-1"))
        dl.languageTagProvider = { "iw-IL" }
        dl.installAgeProvider = { 12_345 }
        XCTAssertTrue(dl.isProbabilisticMatchingEnabled(), "default is true")
        XCTAssertNotNil(deferred(dl))
        XCTAssertEqual(resolver.headers.first, ["Accept-Language": "he", "X-DL-Install-Age": "12345"])

        // Opt out, persisted, on a fresh install state.
        defaults.set(false, forKey: "ai.dashlink.sdk.deferredChecked")
        let retryPasteboard = FakePasteboard("https://demo.dshl.in/Ab12Cd?dl_cid=cid-1")
        let dl2 = makeSDK(resolver, pasteboard: retryPasteboard)
        dl2.languageTagProvider = { "iw-IL" }
        dl2.installAgeProvider = { 12_345 }
        dl2.setProbabilisticMatchingEnabled(false)
        XCTAssertFalse(makeSDK(resolver).isProbabilisticMatchingEnabled())
        XCTAssertNotNil(deferred(dl2))
        XCTAssertEqual(resolver.headers.last, [:])

        dl.setProbabilisticMatchingEnabled(true)
        XCTAssertTrue(dl.isProbabilisticMatchingEnabled())
    }

    func testDeferredResolveWithoutClickIdSendsNoHeaders() {
        let resolver = RecordingJSONResolver()
        let dl = makeSDK(resolver, pasteboard: FakePasteboard("https://demo.dshl.in/Ab12Cd"))
        dl.languageTagProvider = { "en-US" }
        dl.installAgeProvider = { 10 }
        XCTAssertNotNil(deferred(dl))
        XCTAssertEqual(resolver.headers.first, [:])
    }

    func testUniversalLinkResolveSendsNoHeaders() {
        let resolver = RecordingJSONResolver()
        let dl = makeSDK(resolver)
        dl.languageTagProvider = { "en-US" }
        dl.installAgeProvider = { 10 }
        XCTAssertNotNil(openUniversal(dl, "https://demo.dshl.in/Ab12Cd?dl_cid=cid-1"))
        XCTAssertEqual(resolver.headers.first, [:])
    }

    // MARK: F1-12 continuity

    func testF1_12_deferredCheckedFlagFromOlderSDKKeepsDeferredCheckSkipped() {
        // 1.0.2 / 1.0.3 wrote this exact key when the deferred check finished.
        defaults.set(true, forKey: "ai.dashlink.sdk.deferredChecked")
        let pasteboard = FakePasteboard("https://demo.dshl.in/Ab12Cd?dl_cid=cid-upgrade")
        let resolver = RecordingJSONResolver()
        let upgraded = makeSDK(resolver, pasteboard: pasteboard)

        let done = expectation(description: "deferred")
        var result: (PendingDynamicLink?, Error?) = (nil, nil)
        upgraded.performDeferredCheckIfNeeded { link, error in
            result = (link, error)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)

        XCTAssertNil(result.0)
        XCTAssertNil(result.1)
        XCTAssertEqual(pasteboard.reads, 0, "no second deferred pasteboard read after upgrade")
        XCTAssertTrue(resolver.requests.isEmpty)
        XCTAssertTrue(defaults.bool(forKey: "ai.dashlink.sdk.deferredChecked"))

        // Resolving and storing links, and clearing them, never resets the flag.
        _ = openUniversal(upgraded, "https://demo.dshl.in/Live11")
        upgraded.clearStoredLinks()
        upgraded.setProbabilisticMatchingEnabled(false)
        XCTAssertTrue(defaults.bool(forKey: "ai.dashlink.sdk.deferredChecked"))
        _ = deferred(makeSDK(resolver, pasteboard: pasteboard))
        XCTAssertEqual(pasteboard.reads, 0)
        XCTAssertEqual(resolver.requests.count, 1, "only the live Universal Link resolve ran")
        XCTAssertEqual(LinkParser.queryValue(resolver.requests[0], "deferred"), "0")
    }

    func testF1_12_keyNameUnchangedSince102() {
        let dl = makeSDK(RecordingJSONResolver(), pasteboard: FakePasteboard("https://demo.dshl.in/Ab12Cd?dl_cid=c"))
        _ = deferred(dl)
        XCTAssertTrue(defaults.bool(forKey: "ai.dashlink.sdk.deferredChecked"),
                      "the deferred check still records completion under the 1.0.2 key")
    }
}
