import Foundation
#if canImport(UIKit)
import UIKit
#endif

protocol PasteboardReading {
    /// Checked before the single read so an empty pasteboard never triggers the paste prompt.
    var hasStrings: Bool { get }
    var string: String? { get }
    var changeCount: Int { get }
    func clear()
}

struct SystemPasteboard: PasteboardReading {
    var hasStrings: Bool {
        #if canImport(UIKit)
        return UIPasteboard.general.hasStrings || UIPasteboard.general.hasURLs
        #else
        return false
        #endif
    }

    var string: String? {
        #if canImport(UIKit)
        return UIPasteboard.general.string
        #else
        return nil
        #endif
    }

    var changeCount: Int {
        #if canImport(UIKit)
        return UIPasteboard.general.changeCount
        #else
        return 0
        #endif
    }

    func clear() {
        #if canImport(UIKit)
        UIPasteboard.general.string = nil
        #endif
    }
}

enum PasteboardGate {
    static let infoKey = "DashlinkPasteboardRetrievalEnabled"

    static func enabled(bundle: Bundle = .main) -> Bool {
        if let value = bundle.object(forInfoDictionaryKey: infoKey) as? Bool {
            return value
        }
        if let value = bundle.object(forInfoDictionaryKey: infoKey) as? NSNumber {
            return value.boolValue
        }
        return true
    }
}
