// Assertions for pure logic. Each testXxx() is called from TestMain.swift.
import Foundation
import ApplicationServices
import AppKit
import CoreBluetooth

func testShortFormat() {
    expectEqual("shortFormat 43K", IslandView.shortFormat(43_000), "43K")
    expectEqual("shortFormat 3.3M", IslandView.shortFormat(3_300_000), "3.3M")
}

func testDesktopRingFraction() {
    let half = Usage(used: 400, total: 800)
    expectEqual("ring disk fraction", StatusIcon.desktopRingFraction(.disk, storage: half, cpu: 0.3), 0.5)
    expectEqual("ring cpu fraction", StatusIcon.desktopRingFraction(.cpu, storage: nil, cpu: 0.3), 0.3)
    expectTrue("ring off is nil", StatusIcon.desktopRingFraction(.off, storage: half, cpu: 0.3) == nil)
    expectTrue("ring disk without storage is nil", StatusIcon.desktopRingFraction(.disk, storage: nil, cpu: 0.3) == nil)
    expectTrue("ring clamps cpu", StatusIcon.desktopRingFraction(.cpu, storage: nil, cpu: 1.7)! == 1.0)
}

func testSMCDecode() {
    expectEqual("sp78 decode", SMCValue.decode(type: 0x7370_3738, bytes: [0x12, 0x34]), 4660.0 / 256.0)
    expectEqual("sp78 negative", SMCValue.decode(type: 0x7370_3738, bytes: [0xFF, 0x00]), -1.0)
    expectEqual("fpe2 decode", SMCValue.decode(type: 0x6670_6532, bytes: [0x10, 0x00]), 1024.0)
    expectEqual("ui8 decode", SMCValue.decode(type: 0x7569_38, bytes: [0x2A]), 42.0)
    expectTrue("unknown type is nil", SMCValue.decode(type: 0x6162_6364, bytes: [1, 2]) == nil)
    expectTrue("short bytes are nil", SMCValue.decode(type: 0x7370_3738, bytes: [0x12]) == nil)
    expectTrue("empty bytes are nil", SMCValue.decode(type: 0x7569_38, bytes: []) == nil)
}

func testSMCProbeOrder() {
    let hit = SMCValue(type: 0x7370_3738, bytes: [0x1E, 0x00]) // 30.0°C
    let onlyGPU = SMCValue(type: 0x7370_3738, bytes: [0x28, 0x00]) // 40.0°C
    // First cpu key that responds wins, even if later keys would also answer.
    let cpuMiss = SMCTemperature.read(lookup: { $0 == "TC0P" ? nil : hit }) // TC0P misses, TC0D hits
    expectEqual("probe falls to second key", cpuMiss.cpuTemp, 30.0)
    let allMiss = SMCTemperature.read(lookup: { _ in nil })
    expectTrue("all keys miss → all nil", allMiss.cpuTemp == nil && allMiss.gpuTemp == nil && allMiss.fanRPM == nil)
    // gpu/fan are independent probes.
    let gpuOnly = SMCTemperature.read(lookup: { $0 == "GPU" ? onlyGPU : nil })
    expectTrue("gpu hit", gpuOnly.gpuTemp == 40.0)
    expectTrue("cpu untouched by gpu hit", gpuOnly.cpuTemp == nil)
}

func testSpeedSample() {
    let speed = NetworkSpeed()
    speed.sample(totals: ["en0": (1_000_000, 500_000)], now: 100) // baseline only
    expectEqual("first sample no rate", speed.down, 0.0)
    speed.sample(totals: ["en0": (1_500_000, 600_000)], now: 101)
    expectEqual("rate from delta", speed.down, 500_000.0)
    speed.sample(totals: ["en0": (10, 10)], now: 102) // counter reset: interface skipped
    expectEqual("counter reset skips interface", speed.down, 0.0)
    speed.sample(totals: ["en0": (1_500_000, 600_000)], now: 101) // time went backward
    expectEqual("time regression keeps zero", speed.down, 0.0)
}

