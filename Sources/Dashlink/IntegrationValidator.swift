import Foundation

/// Outcome of a single integration check returned by `validateIntegration(completion:)`.
public enum CheckStatus: String, Codable, Equatable, Sendable {
    case pass = "PASS"
    case warn = "WARN"
    case fail = "FAIL"
    case info = "INFO"
}

/// One diagnostic check in a `ValidationReport`.
public struct ValidationCheck: Codable, Equatable, Sendable {
    public let id: String
    public let status: CheckStatus
    public let message: String
    public let fix: String?

    public init(id: String, status: CheckStatus, message: String, fix: String? = nil) {
        self.id = id
        self.status = status
        self.message = message
        self.fix = fix
    }
}

/// Result of `DynamicLinks.shared.validateIntegration(completion:)`.
/// `passed` is `true` iff no check has status `.fail`.
public struct ValidationReport: Codable, Equatable, Sendable {
    public let passed: Bool
    public let checks: [ValidationCheck]

    public init(passed: Bool, checks: [ValidationCheck]) {
        self.passed = passed
        self.checks = checks
    }
}

/// Executes G3 integration checks in parallel without publishing analytics.
final class IntegrationValidator: @unchecked Sendable {
    static let perCheckTimeout: TimeInterval = 5.0
    static let totalTimeout: TimeInterval = 10.0

    private let session: URLSession
    private let bundleIdentifier: () -> String?
    private let perCheckTimeout: TimeInterval
    private let totalTimeout: TimeInterval

    init(
        session: URLSession = .shared,
        bundleIdentifier: @escaping () -> String? = { Bundle.main.bundleIdentifier },
        perCheckTimeout: TimeInterval = IntegrationValidator.perCheckTimeout,
        totalTimeout: TimeInterval = IntegrationValidator.totalTimeout
    ) {
        self.session = session
        self.bundleIdentifier = bundleIdentifier
        self.perCheckTimeout = perCheckTimeout
        self.totalTimeout = totalTimeout
    }

    private struct AASAResult {
        let host: String
        let reachable: Bool
        let matched: Bool
        let httpStatus: Int?
        let errorDescription: String?
    }

    private struct ServerValidateResult {
        let host: String
        let reachable: Bool
        let unsupportedByEdge: Bool
        let httpStatus: Int?
        let ok: Bool
        let organizationMatched: Bool
        let keyStatus: String?
        let domainIsDynamicLink: Bool
        let createEnabled: Bool?
        let probabilisticEnabled: Bool?
        let probabilisticWindowS: Int?
        let errorDescription: String?
    }

