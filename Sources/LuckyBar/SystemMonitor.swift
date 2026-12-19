import Combine
import CoreWLAN
import Foundation
import IOKit.ps

struct Battery: Equatable {
    var level: Double
    var isCharging: Bool
    var isPluggedIn: Bool
    /// Minutes until full while charging, or until empty on battery; nil while macOS is estimating.
    var minutesLeft: Int?
    var isLowPowerMode = false
}

enum WiFi: Equatable {
    case off
    case noDevice
    case disconnected
    case connected(bars: Int, rssi: Int)
}

struct Usage: Equatable {
    var used: Double
    var total: Double
    var fraction: Double { total > 0 ? min(max(used / total, 0), 1) : 0 }
}

struct Snapshot: Equatable {
    var battery: Battery?
    var wifi: WiFi = .disconnected
    var ssid: String? // nil without Location permission
    var volume: Double?
    var isMuted = false
    var hasMic = false
    var micVolume: Double?
    var micMuted = false
    var outputs: [AudioOutput] = []
    var currentOutput: UInt32 = 0
    var memory = Usage(used: 0, total: 0)
    var storage = Usage(used: 0, total: 0)
    var volumes: [VolumeInfo] = []
    var memoryPressure = 1 // 1 normal, 2 warning, 4 critical
    var cpu = 0.0
    var topProcesses: [TopProcess] = [] // sampled only while the panel is open
    var cpuTemp: Double?
    var gpuTemp: Double?
    var fanRPM: Int?
    var power: PowerDetails? // read only while the panel is open
}

/// Polls system state every two seconds; volume changes arrive immediately.
final class SystemMonitor: ObservableObject {
    @Published private(set) var snapshot = Snapshot()

    private let audio = AudioVolume()
    private let mic = AudioInput()
    private var timer: Timer?
    private let cpuLoad = CPULoad()
    private let processSampler = ProcessSamplerState()
    private var lastStorageRead: TimeInterval?
    private var lastTemperatureRead: TimeInterval = -5
    /// The interval the poll timer currently runs at (for tests and sanity checks).
    private(set) var activeInterval: TimeInterval = 2
    private var intervalObserver: NSObjectProtocol?

    /// Storage and the network name only appear in the panel and are slow to read,
    /// so they are left alone while it is closed.
    var isPanelOpen = false

