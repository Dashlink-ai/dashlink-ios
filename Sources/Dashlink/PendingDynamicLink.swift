import Foundation

/// Resolved Dynamic Link payload from `GET /{back_half}?format=json`.
public struct PendingDynamicLink: Equatable, Sendable {
    public let appUrl: URL?
    public let destinationUrl: URL?
    public let fallbackUrl: URL?
    public let clickId: String?
    public let isDeferred: Bool
    public let matchType: String?
    public let outcome: String?
    public let utmSource: String?
    public let utmMedium: String?
    public let utmCampaign: String?
    public let shortUrl: URL?
    // G2
    public let utmTerm: String?
    public let utmContent: String?
    public let utmId: String?
    /// `true` only when this link came from the install's first-open deferred check.
    public let isFirstOpen: Bool
    // G1
    public let deepLinkValue: String?
    public let params: [String: String]
    public let matchConfidence: Double?

    /// Creates a resolved link. The seven fields added after `shortUrl` all have
    /// defaults, so every call written against SDK 1.0.x still compiles unchanged.
    public init(
        appUrl: URL?,
        destinationUrl: URL? = nil,
        fallbackUrl: URL? = nil,
        clickId: String? = nil,
        isDeferred: Bool = false,
        matchType: String? = nil,
        outcome: String? = nil,
        utmSource: String? = nil,
        utmMedium: String? = nil,
        utmCampaign: String? = nil,
        shortUrl: URL? = nil,
        utmTerm: String? = nil,
        utmContent: String? = nil,
        utmId: String? = nil,
        isFirstOpen: Bool = false,
        deepLinkValue: String? = nil,
        params: [String: String] = [:],
        matchConfidence: Double? = nil
    ) {
        self.appUrl = appUrl
        self.destinationUrl = destinationUrl
        self.fallbackUrl = fallbackUrl
        self.clickId = clickId
        self.isDeferred = isDeferred
        self.matchType = matchType
        self.outcome = outcome
        self.utmSource = utmSource
        self.utmMedium = utmMedium
        self.utmCampaign = utmCampaign
        self.shortUrl = shortUrl
        self.utmTerm = utmTerm
        self.utmContent = utmContent
        self.utmId = utmId
        self.isFirstOpen = isFirstOpen
        self.deepLinkValue = deepLinkValue
        self.params = params
        self.matchConfidence = matchConfidence
    }

    /// Build from a flat string map (legacy flattened parse). Kept for source
    /// compatibility with 1.0.x; prefer `from(json:shortUrl:isFirstOpen:)` so a
    /// nested `params` object is preserved.
    public static func from(fields: [String: String], shortUrl: URL?) -> PendingDynamicLink {
        func url(_ key: String) -> URL? {
            guard let raw = fields[key], !raw.isEmpty else { return nil }
            return URL(string: raw)
        }
        let app = url("app_url") ?? url("destination_url")
        let deferred = fields["is_deferred"] == "1" || fields["is_deferred"] == "true"
        return PendingDynamicLink(
            appUrl: app,
            destinationUrl: url("destination_url"),
            fallbackUrl: url("fallback_url"),
            clickId: fields["click_id"].flatMap { $0.isEmpty ? nil : $0 },
            isDeferred: deferred,
            matchType: fields["match_type"].flatMap { $0.isEmpty ? nil : $0 },
            outcome: fields["outcome"].flatMap { $0.isEmpty ? nil : $0 },
            utmSource: fields["utm_source"].flatMap { $0.isEmpty ? nil : $0 },
            utmMedium: fields["utm_medium"].flatMap { $0.isEmpty ? nil : $0 },
            utmCampaign: fields["utm_campaign"].flatMap { $0.isEmpty ? nil : $0 },
            shortUrl: shortUrl,
            utmTerm: fields["utm_term"].flatMap { $0.isEmpty ? nil : $0 },
            utmContent: fields["utm_content"].flatMap { $0.isEmpty ? nil : $0 },
            utmId: fields["utm_id"].flatMap { $0.isEmpty ? nil : $0 },
            isFirstOpen: false,
            deepLinkValue: fields["deep_link_value"].flatMap { $0.isEmpty ? nil : $0 },
            params: [:],
            matchConfidence: fields["match_confidence"].flatMap { parseConfidence($0) }
        )
    }