    func validate(
        rawAPIKey: String?,
        hosts: Set<String>,
        completion: @escaping (ValidationReport) -> Void
    ) {
        let normalizedHosts = LinkParser.normalizedHosts(hosts)
        let bundleID = bundleIdentifier()
        DashlinkLogger.info("validateIntegration start hosts=\(normalizedHosts.count)")

        // 1. key.present
        let trimmedKey = rawAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyCheck: ValidationCheck
        let hasValidPrefixKey: Bool
        if let trimmedKey, !trimmedKey.isEmpty {
            if trimmedKey.hasPrefix("dlk_sdk_"), trimmedKey.count > "dlk_sdk_".count {
                hasValidPrefixKey = true
                keyCheck = ValidationCheck(
                    id: "key.present",
                    status: .pass,
                    message: "API key configured (\(DashlinkLogger.maskAPIKey(trimmedKey))).",
                    fix: nil
                )
            } else {
                hasValidPrefixKey = false
                keyCheck = ValidationCheck(
                    id: "key.present",
                    status: .fail,
                    message: "API key is missing the required dlk_sdk_ prefix.",
                    fix: "Configure a Dynamic Link SDK key starting with dlk_sdk_ via DynamicLinks.configure(apiKey:)."
                )
            }
        } else {
            hasValidPrefixKey = false
            keyCheck = ValidationCheck(
                id: "key.present",
                status: .fail,
                message: "API key is not configured.",
                fix: "Call DynamicLinks.configure(apiKey:) with your dlk_sdk_ API key."
            )
        }

        // 3. entitlement.associatedDomains (INFO only; iOS cannot read entitlements at runtime)
        let entitlementCheck: ValidationCheck
        if normalizedHosts.isEmpty {
            entitlementCheck = ValidationCheck(
                id: "entitlement.associatedDomains",
                status: .info,
                message: "Associated Domains entitlement cannot be read at runtime; verify applinks:<host> in Signing & Capabilities.",
                fix: "Verify applinks:<host> is listed under Signing & Capabilities > Associated Domains."
            )
        } else {
            let applinksList = normalizedHosts.map { "applinks:\($0)" }.joined(separator: ", ")
            entitlementCheck = ValidationCheck(
                id: "entitlement.associatedDomains",
                status: .info,
                message: "Associated Domains entitlement cannot be read at runtime; verify \(applinksList) in Signing & Capabilities.",
                fix: "Verify \(applinksList) is listed under Signing & Capabilities > Associated Domains."
            )
        }

        let probeHosts = normalizedHosts.isEmpty ? [LinkParser.defaultMissHost] : normalizedHosts
        let lock = NSLock()
        var aasaResults: [String: AASAResult] = [:]
        var validateResults: [String: ServerValidateResult] = [:]
        var completed = false

        let group = DispatchGroup()
        let workQueue = DispatchQueue(label: "ai.dashlink.sdk.validate", attributes: .concurrent)

        let finishOnce: () -> Void = {
            lock.lock()
            if completed {
                lock.unlock()
                return
            }
            completed = true
            let finalAASA = aasaResults
            let finalValidate = validateResults
            lock.unlock()

            let report = self.buildReport(
                keyCheck: keyCheck,
                entitlementCheck: entitlementCheck,
                normalizedHosts: normalizedHosts,
                probeHosts: probeHosts,
                bundleID: bundleID,
                hasKey: trimmedKey != nil && !(trimmedKey?.isEmpty ?? true),
                hasValidPrefixKey: hasValidPrefixKey,
                aasaResults: finalAASA,
                validateResults: finalValidate
            )

            for check in report.checks {
                DashlinkLogger.debug("validateIntegration check id=\(check.id) status=\(check.status.rawValue) message=\(check.message)")
            }
            let summary = report.checks.map { "\($0.id)=\($0.status.rawValue)" }.joined(separator: " ")
            DashlinkLogger.info("validateIntegration finish passed=\(report.passed) \(summary)")

            DispatchQueue.main.async {
                completion(report)
            }
        }

        // Launch AASA checks (only when hosts are configured, or for network reachability if no key)
        if !normalizedHosts.isEmpty {
            for host in normalizedHosts {
                group.enter()
                fetchAASA(host: host, bundleID: bundleID) { result in
                    lock.lock()
                    aasaResults[host] = result
                    lock.unlock()
                    group.leave()
                }
            }
        } else if trimmedKey == nil || trimmedKey?.isEmpty == true {
            group.enter()
            fetchAASA(host: LinkParser.defaultMissHost, bundleID: bundleID) { result in
                lock.lock()
                aasaResults[LinkParser.defaultMissHost] = result
                lock.unlock()
                group.leave()
            }
        }

        // Launch /_dl/validate checks in parallel only when a well-formed dlk_sdk_ key is present.
        // A missing or wrong-prefix key (e.g. a stale stored value) is reported by key.present;
        // it is never sent to the server, so server.key stays "not run" (INFO).
        if hasValidPrefixKey, let key = trimmedKey, !key.isEmpty {
            for host in probeHosts {
                group.enter()
                fetchServerValidate(host: host, apiKey: key) { result in
                    lock.lock()
                    validateResults[host] = result
                    lock.unlock()
                    group.leave()
                }
            }
        }

        let deadlineItem = DispatchWorkItem {
            finishOnce()
        }
        workQueue.asyncAfter(deadline: .now() + totalTimeout, execute: deadlineItem)

        group.notify(queue: workQueue) {
            deadlineItem.cancel()
            finishOnce()
        }
    }

    // MARK: - Network probes (no analytics)