func testSpeedHistory() {
    let speed = NetworkSpeed()
    var totals: [String: (received: UInt64, sent: UInt64)] = ["en0": (0, 0)]
    for i in 1...65 {
        let next = totals.mapValues { (received: $0.received + 1000, sent: $0.sent) }
        speed.sample(totals: next, now: Double(i))
        totals = next
    }
    expectEqual("history capped at 60", speed.history.count, 60)
    expectEqual("history drops oldest", speed.history.first!, 1000.0)
    expectEqual("history keeps newest", speed.history.last!, 1000.0)
}

func testVolumesSelect() {
    func volume(_ name: String, ejectable: Bool = false, builtIn: Bool = false) -> VolumeInfo {
        VolumeInfo(name: name, used: 1, total: 10, isRoot: false, isEjectable: ejectable, isInternal: builtIn)
    }
    let root = VolumeInfo(name: "Macintosh HD", used: 1, total: 10, isRoot: true, isEjectable: false, isInternal: true)
    let usb = volume("USB Stick", ejectable: true)
    let network = volume("Share", ejectable: true)
    let dataDisk = volume("Zebra", builtIn: true)
    let hidden = volume(".Spotlight-V100", ejectable: true)
    let backup = volume("com.apple.TimeMachine.2026-12-20.local", ejectable: true)
    let preboot = volume("Preboot", builtIn: true)
    let vm = volume("VM", builtIn: true)
    let result = Volumes.select([network, backup, hidden, dataDisk, usb, root, preboot, vm])
    expectEqual("kept count", result.count, 4)
    expectEqual("root first", result[0].name, "Macintosh HD")
    expectEqual("then alphabetical", [result[1].name, result[2].name, result[3].name], ["Share", "USB Stick", "Zebra"])
}

func testProcessCPUPercent() {
    expectEqual("cpu percent one-core basis", ProcessSampler.cpuPercent(deltaMicros: 500_000, intervalMicros: 2_000_000), 25.0)
    expectEqual("zero delta is zero", ProcessSampler.cpuPercent(deltaMicros: 0, intervalMicros: 2_000_000), 0.0)
    expectTrue("zero interval skipped", ProcessSampler.cpuPercent(deltaMicros: 100, intervalMicros: 0) == nil)
}

func testVersionCompare() {
    expectEqual("numeric compare", VersionCompare.compare("0.10.0", "0.9.0"), ComparisonResult.orderedDescending)
    expectEqual("equal", VersionCompare.compare("0.3.0", "0.3.0"), ComparisonResult.orderedSame)
    expectEqual("v prefix tolerated", VersionCompare.compare("v0.4", "0.4.0"), ComparisonResult.orderedSame)
    expectEqual("missing segment is zero", VersionCompare.compare("0.3", "0.3.0"), ComparisonResult.orderedSame)
    expectEqual("non-numeric is zero", VersionCompare.compare("x.y", "0.1.0"), ComparisonResult.orderedAscending)
    expectEqual("empty is zero", VersionCompare.compare("", "0.1"), ComparisonResult.orderedAscending)
}

func testSpeedBandWidth() {
    // The band must hold the widest formatted reading plus padding (review Critical 1).
    let widest = StatusIcon.speedBandTextWidth("↓999K ↑999M")
    expectTrue("band fits widest text", StatusIcon.speedBandWidth >= widest + 2)
}

func testIntervalObserver() {
    let monitor = SystemMonitor()
    expectEqual("initial interval", monitor.activeInterval, 2.0)
    UserDefaults.standard.set(5.0, forKey: "refreshInterval")
    NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
    expectEqual("interval follows defaults change", monitor.activeInterval, 5.0)
    UserDefaults.standard.set(3.0, forKey: "refreshInterval") // tampered/illegal value
    NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
    expectEqual("illegal interval falls back to 2s", monitor.activeInterval, 2.0)
    UserDefaults.standard.removeObject(forKey: "refreshInterval")
}