    /// Build from a structured JSON resolve response. Missing fields (older edge)
    /// default to `nil` / `[:]` / `false`. `isFirstOpen` comes from the SDK's
    /// own request (`first_open=1`), not from the response.
    static func from(json: [String: Any], shortUrl: URL?, isFirstOpen: Bool) -> PendingDynamicLink {
        func url(_ key: String) -> URL? {
            guard let raw = nonEmptyString(json[key]) else { return nil }
            return URL(string: raw)
        }
        let destination = nonEmptyString(json["destination_url"])
        let app = url("app_url") ?? url("destination_url")
        return PendingDynamicLink(
            appUrl: app,
            destinationUrl: destination.flatMap { URL(string: $0) },
            fallbackUrl: url("fallback_url"),
            clickId: nonEmptyString(json["click_id"]),
            isDeferred: parseBool(json["is_deferred"]),
            matchType: nonEmptyString(json["match_type"]),
            outcome: nonEmptyString(json["outcome"]),
            utmSource: nonEmptyString(json["utm_source"]),
            utmMedium: nonEmptyString(json["utm_medium"]),
            utmCampaign: nonEmptyString(json["utm_campaign"]),
            shortUrl: shortUrl ?? url("short_url"),
            utmTerm: nonEmptyString(json["utm_term"]),
            utmContent: nonEmptyString(json["utm_content"]),
            utmId: nonEmptyString(json["utm_id"]),
            isFirstOpen: isFirstOpen,
            deepLinkValue: nonEmptyString(json["deep_link_value"]),
            params: parseParams(json["params"]),
            matchConfidence: parseConfidence(json["match_confidence"])
        )
    }

    // MARK: Local storage (first / latest link)

    /// JSON of the model, keyed by the resolve field names, for `UserDefaults`.
    func storedJSONData() -> Data? {
        var obj: [String: Any] = [:]
        if let appUrl { obj["app_url"] = appUrl.absoluteString }
        if let destinationUrl { obj["destination_url"] = destinationUrl.absoluteString }
        if let fallbackUrl { obj["fallback_url"] = fallbackUrl.absoluteString }
        if let clickId { obj["click_id"] = clickId }
        obj["is_deferred"] = isDeferred ? "1" : "0"
        if let matchType { obj["match_type"] = matchType }
        if let outcome { obj["outcome"] = outcome }
        if let utmSource { obj["utm_source"] = utmSource }
        if let utmMedium { obj["utm_medium"] = utmMedium }
        if let utmCampaign { obj["utm_campaign"] = utmCampaign }
        if let shortUrl { obj["short_url"] = shortUrl.absoluteString }
        if let utmTerm { obj["utm_term"] = utmTerm }
        if let utmContent { obj["utm_content"] = utmContent }
        if let utmId { obj["utm_id"] = utmId }
        obj["is_first_open"] = isFirstOpen
        if let deepLinkValue { obj["deep_link_value"] = deepLinkValue }
        obj["params"] = params
        if let matchConfidence, matchConfidence.isFinite { obj["match_confidence"] = matchConfidence }
        return try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    }

    static func fromStoredJSONData(_ data: Data) -> PendingDynamicLink? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return from(json: obj, shortUrl: nil, isFirstOpen: parseBool(obj["is_first_open"]))
    }

    // MARK: Field helpers

    private static func nonEmptyString(_ raw: Any?) -> String? {
        guard let raw, !(raw is NSNull) else { return nil }
        if let s = raw as? String { return s.isEmpty ? nil : s }
        return nil
    }

    static func parseBool(_ raw: Any?) -> Bool {
        guard let raw, !(raw is NSNull) else { return false }
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber { return n.intValue == 1 }
        if let s = raw as? String { return s == "1" || s.lowercased() == "true" }
        return false
    }

    static func parseConfidence(_ raw: Any?) -> Double? {
        guard let raw, !(raw is NSNull) else { return nil }
        var value: Double?
        if let n = raw as? NSNumber {
            // JSON `true`/`false` arrive as NSNumber on Apple platforms and as Bool on Linux.
            if type(of: n) == type(of: NSNumber(value: true)) { return nil }
            value = n.doubleValue
        } else if let s = raw as? String {
            value = Double(s.trimmingCharacters(in: .whitespaces))
        }
        guard let value, value.isFinite else { return nil }
        return value
    }

    /// `params` is a string-to-string object. Non-string values are skipped;
    /// a missing, null or non-object `params` gives `[:]`.
    static func parseParams(_ raw: Any?) -> [String: String] {
        guard let obj = raw as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (key, value) in obj {
            if let s = value as? String { out[key] = s }
        }
        return out
    }
}

