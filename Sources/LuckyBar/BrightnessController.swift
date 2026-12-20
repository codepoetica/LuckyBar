import Combine
import IOKit
import SwiftUI

final class BrightnessController: ObservableObject {
    @Published private var storedLevel: Double = 0
    private let service: io_service_t?

    var supported: Bool { service != nil }

    var level: Double {
        get {
            guard let service else { return 0 }
            return Self.read(service) ?? storedLevel
        }
        set {
            guard let service, Self.write(newValue, to: service) else { return }
            storedLevel = newValue
        }
    }

    init(serviceProbe: (() -> io_service_t?) = BrightnessController.defaultProbe) {
        service = serviceProbe()
        if let service, let value = Self.read(service) {
            storedLevel = value
        }
    }

    deinit {
        if let service { IOObjectRelease(service) }
    }

    private static func defaultProbe() -> io_service_t? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        let service = IOIteratorNext(iterator)
        return service == 0 ? nil : service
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
