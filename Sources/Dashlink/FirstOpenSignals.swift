import Foundation

/// First-open deterministic resolve signal headers (scope §1A and §7.3).
///
/// Added only on the first-open deferred resolve that carries a `dl_cid` /
/// `click_id`, and only when probabilistic matching signals are enabled.
enum FirstOpenSignals {
    static let acceptLanguageHeader = "Accept-Language"
    static let installAgeHeader = "X-DL-Install-Age"

    /// Primary subtag of a locale / language tag, lower-cased, with legacy
    /// ISO 639 codes mapped (`iw`→`he`, `in`→`id`, `ji`→`yi`).
    /// Returns `nil` for blank values or `*`.
    static func normalizeLanguageTag(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "*" { return nil }
        var primary = trimmed
        if let comma = primary.firstIndex(of: ",") { primary = String(primary[..<comma]) }
        if let semi = primary.firstIndex(of: ";") { primary = String(primary[..<semi]) }
        primary = primary.replacingOccurrences(of: "_", with: "-")
        if let dash = primary.firstIndex(of: "-") { primary = String(primary[..<dash]) }
        primary = primary.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if primary.isEmpty || primary == "*" { return nil }
        switch primary {
        case "iw": return "he"
        case "in": return "id"
        case "ji": return "yi"
        default: return primary
        }
    }

    /// Whole, non-negative milliseconds as a decimal string, or `nil` when the
    /// value is unavailable or negative.
    static func installAgeValue(_ elapsedMs: Int64?) -> String? {
        guard let elapsedMs, elapsedMs >= 0 else { return nil }
        return String(elapsedMs)
    }

    static func buildHeaders(
        firstOpen: Bool,
        clickId: String?,
        probabilisticMatchingEnabled: Bool,
        languageTag: String?,
        elapsedSinceInstallMs: Int64?
    ) -> [String: String] {
        guard firstOpen, probabilisticMatchingEnabled else { return [:] }
        guard let clickId, !clickId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [:] }
        var headers: [String: String] = [:]
        if let language = normalizeLanguageTag(languageTag) {
            headers[acceptLanguageHeader] = language
        }
        if let age = installAgeValue(elapsedSinceInstallMs) {
            headers[installAgeHeader] = age
        }
        return headers
    }

    /// First tag of the device's preferred language list, else the current locale.
    static func systemLanguageTag() -> String? {
        if let first = Locale.preferredLanguages.first, !first.isEmpty { return first }
        return Locale.current.identifier
    }

    /// Milliseconds since the app was installed, estimated from the creation
    /// date of the app's Documents directory (created when the app is installed
    /// and kept across updates). `nil` when unavailable.
    static func elapsedSinceInstallMs(now: Date = Date()) -> Int64? {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let attrs = try? FileManager.default.attributesOfItem(atPath: docs.path),
              let created = attrs[.creationDate] as? Date else { return nil }
        let ms = (now.timeIntervalSince(created) * 1000).rounded(.down)
        guard ms.isFinite, ms < Double(Int64.max) else { return nil }
        return Int64(ms)
    }
}