public enum DashlinkError: Error, LocalizedError, Equatable {
    case invalidURL
    case httpStatus(Int)
    case emptyBody
    case decode
    case notConfigured
    case invalidAPIKey
    // Phase 2 G4 createLink
    /// 401: missing, invalid, expired, revoked or paused-org SDK key.
    case unauthorized
    /// 403 `scope_missing`: the SDK key is not enabled for link creation.
    case scopeMissing
    /// 403 `sdk_create_disabled`: the organization kill switch is on.
    case createDisabled
    /// 403 `key_owner_invalid`: the key creator is no longer an active org member.
    case keyOwnerInvalid
    /// 402 `quota_exceeded`: plan quota exhausted (not retryable until reset or plan change).
    case quotaExceeded
    /// 429 `rate_limited` or `daily_cap_exceeded`; `retryAfter` is the `Retry-After` seconds.
    case rateLimited(retryAfter: TimeInterval?)
    /// 422 `invalid_destination`.
    case invalidDestination
    /// 422 `domain_not_allowed`: destination host not in the org allow-list.
    case domainNotAllowed
    /// 422 `allow_list_empty`.
    case allowListEmpty
    /// 422 `template_not_found`.
    case templateNotFound
    /// 422 `back_half_taken`.
    case backHalfTaken
    /// Transport failure or timeout after retries (SDK error `network`).
    case network
    /// Other server error carrying the server `code`, e.g. 403 `subscription_required`
    /// or other 422 validation codes.
    case apiError(status: Int, code: String, message: String?)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid Dynamic Link URL"
        case .httpStatus(let code): return "JSON resolve failed HTTP \(code)"
        case .emptyBody: return "JSON resolve returned an empty body"
        case .decode: return "JSON resolve body was not an object"
        case .notConfigured: return "Call DynamicLinks.configure(apiKey:) before resolving"
        case .invalidAPIKey: return "DynamicLinks.configure requires a Dynamic Link API key (prefix dlk_sdk_)"
        case .unauthorized: return "SDK API key is missing, invalid, expired or revoked"
        case .scopeMissing: return "This SDK API key is not enabled for link creation"
        case .createDisabled: return "In-app SDK link creation is disabled for this organization"
        case .keyOwnerInvalid: return "The creator of this API key is no longer an active member of the organization"
        case .quotaExceeded: return "Organization dynamic link quota has been exhausted"
        case .rateLimited(let retryAfter):
            if let retryAfter { return "SDK link creation rate limit exceeded; retry after \(Int(retryAfter)) s" }
            return "SDK link creation rate limit exceeded"
        case .invalidDestination: return "Invalid destination URL"
        case .domainNotAllowed: return "Destination host is not in the organization's allowed destination domains"
        case .allowListEmpty: return "Organization destination allow-list is empty"
        case .templateNotFound: return "Dynamic link template not found for this organization"
        case .backHalfTaken: return "The requested back_half is already in use"
        case .network: return "Network error while creating the Dynamic Link"
        case .apiError(let status, let code, let message):
            if let message, !message.isEmpty { return "SDK link creation failed (HTTP \(status), \(code)): \(message)" }
            return "SDK link creation failed (HTTP \(status), \(code))"
        }
    }
}

func normalizeSdkApiKey(_ apiKey: String) throws -> String {
    let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasPrefix("dlk_sdk_") else {
        throw DashlinkError.invalidAPIKey
    }
    return trimmed
}
