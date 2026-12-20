import Foundation
#if canImport(os)
import os.log
#endif

/// Verbosity level for Dashlink SDK diagnostic logs. Off (`.none`) by default.
public enum LogLevel: Int, Comparable, Sendable {
    case none = 0
    case error = 1
    case info = 2
    case debug = 3

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Thread-safe internal logger. Writes to `os_log` (subsystem/category `Dashlink`)
/// and optionally forwards lines to `DynamicLinks.logHandler`.
enum DashlinkLogger {
    private static let lock = NSLock()
    private static var _level: LogLevel = .none
    private static var _handler: ((LogLevel, String) -> Void)?

    /// Dedicated background serial queue for logHandler delivery. Log lines are emitted
    /// on resolve, deferred-resolve and SDK serial-queue paths; delivering the user callback
    /// here means a slow or blocking handler can never stall those paths (AC-G3-7), and the
    /// serial queue keeps callbacks in emission order.
    private static let handlerQueue = DispatchQueue(label: "com.dashlink.sdk.logHandler", qos: .utility)

    #if canImport(os)
    private static let osLog = OSLog(subsystem: "Dashlink", category: "Dashlink")
    #endif

    static var level: LogLevel {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _level
        }
        set {
            lock.lock()
            _level = newValue
            lock.unlock()
        }
    }

    static var handler: ((LogLevel, String) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _handler
        }
        set {
            lock.lock()
            _handler = newValue
            lock.unlock()
        }
    }

    static func error(_ message: @autoclosure () -> String) {
        log(.error, message())
    }

    static func info(_ message: @autoclosure () -> String) {
        log(.info, message())
    }

    static func debug(_ message: @autoclosure () -> String) {
        log(.debug, message())
    }

    static func log(_ level: LogLevel, _ message: @autoclosure () -> String) {
        guard level != .none else { return }
        lock.lock()
        let currentLevel = _level
        let currentHandler = _handler
        lock.unlock()

        guard currentLevel != .none, level <= currentLevel else { return }
        let line = message()

        #if canImport(os)
        let osType: OSLogType
        switch level {
        case .none:
            return
        case .error:
            osType = .error
        case .info:
            osType = .info
        case .debug:
            osType = .debug
        }
        os_log("%{public}@", log: osLog, type: osType, line)
        #endif

        if let currentHandler {
            handlerQueue.async {
                currentHandler(level, line)
            }
        }
    }

    /// Waits until all logHandler callbacks queued so far have been delivered.
    /// Test helper only; must not be called from handlerQueue.
    static func waitForPendingHandlerCallbacks() {
        handlerQueue.sync {}
    }

    /// Masks an SDK API key so the full secret is never logged.
    /// Keeps `dlk_sdk_` + first 4 characters when enough secret characters exist
    /// to avoid leaking the full key; otherwise returns `<redacted>`.
    static func maskAPIKey(_ raw: String?) -> String {
        guard let raw else { return "<redacted>" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "dlk_sdk_"
        guard trimmed.hasPrefix(prefix) else { return "<redacted>" }
        let remainder = trimmed.dropFirst(prefix.count)
        guard remainder.count > 4 else { return "<redacted>" }
        return "\(prefix)\(remainder.prefix(4))***"
    }
}
