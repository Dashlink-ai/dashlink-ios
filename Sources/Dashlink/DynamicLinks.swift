import Foundation

/// Dashlink iOS SDK. Routing (Universal Links) does not require this library.
/// Recovering the original content after an App Store install does.
///
/// ```
/// DynamicLinks.configure(apiKey: "dlk_sdk_…")
/// DynamicLinks.shared.handleUniversalLink(url) { link, error in
///     // link?.appUrl
/// }
/// DynamicLinks.shared.performDeferredCheckIfNeeded { link, error in
///     // first open after install
/// }
/// ```
public final class DynamicLinks: @unchecked Sendable {
    public static let shared = DynamicLinks()
    public static let sdkVersion = "1.2.0"
    static let apiKeyDefaultsKey = "ai.dashlink.sdk.apiKey"

    /// Deferred retry cap: 3 attempts or 72 hours from the first attempt, whichever comes first.
    static let maxDeferredAttempts = 3
    static let deferredRetryWindow: TimeInterval = 72 * 60 * 60
    static let attemptsKey = "ai.dashlink.sdk.deferredAttempts"
    static let firstAttemptKey = "ai.dashlink.sdk.firstAttemptAt"
    static let pendingURLKey = "ai.dashlink.sdk.pendingDeferredUrl"
    static let pendingChangeCountKey = "ai.dashlink.sdk.pendingDeferredChangeCount"
    static let missReasonPasteboardEmpty = "pasteboard_empty"

    public typealias Completion = (PendingDynamicLink?, Error?) -> Void

    private let defaults: UserDefaults
    private let resolve: ResolveFetching
    private let linkStore: LinkStore
    private let missSender: MissSending
    private let validator: IntegrationValidator
    let createLinkClient: CreateLinkClient
    private let now: () -> Date
    private var pasteboard: PasteboardReading
    private let queue = DispatchQueue(label: "ai.dashlink.sdk")
    private let consumedKey = "ai.dashlink.sdk.deferredChecked"

    // Confined to `queue`.
    private var deferredInFlight = false
    private var openedByLink = false

    /// Hosts treated as Dynamic Link domains. Empty means any https URL with a back-half.
    public var dynamicLinkHosts: Set<String> = [] {
        didSet {
            let sorted = LinkParser.normalizedHosts(dynamicLinkHosts)
            DashlinkLogger.info("hosts set count=\(sorted.count) hosts=\(sorted.joined(separator: ","))")
        }
    }

    private var apiKey: String?

    /// Override in tests. Production reads `DashlinkPasteboardRetrievalEnabled` from Info.plist.
    var pasteboardRetrievalEnabled: () -> Bool = { PasteboardGate.enabled() }

    // MARK: Logging (G3)

    /// Enables or disables SDK diagnostic logging. Off (`.none`) by default.
    public static func enableLogging(_ level: LogLevel = .debug) {
        DashlinkLogger.level = level
    }

    /// Optional callback invoked with every emitted Dashlink log line when logging is enabled.
    ///
    /// The handler runs on a dedicated background serial queue
    /// (`com.dashlink.sdk.logHandler`), never on the main thread, so a slow or blocking
    /// handler cannot stall resolve. Dispatch any UI updates made inside the handler to
    /// the main queue.
    public static var logHandler: ((LogLevel, String) -> Void)? {
        get { DashlinkLogger.handler }
        set { DashlinkLogger.handler = newValue }
    }

    /// Persist a Dynamic Link API key (`dlk_sdk_…`) before any resolve.
    public static func configure(apiKey: String) {
        do {
            let key = try normalizeSdkApiKey(apiKey)
            shared.apiKey = key
            UserDefaults.standard.set(key, forKey: apiKeyDefaultsKey)
            DashlinkLogger.info("configure key=\(DashlinkLogger.maskAPIKey(key))")
        } catch {
            DashlinkLogger.error("configure failed: invalid API key prefix")
            preconditionFailure("DynamicLinks.configure requires a Dynamic Link API key (prefix dlk_sdk_)")
        }
    }

    func currentRawAPIKey() -> String? {
        if let apiKey, !apiKey.isEmpty {
            return apiKey
        }
        if let stored = defaults.string(forKey: Self.apiKeyDefaultsKey), !stored.isEmpty {
            return stored
        }
        return nil
    }