func testSMCPlausibilityClamp() {
    // 400°C as fpe2 [0x06,0x40] (sp78 tops out at 127.99°C): a layout mismatch
    // would surface as such readings — clamp degrades to nil instead of garbage.
    let hot = SMCValue(type: 0x6670_6532, bytes: [0x06, 0x40])
    let hotResult = SMCTemperature.read(lookup: { $0 == "TC0P" ? hot : nil })
    expectTrue("implausible temperature degrades to nil", hotResult.cpuTemp == nil)
    let sane = SMCValue(type: 0x7370_3738, bytes: [0x2A, 0x00]) // 42°C
    let ok = SMCTemperature.read(lookup: { $0 == "TC0P" ? sane : nil })
    expectEqual("plausible temperature kept", ok.cpuTemp, 42.0)
}

func testUpdateCheckThrottle() {
    let now = Date()
    expectTrue("never checked → check now", UpdateChecker.shouldCheck(last: 0, now: now))
    expectTrue("checked 1h ago → skip", !UpdateChecker.shouldCheck(last: now.timeIntervalSince1970 - 3600, now: now))
    expectTrue("checked 8d ago → check", UpdateChecker.shouldCheck(last: now.timeIntervalSince1970 - 8 * 24 * 3600, now: now))
}

func testStatusbarGuideState() {
    expectEqual("trusted → none", StatusbarSection.guideState(trusted: true), StatusbarSection.GuideState.none)
    expectEqual("untrusted → guide", StatusbarSection.guideState(trusted: false), StatusbarSection.GuideState.guide)
}

func testParkedItemsMatch() {
    let p1 = ParkedRecord(ownerBundleID: "a", title: "A", position: CGPoint(x: 100, y: 0), parkedAt: Date())
    let p2 = ParkedRecord(ownerBundleID: "b", title: "A", position: CGPoint(x: 200, y: 0), parkedAt: Date())
    let item = StatusbarItem(ownerBundleID: "b", ownerName: "B", title: "A",
                             position: CGPoint(x: 200, y: 0), isOnScreen: true, isSystem: false)
    expectEqual("title ambiguous → position wins",
                ParkedItems.match(parked: [p1, p2], item: item)?.position, CGPoint(x: 200, y: 0))
    let unique = StatusbarItem(ownerBundleID: "c", ownerName: "C", title: "B",
                               position: .zero, isOnScreen: true, isSystem: false)
    expectTrue("no record → nil", ParkedItems.match(parked: [p1], item: unique) == nil)
}

func testParkedItemsReapplySkipsOffscreen() {
    let p2 = ParkedRecord(ownerBundleID: "b", title: "A", position: CGPoint(x: 200, y: 0), parkedAt: Date())
    let offscreen = StatusbarItem(ownerBundleID: "b", ownerName: "B", title: "A",
                                  position: CGPoint(x: -20000, y: -20000), isOnScreen: false, isSystem: false)
    var parked: [String] = []
    let count = ParkedItems.reapply(items: [offscreen], records: [p2],
                                    park: { item in parked.append(item.title); return true })
    expectEqual("off-screen item not re-parked", count, 0)
    expectTrue("park never called for off-screen", parked.isEmpty)
}

func testParkedItemsPersistence() {
    let suite = UserDefaults(suiteName: "test-parked")!
    suite.removePersistentDomain(forName: "test-parked")
    let records = [ParkedRecord(ownerBundleID: "a", title: "A", position: CGPoint(x: 1, y: 2),
                                parkedAt: Date(timeIntervalSince1970: 100))]
    ParkedItems.save(records, defaults: suite)
    expectEqual("roundtrip", ParkedItems.load(defaults: suite), records)
}

func testParkedItemsReapply() {
    let record = ParkedRecord(ownerBundleID: "a", title: "A", position: CGPoint(x: 1, y: 2), parkedAt: Date())
    let hit = StatusbarItem(ownerBundleID: "a", ownerName: "A", title: "A",
                            position: CGPoint(x: 500, y: 0), isOnScreen: true, isSystem: false)
    let miss = StatusbarItem(ownerBundleID: "z", ownerName: "Z", title: "Z",
                             position: CGPoint(x: 500, y: 0), isOnScreen: true, isSystem: false)
    var parked: [String] = []
    let count = ParkedItems.reapply(items: [hit, miss], records: [record],
                                    park: { item in parked.append(item.title); return true })
    expectEqual("reapply parks only matches", count, 1)
    expectEqual("reapply parked the hit", parked, ["A"])
}

