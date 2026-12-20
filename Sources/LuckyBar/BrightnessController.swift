import Combine
import IOKit
import SwiftUI

final class BrightnessController: ObservableObject {
    @Published private var storedLevel: Double = 0
    private let service: io_service_t?
    private let readLevel: (io_service_t) -> Double?
    private let writeLevel: (Double, io_service_t) -> Bool

    var supported: Bool { service != nil }

    var level: Double {
        get {
            guard let service else { return 0 }
            return readLevel(service) ?? storedLevel
        }
        set {
            guard let service, writeLevel(newValue, service) else { return }
            storedLevel = newValue
        }
    }

    convenience init(serviceProbe: (() -> io_service_t?)? = nil,
                     read: @escaping (io_service_t) -> Double? = BrightnessController.read,
                     write: @escaping (Double, io_service_t) -> Bool = BrightnessController.write) {
        if let serviceProbe {
            self.init(servicesProbe: { serviceProbe().map { [$0] } ?? [] }, read: read, write: write)
        } else {
            self.init(servicesProbe: BrightnessController.defaultServices, read: read, write: write)
        }
    }

    init(servicesProbe: () -> [io_service_t],
         read: @escaping (io_service_t) -> Double? = BrightnessController.read,
         write: @escaping (Double, io_service_t) -> Bool = BrightnessController.write) {
        readLevel = read
        writeLevel = write
        var selected: io_service_t?
        var initialLevel = 0.0
        for candidate in servicesProbe() {
            if let value = read(candidate) {
                selected = candidate
                initialLevel = value
                break
            }
            IOObjectRelease(candidate)
        }
        service = selected
        storedLevel = initialLevel
    }

    deinit {
        if let service { IOObjectRelease(service) }
    }

    private static func defaultServices() -> [io_service_t] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }
        var services: [io_service_t] = []
        while let service = Optional(IOIteratorNext(iterator)), service != 0 {
            services.append(service)
        }
        return services
    }

    private static func read(_ service: io_service_t) -> Double? {
        var value: Float = 0
        let result = IODisplayGetFloatParameter(service, 0, "brightness" as CFString, &value)
        return result == KERN_SUCCESS ? Double(value) : nil
    }

    private static func write(_ value: Double, to service: io_service_t) -> Bool {
        let clamped = Float(min(1, max(0, value)))
        return IODisplaySetFloatParameter(service, 0, "brightness" as CFString, clamped) == KERN_SUCCESS
    }
}

struct BrightnessRow: View {
    @ObservedObject var brightness: BrightnessController

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.max.fill").frame(width: 20)
            Slider(value: Binding(get: { brightness.level }, set: { brightness.level = $0 }), in: 0...1)
                .accessibilityLabel(tr("Brightness", "亮度"))
            Text("\(Int((brightness.level * 100).rounded()))%")
                .monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }
}
