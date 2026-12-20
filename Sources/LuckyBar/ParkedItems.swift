import AppKit
import ApplicationServices

/// One live status-bar item seen through Accessibility.
struct StatusbarItem: Equatable, Identifiable {
    var ownerBundleID: String
    var ownerName: String
    var pid: pid_t = 0
    var title: String
    var position: CGPoint
    var isOnScreen: Bool
    var isSystem: Bool

    var id: String { "\(ownerBundleID)|\(title)|\(Int(position.x))|\(Int(position.y))" }
}

/// A parked (hidden) status item, persisted so it can be restored and re-applied.
struct ParkedRecord: Equatable, Codable {
    var ownerBundleID: String
    var title: String
    var position: CGPoint
    var parkedAt: Date
}

enum ParkedItems {
    /// Everything parked goes here, off every display; restore moves it back.
    static let parkOrigin = CGPoint(x: -20000, y: -20000)
    static let parkedThreshold: CGFloat = -10000

    /// Title unique hit → position fallback → ambiguous skip (review Focus 3).
    static func match(parked: [ParkedRecord], item: StatusbarItem) -> ParkedRecord? {
        let sameOwner = parked.filter { $0.ownerBundleID == item.ownerBundleID }
        let byTitle = sameOwner.filter { $0.title == item.title }
        if byTitle.count == 1 { return byTitle[0] }
        if byTitle.count > 1 {
            let byPosition = byTitle.filter {
                abs($0.position.x - item.position.x) < 40 && abs($0.position.y - item.position.y) < 40
            }
            return byPosition.first
        }
        return nil
    }

    /// Third-party/系统 items with our own process filtered out (injectable for tests —
    /// the test binary's Bundle.main is not the app bundle).
    static func visible(_ items: [StatusbarItem],
                        excluding selfBundleID: String = Bundle.main.bundleIdentifier ?? "") -> [StatusbarItem] {
        items.filter { $0.ownerBundleID != selfBundleID }
    }

    static func collapseCandidates(_ items: [StatusbarItem]) -> [StatusbarItem] {
        items.filter { item in
            guard item.isOnScreen else { return false }
            let isClock = item.ownerBundleID == "com.apple.controlcenter"
                && (item.title == "时钟" || item.title.caseInsensitiveCompare("Clock") == .orderedSame)
            return !isClock
        }
    }

    /// Re-park items matching parked records (G7 replay); returns count parked.
    static func reapply(items: [StatusbarItem], records: [ParkedRecord], park: (StatusbarItem) -> Bool) -> Int {
        var count = 0
        for item in items where item.isOnScreen {
            if match(parked: records, item: item) != nil, park(item) { count += 1 }
        }
        return count
    }

    static func save(_ records: [ParkedRecord], defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: "parkedStatusItems")
        }
    }

    static func load(defaults: UserDefaults) -> [ParkedRecord] {
        guard let data = defaults.data(forKey: "parkedStatusItems"),
              let records = try? JSONDecoder().decode([ParkedRecord].self, from: data) else { return [] }
        return records
    }
}

/// AX enumeration and park/restore of live status items.
/// The spike (docs/notes/spike-2026-12-20-menubar-keys.md) proved enumeration and
/// AXPosition writes on this machine; System Events' osascript path mirrors these calls.
final class StatusbarAxEmitter {
    /// Live AX elements from the last enumeration, keyed like StatusbarItem.id.
    private var live: [String: AXUIElement] = [:]

    var axTrusted: Bool {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary)
    }

    static let menuBarAttribute = "AXExtrasMenuBar"

    static func menuBars(from value: CFTypeRef?) -> [AXUIElement] {
        guard let value else { return [] }
        if CFGetTypeID(value) == AXUIElementGetTypeID() {
            return [value as! AXUIElement]
        }
        return value as? [AXUIElement] ?? []
    }

    func enumerate() -> [StatusbarItem] {
        guard axTrusted else { return [] }
        live = [:]
        var items: [StatusbarItem] = []
        for app in NSWorkspace.shared.runningApplications {
            guard let bundleID = app.bundleIdentifier, bundleID != Bundle.main.bundleIdentifier else { continue }
            let appElement = AXUIElementCreateApplication(app.processIdentifier)
            var menuBarsValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(appElement, Self.menuBarAttribute as CFString, &menuBarsValue) == .success else { continue }
            for bar in Self.menuBars(from: menuBarsValue) {
                var childrenValue: CFTypeRef?
                guard AXUIElementCopyAttributeValue(bar, kAXChildrenAttribute as CFString, &childrenValue) == .success,
                      let entries = childrenValue as? [AXUIElement] else { continue }
                for entry in entries {
                    guard let position = Self.point(entry, kAXPositionAttribute) else { continue }
                    let title = Self.string(entry, kAXDescriptionAttribute)
                        ?? Self.string(entry, kAXTitleAttribute) ?? ""
                    let item = StatusbarItem(ownerBundleID: bundleID,
                                             ownerName: app.localizedName ?? bundleID,
                                             pid: app.processIdentifier,
                                             title: title,
                                             position: position,
                                             isOnScreen: position.x > ParkedItems.parkedThreshold
                                                 && position.y > ParkedItems.parkedThreshold,
                                             isSystem: bundleID.hasPrefix("com.apple."))
                    live[item.id] = entry
                    items.append(item)
                }
            }
        }
        return items
    }

    @discardableResult
    func park(_ item: StatusbarItem) -> Bool {
        guard let element = live[item.id] else { return false }
        return setPosition(element, ParkedItems.parkOrigin)
    }

    @discardableResult
    func restore(record: ParkedRecord, for item: StatusbarItem) -> Bool {
        guard let element = live[item.id] else { return false }
        return setPosition(element, record.position)
    }

    static func applyPosition(_ position: CGPoint, write: (AXValue) -> AXError,
                              read: () -> CGPoint?) -> Bool {
        var point = position
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        _ = write(value)
        // Ventura can report AXErrorFailure even after applying the write. Trust
        // the observable position, not that contradictory return code.
        for attempt in 0..<5 {
            if let actual = read(), abs(actual.x - position.x) < 0.5 && abs(actual.y - position.y) < 0.5 {
                return true
            }
            if attempt < 4 { Thread.sleep(forTimeInterval: 0.02) }
        }
        return false
    }

    private func setPosition(_ element: AXUIElement, _ position: CGPoint) -> Bool {
        Self.applyPosition(position, write: {
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, $0)
        }, read: {
            Self.point(element, kAXPositionAttribute)
        })
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    private static func point(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let axValue = value else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(axValue as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }
}