func testBluetoothSectionStates() {
    expectEqual("unauthorized → guide", BluetoothSection.stateFor(authorized: false, devices: []), .guide)
    expectEqual("authorized empty → empty", BluetoothSection.stateFor(authorized: true, devices: []), .empty)
    expectEqual("authorized with devices → ready",
                BluetoothSection.stateFor(authorized: true, devices: [BTDevice(name: "x", connected: false, batteryPercent: nil, device: nil)]),
                .ready)
}

func testBluetoothManagerScanAndPower() {
    let denied = BluetoothManager(authorization: { .denied })
    denied.scan()
    expectTrue("denied authorization → denied state", {
        if case .denied = denied.state { return true }
        return false
    }())

    let device = BTDevice(name: "Headphones", connected: true, batteryPercent: 80, device: nil)
    var power = true
    let manager = BluetoothManager(authorization: { .allowedAlways }, loadDevices: { [device] },
                                   readPower: { power }, writePower: { power = $0 },
                                   connect: { _ in }, disconnect: { _ in })
    manager.scan()
    expectTrue("authorized devices → ready state", {
        if case .ready(let devices) = manager.state { return devices == [device] }
        return false
    }())
    expectTrue("power state read", manager.poweredOn)
    manager.setBluetoothPower(false)
    expectTrue("power off delegated", !power)
}

func testBluetoothPermissionBecomesReadyAfterActivation() {
    var authorization: CBManagerAuthorization = .notDetermined
    let center = NotificationCenter()
    let device = BTDevice(name: "Headphones", connected: false, batteryPercent: nil, device: nil)
    let manager = BluetoothManager(authorization: { authorization }, loadDevices: { [device] },
                                   readPower: { true }, writePower: { _ in },
                                   connect: { _ in }, disconnect: { _ in }, notificationCenter: center)
    manager.scan()
    expectTrue("undetermined authorization stays in permission state", {
        if case .needsPermission = manager.state { return true }
        return false
    }())
    authorization = .allowedAlways
    center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
    expectTrue("activation rescans newly authorized devices", {
        if case .ready(let devices) = manager.state { return devices == [device] }
        return false
    }())
}

func testBluetoothManagerToggleConnect() {
    var connected: [String] = []
    var disconnected: [String] = []
    let manager = BluetoothManager(authorization: { .allowedAlways }, loadDevices: { [] },
                                   readPower: { true }, writePower: { _ in },
                                   connect: { connected.append($0.name) },
                                   disconnect: { disconnected.append($0.name) })
    manager.toggleConnect(BTDevice(name: "offline", connected: false, batteryPercent: nil, device: nil))
    manager.toggleConnect(BTDevice(name: "online", connected: true, batteryPercent: nil, device: nil))
    expectEqual("offline device connects", connected, ["offline"])
    expectEqual("online device disconnects", disconnected, ["online"])
}

func testMediaRemoteSymbolsResolve() {
    expectTrue("MediaRemote dlopen", MediaNowPlaying.frameworkLoaded)
    expectTrue("GetNowPlayingInfo symbol", MediaNowPlaying.getNowPlayingInfoFn != nil)
    expectTrue("SendCommand symbol", MediaNowPlaying.sendCommandFn != nil)
}

func testMediaCommandsAndTrackFormatting() {
    expectEqual("toggle command", MediaNowPlaying.command(for: .togglePlayPause), 2)
    expectEqual("next command", MediaNowPlaying.command(for: .nextTrack), 4)
    expectEqual("previous command", MediaNowPlaying.command(for: .previousTrack), 5)
    expectEqual("track with artist",
                MediaNowPlaying.trackText(["kMRMediaRemoteNowPlayingInfoTitle": "Song",
                                           "kMRMediaRemoteNowPlayingInfoArtist": "Artist"]),
                "Song — Artist")
    expectEqual("playback rate playing",
                MediaNowPlaying.playingState(["kMRMediaRemoteNowPlayingInfoPlaybackRate": NSNumber(value: 1)]), true)
    expectEqual("playback rate paused",
                MediaNowPlaying.playingState(["kMRMediaRemoteNowPlayingInfoPlaybackRate": NSNumber(value: 0)]), false)
    expectTrue("playback rate unknown", MediaNowPlaying.playingState([:]) == nil)
}