    func requireAPIKey() throws -> String {
        if let apiKey, !apiKey.isEmpty {
            return try normalizeSdkApiKey(apiKey)
        }
        if let stored = defaults.string(forKey: Self.apiKeyDefaultsKey), !stored.isEmpty {
            let key = try normalizeSdkApiKey(stored)
            apiKey = key
            return key
        }
        throw DashlinkError.notConfigured
    }

    /// Override in tests. Production uses `UIPasteboard.general`.
    var pasteboardOverride: PasteboardReading? {
        didSet {
            if let pasteboardOverride {
                pasteboard = pasteboardOverride
            }
        }
    }

    init(
        defaults: UserDefaults = .standard,
        resolve: ResolveFetching = ResolveClient(),
        missSender: MissSending = ResolveClient(),
        pasteboard: PasteboardReading = SystemPasteboard(),
        validationSession: URLSession = .shared,
        createLinkSession: URLSession = .shared,
        bundleIdentifier: @escaping () -> String? = { Bundle.main.bundleIdentifier },
        now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.resolve = resolve
        self.missSender = missSender
        self.pasteboard = pasteboard
        self.validator = IntegrationValidator(session: validationSession, bundleIdentifier: bundleIdentifier)
        self.createLinkClient = CreateLinkClient(session: createLinkSession)
        self.now = now
        self.linkStore = LinkStore(defaults: defaults)
    }

    // MARK: Stored links (G2)

    /// The first non-null link resolved on this install, kept across app
    /// restarts, or `nil` if none has been resolved (or since `clearStoredLinks()`).
    public var firstLink: PendingDynamicLink? {
        linkStore.firstLink()
    }

    /// The most recent non-null link resolved on this install, kept across app
    /// restarts, or `nil` if none has been resolved (or since `clearStoredLinks()`).
    public var latestLink: PendingDynamicLink? {
        linkStore.latestLink()
    }

    /// Clears the locally stored first and latest links. Both getters return
    /// `nil` afterwards; the next non-null resolve fills both again.
    public func clearStoredLinks() {
        linkStore.clear()
    }

    // MARK: Diagnostics (G3)

    /// Debug aid that checks SDK configuration, Universal Links association, and
    /// server-side key status. Does not publish analytics (`app_open` / `deferred_open`).
    /// Intended for debug builds only.
    public func validateIntegration(completion: @escaping (ValidationReport) -> Void) {
        validator.validate(
            rawAPIKey: currentRawAPIKey(),
            hosts: dynamicLinkHosts,
            completion: completion
        )
    }

    /// Live Universal Link tap. JSON-resolves with `deferred=0&match=direct`.
    public func handleUniversalLink(_ url: URL, completion: @escaping Completion) {
        guard LinkParser.isDynamicLink(url, hosts: dynamicLinkHosts) else {
            DashlinkLogger.debug("handleUniversalLink rejected non-dynamic URL host=\(url.host ?? "-")")
            DispatchQueue.main.async { completion(nil, DashlinkError.invalidURL) }
            return
        }
        queue.async { self.openedByLink = true }
        resolveRemote(url, deferred: false, match: "direct", firstOpen: false, completion: completion)
    }

