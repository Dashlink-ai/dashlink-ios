import Foundation

// MARK: - G4 models

/// Options for `DynamicLinks.createLink(_:completion:)` (Phase 2 G4).
///
/// Wire names follow the `POST /api/v1/sdk/create_link` JSON contract (snake_case).
public struct CreateLinkOptions: Equatable, Sendable {
    /// Destination URL. Optional when `templateId` is provided: when `nil`,
    /// `destination_url` is omitted from the request and the template's
    /// destination applies.
    public var destinationUrl: URL?
    public var templateId: String?
    public var deepLinkValue: String?
    public var params: [String: String]
    public var utmSource: String?
    public var utmMedium: String?
    public var utmCampaign: String?
    public var utmTerm: String?
    public var utmContent: String?
    public var backHalf: String?
    public var title: String?
    public var dedupeKey: String?
    public var expiresInSeconds: Int?

    public init(
        destinationUrl: URL? = nil,
        templateId: String? = nil,
        deepLinkValue: String? = nil,
        params: [String: String] = [:],
        utmSource: String? = nil,
        utmMedium: String? = nil,
        utmCampaign: String? = nil,
        utmTerm: String? = nil,
        utmContent: String? = nil,
        backHalf: String? = nil,
        title: String? = nil,
        dedupeKey: String? = nil,
        expiresInSeconds: Int? = nil
    ) {
        self.destinationUrl = destinationUrl
        self.templateId = templateId
        self.deepLinkValue = deepLinkValue
        self.params = params
        self.utmSource = utmSource
        self.utmMedium = utmMedium
        self.utmCampaign = utmCampaign
        self.utmTerm = utmTerm
        self.utmContent = utmContent
        self.backHalf = backHalf
        self.title = title
        self.dedupeKey = dedupeKey
        self.expiresInSeconds = expiresInSeconds
    }

    /// JSON body for `POST /api/v1/sdk/create_link`. Nil and empty values are omitted
    /// so template defaults apply.
    func jsonBody() throws -> Data {
        var body: [String: Any] = [:]
        if let destinationUrl {
            body["destination_url"] = destinationUrl.absoluteString
        }
        Self.put(&body, "template_id", templateId)
        Self.put(&body, "deep_link_value", deepLinkValue)
        if !params.isEmpty {
            body["params"] = params
        }
        var utm: [String: String] = [:]
        Self.putUTM(&utm, "source", utmSource)
        Self.putUTM(&utm, "medium", utmMedium)
        Self.putUTM(&utm, "campaign", utmCampaign)
        Self.putUTM(&utm, "term", utmTerm)
        Self.putUTM(&utm, "content", utmContent)
        if !utm.isEmpty {
            body["utm"] = utm
        }
        Self.put(&body, "back_half", backHalf)
        Self.put(&body, "title", title)
        Self.put(&body, "dedupe_key", dedupeKey)
        if let expiresInSeconds {
            body["expires_in_seconds"] = expiresInSeconds
        }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    private static func put(_ body: inout [String: Any], _ key: String, _ value: String?) {
        guard let value, !value.isEmpty else { return }
        body[key] = value
    }

    private static func putUTM(_ utm: inout [String: String], _ key: String, _ value: String?) {
        guard let value, !value.isEmpty else { return }
        utm[key] = value
    }
}

/// Result of a successful `DynamicLinks.createLink` call.
/// `reused` is `true` when the server returned an existing link (24 h dedupe or
/// an `Idempotency-Key` replay).
public struct CreatedLink: Equatable, Sendable {
    public let url: URL
    public let backHalf: String
    public let domain: String
    public let reused: Bool

    public init(url: URL, backHalf: String, domain: String, reused: Bool) {
        self.url = url
        self.backHalf = backHalf
        self.domain = domain
        self.reused = reused
    }

    static func parse(_ data: Data) throws -> CreatedLink {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let urlString = obj["url"] as? String,
              let url = URL(string: urlString),
              let backHalf = obj["back_half"] as? String,
              let domain = obj["domain"] as? String
        else {
            throw DashlinkError.decode
        }
        let reused = (obj["reused"] as? Bool) ?? false
        return CreatedLink(url: url, backHalf: backHalf, domain: domain, reused: reused)
    }
}

// MARK: - Error mapping

enum CreateLinkErrorMapper {
    /// Parses the `{"error":{"code","message"}}` envelope. The server message is kept
    /// for the caller but is never written to logs.
    static func serverCode(from data: Data?) -> (code: String?, message: String?) {
        guard let data, !data.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return (nil, nil) }
        if let err = obj["error"] as? [String: Any] {
            return (err["code"] as? String, err["message"] as? String)
        }
        if let code = obj["error"] as? String {
            return (code, nil)
        }
        return (nil, nil)
    }