func testBrightnessUnsupported() {
    let none = BrightnessController(serviceProbe: { nil })
    expectTrue("no display service → unsupported", !none.supported)
    none.level = 0.5
    expectEqual("unsupported brightness is inert", none.level, 0)
}

func testBrightnessRejectsUnreadableService() {
    let unreadable = BrightnessController(serviceProbe: { 1 }, read: { _ in nil })
    expectTrue("service with failed brightness read → unsupported", !unreadable.supported)
    let fallback = BrightnessController(servicesProbe: { [1, 2] }, read: { $0 == 2 ? 0.4 : nil })
    expectTrue("later readable display service → supported", fallback.supported)
    expectEqual("fallback display level read", fallback.level, 0.4)
}

func testBrightnessRoundtrip() {
    let real = BrightnessController()
    expectTrue("supported on this Mac", real.supported)
    if real.supported {
        let original = real.level
        real.level = 0.8
        expectTrue("set then get roundtrip", abs(real.level - 0.8) < 0.05)
        real.level = original
    }
}

func testFocusUnknownState() {
    let c = FocusController(axTrustedStub: false)
    expectTrue("untrusted → state unknown", c.knownState == nil)
    expectTrue("toggle without AX does not throw", { c.toggle(); return true }())
}

func testFocusMatchingAndReadback() {
    expectTrue("focus identifier matches",
               FocusController.isFocusTile(identifier: "controlcenter-focus-modes", title: nil, description: nil, role: "AXCheckBox"))
    expectTrue("Chinese focus button matches",
               FocusController.isFocusTile(identifier: nil, title: "专注", description: nil, role: "AXButton"))
    expectTrue("English focus checkbox matches",
               FocusController.isFocusTile(identifier: nil, title: nil, description: "Focus", role: "AXCheckBox"))
    expectTrue("static text is not pressable focus tile",
               !FocusController.isFocusTile(identifier: nil, title: "专注", description: nil, role: "AXStaticText"))
    expectEqual("toggle returns corrected state",
                FocusController.stateAfterToggle(trusted: true, operation: { false }), false)
    var called = false
    let untrusted = FocusController.stateAfterToggle(trusted: false, operation: { called = true; return true })
    expectTrue("untrusted toggle skipped", untrusted == nil && !called)
    expectTrue("Control Center identifier is language independent",
               FocusController.isControlCenterAnchor(identifier: "com.apple.menuextra.controlcenter",
                                                     title: nil, description: "Centre de contrôle"))
    expectTrue("Control Center localized fallback",
               FocusController.isControlCenterAnchor(identifier: nil, title: nil, description: "Control Center"))
    expectTrue("other status item is not Control Center anchor",
               !FocusController.isControlCenterAnchor(identifier: "com.apple.menuextra.wifi",
                                                      title: nil, description: "Wi‑Fi"))
}

func testStatusbarBulkOperationsUseStableSnapshot() {
    let suite = UserDefaults(suiteName: "test-statusbar-bulk")!
    suite.removePersistentDomain(forName: "test-statusbar-bulk")
    var onScreen = true
    var scans = 0
    var parked: [String] = []
    var restored: [String] = []
    let manager = StatusbarManager(defaults: suite, enumerateItems: {
        scans += 1
        return [StatusbarItem(ownerBundleID: "a", ownerName: "A", title: "A",
                              position: .zero, isOnScreen: onScreen, isSystem: false)]
    }, parkItem: { item in
        onScreen = false
        parked.append(item.title)
        return true
    }, restoreItem: { _, item in
        onScreen = true
        restored.append(item.title)
        return true
    })
    manager.refresh()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    scans = 0
    manager.collapseAll()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    expectEqual("collapse refreshes only after parking", scans, 1)
    expectEqual("collapse uses loaded item", parked, ["A"])
    manager.restoreAll()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    expectEqual("restore refreshes only after restoring", scans, 2)
    expectEqual("restore uses loaded off-screen item", restored, ["A"])
}

