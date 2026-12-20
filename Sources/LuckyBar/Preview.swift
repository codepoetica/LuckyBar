import AppKit
import SwiftUI

/// `LuckyBar --preview <folder>` draws sample icon states and the live panel to PNG files.
enum Preview {
    static func write(to folder: URL) {
        let monitor = SystemMonitor()
        monitor.isPanelOpen = true // the panel preview shows the panel-open rows
        RunLoop.main.run(until: Date().addingTimeInterval(2.6)) // CPU load needs two samples
        print(monitor.snapshot)

        func sample(_ level: Double, charging: Bool = false, _ wifi: WiFi, _ volume: Double) -> Snapshot {
            Snapshot(battery: Battery(level: level, isCharging: charging, isPluggedIn: charging),
                     wifi: wifi, volume: volume)
        }
        let noDeviceState = Snapshot(battery: Battery(level: 0.7, isCharging: false, isPluggedIn: false),
                             wifi: .noDevice, volume: 0.5)
        let states = [noDeviceState, monitor.snapshot,
                      sample(1, .connected(bars: 3, rssi: -50), 1),
                      sample(0.6, .connected(bars: 2, rssi: -70), 0.5),
                      sample(0.75, charging: true, .connected(bars: 3, rssi: -50), 0.75),
                      Snapshot(battery: Battery(level: 0.8, isCharging: false, isPluggedIn: true),
                               wifi: .connected(bars: 3, rssi: -50), volume: 0.75),
                      sample(0.15, .connected(bars: 1, rssi: -80), 0.3),
                      Snapshot(battery: Battery(level: 0.55, isCharging: false, isPluggedIn: false, isLowPowerMode: true),
                               wifi: .connected(bars: 3, rssi: -50), volume: 0.75),
                      sample(0.8, .off, 0),
sample(0.8, .off, 0)]
        save(HStack(spacing: 24) {
            ForEach(states.indices, id: \.self) { i in
                VStack(spacing: 12) {
                    Image(nsImage: StatusIcon.image(for: states[i])).resizable().frame(width: 100, height: 100)
                    Image(nsImage: StatusIcon.image(for: states[i]))
                }
            }
        }.padding(24), to: folder.appendingPathComponent("icons.png"))
        // Desktop machines: no battery, the ring shows disk usage (or CPU) instead.
        let desktopStates = [0.2, 0.6, 0.85, 0.95].map { fraction in
            Snapshot(battery: nil, wifi: .connected(bars: 3, rssi: -50), volume: 0.5,
                     storage: Usage(used: fraction * 100, total: 100))
        }
        save(HStack(spacing: 24) {
            ForEach(desktopStates.indices, id: \.self) { i in
                VStack(spacing: 12) {
                    Image(nsImage: StatusIcon.image(for: desktopStates[i])).resizable().frame(width: 100, height: 100)
                    Image(nsImage: StatusIcon.image(for: desktopStates[i]))
                }
            }
        }.padding(24), to: folder.appendingPathComponent("icons-desktop.png"))
        let flashes = [DeviceFlash(symbol: "airpods", amount: 1), DeviceFlash(symbol: "airpodspro", amount: 1),
                       DeviceFlash(symbol: "airpodsmax", amount: 1), DeviceFlash(symbol: "headphones", amount: 1),
                       DeviceFlash(symbol: "airpodspro", amount: 0.5)]
        save(HStack(spacing: 24) {
            ForEach(flashes.indices, id: \.self) { i in
                VStack(spacing: 12) {
                    let image = StatusIcon.image(for: sample(0.75, charging: i < 2, .connected(bars: 3, rssi: -50), 0.75),
                                                 flash: flashes[i])
                    Image(nsImage: image).resizable().frame(width: 100, height: 100)
                    Image(nsImage: image)
                }
            }
        }.padding(24), to: folder.appendingPathComponent("flash.png"))
        let times = [0.0, 0.1, 0.2, 0.35, 0.45, 0.55, 0.65, 0.75, 0.85, 1.0, 1.2, 1.4]
        save(VStack(spacing: 16) {
            ForEach([states[2], states[3]].indices, id: \.self) { row in
                HStack(spacing: 16) {
                    ForEach(times, id: \.self) { time in
                        Image(nsImage: StatusIcon.image(for: [states[2], states[3]][row], launch: LaunchAnimation(time: time)))
                            .resizable().frame(width: 72, height: 72)
                    }
                }
            }
        }.padding(16), to: folder.appendingPathComponent("launch.png"))
        // Menu-bar speed text band: reserved width must fit the widest readings.
        let speedTexts = ["↓43K ↑3.3M", "↓1.2M ↑88K", "↓999K ↑999M"]
        save(HStack(spacing: 24) {
            ForEach(speedTexts, id: \.self) { text in
                VStack(spacing: 12) {
                    let image = StatusIcon.image(for: sample(0.75, charging: false, .connected(bars: 3, rssi: -50), 0.75),
                                                 reservedWidth: ActivityMeterView.width(for: .both) + StatusIcon.speedBandWidth,
                                                 speedText: text)
                    Image(nsImage: image).resizable().frame(width: 150, height: 100)
                    Image(nsImage: image)
                }
            }
        }.padding(24), to: folder.appendingPathComponent("speedtext.png"))
        saveMeters(to: folder.appendingPathComponent("meters.png"))
        let speed = NetworkSpeed()
        speed.start()
        RunLoop.main.run(until: Date().addingTimeInterval(4.2))
        print("down", IslandView.format(speed.down), "up", IslandView.format(speed.up))
        save(VStack(spacing: 12) {
            IslandView(speed: speed, position: .sides, notchHeight: 32).frame(width: 267, height: 32)
            IslandView(speed: speed, position: .below, notchHeight: 32).frame(width: 179, height: 54)
        }.padding(12),
             to: folder.appendingPathComponent("island.png"))
        speed.stop()
        let switcher = WiFiSwitcher()
        let statusbar = StatusbarManager()
        let panelFeatureKeys = ["showBluetooth", "showNowPlaying", "showBrightness", "showFocus", "showStatusbarManager"]
        let previousPanelFeatures = panelFeatureKeys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        panelFeatureKeys.forEach { UserDefaults.standard.set(true, forKey: $0) }
        save(PanelView(monitor: monitor, speed: speed, switcher: switcher, statusbarManager: statusbar), to: folder.appendingPathComponent("panel.png"))
        for (key, value) in previousPanelFeatures {
            if let value { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        let previewMedia = MediaNowPlaying()
        let previewBluetooth = BluetoothManager()
        let previewBrightness = BrightnessController()
        let previewFocus = FocusController()
        save(VStack(alignment: .leading, spacing: 14) {
            NowPlayingRow(media: previewMedia)
            BluetoothSection(manager: previewBluetooth)
            if previewBrightness.supported { BrightnessRow(brightness: previewBrightness) }
            FocusRow(focus: previewFocus)
            Divider()
            StatusbarSectionView(manager: statusbar)
        }
        .padding(16).frame(width: 310).typesetForAppLanguage(),
             to: folder.appendingPathComponent("features.png"), settle: 20.0)
        // Re-selecting the current output proves the call works without changing the sound.
        print("outputs", monitor.snapshot.outputs.map { "\($0.name) [\($0.symbol)]" },
              "reselect current:", AudioVolume().select(monitor.snapshot.currentOutput))
        let wasExpanded = UserDefaults.standard.bool(forKey: "expandOutputs")
        UserDefaults.standard.set(true, forKey: "expandOutputs")
        let wasPowerExpanded = UserDefaults.standard.bool(forKey: "expandPower")
        UserDefaults.standard.set(true, forKey: "expandPower")
        save(PanelView(monitor: monitor, speed: speed, switcher: switcher, statusbarManager: statusbar), to: folder.appendingPathComponent("sound.png"))
        UserDefaults.standard.set(wasExpanded, forKey: "expandOutputs")
        UserDefaults.standard.set(wasPowerExpanded, forKey: "expandPower")
        switcher.isExpanded = true
        switcher.networks = [
            WiFiNetwork(ssid: "Home", rssi: -48, isSaved: true, hasPassword: true, isOpen: false, isEnterprise: false),
            WiFiNetwork(ssid: "Cafe", rssi: -70, isSaved: false, isOpen: true, isEnterprise: false),
            WiFiNetwork(ssid: "Neighbor", rssi: -82, isSaved: false, isOpen: false, isEnterprise: false)]
        switcher.passwordPrompt = "Neighbor"
        save(PanelView(monitor: monitor, speed: speed, switcher: switcher, statusbarManager: statusbar), to: folder.appendingPathComponent("wifi.png"))
    }

    /// Renders the bars' real layers, as the menu bar shows them, at 4x.
    private static func saveMeters(to url: URL) {
        let loads: [(cpu: Double, memory: Double, pressure: Int)] = [(0.08, 0.5, 1), (0.45, 0.79, 1), (0.82, 0.88, 2), (0.97, 0.96, 4)]
        let cell = NSSize(width: 56, height: 33), scale: CGFloat = 4
        guard let context = CGContext(data: nil, width: Int(cell.width * scale) * loads.count, height: Int(cell.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(gray: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: cell.width * CGFloat(loads.count), height: cell.height))
        for load in loads {
            let snapshot = Snapshot(battery: Battery(level: 0.76, isCharging: false, isPluggedIn: false),
                                    wifi: .connected(bars: 3, rssi: -50), volume: 0.75)
            let reserved = ActivityMeterView.width(for: .both)
            let icon = NSImageView(image: StatusIcon.image(for: snapshot, reservedWidth: reserved))
            icon.frame = NSRect(origin: .zero, size: cell)
            let meter = ActivityMeterView(frame: icon.frame)
            let root = NSView(frame: icon.frame)
            root.wantsLayer = true
            root.appearance = NSAppearance(named: .darkAqua)
            root.addSubview(icon)
            root.addSubview(meter)
            let window = NSWindow(contentRect: root.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = root
            meter.show(.both, cpu: load.cpu, memory: load.memory, pressure: load.pressure)
            root.layoutSubtreeIfNeeded()
            root.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            root.layer?.render(in: context)
            context.translateBy(x: cell.width, y: 0)
        }
        guard let image = context.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }

    private static func save<V: View>(_ view: V, to url: URL, settle: TimeInterval = 0.3) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
