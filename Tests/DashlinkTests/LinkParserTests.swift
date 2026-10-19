import XCTest
@testable import Dashlink

final class LinkParserTests: XCTestCase {
    func testClickIdFromDlCid() {
        let url = URL(string: "https://yourbrand.dshl.in/Ab12Cd?dl_cid=cid-join-1")!
        XCTAssertEqual(LinkParser.clickId(from: url), "cid-join-1")
    }

    func testIsDynamicLinkRejectsWellKnown() {
        let url = URL(string: "https://yourbrand.dshl.in/.well-known/apple-app-site-association")!
        XCTAssertFalse(LinkParser.isDynamicLink(url, hosts: ["yourbrand.dshl.in"]))
    }

    func testIsDynamicLinkAcceptsBackHalf() {
        let url = URL(string: "https://yourbrand.dshl.in/Ab12Cd")!
        XCTAssertTrue(LinkParser.isDynamicLink(url, hosts: ["yourbrand.dshl.in"]))
        XCTAssertFalse(LinkParser.isDynamicLink(url, hosts: ["other.dshl.in"]))
    }

    func testResolveQueryAddsDeferredContract() {
        let url = URL(string: "https://yourbrand.dshl.in/Ab12Cd?dl_cid=cid-1")!
        let out = LinkParser.withResolveQuery(
            url,
            platform: "ios",
            deferred: true,
            match: "pasteboard",
            clickId: "cid-1",
            sdkVersion: "1.0.0",
            firstOpen: true
        )
        let items = URLComponents(url: out, resolvingAgainstBaseURL: false)!.queryItems!
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        XCTAssertEqual(value("format"), "json")
        XCTAssertEqual(value("deferred"), "1")
        XCTAssertEqual(value("match"), "pasteboard")
        XCTAssertEqual(value("click_id"), "cid-1")
        XCTAssertEqual(value("first_open"), "1")
        XCTAssertEqual(value("sdk"), "ios")
        XCTAssertEqual(value("sdk_version"), "1.0.0")
    }

    func testHttpsURLExtractsFromClipboardNoise() {
        let raw = "Copied https://yourbrand.dshl.in/Ab12Cd?dl_cid=z9 for Dashlink"
        XCTAssertEqual(LinkParser.httpsURL(in: raw)?.host, "yourbrand.dshl.in")
        XCTAssertEqual(LinkParser.clickId(from: LinkParser.httpsURL(in: raw)!), "z9")
    }

    func testPendingFromJson() throws {
        let fields = [
            "app_url": "https://example.com/article/1",
            "click_id": "cid-1",
            "is_deferred": "1",
            "match_type": "pasteboard",
            "outcome": "deferred_open",
            "utm_source": "sms",
        ]
        let pending = PendingDynamicLink.from(fields: fields, shortUrl: URL(string: "https://yourbrand.dshl.in/Ab12Cd"))
        XCTAssertEqual(pending.appUrl?.absoluteString, "https://example.com/article/1")
        XCTAssertTrue(pending.isDeferred)
        XCTAssertEqual(pending.clickId, "cid-1")
        XCTAssertEqual(pending.matchType, "pasteboard")
    }

    func testParseResolveObject() throws {
        let data = Data("{\"app_url\":\"x\",\"is_deferred\":\"0\"}".utf8)
        let fields = try ResolveClient.parse(data)
        XCTAssertEqual(fields["app_url"], "x")
    }

    func testNormalizeSdkApiKeyRequiresPrefix() throws {
        XCTAssertEqual(try normalizeSdkApiKey("dlk_sdk_abc"), "dlk_sdk_abc")
        XCTAssertThrowsError(try normalizeSdkApiKey("dlk_live_rest"))
    }
}