    /// First-launch pasteboard recovery.
    ///
    /// The pasteboard is read at most once per install. A Dashlink URL found
    /// there is kept (with its click id) until the resolve succeeds, the edge
    /// gives a permanent answer (a 4xx other than 408 or 429), or the retry cap
    /// is reached (3 attempts or 72 hours from the first attempt). Until then a
    /// retryable failure (408, 429, 5xx, timeout, network) completes with
    /// `(nil, error)` and the check runs again on the next launch, using the
    /// saved URL without reading the pasteboard again.
    ///
    /// If the pasteboard holds no Dashlink URL (empty, paste denied, or other
    /// text), the SDK sends one `deferred_miss` report
    /// (`reason=pasteboard_empty`) and completes with `(nil, nil)`. No miss
    /// is sent after the first check, when the app was opened by a Universal
    /// Link handled first, when pasteboard retrieval is disabled, or for a URL
    /// that is retrying or hit the cap.
    ///
    /// iOS 14+ may show a paste permission prompt. Set
    /// `DashlinkPasteboardRetrievalEnabled` to `NO` in Info.plist to skip
    /// pasteboard (deferred then cannot run).
    public func performDeferredCheckIfNeeded(completion: @escaping Completion = { _, _ in }) {
        queue.async {
            let alreadyConsumed = self.defaults.bool(forKey: self.consumedKey)
            if alreadyConsumed || self.deferredInFlight {
                DashlinkLogger.debug("deferred skip reason=\(alreadyConsumed ? "consumed" : "in_flight")")
                self.finish(completion, nil, nil)
                return
            }
            guard self.pasteboardRetrievalEnabled() else {
                DashlinkLogger.info("deferred path=none reason=pasteboard_disabled")
                self.markConsumed()
                self.finish(completion, nil, nil)
                return
            }

            let url: URL
            if let stored = self.defaults.string(forKey: Self.pendingURLKey), let saved = URL(string: stored) {
                // Retry: never read the pasteboard a second time.
                DashlinkLogger.info("deferred path=pasteboard source=saved_pending")
                url = saved
            } else {
                let raw = self.pasteboard.hasStrings ? self.pasteboard.string : nil
                guard let raw,
                      let found = LinkParser.httpsURL(in: raw),
                      LinkParser.isDynamicLink(found, hosts: self.dynamicLinkHosts) else {
                    DashlinkLogger.info("deferred path=none reason=pasteboard_empty")
                    self.markConsumed()
                    self.reportMiss(reason: Self.missReasonPasteboardEmpty)
                    self.finish(completion, nil, nil)
                    return
                }
                DashlinkLogger.info("deferred path=pasteboard host=\(found.host ?? "-")")
                url = found
                self.defaults.set(found.absoluteString, forKey: Self.pendingURLKey)
                self.defaults.set(self.pasteboard.changeCount, forKey: Self.pendingChangeCountKey)
                self.defaults.set(self.now(), forKey: Self.firstAttemptKey)
            }

            let attempts = self.defaults.integer(forKey: Self.attemptsKey)
            let firstAttemptAt = (self.defaults.object(forKey: Self.firstAttemptKey) as? Date) ?? self.now()
            if attempts >= Self.maxDeferredAttempts || self.windowExpired(since: firstAttemptAt) {
                DashlinkLogger.info("deferred consume reason=cap_or_window_expired attempts=\(attempts)")
                self.settleDeferred()
                self.finish(completion, nil, nil)
                return
            }

            let key: String
            do {
                key = try self.requireAPIKey()
            } catch {
                DashlinkLogger.error("deferred resolve aborted: \(error.localizedDescription)")
                self.finish(completion, nil, error)
                return
            }

            // Counted before the call so a crash mid-request still uses up an attempt.
            self.defaults.set(attempts + 1, forKey: Self.attemptsKey)
            self.deferredInFlight = true
            let clickId = LinkParser.clickId(from: url)
            let request = LinkParser.withResolveQuery(
                url,
                platform: "ios",
                deferred: true,
                match: "pasteboard",
                clickId: clickId,
                sdkVersion: DynamicLinks.sdkVersion,
                firstOpen: true
            )
            DashlinkLogger.debug("resolve start host=\(url.host ?? "-") deferred=true match=pasteboard click_id=\(clickId ?? "none") attempt=\(attempts + 1)")
            self.resolve.fetchJSON(request, apiKey: key) { result in
                self.queue.async {
                    self.deferredInFlight = false
                    switch result {
                    case .success(let json):
                        let pending = PendingDynamicLink.from(json: json, shortUrl: url, isFirstOpen: true)
                        DashlinkLogger.info("resolve finish status=200 outcome=\(pending.outcome ?? "none") match_type=\(pending.matchType ?? "none") click_id=\(pending.clickId ?? "none")")
                        DashlinkLogger.info("deferred consume reason=resolved attempt=\(attempts + 1)")
                        self.settleDeferred()
                        self.linkStore.record(pending)
                        self.finish(completion, pending, nil)
                    case .failure(let error):
                        let statusCode: Int
                        if case DashlinkError.httpStatus(let code) = error {
                            statusCode = code
                        } else {
                            statusCode = 0
                        }
                        DashlinkLogger.error("resolve finish status=\(statusCode) outcome=error match_type=pasteboard click_id=\(clickId ?? "none") error=\(error.localizedDescription)")
                        if ResolveFailure.isPermanent(error)
                            || attempts + 1 >= Self.maxDeferredAttempts
                            || self.windowExpired(since: firstAttemptAt) {
                            DashlinkLogger.info("deferred consume reason=permanent_or_cap attempt=\(attempts + 1)")
                            self.settleDeferred()
                        } else {
                            DashlinkLogger.info("deferred retry scheduled attempt=\(attempts + 1)/\(Self.maxDeferredAttempts)")
                        }
                        self.finish(completion, nil, error)
                    }
                }
            }
        }
    }

