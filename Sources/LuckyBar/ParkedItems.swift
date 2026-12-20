import AppKit
import ApplicationServices

/// One live status-bar item seen through Accessibility.
struct StatusbarItem: Equatable, Identifiable {
    var ownerBundleID: String
    var ownerName: String
    var pid: pid_t = 0
    var occurrence: Int = 0
    var identifier: String? = nil
    var title: String
    var position: CGPoint
    var isOnScreen: Bool
    var isSystem: Bool

    var id: String { "\(ownerBundleID)|\(title)|\(occurrence)|\(Int(position.x))|\(Int(position.y))" }
}

/// A parked (hidden) status item, persisted so it can be restored and re-applied.
struct ParkedRecord: Equatable, Codable {
    var ownerBundleID: String
    var title: String
    var position: CGPoint
    var parkedPosition: CGPoint
    var parkedAt: Date

    init(ownerBundleID: String, title: String, position: CGPoint,
         parkedPosition: CGPoint = ParkedItems.parkOrigin, parkedAt: Date) {
        self.ownerBundleID = ownerBundleID
        self.title = title
        self.position = position
        self.parkedPosition = parkedPosition
        self.parkedAt = parkedAt
    }

    private enum CodingKeys: String, CodingKey {
        case ownerBundleID, title, position, parkedPosition, parkedAt
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        ownerBundleID = try values.decode(String.self, forKey: .ownerBundleID)
        title = try values.decode(String.self, forKey: .title)
        position = try values.decode(CGPoint.self, forKey: .position)
        parkedPosition = try values.decodeIfPresent(CGPoint.self, forKey: .parkedPosition) ?? ParkedItems.parkOrigin
        parkedAt = try values.decode(Date.self, forKey: .parkedAt)
    }
}

enum ParkedItems {
    static let parkOrigin = CGPoint(x: -20000, y: -20000)
    static let parkedThreshold: CGFloat = -10000

    static func parkPosition(for item: StatusbarItem) -> CGPoint {
        CGPoint(x: parkOrigin.x, y: parkOrigin.y - CGFloat(item.occurrence) * 24)
    }

    /// Backward-compatible single-item lookup. Real operations pass the full live set.
    static func match(parked: [ParkedRecord], item: StatusbarItem) -> ParkedRecord? {
        match(parked: parked, item: item, live: [item])
    }

    /// Matches only when this exact live item has one unambiguous record pairing.
    static func match(parked: [ParkedRecord], item: StatusbarItem, live: [StatusbarItem]) -> ParkedRecord? {
        let records = parked.filter { $0.ownerBundleID == item.ownerBundleID && $0.title == item.title }
        let siblings = live.filter { $0.ownerBundleID == item.ownerBundleID && $0.title == item.title }
        guard !records.isEmpty, !siblings.isEmpty else { return nil }
        if records.count == 1 && siblings.count == 1 { return records[0] }

        if item.isOnScreen {
            let candidates = records.filter { close($0.position, item.position) }
            guard candidates.count == 1, let record = candidates.first else { return nil }
            let liveCandidates = siblings.filter { close($0.position, record.position) }
            return liveCandidates.count == 1 && liveCandidates[0].id == item.id ? record : nil
        } else {
            let candidates = records.filter { close($0.parkedPosition, item.position) }
            guard candidates.count == 1, let record = candidates.first else { return nil }
            let liveCandidates = siblings.filter { close($0.position, record.parkedPosition) }
            return liveCandidates.count == 1 && liveCandidates[0].id == item.id ? record : nil
        }
    }

    static func ambiguousIDs(items: [StatusbarItem], records: [ParkedRecord]) -> Set<String> {
        var result: Set<String> = []
        let groups = Dictionary(grouping: items) { "\($0.ownerBundleID)|\($0.title)" }
        for siblings in groups.values where siblings.count > 1 {
            for item in siblings {
                if item.isOnScreen {
                    if siblings.filter({ close($0.position, item.position) }).count > 1 {
                        result.insert(item.id)
                    }
                } else if match(parked: records, item: item, live: items) == nil {
                    result.insert(item.id)
                }
            }
        }
        return result
    }

    private static func close(_ lhs: CGPoint, _ rhs: CGPoint) -> Bool {
        abs(lhs.x - rhs.x) < 40 && abs(lhs.y - rhs.y) < 40
    }

    static func visible(_ items: [StatusbarItem],
                        excluding selfBundleID: String = Bundle.main.bundleIdentifier ?? "") -> [StatusbarItem] {
        items.filter { $0.ownerBundleID != selfBundleID }
    }

    static func collapseCandidates(_ items: [StatusbarItem]) -> [StatusbarItem] {
        let ambiguous = ambiguousIDs(items: items, records: [])
        return items.filter { item in
            guard item.isOnScreen, !ambiguous.contains(item.id) else { return false }
            let isClock = item.ownerBundleID == "com.apple.controlcenter"
                && (item.identifier == "com.apple.menuextra.clock" || item.title == "时钟"
                    || item.title.caseInsensitiveCompare("Clock") == .orderedSame)
            return !isClock
        }
    }

    static func reapply(items: [StatusbarItem], records: [ParkedRecord], park: (StatusbarItem) -> Bool) -> Int {
        var count = 0
        for item in items where item.isOnScreen {
            if match(parked: records, item: item, live: items) != nil, park(item) { count += 1 }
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

/// All instances are confined to StatusbarManager's serial operation queue.
final class StatusbarAxEmitter {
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
        var occurrences: [String: Int] = [:]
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
                    let occurrenceKey = "\(bundleID)|\(title)"
                    let occurrence = occurrences[occurrenceKey, default: 0]
                    occurrences[occurrenceKey] = occurrence + 1
                    let item = StatusbarItem(ownerBundleID: bundleID,
                                             ownerName: app.localizedName ?? bundleID,
                                             pid: app.processIdentifier,
                                             occurrence: occurrence,
                                             identifier: Self.string(entry, "AXIdentifier"),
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
        return setPosition(element, ParkedItems.parkPosition(for: item))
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
