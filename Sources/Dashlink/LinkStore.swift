import Foundation

/// Local persistence for the first and latest non-null resolved link.
///
/// Stored data stays on the device and is removed by `clearStoredLinks()` or
/// when the app is deleted. Access is serialized with a lock.
final class LinkStore: @unchecked Sendable {
    static let firstLinkKey = "ai.dashlink.sdk.firstLink"
    static let latestLinkKey = "ai.dashlink.sdk.latestLink"

    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// `firstLink` is written once (only if none is stored yet); `latestLink`
    /// is replaced on every non-null resolved link.
    func record(_ link: PendingDynamicLink) {
        guard let data = link.storedJSONData() else { return }
        lock.lock()
        defer { lock.unlock() }
        if defaults.data(forKey: Self.firstLinkKey) == nil {
            defaults.set(data, forKey: Self.firstLinkKey)
        }
        defaults.set(data, forKey: Self.latestLinkKey)
    }

    func firstLink() -> PendingDynamicLink? {
        read(Self.firstLinkKey)
    }

    func latestLink() -> PendingDynamicLink? {
        read(Self.latestLinkKey)
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: Self.firstLinkKey)
        defaults.removeObject(forKey: Self.latestLinkKey)
    }

    private func read(_ key: String) -> PendingDynamicLink? {
        lock.lock()
        let data = defaults.data(forKey: key)
        lock.unlock()
        guard let data else { return nil }
        return PendingDynamicLink.fromStoredJSONData(data)
    }
}
