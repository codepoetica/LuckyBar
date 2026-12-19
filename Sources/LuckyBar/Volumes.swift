import Foundation

/// One mounted volume for the panel's storage section. Root is shown as the
/// main row; every other visible volume (external drives, mounted images,
/// network shares) follows in its own compact row.
struct VolumeInfo: Equatable, Identifiable {
    var name: String
    var used: Int64
    var total: Int64
    var isRoot: Bool
    var isEjectable: Bool
    var isInternal: Bool

    var id: String { name }
}

enum Volumes {
    /// macOS system volumes that are mounted but never user-facing data.
    private static let systemNames: Set<String> = ["Preboot", "VM", "Recovery", "Hardware", "Update",
                                                   "xarts", "iSCPreboot"]

    /// Per the spec: hide dot-files, Time Machine backups and system volumes, keep
    /// everything else (root, internal, external, network alike), root first then by name.
    static func select(_ all: [VolumeInfo]) -> [VolumeInfo] {
        let visible = all.filter {
            !$0.name.hasPrefix(".") && !$0.name.hasPrefix("com.apple.TimeMachine")
                && !systemNames.contains($0.name)
        }
        let sorted = visible.sorted { $0.name < $1.name }
        return sorted.filter(\.isRoot) + sorted.filter { !$0.isRoot }
    }

    /// Live enumeration; calls that fail per-volume are skipped rather than fatal.
    static func fetch() -> [VolumeInfo] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey,
                                      .volumeAvailableCapacityForImportantUsageKey,
                                      .volumeIsEjectableKey, .volumeIsInternalKey]
        guard let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys) else { return [] }
        return urls.compactMap { url -> VolumeInfo? in
            // /System/Volumes/* are APFS firmlink mounts of the boot volume (Preboot,
            // VM, Data, home, Update…); only the root "/" itself is user-facing.
            let path = url.path
            guard path == "/" || !path.hasPrefix("/System/Volumes") else { return nil }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            let name = values.volumeName ?? url.lastPathComponent
            guard let total = values.volumeTotalCapacity,
                  let free = values.volumeAvailableCapacityForImportantUsage else { return nil }
            return VolumeInfo(name: name,
                              used: Int64(total) - Int64(free),
                              total: Int64(total),
                              isRoot: url.path == "/",
                              isEjectable: values.volumeIsEjectable ?? false,
                              isInternal: values.volumeIsInternal ?? false)
        }
    }
}