    private func windowExpired(since firstAttemptAt: Date) -> Bool {
        now().timeIntervalSince(firstAttemptAt) >= Self.deferredRetryWindow
    }

    /// Success, permanent failure or cap: consume, clear the saved state, and
    /// clear the pasteboard if it still holds the link that was read.
    private func settleDeferred() {
        if let readAt = defaults.object(forKey: Self.pendingChangeCountKey) as? Int,
           readAt == pasteboard.changeCount {
            pasteboard.clear()
        }
        defaults.removeObject(forKey: Self.pendingURLKey)
        defaults.removeObject(forKey: Self.pendingChangeCountKey)
        defaults.removeObject(forKey: Self.attemptsKey)
        defaults.removeObject(forKey: Self.firstAttemptKey)
        markConsumed()
    }

    private func reportMiss(reason: String) {
        guard !openedByLink, let key = try? requireAPIKey() else { return }
        guard let url = LinkParser.deferredMissURL(hosts: dynamicLinkHosts, reason: reason, sdkVersion: DynamicLinks.sdkVersion) else {
            return
        }
        missSender.sendMiss(url, apiKey: key)
    }

    private func markConsumed() {
        defaults.set(true, forKey: consumedKey)
    }

    private func finish(_ completion: @escaping Completion, _ link: PendingDynamicLink?, _ error: Error?) {
        DispatchQueue.main.async { completion(link, error) }
    }

    private func resolveRemote(
        _ url: URL,
        deferred: Bool,
        match: String,
        firstOpen: Bool,
        completion: @escaping Completion
    ) {
        let clickId = LinkParser.clickId(from: url)
        let request = LinkParser.withResolveQuery(
            url,
            platform: "ios",
            deferred: deferred,
            match: match,
            clickId: clickId,
            sdkVersion: DynamicLinks.sdkVersion,
            firstOpen: firstOpen
        )
        let key: String
        do {
            key = try requireAPIKey()
        } catch {
            DashlinkLogger.error("resolve aborted: \(error.localizedDescription)")
            DispatchQueue.main.async { completion(nil, error) }
            return
        }
        DashlinkLogger.debug("resolve start host=\(url.host ?? "-") deferred=\(deferred) match=\(match) click_id=\(clickId ?? "none")")
        resolve.fetchJSON(request, apiKey: key) { result in
            switch result {
            case .success(let json):
                let pending = PendingDynamicLink.from(json: json, shortUrl: url, isFirstOpen: firstOpen)
                DashlinkLogger.info("resolve finish status=200 outcome=\(pending.outcome ?? "none") match_type=\(pending.matchType ?? "none") click_id=\(pending.clickId ?? "none")")
                self.linkStore.record(pending)
                DispatchQueue.main.async { completion(pending, nil) }
            case .failure(let error):
                let statusCode: Int
                if case DashlinkError.httpStatus(let code) = error {
                    statusCode = code
                } else {
                    statusCode = 0
                }
                DashlinkLogger.error("resolve finish status=\(statusCode) outcome=error match_type=\(match) click_id=\(clickId ?? "none") error=\(error.localizedDescription)")
                DispatchQueue.main.async { completion(nil, error) }
            }
        }
    }
}

/// Alias matching the Android type name.
public typealias Dashlink = DynamicLinks
