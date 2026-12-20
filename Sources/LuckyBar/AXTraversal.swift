import ApplicationServices
import CoreFoundation

enum AXTraversal {
    static let menuBarAttribute = "AXExtrasMenuBar"

    static func menuBars(from value: CFTypeRef?) -> [AXUIElement] {
        guard let value else { return [] }
        if CFGetTypeID(value) == AXUIElementGetTypeID() {
            return [value as! AXUIElement]
        }
        return value as? [AXUIElement] ?? []
    }
}
