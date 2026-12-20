import SwiftUI

struct BluetoothSection: View {
    enum DisplayState: Equatable { case guide, empty, ready }

    @ObservedObject var manager: BluetoothManager

    static func stateFor(authorized: Bool, devices: [BTDevice]) -> DisplayState {
        if !authorized { return .guide }
        return devices.isEmpty ? .empty : .ready
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "dot.radiowaves.left.and.right").frame(width: 20)
                Text(tr("Bluetooth", "蓝牙")).fontWeight(.medium)
                Spacer()
                Toggle(tr("Bluetooth power", "蓝牙电源"), isOn: Binding(
                    get: { manager.poweredOn }, set: requestPower))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
            }
            content
        }
        .onAppear { manager.scan() }
    }

    @ViewBuilder private var content: some View {
        switch manager.state {
        case .needsPermission:
            Text(tr("Bluetooth permission is needed to show and connect devices.",
                    "需要蓝牙权限才能显示和连接设备。"))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(tr("Allow Bluetooth…", "允许使用蓝牙…")) { manager.scan() }
                .buttonStyle(.plain).font(.caption)
        case .denied:
            permissionGuide
        case .ready(let devices):
            switch Self.stateFor(authorized: true, devices: devices) {
            case .guide:
                permissionGuide
            case .empty:
                Text(tr("No paired devices", "没有已配对设备"))
                    .font(.caption).foregroundStyle(.secondary)
            case .ready:
                ForEach(devices) { device in row(device) }
            }
        }
    }

    private var permissionGuide: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("Bluetooth permission is needed to show and connect devices.",
                    "需要蓝牙权限才能显示和连接设备。"))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(tr("Open Bluetooth Settings…", "打开蓝牙权限设置…")) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.plain).font(.caption)
        }
    }

    private func row(_ device: BTDevice) -> some View {
        Button { manager.toggleConnect(device) } label: {
            HStack(spacing: 8) {
                Image(systemName: device.connected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(device.connected ? Color.accentColor : Color.secondary)
                Text(device.name).lineLimit(1).truncationMode(.middle)
                if let battery = device.batteryPercent {
                    Text("\(battery)%").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                Text(device.connected ? tr("Disconnect", "断开") : tr("Connect", "连接"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func requestPower(_ on: Bool) {
        if on {
            manager.setBluetoothPower(true)
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = tr("Turn Bluetooth Off?", "关闭蓝牙？")
        alert.informativeText = tr("Bluetooth keyboards, mice, and headphones may disconnect.",
                                   "蓝牙键盘、鼠标和耳机可能会断开连接。")
        alert.addButton(withTitle: tr("Turn Off", "关闭"))
        alert.addButton(withTitle: tr("Cancel", "取消"))
        if alert.runModal() == .alertFirstButtonReturn {
            manager.setBluetoothPower(false)
        }
    }
}
