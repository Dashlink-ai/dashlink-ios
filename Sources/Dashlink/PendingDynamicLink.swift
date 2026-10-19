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
        shortUrl: URL? = nil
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
    }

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
            shortUrl: shortUrl
        )
    }
}

public enum DashlinkError: Error, LocalizedError, Equatable {
    case invalidURL
    case httpStatus(Int)
    case emptyBody
    case decode
    case notConfigured
    case invalidAPIKey

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid Dynamic Link URL"
        case .httpStatus(let code): return "JSON resolve failed HTTP \(code)"
        case .emptyBody: return "JSON resolve returned an empty body"
        case .decode: return "JSON resolve body was not an object"
        case .notConfigured: return "Call DynamicLinks.configure(apiKey:) before resolving"
        case .invalidAPIKey: return "DynamicLinks.configure requires a Dynamic Link API key (prefix dlk_sdk_)"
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