    private func fetchAASA(
        host: String,
        bundleID: String?,
        completion: @escaping (AASAResult) -> Void
    ) {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.path = "/.well-known/apple-app-site-association"
        guard let url = comps.url else {
            completion(AASAResult(host: host, reachable: false, matched: false, httpStatus: nil, errorDescription: "Invalid host URL"))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("DashlinkiOS/\(DynamicLinks.sdkVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = perCheckTimeout

        performWithTimeout(request: request) { data, response, error in
            if let error {
                completion(AASAResult(
                    host: host,
                    reachable: false,
                    matched: false,
                    httpStatus: nil,
                    errorDescription: error.localizedDescription
                ))
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code), let data, !data.isEmpty else {
                completion(AASAResult(
                    host: host,
                    reachable: code > 0,
                    matched: false,
                    httpStatus: code,
                    errorDescription: "HTTP \(code)"
                ))
                return
            }
            let matched: Bool
            if let bundleID, !bundleID.isEmpty {
                matched = Self.aasaContainsBundleID(data: data, bundleID: bundleID)
            } else {
                matched = false
            }
            completion(AASAResult(
                host: host,
                reachable: true,
                matched: matched,
                httpStatus: code,
                errorDescription: nil
            ))
        }
    }

    private func fetchServerValidate(
        host: String,
        apiKey: String,
        completion: @escaping (ServerValidateResult) -> Void
    ) {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.path = "/_dl/validate"
        guard let url = comps.url else {
            completion(ServerValidateResult(
                host: host, reachable: false, unsupportedByEdge: false, httpStatus: nil,
                ok: false, organizationMatched: false, keyStatus: nil, domainIsDynamicLink: false,
                createEnabled: nil, probabilisticEnabled: nil, probabilisticWindowS: nil,
                errorDescription: "Invalid host URL"
            ))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("DashlinkiOS/\(DynamicLinks.sdkVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        request.timeoutInterval = perCheckTimeout

        performWithTimeout(request: request) { data, response, error in
            if let error {
                completion(ServerValidateResult(
                    host: host, reachable: false, unsupportedByEdge: false, httpStatus: nil,
                    ok: false, organizationMatched: false, keyStatus: nil, domainIsDynamicLink: false,
                    createEnabled: nil, probabilisticEnabled: nil, probabilisticWindowS: nil,
                    errorDescription: error.localizedDescription
                ))
                return
            }

            let http = response as? HTTPURLResponse
            let code = http?.statusCode ?? 0
            let contentType = http?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""

            if code == 404 {
                let parsedJSON = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                let isValidateJSON = parsedJSON != nil && (parsedJSON?["ok"] != nil || parsedJSON?["key_status"] != nil)
                if !contentType.contains("application/json") || !isValidateJSON {
                    completion(ServerValidateResult(
                        host: host, reachable: true, unsupportedByEdge: true, httpStatus: code,
                        ok: false, organizationMatched: false, keyStatus: nil, domainIsDynamicLink: false,
                        createEnabled: nil, probabilisticEnabled: nil, probabilisticWindowS: nil,
                        errorDescription: nil
                    ))
                    return
                }
            }

            guard (200...299).contains(code),
                  let data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                completion(ServerValidateResult(
                    host: host, reachable: code > 0, unsupportedByEdge: false, httpStatus: code,
                    ok: false, organizationMatched: false, keyStatus: nil, domainIsDynamicLink: false,
                    createEnabled: nil, probabilisticEnabled: nil, probabilisticWindowS: nil,
                    errorDescription: "HTTP \(code)"
                ))
                return
            }

            let ok = PendingDynamicLink.parseBool(json["ok"])
            let orgMatched = json["organization_matched"] == nil ? true : PendingDynamicLink.parseBool(json["organization_matched"])
            let keyStatus = json["key_status"] as? String
            let domainIsDynamicLink = PendingDynamicLink.parseBool(json["domain_is_dynamic_link"])
            let createEnabled = json["create_enabled"] != nil ? PendingDynamicLink.parseBool(json["create_enabled"]) : nil
            let probObj = json["probabilistic"] as? [String: Any]
            let probEnabled = probObj.map { PendingDynamicLink.parseBool($0["enabled"]) }
            let probWindow = (probObj?["window_s"] as? NSNumber)?.intValue

            completion(ServerValidateResult(
                host: host, reachable: true, unsupportedByEdge: false, httpStatus: code,
                ok: ok, organizationMatched: orgMatched, keyStatus: keyStatus,
                domainIsDynamicLink: domainIsDynamicLink,
                createEnabled: createEnabled,
                probabilisticEnabled: probEnabled,
                probabilisticWindowS: probWindow,
                errorDescription: nil
            ))
        }
    }

    private func performWithTimeout(
        request: URLRequest,
        completion: @escaping (Data?, URLResponse?, Error?) -> Void
    ) {
        let lock = NSLock()
        var done = false
        let finish: (Data?, URLResponse?, Error?) -> Void = { data, response, error in
            lock.lock()
            if done {
                lock.unlock()
                return
            }
            done = true
            lock.unlock()
            completion(data, response, error)
        }

        var timeoutWork: DispatchWorkItem?
        let task = session.dataTask(with: request) { data, response, error in
            timeoutWork?.cancel()
            finish(data, response, error)
        }

        let work = DispatchWorkItem {
            task.cancel()
            finish(nil, nil, URLError(.timedOut))
        }
        timeoutWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + perCheckTimeout, execute: work)
        task.resume()
    }

    // MARK: - Report assembly

    private func buildReport(
        keyCheck: ValidationCheck,
        entitlementCheck: ValidationCheck,
        normalizedHosts: [String],
        probeHosts: [String],
        bundleID: String?,
        hasKey: Bool,
        hasValidPrefixKey: Bool,
        aasaResults: [String: AASAResult],
        validateResults: [String: ServerValidateResult]
    ) -> ValidationReport {
        // 2. hosts.set
        let serverCreateOrProbEnabled = validateResults.values.contains {
            ($0.createEnabled == true) || ($0.probabilisticEnabled == true)
        }
        let hostsCheck: ValidationCheck
        if !normalizedHosts.isEmpty {
            hostsCheck = ValidationCheck(
                id: "hosts.set",
                status: .pass,
                message: "Dynamic link hosts configured: \(normalizedHosts.joined(separator: ", ")).",
                fix: nil
            )
        } else if serverCreateOrProbEnabled {
            hostsCheck = ValidationCheck(
                id: "hosts.set",
                status: .fail,
                message: "No dynamic link hosts set while server-side create or probabilistic matching is enabled.",
                fix: "Set DynamicLinks.shared.dynamicLinkHosts to your Dynamic Link domain(s)."
            )
        } else {
            hostsCheck = ValidationCheck(
                id: "hosts.set",
                status: .warn,
                message: "No dynamic link hosts set; any https URL with a path will be treated as a Dynamic Link.",
                fix: "Set DynamicLinks.shared.dynamicLinkHosts to your Dynamic Link domain(s)."
            )
        }

        // 4. association.file
        let associationCheck = buildAssociationCheck(
            normalizedHosts: normalizedHosts,
            bundleID: bundleID,
            aasaResults: aasaResults
        )

        // 5. server.key
        let serverKeyCheck = buildServerKeyCheck(
            probeHosts: probeHosts,
            hasKey: hasKey,
            hasValidPrefixKey: hasValidPrefixKey,
            validateResults: validateResults
        )

        // 6. server.features
        let serverFeaturesCheck = buildServerFeaturesCheck(
            probeHosts: probeHosts,
            validateResults: validateResults
        )

        // 7. network
        let networkCheck = buildNetworkCheck(
            probeHosts: probeHosts,
            aasaResults: aasaResults,
            validateResults: validateResults
        )

        let checks = [
            keyCheck,
            hostsCheck,
            entitlementCheck,
            associationCheck,
            serverKeyCheck,
            serverFeaturesCheck,
            networkCheck,
        ]
        let passed = !checks.contains { $0.status == .fail }
        return ValidationReport(passed: passed, checks: checks)
    }

    private func buildAssociationCheck(
        normalizedHosts: [String],
        bundleID: String?,
        aasaResults: [String: AASAResult]
    ) -> ValidationCheck {
        guard !normalizedHosts.isEmpty else {
            return ValidationCheck(
                id: "association.file",
                status: .warn,
                message: "No dynamic link hosts configured to verify apple-app-site-association.",
                fix: "Set DynamicLinks.shared.dynamicLinkHosts to your Dynamic Link domain(s)."
            )
        }
        guard let bundleID, !bundleID.isEmpty else {
            return ValidationCheck(
                id: "association.file",
                status: .warn,
                message: "App bundle identifier is unavailable; cannot verify apple-app-site-association.",
                fix: "Run validateIntegration() inside an app target with CFBundleIdentifier set."
            )
        }

        var missingHosts: [String] = []
        var unreachableHosts: [String] = []

        for host in normalizedHosts {
            guard let res = aasaResults[host] else {
                unreachableHosts.append(host)
                continue
            }
            if !res.reachable {
                unreachableHosts.append(host)
            } else if let status = res.httpStatus, status >= 500 {
                unreachableHosts.append(host)
            } else if !res.matched {
                missingHosts.append(host)
            }
        }

        if !missingHosts.isEmpty {
            let list = missingHosts.joined(separator: ", ")
            return ValidationCheck(
                id: "association.file",
                status: .fail,
                message: "apple-app-site-association on \(list) does not include bundle ID \(bundleID).",
                fix: "Add your iOS Team ID and Bundle ID (\(bundleID)) for \(list) in the Dashlink dashboard."
            )
        }
        if !unreachableHosts.isEmpty {
            let list = unreachableHosts.joined(separator: ", ")
            return ValidationCheck(
                id: "association.file",
                status: .warn,
                message: "Could not reach apple-app-site-association on \(list).",
                fix: "Check network connectivity and ensure https://\(unreachableHosts[0])/.well-known/apple-app-site-association is reachable."
            )
        }
        return ValidationCheck(
            id: "association.file",
            status: .pass,
            message: "apple-app-site-association includes bundle ID \(bundleID) on \(normalizedHosts.joined(separator: ", ")).",
            fix: nil
        )
    }

    private func buildServerKeyCheck(
        probeHosts: [String],
        hasKey: Bool,
        hasValidPrefixKey: Bool,
        validateResults: [String: ServerValidateResult]
    ) -> ValidationCheck {
        // Missing or wrong-prefix key: not run. key.present is the only FAIL for this fault (AC-G3-3).
        guard hasKey else {
            return ValidationCheck(
                id: "server.key",
                status: .info,
                message: "Not run — fix key.present",
                fix: "Call DynamicLinks.configure(apiKey:) with your dlk_sdk_ API key."
            )
        }
        if !hasValidPrefixKey {
            return ValidationCheck(
                id: "server.key",
                status: .info,
                message: "Not run — fix key.present",
                fix: "Configure a Dynamic Link SDK key starting with dlk_sdk_ via DynamicLinks.configure(apiKey:)."
            )
        }

        var unsupportedHosts: [String] = []
        var unreachableHosts: [String] = []

        for host in probeHosts {
            guard let res = validateResults[host] else {
                unreachableHosts.append(host)
                continue
            }
            if res.unsupportedByEdge {
                unsupportedHosts.append(host)
                continue
            }
            if !res.reachable {
                unreachableHosts.append(host)
                continue
            }
            if let code = res.httpStatus, code == 401 || code == 403 {
                return ValidationCheck(
                    id: "server.key",
                    status: .fail,
                    message: "API key was rejected by \(host) (HTTP \(code)).",
                    fix: "Verify your dlk_sdk_ API key is active and belongs to the organization that owns \(host)."
                )
            }
            if let code = res.httpStatus, !(200...299).contains(code) {
                unreachableHosts.append(host)
                continue
            }
            let isActive = (res.keyStatus ?? "").lowercased() == "active"
            if !res.organizationMatched {
                return ValidationCheck(
                    id: "server.key",
                    status: .fail,
                    message: "API key organization does not match host \(host).",
                    fix: "Use a dlk_sdk_ API key from the organization that owns \(host)."
                )
            }
            if !isActive {
                let st = res.keyStatus ?? "inactive"
                return ValidationCheck(
                    id: "server.key",
                    status: .fail,
                    message: "API key status is '\(st)' on \(host).",
                    fix: "Activate or generate a new dlk_sdk_ API key in the Dashlink dashboard."
                )
            }
            if !res.domainIsDynamicLink {
                return ValidationCheck(
                    id: "server.key",
                    status: .fail,
                    message: "Domain \(host) is not configured as a Dynamic Link domain.",
                    fix: "Enable App Dynamic Links for \(host) in the Dashlink dashboard."
                )
            }
            if !res.ok {
                return ValidationCheck(
                    id: "server.key",
                    status: .fail,
                    message: "Server validation returned ok=false for \(host).",
                    fix: "Verify your API key and Dynamic Link domain configuration for \(host)."
                )
            }
        }

        if !unsupportedHosts.isEmpty && unsupportedHosts.count == probeHosts.count {
            return ValidationCheck(
                id: "server.key",
                status: .info,
                message: "Server validation endpoint /_dl/validate is unsupported by edge (HTTP 404).",
                fix: "Deploy an edge build that supports GET /_dl/validate."
            )
        }
        if !unreachableHosts.isEmpty {
            let list = unreachableHosts.joined(separator: ", ")
            return ValidationCheck(
                id: "server.key",
                status: .warn,
                message: "Could not complete /_dl/validate on \(list).",
                fix: "Check network connectivity and edge health for \(list)."
            )
        }
        return ValidationCheck(
            id: "server.key",
            status: .pass,
            message: "API key is active and verified for \(probeHosts.joined(separator: ", ")).",
            fix: nil
        )
    }

    private func buildServerFeaturesCheck(
        probeHosts: [String],
        validateResults: [String: ServerValidateResult]
    ) -> ValidationCheck {
        for host in probeHosts {
            if let res = validateResults[host],
               res.createEnabled != nil || res.probabilisticEnabled != nil {
                let createStr = res.createEnabled.map { $0 ? "true" : "false" } ?? "unknown"
                let probStr = res.probabilisticEnabled.map { $0 ? "true" : "false" } ?? "unknown"
                let windowPart = res.probabilisticWindowS.map { " (window_s=\($0))" } ?? ""
                return ValidationCheck(
                    id: "server.features",
                    status: .info,
                    message: "create_enabled=\(createStr), probabilistic=\(probStr)\(windowPart).",
                    fix: "Manage SDK link creation and probabilistic matching in your Dashlink organization settings."
                )
            }
        }
        return ValidationCheck(
            id: "server.features",
            status: .info,
            message: "Server feature flags unavailable (/_dl/validate did not return feature metadata).",
            fix: "Ensure your API key is valid and edge supports /_dl/validate to inspect server features."
        )
    }

    private func buildNetworkCheck(
        probeHosts: [String],
        aasaResults: [String: AASAResult],
        validateResults: [String: ServerValidateResult]
    ) -> ValidationCheck {
        var unreachable: [String] = []
        for host in probeHosts {
            let aasaOK = aasaResults[host]?.reachable ?? false
            let valOK = validateResults[host]?.reachable ?? false
            if !aasaOK && !valOK {
                unreachable.append(host)
            }
        }
        if !unreachable.isEmpty {
            let list = unreachable.joined(separator: ", ")
            return ValidationCheck(
                id: "network",
                status: .warn,
                message: "Host unreachable within timeout: \(list).",
                fix: "Check internet connectivity, DNS, and TLS for \(list)."
            )
        }
        return ValidationCheck(
            id: "network",
            status: .pass,
            message: "Host reachable: \(probeHosts.joined(separator: ", ")).",
            fix: nil
        )
    }

    // MARK: - AASA parsing

    static func aasaContainsBundleID(data: Data, bundleID: String) -> Bool {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let applinks = root["applinks"] as? [String: Any],
              let details = applinks["details"] as? [[String: Any]] else {
            return false
        }
        for entry in details {
            if let appID = entry["appID"] as? String, appIDMatchesBundleID(appID, bundleID: bundleID) {
                return true
            }
            if let appIDs = entry["appIDs"] as? [String] {
                for appID in appIDs where appIDMatchesBundleID(appID, bundleID: bundleID) {
                    return true
                }
            }
        }
        return false
    }

    static func appIDMatchesBundleID(_ appID: String, bundleID: String) -> Bool {
        if appID == bundleID { return true }
        guard let dot = appID.firstIndex(of: ".") else { return false }
        let afterTeam = appID[appID.index(after: dot)...]
        return afterTeam == bundleID
    }
}