    init() {
        audio.onChange = { [weak self] in self?.refreshVolume() }
        refreshVolume() // sound outputs; later changes arrive through onChange
        mic.onChange = { [weak self] in self?.refreshMic() }
        refreshMic() // microphone; later changes arrive through onChange
        refresh()
        intervalObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.applyStoredInterval()
        }
        restartTimer()
    }

    /// Legal intervals (Customize picker); anything else falls back to 2s.
    private static func storedInterval() -> TimeInterval {
        let stored = UserDefaults.standard.double(forKey: "refreshInterval")
        return [1.0, 2.0, 5.0].contains(stored) ? stored : 2
    }

    private func restartTimer() {
        timer?.invalidate()
        let interval = Self.storedInterval()
        activeInterval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = interval * 0.2
        // Default mode only: the timer pauses while a menu is open. Each refresh redraws the panel,
        // and SwiftUI then replaces the Customize submenus, closing the one under the pointer.
        RunLoop.main.add(timer, forMode: .default)
        self.timer = timer
    }

    /// The Customize picker writes UserDefaults through @AppStorage; follow it here.
    private func applyStoredInterval() {
        let stored = Self.storedInterval()
        if Int(stored) != Int(activeInterval) { restartTimer() }
    }

    func refresh() {
        var next = snapshot
        next.battery = Self.readBattery()
        next.wifi = Self.readWiFi()
        next.volume = audio.level
        next.isMuted = audio.isMuted
        next.memory = Self.readMemory() ?? next.memory
        next.memoryPressure = Self.readMemoryPressure()
        next.cpu = cpuLoad.read() ?? next.cpu
        // SMC readings change slowly and the user client call costs a round trip: every 5s is plenty.
        let uptime = ProcessInfo.processInfo.systemUptime
        if uptime - lastTemperatureRead >= 5 {
            lastTemperatureRead = uptime
            let temperature = SMCTemperature.read()
            next.cpuTemp = temperature.cpuTemp
            next.gpuTemp = temperature.gpuTemp
            next.fanRPM = temperature.fanRPM
        } else {
            next.cpuTemp = snapshot.cpuTemp
            next.gpuTemp = snapshot.gpuTemp
            next.fanRPM = snapshot.fanRPM
        }
        if isPanelOpen {
            next.ssid = CWWiFiClient.shared().interface()?.ssid()
            next.power = next.battery == nil ? nil : PowerDetails.read()
            next.topProcesses = processSampler.sample(now: ProcessInfo.processInfo.systemUptime)
        }
        // Desktops without a battery also need storage while the panel is closed (desktop ring),
        // but laptops must not pay the heavy AppleSmartBattery read every poll (review Important 3).
        if isPanelOpen || (DesktopRingMode.current != .off && next.battery == nil) || lastStorageRead == nil {
            let now = ProcessInfo.processInfo.systemUptime
            if lastStorageRead.map({ now - $0 >= 30 }) ?? true {
                next.storage = Self.readStorage() ?? next.storage
                next.volumes = Volumes.select(Volumes.fetch())
                lastStorageRead = now
            } else {
                next.volumes = snapshot.volumes
            }
        }
        if next != snapshot { snapshot = next }
    }

    func setVolume(_ level: Double) {
        audio.setLevel(level)
        refreshVolume()
    }

    func selectOutput(_ output: AudioOutput) {
        audio.select(output.id)
        refreshVolume()
    }

    func toggleMute() {
        audio.setMuted(!audio.isMuted)
        refreshVolume()
    }

    func setMicVolume(_ level: Double) {
        mic.setLevel(level)
        refreshMic()
    }

    func toggleMicMute() {
        mic.setMuted(!mic.isMuted)
        refreshMic()
    }

    private func refreshMic() {
        var next = snapshot
        next.hasMic = mic.hasDevice
        next.micVolume = mic.level
        next.micMuted = mic.isMuted
        if next != snapshot { snapshot = next }
    }

    private func refreshVolume() {
        var next = snapshot
        next.volume = audio.level
        next.isMuted = audio.isMuted
        next.outputs = AudioOutput.all()
        next.currentOutput = audio.currentDevice
        if next != snapshot { snapshot = next }
    }

    // MARK: - Readers

    private static func readBattery() -> Battery? {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        for source in sources {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = d[kIOPSCurrentCapacityKey] as? Int,
                  let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let minutes = d[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int ?? -1
            return Battery(level: Double(current) / Double(max),
                           isCharging: charging,
                           isPluggedIn: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                           minutesLeft: minutes > 0 ? minutes : nil,
                           isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
        }
        return nil
    }

    private static func readWiFi() -> WiFi {
        // nil interface = no Wi-Fi hardware at all (distinct from hardware switched off).
        guard let interface = CWWiFiClient.shared().interface() else { return .noDevice }
        guard interface.powerOn() else { return .off }
        let rssi = interface.rssiValue() // 0 when not associated
        guard rssi != 0 else { return .disconnected }
        return .connected(bars: rssi >= -65 ? 3 : rssi >= -75 ? 2 : 1, rssi: rssi)
    }

    /// App + wired + compressed, the same parts Activity Monitor adds up for "Memory Used".
    static func readMemory() -> Usage? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let pages = Double(stats.internal_page_count) - Double(stats.purgeable_count)
            + Double(stats.wire_count) + Double(stats.compressor_page_count)
        return Usage(used: pages * Double(getpagesize()), total: Double(ProcessInfo.processInfo.physicalMemory))
    }

    static func readMemoryPressure() -> Int {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? Int(level) : 1
    }

    /// Counts purgeable space as available, like Finder does.
    private static func readStorage() -> Usage? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey,
                                                        .volumeAvailableCapacityForImportantUsageKey]),
              let total = v.volumeTotalCapacity,
              let free = v.volumeAvailableCapacityForImportantUsage else { return nil }
        return Usage(used: Double(total) - Double(free), total: Double(total))
    }
}

/// Each reader keeps its own previous sample, so separate users do not disturb each other.
final class CPULoad {
    private var lastTicks: (busy: UInt64, total: UInt64)?

    /// Load across all cores since the previous call; nil on the first one.
    func read() -> Double? {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = load.cpu_ticks
        let busy = UInt64(user) + UInt64(system) + UInt64(nice)
        let total = busy + UInt64(idle)
        defer { lastTicks = (busy, total) }
        guard let last = lastTicks, total > last.total, busy >= last.busy else { return nil }
        return Double(busy - last.busy) / Double(total - last.total)
    }
}