    /// Parses an integer `Retry-After` (delta seconds). HTTP-date values are ignored.
    static func retryAfter(from response: HTTPURLResponse) -> TimeInterval? {
        guard let raw = response.value(forHTTPHeaderField: "Retry-After")?
            .trimmingCharacters(in: .whitespaces),
            let seconds = Int(raw), seconds >= 0
        else { return nil }
        return TimeInterval(seconds)
    }

    static func map(status: Int, data: Data?, response: HTTPURLResponse) -> DashlinkError {
        let (code, message) = serverCode(from: data)
        switch code {
        case "scope_missing": return .scopeMissing
        case "sdk_create_disabled": return .createDisabled
        case "key_owner_invalid": return .keyOwnerInvalid
        case "quota_exceeded": return .quotaExceeded
        case "rate_limited", "daily_cap_exceeded":
            return .rateLimited(retryAfter: retryAfter(from: response))
        case "invalid_destination": return .invalidDestination
        case "domain_not_allowed": return .domainNotAllowed
        case "allow_list_empty": return .allowListEmpty
        case "template_not_found": return .templateNotFound
        case "back_half_taken": return .backHalfTaken
        default:
            break
        }
        switch status {
        case 401:
            return .unauthorized
        case 402:
            return .quotaExceeded
        case 429:
            return .rateLimited(retryAfter: retryAfter(from: response))
        default:
            // Includes 403 `subscription_required` (spec §6: generic API error carrying the
            // code, no new enum case) and other 422 validation codes (`invalid_title`,
            // `invalid_back_half`, `invalid_expiration`, `invalid_dedupe_key`,
            // `deep_link_data_invalid`).
            return .apiError(status: status, code: code ?? "http_\(status)", message: message)
        }
    }
}

// MARK: - Client

final class CreateLinkClient: @unchecked Sendable {
    static let path = "/api/v1/sdk/create_link"
    /// Per-request timeout, matching the resolve client.
    static let requestTimeout: TimeInterval = 8
    /// Backoff before retry 1 and retry 2 (at most 2 retries, AC-G4-12).
    static let defaultRetryDelays: [TimeInterval] = [1, 3]

    var session: URLSession
    var retryDelays: [TimeInterval]
    private let scheduler: DispatchQueue

    init(
        session: URLSession = .shared,
        retryDelays: [TimeInterval] = CreateLinkClient.defaultRetryDelays,
        scheduler: DispatchQueue = DispatchQueue(label: "ai.dashlink.sdk.createLink", qos: .utility)
    ) {
        self.session = session
        self.retryDelays = retryDelays
        self.scheduler = scheduler
    }

