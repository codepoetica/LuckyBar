import AppKit
import SwiftUI

enum StatusbarSection {
    enum GuideState: Equatable { case none, guide }

    static func guideState(trusted: Bool) -> GuideState {
        trusted ? .none : .guide
    }
}

/// Serializes every emitter access and every persisted-state mutation.
final class StatusbarManager: ObservableObject {
    @Published private(set) var items: [StatusbarItem] = []
    @Published private(set) var parkedRecords: [ParkedRecord] = []
    @Published private(set) var ambiguousIDs: Set<String> = []
    @Published private(set) var errorMessage: String?

    let ax: StatusbarAxEmitter
    private let defaults: UserDefaults
    private let enumerateItems: () -> [StatusbarItem]
    private let parkItem: (StatusbarItem) -> Bool
    private let restoreItem: (ParkedRecord, StatusbarItem) -> Bool
    private let queue = DispatchQueue(label: "com.codepoetica.luckybar.statusbar", qos: .userInitiated)
    private var queueItems: [StatusbarItem] = []
    private var queueRecords: [ParkedRecord]
    private var replayWork: DispatchWorkItem?

    var axTrusted: Bool { ax.axTrusted }

    init(defaults: UserDefaults = .standard,
         enumerateItems: (() -> [StatusbarItem])? = nil,
         parkItem: ((StatusbarItem) -> Bool)? = nil,
         restoreItem: ((ParkedRecord, StatusbarItem) -> Bool)? = nil) {
        let emitter = StatusbarAxEmitter()
        ax = emitter
        self.defaults = defaults
        self.enumerateItems = enumerateItems ?? { emitter.enumerate() }
        self.parkItem = parkItem ?? { emitter.park($0) }
        self.restoreItem = restoreItem ?? { emitter.restore(record: $0, for: $1) }
        let records = ParkedItems.load(defaults: defaults)
        queueRecords = records
        parkedRecords = records
    }

    func refresh() {
        queue.async { [weak self] in self?.scanOnQueue() }
    }

    func toggle(_ item: StatusbarItem) {
        cancelReplay()
        queue.async { [weak self] in
            guard let self else { return }
            guard let current = queueItems.first(where: { $0.id == item.id }) else {
                refresh()
                return
            }
            let ambiguous = ParkedItems.ambiguousIDs(items: queueItems, records: queueRecords)
            guard !ambiguous.contains(current.id) else {
                publishError(tr("This item cannot be identified uniquely.", "无法唯一定位此图标。"))
                return
            }
            if current.isOnScreen {
                guard parkItem(current) else {
                    publishError(tr("Could not hide this item.", "无法隐藏此图标。"))
                    return
                }
                let record = ParkedItems.match(parked: queueRecords, item: current, live: queueItems)
                    ?? ParkedRecord(ownerBundleID: current.ownerBundleID, title: current.title,
                                    position: current.position, parkedPosition: ParkedItems.parkPosition(for: current),
                                    parkedAt: Date())
                var records = queueRecords
                if !records.contains(record) { records.append(record) }
                persist(records)
            } else {
                guard let record = ParkedItems.match(parked: queueRecords, item: current, live: queueItems) else {
                    publishError(tr("This item cannot be identified uniquely.", "无法唯一定位此图标。"))
                    return
                }
                guard restoreItem(record, current) else {
                    publishError(tr("Could not restore this item; its recovery record was kept.", "无法恢复此图标，恢复记录已保留。"))
                    return
                }
                persist(queueRecords.filter { $0 != record })
            }
            scanOnQueue()
        }
    }

    func collapseAll() {
        cancelReplay()
        queue.async { [weak self] in
            guard let self else { return }
            if queueItems.isEmpty { scanOnQueue() }
            var records = queueRecords
            for item in ParkedItems.collapseCandidates(queueItems) {
                guard parkItem(item) else { continue }
                let record = ParkedItems.match(parked: records, item: item, live: queueItems)
                    ?? ParkedRecord(ownerBundleID: item.ownerBundleID, title: item.title,
                                    position: item.position, parkedPosition: ParkedItems.parkPosition(for: item),
                                    parkedAt: Date())
                if !records.contains(record) { records.append(record) }
            }
            persist(records)
            scanOnQueue()
        }
    }

    func restoreAll() {
        cancelReplay()
        queue.async { [weak self] in
            guard let self else { return }
            if queueItems.isEmpty { scanOnQueue() }
            var remaining: [ParkedRecord] = []
            var failed = false
            for record in queueRecords {
                let item = queueItems.first(where: {
                    ParkedItems.match(parked: [record], item: $0, live: self.queueItems) == record
                })
                guard let item, restoreItem(record, item) else {
                    remaining.append(record)
                    failed = true
                    continue
                }
            }
            persist(remaining)
            publishError(failed
                ? tr("Some items could not be restored; their recovery records were kept.",
                     "部分图标恢复失败，恢复记录已保留。")
                : nil)
            scanOnQueue()
        }
    }

    /// Coalesced G7 replay. User mutations cancel this work and run after it on
    /// the same queue, so a stale scan can never undo a later restore.
    func requestReplay() {
        cancelReplay()
        var work: DispatchWorkItem!
        work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let items = scanOnQueue()
            guard !work.isCancelled else { return }
            let records = ParkedItems.load(defaults: defaults)
            queueRecords = records
            publishRecords(records)
            for item in items where item.isOnScreen {
                guard !work.isCancelled else { return }
                guard let record = ParkedItems.match(parked: records, item: item, live: items) else { continue }
                let current = ParkedItems.load(defaults: defaults)
                guard current.contains(record) else {
                    queueRecords = current
                    publishRecords(current)
                    continue
                }
                _ = parkItem(item)
            }
        }
        replayWork = work
        queue.async(execute: work)
    }

    private func cancelReplay() {
        replayWork?.cancel()
        replayWork = nil
    }

    /// Called only on queue.
    @discardableResult
    private func scanOnQueue() -> [StatusbarItem] {
        let items = ParkedItems.visible(enumerateItems())
        queueItems = items
        let ambiguous = ParkedItems.ambiguousIDs(items: items, records: queueRecords)
        DispatchQueue.main.async { [weak self] in
            self?.items = items
            self?.ambiguousIDs = ambiguous
        }
        return items
    }

    /// Called only on queue.
    private func persist(_ records: [ParkedRecord]) {
        queueRecords = records
        ParkedItems.save(records, defaults: defaults)
        publishRecords(records)
        publishError(nil)
    }

    private func publishRecords(_ records: [ParkedRecord]) {
        DispatchQueue.main.async { [weak self] in self?.parkedRecords = records }
    }

    private func publishError(_ message: String?) {
        DispatchQueue.main.async { [weak self] in self?.errorMessage = message }
    }
}

struct StatusbarSectionView: View {
    @ObservedObject var manager: StatusbarManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !manager.axTrusted {
                guide
            } else {
                controls
                if let message = manager.errorMessage {
                    Text(message).font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
            if manager.ambiguousIDs.contains(item.id) {
                Text(tr("Ambiguous", "无法定位")).font(.caption2).foregroundStyle(.orange)
            } else {
                Text(item.isSystem ? tr("System", "系统") : tr("3rd party", "第三方"))
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { item.isOnScreen },
                                     set: { _ in manager.toggle(item) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                .accessibilityLabel(item.title.isEmpty ? item.ownerName : item.title)
                .disabled(manager.ambiguousIDs.contains(item.id))
        }
        .frame(height: 24)
    }
}
