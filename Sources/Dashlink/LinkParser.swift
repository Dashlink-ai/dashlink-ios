import Foundation

enum LinkParser {
    static let wellKnownPrefixes = ["/.well-known/", "/favicon", "/robots.txt"]

    static func isDynamicLink(_ url: URL, hosts: Set<String>) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            return false
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        let path = url.path
        if path.isEmpty || path == "/" { return false }
        if wellKnownPrefixes.contains(where: { path.hasPrefix($0) }) { return false }
        if hosts.isEmpty { return !path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty }
        return hosts.contains { host == $0.lowercased() || host.hasSuffix(".\($0.lowercased())") }
    }

    static func clickId(from url: URL) -> String? {
        queryValue(url, "dl_cid") ?? queryValue(url, "click_id")
    }

    static func queryValue(_ url: URL, _ key: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == key })?
            .value
    }

    static func withResolveQuery(
        _ url: URL,
        platform: String,
        deferred: Bool,
        match: String,
        clickId: String?,
        sdkVersion: String,
        firstOpen: Bool
    ) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = (comps.queryItems ?? []).filter { item in
            !["format", "platform", "deferred", "match", "sdk", "sdk_version", "first_open", "click_id"].contains(item.name)
        }
        items.append(contentsOf: [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "platform", value: platform),
            URLQueryItem(name: "deferred", value: deferred ? "1" : "0"),
            URLQueryItem(name: "match", value: match),
            URLQueryItem(name: "sdk", value: "ios"),
            URLQueryItem(name: "sdk_version", value: sdkVersion),
            URLQueryItem(name: "first_open", value: firstOpen ? "1" : "0"),
        ])
        if let clickId, !clickId.isEmpty {
            items.append(URLQueryItem(name: "click_id", value: clickId))
        }
        comps.queryItems = items
        return comps.url ?? url
    }

    static func httpsURL(in raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), url.scheme == "https" || url.scheme == "http" {
            return url
        }
        guard let startRange = trimmed.range(of: "https://") ?? trimmed.range(of: "http://") else {
            return nil
        }
        let fromHttps = trimmed[startRange.lowerBound...]
        let end = fromHttps.firstIndex(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" }) ?? fromHttps.endIndex
        return URL(string: String(fromHttps[..<end]))
    }

    static let defaultMissHost = "dshl.in"
    static let deferredMissPath = "/_dl/deferred-miss"

    /// `POST https://<host>/_dl/deferred-miss?platform=ios&reason=<reason>&sdk=ios&sdk_version=<ver>`.
    /// Host is the first configured Dynamic Link host (sorted, since the set is unordered), else `dshl.in`.
    /// No click id and no device identifiers.
    static func deferredMissURL(hosts: Set<String>, reason: String, sdkVersion: String) -> URL? {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = missHost(hosts)
        comps.path = deferredMissPath
        comps.queryItems = [
            URLQueryItem(name: "platform", value: "ios"),
            URLQueryItem(name: "reason", value: reason),
            URLQueryItem(name: "sdk", value: "ios"),
            URLQueryItem(name: "sdk_version", value: sdkVersion),
        ]
        return comps.url
    }

    static func normalizedHosts(_ hosts: Set<String>) -> [String] {
        hosts
            .map { raw -> String in
                var host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                for prefix in ["https://", "http://"] where host.hasPrefix(prefix) {
                    host = String(host.dropFirst(prefix.count))
                }
                if let slash = host.firstIndex(of: "/") {
                    host = String(host[..<slash])
                }
                return host
            }
            .filter { !$0.isEmpty }
            .sorted()
    }

    static func missHost(_ hosts: Set<String>) -> String {
        normalizedHosts(hosts).first ?? defaultMissHost
    }
}