func testStatusbarPositionWriteVerification() {
    let target = CGPoint(x: -20000, y: -20000)
    let applied = StatusbarAxEmitter.applyPosition(target, write: { _ in .failure }, read: { target })
    expectTrue("AX error with applied position succeeds", applied)
    let unchanged = StatusbarAxEmitter.applyPosition(target, write: { _ in .failure }, read: { .zero })
    expectTrue("AX error with unchanged position fails", !unchanged)
}

func testCollapsePreservesClock() {
    let clock = StatusbarItem(ownerBundleID: "com.apple.controlcenter", ownerName: "ControlCenter", title: "时钟",
                              position: .zero, isOnScreen: true, isSystem: true)
    let wifi = StatusbarItem(ownerBundleID: "com.apple.controlcenter", ownerName: "ControlCenter", title: "Wi‑Fi",
                             position: .zero, isOnScreen: true, isSystem: true)
    let candidates = ParkedItems.collapseCandidates([clock, wifi])
    expectEqual("collapse preserves clock", candidates.map(\.title), ["Wi‑Fi"])
    let frenchClock = StatusbarItem(ownerBundleID: "com.apple.controlcenter", ownerName: "ControlCenter",
                                    identifier: "com.apple.menuextra.clock", title: "Horloge",
                                    position: .zero, isOnScreen: true, isSystem: true)
    expectTrue("stable clock identifier is language independent",
               ParkedItems.collapseCandidates([frenchClock]).isEmpty)
}

func testParkedItemsSameOwnerAmbiguity() {
    let record = ParkedRecord(ownerBundleID: "a", title: "same", position: CGPoint(x: 100, y: 0), parkedAt: Date())
    let first = StatusbarItem(ownerBundleID: "a", ownerName: "A", occurrence: 0, title: "same",
                              position: CGPoint(x: 100, y: 0), isOnScreen: true, isSystem: false)
    let second = StatusbarItem(ownerBundleID: "a", ownerName: "A", occurrence: 1, title: "same",
                               position: CGPoint(x: 200, y: 0), isOnScreen: true, isSystem: false)
    expectEqual("same-owner unique coordinate matches",
                ParkedItems.match(parked: [record], item: first, live: [first, second]), record)
    expectTrue("same-owner sibling is not matched",
               ParkedItems.match(parked: [record], item: second, live: [first, second]) == nil)
    let duplicate = StatusbarItem(ownerBundleID: "a", ownerName: "A", occurrence: 1, title: "same",
                                  position: first.position, isOnScreen: true, isSystem: false)
    expectTrue("duplicate live coordinates are ambiguous",
               ParkedItems.match(parked: [record], item: first, live: [first, duplicate]) == nil)
    let nearRecord = ParkedRecord(ownerBundleID: "a", title: "same", position: CGPoint(x: 110, y: 0), parkedAt: Date())
    expectTrue("multiple position candidates are ambiguous",
               ParkedItems.match(parked: [record, nearRecord], item: first, live: [first]) == nil)
    var replays: [Int] = []
    let count = ParkedItems.reapply(items: [first, second], records: [record], park: {
        replays.append($0.occurrence)
        return true
    })
    expectEqual("replay parks only unique sibling", count, 1)
    expectEqual("replay selected first sibling", replays, [0])
}

func testRestoreFailuresKeepRecords() {
    let suite = UserDefaults(suiteName: "test-restore-failures")!
    suite.removePersistentDomain(forName: "test-restore-failures")
    let record = ParkedRecord(ownerBundleID: "a", title: "A", position: .zero, parkedAt: Date())
    ParkedItems.save([record], defaults: suite)
    let item = StatusbarItem(ownerBundleID: "a", ownerName: "A", title: "A",
                             position: ParkedItems.parkOrigin, isOnScreen: false, isSystem: false)
    let manager = StatusbarManager(defaults: suite, enumerateItems: { [item] },
                                   parkItem: { _ in true }, restoreItem: { _, _ in false })
    manager.refresh()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    manager.restoreAll()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    expectEqual("failed bulk restore keeps record", manager.parkedRecords, [record])
    expectTrue("failed bulk restore is visible", manager.errorMessage != nil)
    manager.toggle(item)
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    expectEqual("failed individual restore keeps record", manager.parkedRecords, [record])
}