    static func makeRequest(
        baseURL: URL,
        apiKey: String,
        idempotencyKey: String,
        body: Data
    ) throws -> URLRequest {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              components.host != nil
        else { throw DashlinkError.invalidURL }
        var basePath = components.path
        while basePath.hasSuffix("/") { basePath.removeLast() }
        components.path = basePath + path
        components.query = nil
        components.fragment = nil
        guard let url = components.url else { throw DashlinkError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("DashlinkiOS/\(DynamicLinks.sdkVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
        return request
    }

    /// Sends the request, retrying transport errors and 5xx at most twice with the
    /// same `Idempotency-Key`. 4xx responses (including 429) are never retried, and a
    /// cancelled request is never retried.
    func send(
        _ request: URLRequest,
        attempt: Int = 0,
        completion: @escaping (Result<CreatedLink, Error>) -> Void
    ) {
        session.dataTask(with: request) { [self] data, response, error in
            if let error {
                if (error as? URLError)?.code == .cancelled {
                    completion(.failure(error))
                    return
                }
                if attempt < retryDelays.count {
                    logRetry(attempt: attempt, reason: "network")
                    scheduleRetry(request, attempt: attempt, completion: completion)
                    return
                }
                DashlinkLogger.error("createLink finish status=0 error=network")
                completion(.failure(DashlinkError.network))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                DashlinkLogger.error("createLink finish status=0 error=network")
                completion(.failure(DashlinkError.network))
                return
            }
            let status = http.statusCode
            if (200...299).contains(status) {
                guard let data, !data.isEmpty else {
                    DashlinkLogger.error("createLink finish status=\(status) error=empty_body")
                    completion(.failure(DashlinkError.emptyBody))
                    return
                }
                do {
                    let link = try CreatedLink.parse(data)
                    DashlinkLogger.info("createLink finish status=\(status) reused=\(link.reused)")
                    completion(.success(link))
                } catch {
                    DashlinkLogger.error("createLink finish status=\(status) error=decode")
                    completion(.failure(error))
                }
                return
            }
            if status >= 500, attempt < retryDelays.count {
                logRetry(attempt: attempt, reason: "http_\(status)")
                scheduleRetry(request, attempt: attempt, completion: completion)
                return
            }
            let mapped = CreateLinkErrorMapper.map(status: status, data: data, response: http)
            let code = CreateLinkErrorMapper.serverCode(from: data).code ?? "-"
            DashlinkLogger.error("createLink finish status=\(status) error=\(code)")
            completion(.failure(mapped))
        }.resume()
    }

    private func logRetry(attempt: Int, reason: String) {
        DashlinkLogger.debug("createLink retry reason=\(reason) attempt=\(attempt + 2) backoff_s=\(retryDelays[attempt])")
    }

    private func scheduleRetry(
        _ request: URLRequest,
        attempt: Int,
        completion: @escaping (Result<CreatedLink, Error>) -> Void
    ) {
        scheduler.asyncAfter(deadline: .now() + retryDelays[attempt]) { [self] in
            send(request, attempt: attempt + 1, completion: completion)
        }
    }
}

// MARK: - DynamicLinks API

extension DynamicLinks {
    static let defaultAPIBaseURL = URL(string: "https://api.dashlink.ai")!

    /// Current API base URL used by `createLink`.
    static var apiBaseURL: URL {
        DynamicLinksAPIBaseStore.shared.url
    }

    /// Overrides the API base URL used by `createLink` (default `https://api.dashlink.ai`).
    /// Testing and staging only, e.g. `https://stagingapi.dashlink.ai`.
    public static func setApiBaseUrl(_ url: URL) {
        DynamicLinksAPIBaseStore.shared.url = url
    }

    /// Creates a Dynamic Link from the app using a create-enabled SDK key
    /// (`sdk_create_enabled`). The completion is delivered on the main queue.
    ///
    /// The SDK generates one `Idempotency-Key` (UUID) per call and reuses it on its
    /// at most two retries (1 s, then 3 s backoff) of transport errors and 5xx responses.
    ///
    /// - Errors: `DashlinkError.unauthorized` (401), `.quotaExceeded` (402),
    ///   `.scopeMissing`, `.createDisabled`, `.keyOwnerInvalid` (403),
    ///   `.invalidDestination`, `.domainNotAllowed`, `.allowListEmpty`,
    ///   `.templateNotFound`, `.backHalfTaken` (422), `.rateLimited(retryAfter:)` (429),
    ///   `.network` (offline, timeout), and `.apiError(status:code:message:)` for other
    ///   server errors such as `subscription_required`.
    public func createLink(
        _ options: CreateLinkOptions,
        completion: @escaping (Result<CreatedLink, DashlinkError>) -> Void
    ) {
        let finish: (Result<CreatedLink, DashlinkError>) -> Void = { result in
            DispatchQueue.main.async { completion(result) }
        }
        let key: String
        do {
            key = try requireAPIKey()
        } catch {
            DashlinkLogger.error("createLink aborted: SDK not configured or invalid API key")
            finish(.failure((error as? DashlinkError) ?? .notConfigured))
            return
        }
        let body: Data
        do {
            body = try options.jsonBody()
        } catch {
            finish(.failure(.invalidDestination))
            return
        }
        let idempotencyKey = UUID().uuidString
        let request: URLRequest
        do {
            request = try CreateLinkClient.makeRequest(
                baseURL: Self.apiBaseURL,
                apiKey: key,
                idempotencyKey: idempotencyKey,
                body: body
            )
        } catch {
            finish(.failure(.invalidURL))
            return
        }
        DashlinkLogger.debug("createLink start host=\(request.url?.host ?? "-") key=\(DashlinkLogger.maskAPIKey(key))")
        createLinkClient.send(request) { result in
            switch result {
            case .success(let link):
                finish(.success(link))
            case .failure(let error):
                finish(.failure((error as? DashlinkError) ?? .network))
            }
        }
    }

    /// `async throws` variant of `createLink(_:completion:)`.
    @available(iOS 13.0, macOS 10.15, *)
    public func createLink(_ options: CreateLinkOptions) async throws -> CreatedLink {
        try await withCheckedThrowingContinuation { continuation in
            createLink(options) { result in
                continuation.resume(with: result)
            }
        }
    }
}

/// Thread-safe storage for the `createLink` API base URL.
final class DynamicLinksAPIBaseStore: @unchecked Sendable {
    static let shared = DynamicLinksAPIBaseStore()
    private let lock = NSLock()
    private var _url = DynamicLinks.defaultAPIBaseURL

    var url: URL {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _url
        }
        set {
            lock.lock()
            _url = newValue
            lock.unlock()
        }
    }
}
