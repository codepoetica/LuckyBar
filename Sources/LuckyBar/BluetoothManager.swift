import Combine
import CoreBluetooth
import IOBluetooth
import AppKit
#if canImport(CProcBridge)
import CProcBridge // SwiftPM path; local swiftc builds use bridge.h
#endif

struct BTDevice: Identifiable, Equatable {
    var name: String
    var connected: Bool
    var batteryPercent: Int?
    var device: IOBluetoothDevice?

    var id: String { device?.addressString ?? name }

    static func == (lhs: BTDevice, rhs: BTDevice) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.connected == rhs.connected
            && lhs.batteryPercent == rhs.batteryPercent
    }
}

final class BluetoothManager: ObservableObject {
    enum State {
        case needsPermission
        case denied
        case ready([BTDevice])
    }

    @Published private(set) var state: State = .needsPermission
    @Published private(set) var poweredOn = false

    private let authorization: () -> CBManagerAuthorization
    private let loadDevices: () -> [BTDevice]
    private let readPower: () -> Bool
    private let writePower: (Bool) -> Void
    private let connect: (BTDevice) -> Void
    private let disconnect: (BTDevice) -> Void
    private let notificationCenter: NotificationCenter
    private var activationObserver: NSObjectProtocol?
    private var hasScanned = false

    init(authorization: @escaping () -> CBManagerAuthorization = { CBManager.authorization },
         loadDevices: @escaping () -> [BTDevice] = BluetoothManager.enumerateDevices,
         readPower: @escaping () -> Bool = { IOBluetoothPreferenceGetControllerPowerState() != 0 },
         writePower: @escaping (Bool) -> Void = { IOBluetoothPreferenceSetControllerPowerState(Int32($0 ? 1 : 0)) },
         connect: @escaping (BTDevice) -> Void = { _ = $0.device?.openConnection() },
         disconnect: @escaping (BTDevice) -> Void = { _ = $0.device?.closeConnection() },
         notificationCenter: NotificationCenter = .default) {
        self.authorization = authorization
        self.loadDevices = loadDevices
        self.readPower = readPower
        self.writePower = writePower
        self.connect = connect
        self.disconnect = disconnect
        self.notificationCenter = notificationCenter
        activationObserver = notificationCenter.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, hasScanned else { return }
                scan()
            }
    }

    deinit {
        if let activationObserver { notificationCenter.removeObserver(activationObserver) }
    }

    func scan() {
        hasScanned = true
        guard Self.authorized(authorization()) else {
            state = .denied
            return
        }
        let devices = loadDevices()
        poweredOn = readPower()
        switch authorization() {
        case .notDetermined:
            state = .needsPermission
        case .denied, .restricted:
            state = .denied
        default:
            state = .ready(devices)
        }
    }

    func toggleConnect(_ device: BTDevice) {
        if device.connected { disconnect(device) } else { connect(device) }
        scan()
    }

    func setBluetoothPower(_ on: Bool) {
        writePower(on)
        scan()
    }

    private static func authorized(_ value: CBManagerAuthorization) -> Bool {
        value != .denied && value != .restricted
    }

    private static func enumerateDevices() -> [BTDevice] {
        let paired = IOBluetoothDevice.pairedDevices() ?? []
        let recent = IOBluetoothDevice.recentDevices(0) ?? []
        var byAddress: [String: IOBluetoothDevice] = [:]
        for case let device as IOBluetoothDevice in paired + recent {
            byAddress[device.addressString] = device
        }
        return byAddress.values.map { device in
            BTDevice(name: device.name ?? tr("Unknown Device", "未知设备"),
                     connected: device.isConnected(),
                     batteryPercent: batteryPercent(for: device),
                     device: device)
        }.sorted {
            if $0.connected != $1.connected { return $0.connected }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private static func batteryPercent(for device: IOBluetoothDevice) -> Int? {
        let selector = NSSelectorFromString("batteryPercent")
        guard device.responds(to: selector),
              let number = device.value(forKey: "batteryPercent") as? NSNumber else { return nil }
        return min(100, max(0, number.intValue))
    }
}