func testReplayCancelledByRestoreDuringScan() {
    let suite = UserDefaults(suiteName: "test-replay-cancel")!
    suite.removePersistentDomain(forName: "test-replay-cancel")
    let record = ParkedRecord(ownerBundleID: "a", title: "A", position: .zero, parkedAt: Date())
    ParkedItems.save([record], defaults: suite)
    let item = StatusbarItem(ownerBundleID: "a", ownerName: "A", title: "A",
                             position: ParkedItems.parkOrigin, isOnScreen: false, isSystem: false)
    let started = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    var firstScan = true
    var parked: [String] = []
    var restored: [String] = []
    let manager = StatusbarManager(defaults: suite, enumerateItems: {
        if firstScan {
            firstScan = false
            started.signal()
            resume.wait()
        }
        return [item]
    }, parkItem: {
        parked.append($0.title)
        return true
    }, restoreItem: { _, item in
        restored.append(item.title)
        return true
    })
    manager.requestReplay()
    _ = started.wait(timeout: .now() + 2)
    manager.restoreAll()
    resume.signal()
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    expectTrue("restore cancels stale replay parking", parked.isEmpty)
    expectEqual("queued restore still runs", restored, ["A"])
    expectTrue("restore clears only successful record", manager.parkedRecords.isEmpty)
}

func testStatusWindowParsingAndMatching() {
    let raw: [[String: Any]] = [
        [kCGWindowNumber as String: 11, kCGWindowOwnerPID as String: 101,
         kCGWindowLayer as String: kCGStatusWindowLevel,
         kCGWindowBounds as String: ["X": 100.0, "Y": 0.0, "Width": 24.0, "Height": 24.0]],
        [kCGWindowNumber as String: 12, kCGWindowOwnerPID as String: 101,
         kCGWindowLayer as String: kCGStatusWindowLevel,
         kCGWindowBounds as String: ["X": 200.0, "Y": 0.0, "Width": 24.0, "Height": 24.0]],
    ]
    let items = StatusWindowStore.parse(raw, selfPID: 999, bundleID: { _ in "com.tencent.xinWeChat" })
    expectEqual("two real status windows", items.count, 2)
    expectEqual("occurrences ordered by x", items.map(\.key.occurrence), [0, 1])
    expectTrue("unique key matches", StatusWindowStore.match(items[0].key, in: items) == items[0])
    let duplicates = [items[0], items[0]]
    expectTrue("ambiguous match skipped", StatusWindowStore.match(items[0].key, in: duplicates) == nil)
}

func testStatusbarMenuBarAttributeShape() {
    let element = AXUIElementCreateApplication(getpid())
    expectEqual("singular AXMenuBar accepted", StatusbarAxEmitter.menuBars(from: element).count, 1)
    expectEqual("array AXMenuBar tolerated", StatusbarAxEmitter.menuBars(from: [element] as CFArray).count, 1)
    expectEqual("missing AXMenuBar rejected", StatusbarAxEmitter.menuBars(from: nil).count, 0)
    expectEqual("status items use extras menu bar", StatusbarAxEmitter.menuBarAttribute, "AXExtrasMenuBar")
}

func testStatusbarExcludesSelf() {
    let items = [
        StatusbarItem(ownerBundleID: "com.codepoetica.luckybar", ownerName: "LuckyBar", title: "LuckyBar",
                      position: .zero, isOnScreen: true, isSystem: false),
        StatusbarItem(ownerBundleID: "com.apple.controlcenter", ownerName: "ControlCenter", title: "Wi‑Fi",
                      position: .zero, isOnScreen: true, isSystem: true),
    ]
    let visible = ParkedItems.visible(items, excluding: "com.codepoetica.luckybar")
    expectEqual("self excluded", visible.count, 1)
    expectEqual("apple item flagged system", visible[0].isSystem, true)
}
