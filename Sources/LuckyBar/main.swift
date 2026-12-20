import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let monitor = SystemMonitor()
    private let switcher = WiFiSwitcher()
    private let meter = ActivityMeterView()
    private var settingsObserver: NSObjectProtocol?
    private let bluetooth = BluetoothAudio()
    private var flashTimer: Timer?
    private var flash: DeviceFlash?
    private var launch: LaunchAnimation?
    private let popover = NSPopover()
    /// Shared by the island and (when enabled) the menu bar speed text; one sampler.
    private let islandSpeed = NetworkSpeed()
    private let updateChecker = UpdateChecker()
    private let statusbarManager = StatusbarManager()
    private var statusbarObservers: [NSObjectProtocol] = []
    private var island: Island?
    private var statusItem: NSStatusItem!
    private var clickMonitor: Any?
    private var subscription: AnyCancellable?
    private var speedSubscription: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "LuckyBar"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)
        if let button = statusItem.button {
            meter.frame = button.bounds
            meter.autoresizingMask = [.width, .height]
            button.addSubview(meter)
        }

        popover.behavior = .transient
        popover.delegate = self

        island = Island(speed: islandSpeed)

        subscription = monitor.$snapshot.sink { [weak self] snapshot in
            guard let self else { return }
            self.drawIcon(snapshot)
            self.describeIcon(snapshot)
        }
        speedSubscription = Publishers.CombineLatest(islandSpeed.$down, islandSpeed.$up).dropFirst().sink {
            [weak self] _ in self?.drawIcon(self?.monitor.snapshot ?? Snapshot())
        }
        meter.startLiveUpdates()
        updateSpeedSources()
        updateChecker.checkIfNeeded()
        reapplyParkedItems()
        let workspaceNotifications = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            let observer = workspaceNotifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.statusbarManager.requestReplay()
            }
            statusbarObservers.append(observer)
        }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            // Deferred because this can arrive in the middle of a layout; see Island.
            DispatchQueue.main.async {
                guard let self else { return }
                self.updateSpeedSources()
                self.drawIcon(self.monitor.snapshot)
                self.describeIcon(self.monitor.snapshot)
            }
        }
        bluetooth.onConnect = { [weak self] symbol in self?.showConnected(symbol) }
        playLaunchAnimation()
    }

    /// Assembles the icon part by part, in place.
    private func playLaunchAnimation() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        launch = LaunchAnimation(time: 0)
        meter.hideBars()
        drawIcon(monitor.snapshot)
        // Starts a moment later, once macOS has put the icon in its place.
        let start = ProcessInfo.processInfo.systemUptime + 0.3
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            let t = ProcessInfo.processInfo.systemUptime - start
            self.launch = t < LaunchAnimation.duration ? LaunchAnimation(time: max(t, 0)) : nil
            if t >= LaunchAnimation.cpuBarStart { self.meter.revealCPU() }
            if t >= LaunchAnimation.memoryBarStart { self.meter.revealMemory() }
            self.drawIcon(self.monitor.snapshot)
            if self.launch == nil { timer.invalidate() }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func describeIcon(_ snapshot: Snapshot) {
        let cpu = Int((snapshot.cpu * 100).rounded()), memory = Int((snapshot.memory.fraction * 100).rounded())
        statusItem.button?.toolTip = tr("CPU \(cpu)% · Memory \(memory)%", "CPU \(cpu)% · 内存 \(memory)%")
        statusItem.button?.setAccessibilityLabel(tr("Battery, Wi-Fi and volume", "电池、Wi-Fi 和音量"))
    }

    /// G7 replay: items parked by the user are re-parked whenever they reappear
    /// (app launch, panel open). Silent when no parked records exist.
    private func reapplyParkedItems() {
        statusbarManager.requestReplay()
    }

    /// The speed sampler runs while the island is shown, the menu bar wants speed text,
    /// or the panel is open (its Network row reads the same sampler).
    private func updateSpeedSources() {
        let menuBarSpeed = UserDefaults.standard.bool(forKey: "menuBarSpeed")
        let islandShown = UserDefaults.standard.string(forKey: Island.positionKey)
            .flatMap(IslandPosition.init(rawValue:)) != .off
        if menuBarSpeed || islandShown || popover.isShown { islandSpeed.start() } else { islandSpeed.stop() }
    }

    private func drawIcon(_ snapshot: Snapshot) {
        let style = MeterStyle.current
        let menuBarSpeed = UserDefaults.standard.bool(forKey: "menuBarSpeed")
        let speedWidth: CGFloat = menuBarSpeed ? StatusIcon.speedBandWidth : 0
        meter.extraWidth = speedWidth
        statusItem.button?.image = StatusIcon.image(for: snapshot, flash: flash,
                                                    reservedWidth: ActivityMeterView.width(for: style) + speedWidth,
                                                    speedText: menuBarSpeed
                                                        ? "↓\(IslandView.shortFormat(islandSpeed.down)) ↑\(IslandView.shortFormat(islandSpeed.up))"
                                                        : nil,
                                                    launch: launch)
        meter.setStyle(style)
    }

    /// Springs the device symbol in with a small bounce, holds it, then eases back to Wi-Fi.
    private func showConnected(_ symbol: String) {
        let settle = 0.8, leave = 2.1, end = 2.5
        let start = ProcessInfo.processInfo.systemUptime
        flashTimer?.invalidate()
        var isResting = false
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            let t = ProcessInfo.processInfo.systemUptime - start
            if t >= end {
                timer.invalidate()
                self.flash = nil
            } else if t >= leave {
                let p = (t - leave) / (end - leave)
                let eased = p * p * p // starts slowly, then speeds away
                self.flash = DeviceFlash(symbol: symbol, amount: 1 - eased, scale: 1 - 0.5 * eased)
            } else if t >= settle {
                if isResting { return } // nothing changes during the hold
                isResting = true
                self.flash = DeviceFlash(symbol: symbol, amount: 1)
            } else {
                let spring = 1 - exp(-8 * t) * cos(13 * t)
                self.flash = DeviceFlash(symbol: symbol, amount: 1 - pow(1 - min(t / 0.25, 1), 3),
                                         scale: 0.3 + 0.7 * spring)
            }
            self.drawIcon(self.monitor.snapshot)
        }
        RunLoop.main.add(timer, forMode: .common)
        flashTimer = timer
    }

    /// Opening the app again shows the panel, which helps when the notch hides the icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !popover.isShown { statusItem.button?.performClick(nil) }
        return false
    }

    @objc private func togglePanel() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            monitor.isPanelOpen = true
            monitor.refresh()
            // The panel only exists while it is open; otherwise it would keep redrawing unseen.
            let host = NSHostingController(rootView: PanelView(monitor: monitor, speed: islandSpeed,
                                                               switcher: switcher, checker: updateChecker,
                                                               statusbarManager: statusbarManager))
            if #available(macOS 13, *) { host.sizingOptions = .preferredContentSize }
            popover.contentViewController = host
            if switcher.isExpanded { switcher.scan() }
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            watchForOutsideClicks()
            updateSpeedSources()
            reapplyParkedItems()
        }
    }

    /// `.transient` alone misses clicks in other apps when macOS doesn't make this app active.
    private func watchForOutsideClicks() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] _ in
            guard let self else { return }
            // A click on our own icon is handled by togglePanel; closing here too would reopen it.
            if let icon = self.statusItem.button?.window?.frame, icon.contains(NSEvent.mouseLocation) { return }
            self.popover.close()
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        if popover.isShown { popover.close() }
    }

    func popoverDidClose(_ notification: Notification) {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        guard !popover.isShown else { return } // reopened while it was still closing
        popover.contentViewController = nil
        monitor.isPanelOpen = false
        updateSpeedSources()
    }
    func applicationWillTerminate(_ notification: Notification) {
        let center = NSWorkspace.shared.notificationCenter
        statusbarObservers.forEach(center.removeObserver)
    }
}

let app = NSApplication.shared
if let i = CommandLine.arguments.firstIndex(of: "--preview"), i + 1 < CommandLine.arguments.count {
    Preview.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
} else {
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
