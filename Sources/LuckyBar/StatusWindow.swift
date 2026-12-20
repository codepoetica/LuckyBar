import AppKit

struct StatusWindowKey: Codable, Hashable {
    var ownerBundleID: String
    var title: String
    var occurrence: Int
}

struct StatusWindow: Equatable, Identifiable {
    var windowID: CGWindowID
    var ownerPID: pid_t
    var key: StatusWindowKey
    var frame: CGRect

    var id: CGWindowID { windowID }
}

enum StatusWindowStore {
    static func parse(_ raw: [[String: Any]], selfPID: pid_t,
                      bundleID: (pid_t) -> String?) -> [StatusWindow] {
        let parsed: [(windowID: CGWindowID, ownerPID: pid_t, frame: CGRect, title: String)] = raw.compactMap { info in
            guard let number = info[kCGWindowNumber as String] as? NSNumber,
                  let owner = info[kCGWindowOwnerPID as String] as? NSNumber,
                  let layer = info[kCGWindowLayer as String] as? NSNumber,
                  layer.int32Value == kCGStatusWindowLevel,
                  owner.int32Value != selfPID,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            return (CGWindowID(number.uint32Value), pid_t(owner.int32Value), frame,
                    info[kCGWindowName as String] as? String ?? "")
        }
        let sorted = parsed.sorted {
            if $0.frame.minX != $1.frame.minX { return $0.frame.minX < $1.frame.minX }
            return $0.windowID < $1.windowID
        }
        var occurrences: [String: Int] = [:]
        return sorted.map { item in
            let ownerBundleID = bundleID(item.ownerPID) ?? ""
            let occurrenceKey = "\(ownerBundleID)|\(item.title)"
            let occurrence = occurrences[occurrenceKey, default: 0]
            occurrences[occurrenceKey] = occurrence + 1
            return StatusWindow(windowID: item.windowID, ownerPID: item.ownerPID,
                                key: StatusWindowKey(ownerBundleID: ownerBundleID,
                                                     title: item.title, occurrence: occurrence),
                                frame: item.frame)
        }
    }

    static func enumerate(selfPID: pid_t = getpid()) -> [StatusWindow] {
        let raw = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        return parse(raw, selfPID: selfPID) {
            NSRunningApplication(processIdentifier: $0)?.bundleIdentifier
        }
    }

    static func match(_ key: StatusWindowKey, in items: [StatusWindow]) -> StatusWindow? {
        let matches = items.filter { $0.key == key }
        return matches.count == 1 ? matches[0] : nil
    }
}
