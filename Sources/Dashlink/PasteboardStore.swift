import Foundation
#if canImport(UIKit)
import UIKit
#endif

protocol PasteboardReading {
    var string: String? { get }
    func clear()
}

struct SystemPasteboard: PasteboardReading {
    var string: String? {
        #if canImport(UIKit)
        return UIPasteboard.general.string
        #else
        return nil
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
