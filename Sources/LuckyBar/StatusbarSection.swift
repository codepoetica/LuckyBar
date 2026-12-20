import AppKit
import SwiftUI

enum StatusbarSection {
    enum GuideState: Equatable { case none, guide }

    /// AX permission guidance state; G5/G6 rows reuse this.
    static func guideState(trusted: Bool) -> GuideState {
        trusted ? .none : .guide
    }
}

/// Drives the 状态栏管理 section: enumerates live items, parks/restores them,
/// and persists parked records (G7 replay lives in ParkedItems.reapply).
final class StatusbarManager: ObservableObject {
    @Published private(set) var items: [StatusbarItem] = []
    @Published private(set) var parkedRecords: [ParkedRecord] = []
    let ax = StatusbarAxEmitter()
    private let defaults: UserDefaults

    var axTrusted: Bool { ax.axTrusted }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        parkedRecords = ParkedItems.load(defaults: defaults)
    }

    /// Enumerates off-main so a slow AX sweep never blocks the panel.
    func refresh() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let items = ParkedItems.visible(self?.ax.enumerate() ?? [])
            DispatchQueue.main.async {
                self?.items = items
            }
        }
    }

    func toggle(_ item: StatusbarItem) {
        if item.isOnScreen {
            guard ax.park(item) else { return }
            var records = parkedRecords
            records.append(ParkedRecord(ownerBundleID: item.ownerBundleID, title: item.title,
                                        position: item.position, parkedAt: Date()))
            parkedRecords = records
            ParkedItems.save(records, defaults: defaults)
        } else {
            guard let record = ParkedItems.match(parked: parkedRecords, item: item) else { return }
            _ = ax.restore(record: record, for: item)
            parkedRecords = parkedRecords.filter { $0 != record }
            ParkedItems.save(parkedRecords, defaults: defaults)
        }
        refresh()
    }

    func collapseAll() {
        refresh()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let items = self.items
            DispatchQueue.main.async { self.collapse(items: items) }
        }
    }

    private func collapse(items: [StatusbarItem]) {
        var records = parkedRecords
        for item in items where item.isOnScreen {
            guard ax.park(item) else { continue }
            let record = ParkedRecord(ownerBundleID: item.ownerBundleID, title: item.title,
                                      position: item.position, parkedAt: Date())
            if !records.contains(record) { records.append(record) }
        }
        parkedRecords = records
        ParkedItems.save(records, defaults: defaults)
        refresh()
    }

    func restoreAll() {
        refresh()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let items = self.items
            let records = self.parkedRecords
            DispatchQueue.main.async { self.restore(items: items, records: records) }
        }
    }

    private func restore(items: [StatusbarItem], records: [ParkedRecord]) {
        for item in items where !item.isOnScreen {
            if let record = ParkedItems.match(parked: records, item: item) {
                _ = ax.restore(record: record, for: item)
            }
        }
        parkedRecords = []
        ParkedItems.save([], defaults: defaults)
        refresh()
    }
}

/// 状态栏管理 section: one toggle per live status item, plus collapse/restore-all.
struct StatusbarSectionView: View {
    @ObservedObject var manager: StatusbarManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !manager.axTrusted {
                guide
            } else {
                controls
                if manager.items.isEmpty {
                    Text(tr("Scanning…", "正在扫描…"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(manager.items) { item in
                    row(item)
                }
            }
        }
        .onAppear { manager.refresh() }
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("Accessibility permission is needed to manage status bar items.",
                    "需要辅助功能权限才能管理状态栏图标。"))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(tr("Open Accessibility Settings…", "打开辅助功能设置…")) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.plain).font(.caption)
        }
    }

    private var controls: some View {
        HStack {
            Text(tr("Status Bar", "状态栏")).fontWeight(.medium)
            Spacer()
            Button(tr("Collapse All", "全部收敛")) { manager.collapseAll() }
                .buttonStyle(.plain).font(.caption)
            Button(tr("Restore All", "全部恢复")) { manager.restoreAll() }
                .buttonStyle(.plain).font(.caption)
                .disabled(manager.parkedRecords.isEmpty)
        }
    }

    private func row(_ item: StatusbarItem) -> some View {
        HStack(spacing: 8) {
            let app = item.pid != 0 ? NSRunningApplication(processIdentifier: item.pid) : nil
            Image(nsImage: app?.icon ?? NSImage(systemSymbolName: "menubar.dock.rectangle", accessibilityDescription: nil) ?? NSImage())
                .resizable().frame(width: 16, height: 16)
            Text(item.title.isEmpty ? item.ownerName : item.title)
                .lineLimit(1).truncationMode(.middle)
            Text(item.isSystem ? tr("System", "系统") : tr("3rd party", "第三方"))
                .font(.caption2).foregroundStyle(.tertiary)
            Spacer()
            Toggle("", isOn: Binding(get: { item.isOnScreen },
                                     set: { _ in manager.toggle(item) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                .accessibilityLabel(item.title.isEmpty ? item.ownerName : item.title)
        }
        .frame(height: 24)
    }
}
