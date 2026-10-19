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
    public static let sdkVersion = "1.0.0"
    static let apiKeyDefaultsKey = "ai.dashlink.sdk.apiKey"

    public typealias Completion = (PendingDynamicLink?, Error?) -> Void

    private let defaults: UserDefaults
    private let resolve: ResolveClient
    private var pasteboard: PasteboardReading
    private let queue = DispatchQueue(label: "ai.dashlink.sdk")
    private let consumedKey = "ai.dashlink.sdk.deferredChecked"

    /// Hosts treated as Dynamic Link domains. Empty means any https URL with a back-half.
    public var dynamicLinkHosts: Set<String> = []

    private var apiKey: String?

    /// Persist a Dynamic Link API key (`dlk_sdk_…`) before any resolve.
    public static func configure(apiKey: String) {
        do {
            let key = try normalizeSdkApiKey(apiKey)
            shared.apiKey = key
            UserDefaults.standard.set(key, forKey: apiKeyDefaultsKey)
        } catch {
            preconditionFailure("DynamicLinks.configure requires a Dynamic Link API key (prefix dlk_sdk_)")
        }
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

    init(defaults: UserDefaults = .standard, resolve: ResolveClient = ResolveClient(), pasteboard: PasteboardReading = SystemPasteboard()) {
        self.defaults = defaults
        self.resolve = resolve
        self.pasteboard = pasteboard
    }

    /// Live Universal Link tap. JSON-resolves with `deferred=0&match=direct`.
    public func handleUniversalLink(_ url: URL, completion: @escaping Completion) {
        guard LinkParser.isDynamicLink(url, hosts: dynamicLinkHosts) else {
            DispatchQueue.main.async { completion(nil, DashlinkError.invalidURL) }
            return
        }
        resolveRemote(url, deferred: false, match: "direct", firstOpen: false, completion: completion)
    }

    /// First-launch pasteboard recovery. No-ops after the first call on this install.
    ///
    /// iOS 14+ may show a paste permission banner once. Set
    /// `DashlinkPasteboardRetrievalEnabled` to `NO` in Info.plist to skip
    /// pasteboard (deferred then cannot run).
    public func performDeferredCheckIfNeeded(completion: @escaping Completion = { _, _ in }) {
        queue.async {
            if self.defaults.bool(forKey: self.consumedKey) {
                DispatchQueue.main.async { completion(nil, nil) }
                return
            }
            guard PasteboardGate.enabled() else {
                self.markConsumed()
                DispatchQueue.main.async { completion(nil, nil) }
                return
            }
            guard let raw = self.pasteboard.string,
                  let url = LinkParser.httpsURL(in: raw),
                  LinkParser.isDynamicLink(url, hosts: self.dynamicLinkHosts) else {
                self.markConsumed()
                DispatchQueue.main.async { completion(nil, nil) }
                return
            }
            self.pasteboard.clear()
            self.markConsumed()
            self.resolveRemote(url, deferred: true, match: "pasteboard", firstOpen: true, completion: completion)
        }
    }

    private func markConsumed() {
        defaults.set(true, forKey: consumedKey)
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
            DispatchQueue.main.async { completion(nil, error) }
            return
        }
        resolve.fetch(request, apiKey: key) { result in
            switch result {
            case .success(let fields):
                let pending = PendingDynamicLink.from(fields: fields, shortUrl: url)
                DispatchQueue.main.async { completion(pending, nil) }
            case .failure(let error):
                DispatchQueue.main.async { completion(nil, error) }
            }
        }
    }
}

/// Alias matching the Android type name.
public typealias Dashlink = DynamicLinks
