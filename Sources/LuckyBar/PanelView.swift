import ServiceManagement
import SwiftUI

struct PanelView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var speed: NetworkSpeed
    let switcher: WiFiSwitcher
    @ObservedObject var checker = UpdateChecker()

    @AppStorage("showMemory") private var showMemory = true
    @AppStorage("showStorage") private var showStorage = true
    @AppStorage("showCPU") private var showCPU = true
    @AppStorage("showNetwork") private var showNetwork = true
    @AppStorage("showStatus") private var showStatus = true
    @AppStorage("showBluetooth") private var showBluetooth = true
    @AppStorage("showNowPlaying") private var showNowPlaying = true
    @AppStorage("showBrightness") private var showBrightness = true
    @AppStorage("showFocus") private var showFocus = true
    @AppStorage("showStatusbarManager") private var showStatusbarManager = false
    @StateObject private var statusbarManager = StatusbarManager()
    @StateObject private var bluetoothManager = BluetoothManager()
    @StateObject private var media = MediaNowPlaying()
    @StateObject private var brightness = BrightnessController()
    @StateObject private var focus = FocusController()

    @AppStorage(Island.positionKey) private var islandPosition = IslandPosition.sides

    @AppStorage(MeterStyle.key) private var meterStyle = MeterStyle.both
    @AppStorage("expandOutputs") private var expandOutputs = false
    @AppStorage("expandPower") private var expandPower = false

    @AppStorage(AppLanguage.key) private var language = AppLanguage.system

    private var s: Snapshot { monitor.snapshot }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if showMemory {
                UsageRow(icon: "memorychip", title: tr("Memory", "内存"), fraction: s.memory.fraction,
                         detail: usageText(s.memory, style: .memory))
            }
            if showStorage {
                UsageRow(icon: "internaldrive", title: tr("Storage", "储存空间"), fraction: s.storage.fraction,
                         detail: usageText(s.storage, style: .file))
                ForEach(s.volumes.filter { !$0.isRoot }) { volume in
                    volumeRow(volume)
                }
            }
            if showCPU {
                UsageRow(icon: "cpu", title: "CPU", fraction: s.cpu, detail: nil)
                if !s.topProcesses.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tr("Top Processes (your user)", "占用 Top 3（当前用户）"))
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(s.topProcesses) { process in
                            HStack {
                                Text(process.name).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(String(format: "%.1f%%", process.cpuPercent)).monospacedDigit()
                                Text(ByteCountFormatter.string(fromByteCount: process.memBytes, countStyle: .memory))
                                    .monospacedDigit().foregroundStyle(.secondary)
                                    .frame(width: 64, alignment: .trailing)
                            }
                            .font(.caption)
                        }
                    }
                    .padding(.leading, 30)
                }
            }
            temperatureRow
            Group {
                if showNetwork {
                    networkRow
                }
                if showNowPlaying {
                    NowPlayingRow(media: media)
                }
            }
            if showStatus {
                if showMemory || showStorage || showCPU { Divider() }
                statusRows
            }
            if showStatusbarManager {
                Divider()
                StatusbarSectionView(manager: statusbarManager)
            }
            if let version = checker.newerVersion {
                Button {
                    if let url = URL(string: "https://github.com/codepoetica/LuckyBar/releases") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Text(tr("LuckyBar \(version) available — click to update", "新版本 \(version) 可用 — 点击更新"))
                        .font(.caption).foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }
            Divider()
            footer
            }
            .padding(16)
        }
        .frame(width: 310)
        .frame(maxHeight: 580)
        .typesetForAppLanguage()
        .id(language) // rebuilds every text as soon as the language changes
    }

    /// Compact row for a non-root volume: name left, used-of-total right.
    private func volumeRow(_ volume: VolumeInfo) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: volume.isInternal ? "internaldrive" : "externaldrive").frame(width: 20)
            Text(volume.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(usageText(Usage(used: Double(volume.used), total: Double(volume.total)), style: .file))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.leading, 30)
    }

    private var temperatureRow: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "thermometer").frame(width: 20)
            Text(tr("Temperature", "温度")).fontWeight(.medium)
            Spacer()
            Text(temperatureText).monospacedDigit()
                .foregroundColor(s.cpuTemp.map { $0 >= 85 } == true ? .red : .secondary)
        }
    }

    private var temperatureText: String {
        var parts: [String] = [s.cpuTemp.map { "CPU \(Int($0.rounded()))°" } ?? "CPU —"]
        if let gpu = s.gpuTemp { parts.append("GPU \(Int(gpu.rounded()))°") }
        if let rpm = s.fanRPM { parts.append(tr("\(rpm) RPM", "\(rpm) 转/分")) }
        return parts.joined(separator: " · ")
    }

    private var networkRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "network").frame(width: 20)
                Text(tr("Network", "网络")).fontWeight(.medium)
                Spacer()
                Text("↓\(IslandView.shortFormat(speed.down)) ↑\(IslandView.shortFormat(speed.up))")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Sparkline(values: speed.history).frame(height: 24)
        }
    }

    @ViewBuilder private var statusRows: some View {
        WiFiSection(switcher: switcher, state: s.wifi, currentSSID: s.ssid, refresh: monitor.refresh)
        if showBluetooth { BluetoothSection(manager: bluetoothManager) }
        if let battery = s.battery { batterySection(battery) }
        HStack(spacing: 10) {
            Button(action: monitor.toggleMute) {
                Image(systemName: s.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 20)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(s.isMuted ? tr("Unmute", "取消静音") : tr("Mute", "静音"))
            if let volume = s.volume {
                Slider(value: Binding(get: { volume }, set: monitor.setVolume), in: 0...1)
                    .accessibilityLabel(tr("Volume", "音量"))
                Text(s.isMuted ? tr("Muted", "静音") : percent(volume))
                    .monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            } else {
                Text(tr("No volume control", "无法调节音量")).foregroundStyle(.secondary)
                Spacer()
            }
            Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { expandOutputs.toggle() } } label: {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expandOutputs ? 90 : 0))
                    .frame(width: 14, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Choose sound output", "选择声音输出"))
        }
        if showBrightness, brightness.supported {
            BrightnessRow(brightness: brightness)
        }
        if showFocus {
            FocusRow(focus: focus)
        }
        micRow
        if expandOutputs {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(s.outputs, content: outputRow)
                Button(tr("Sound Settings…", "声音设置…")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).padding(.top, 6)
            }
            .padding(.leading, 30)
        }
    }

    @ViewBuilder private func batterySection(_ battery: Battery) -> some View {
        Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { expandPower.toggle() } } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: battery.isCharging ? "battery.100.bolt" : battery.isPluggedIn ? "powerplug.fill" : "battery.75")
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(tr("Battery", "电池")).fontWeight(.medium)
                        Spacer()
                        Text(percent(battery.level)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .rotationEffect(.degrees(expandPower ? 90 : 0))
                    }
                    Text(batteryDetail(battery)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(tr("Shows power details", "显示功率详情"))
        if expandPower, let power = s.power { powerDetails(power).padding(.leading, 30) }
    }

    /// Plain rows in the panel's caption style: where the power comes from and where it goes.
    private func powerDetails(_ p: PowerDetails) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let watts = p.systemWatts { detailRow(tr("Mac uses", "电脑用电"), Self.watts(watts)) }
            if let watts = p.adapterWatts {
                detailRow(tr("From adapter", "来自电源"), Self.watts(watts)
                          + (p.adapterRating.map { tr(" of \($0) W", "（\($0) W 适配器）") } ?? ""))
            }
            if let watts = p.batteryWatts {
                detailRow(tr("Battery", "电池"), abs(watts) < 0.1 ? tr("Idle", "未充放电")
                          : watts > 0 ? tr("Charging at ", "正在充入 ") + Self.watts(watts)
                          : tr("Supplying ", "正在供电 ") + Self.watts(-watts))
            }
            if p.health != nil || p.cycleCount != nil {
                detailRow(tr("Health", "健康度"), [p.health.map(percent), p.cycleCount.map { tr("\($0) cycles", "循环 \($0) 次") }]
                    .compactMap { $0 }.joined(separator: " · "))
            }
        }
        .font(.caption)
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
    }

    private static func watts(_ value: Double) -> String { String(format: value < 10 ? "%.1f W" : "%.0f W", value) }

    private func outputRow(_ output: AudioOutput) -> some View {
        let isCurrent = output.id == s.currentOutput
        return Button { if !isCurrent { monitor.selectOutput(output) } } label: {
            HStack(spacing: 8) {
                Image(systemName: output.symbol).frame(width: 20)
                    .foregroundColor(isCurrent ? .accentColor : .secondary)
                Text(output.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                if isCurrent { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
            }
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Mirror of the output row for the default input (microphone) device.
    private var micRow: some View {
        HStack(spacing: 10) {
            Button(action: monitor.toggleMicMute) {
                Image(systemName: s.micMuted ? "mic.slash.fill" : "mic.fill").frame(width: 20)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(s.micMuted ? tr("Unmute microphone", "取消静音麦克风") : tr("Mute microphone", "静音麦克风"))
            if !s.hasMic {
                Text(tr("No microphone", "无麦克风")).foregroundStyle(.secondary)
                Spacer()
            } else if let micVolume = s.micVolume {
                Slider(value: Binding(get: { micVolume }, set: monitor.setMicVolume), in: 0...1)
                    .accessibilityLabel(tr("Microphone", "麦克风"))
                Text(s.micMuted ? tr("Muted", "静音") : percent(micVolume))
                    .monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            } else {
                Text(tr("No mic volume control", "无法调节麦克风音量")).foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private var footer: some View {
        HStack {
            CustomizeMenu(checker: checker)
            Spacer()
            Button(tr("Quit", "退出")) { NSApp.terminate(nil) }.buttonStyle(.plain)
        }
        .foregroundStyle(.secondary)
    }

    private func batteryDetail(_ b: Battery) -> String {
        let time = b.minutesLeft.map { $0 >= 60 ? tr("\($0 / 60) h \($0 % 60) min", "\($0 / 60) 小时 \($0 % 60) 分钟") : tr("\($0) min", "\($0) 分钟") }
        if b.isCharging { return tr("Charging", "正在充电") + (time.map { tr(" · \($0) until full", " · \($0)后充满") } ?? "") }
        if b.isPluggedIn {
            return b.level >= 0.995 ? tr("Fully charged · Using power adapter", "已充满 · 正在使用电源适配器")
                : tr("Using power adapter · Charging on hold at \(percent(b.level))",
                     "正在使用电源适配器 · 已在 \(percent(b.level)) 暂停充电")
        }
        return (b.isLowPowerMode ? tr("Low Power Mode", "低电量模式") : tr("On battery", "正在使用电池"))
            + (time.map { tr(" · \($0) left", " · 剩余 \($0)") } ?? "")
    }

    private func usageText(_ u: Usage, style: ByteCountFormatter.CountStyle) -> String {
        let used = ByteCountFormatter.string(fromByteCount: Int64(u.used), countStyle: style)
        let total = ByteCountFormatter.string(fromByteCount: Int64(u.total), countStyle: style)
        return tr("\(used) of \(total) used", "已用 \(used)，共 \(total)")
    }
}

private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

/// Sixty seconds of download speed, newest at the right; empty history shows just the track.
private struct Sparkline: View {
    let values: [Double]

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Path { p in
                    guard values.count > 1 else { return }
                    let maximum = max(values.max() ?? 1, 1)
                    let step = g.size.width / CGFloat(59)
                    for (i, v) in values.enumerated() {
                        let x = g.size.width - CGFloat(values.count - 1 - i) * step
                        let y = g.size.height * (1 - CGFloat(min(v / maximum, 1)))
                        if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

private struct UsageRow: View {
    let icon: String
    let title: String
    let fraction: Double
    let detail: String?

    private var color: Color { fraction >= 0.9 ? .red : fraction >= 0.75 ? .orange : .accentColor }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).frame(width: 20)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title).fontWeight(.medium)
                    Spacer()
                    Text(percent(fraction)).monospacedDigit()
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(color).frame(width: max(6, g.size.width * fraction))
                    }
                }
                .frame(height: 6)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The Customize menu, with the app version at the bottom.
private struct CustomizeMenu: View {
    let checker: UpdateChecker
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"

    @AppStorage("showMemory") private var showMemory = true
    @AppStorage("showStorage") private var showStorage = true
    @AppStorage("showCPU") private var showCPU = true
    @AppStorage("showStatus") private var showStatus = true
    @AppStorage(Island.positionKey) private var islandPosition = IslandPosition.sides
    @AppStorage(MeterStyle.key) private var meterStyle = MeterStyle.both
    @AppStorage("desktopRingMode") private var desktopRingMode = DesktopRingMode.disk
    @AppStorage("menuBarSpeed") private var menuBarSpeed = false
    @AppStorage("refreshInterval") private var refreshInterval = 2.0
    @AppStorage("showBluetooth") private var showBluetooth = true
    @AppStorage("showNowPlaying") private var showNowPlaying = true
    @AppStorage("showBrightness") private var showBrightness = true
    @AppStorage("showFocus") private var showFocus = true
    @AppStorage("showStatusbarManager") private var showStatusbarManager = false
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system

    var body: some View {
        Menu(tr("Customize", "自定")) {
            Toggle(tr("Memory", "内存"), isOn: $showMemory)
            Toggle(tr("Storage", "储存空间"), isOn: $showStorage)
            Toggle("CPU", isOn: $showCPU)
            Toggle(tr("Wi-Fi, Battery, Volume", "Wi-Fi、电池、音量"), isOn: $showStatus)
            Divider()
            // Group: keeps the block at 10 children for the macOS 13 SDK ViewBuilder limit.
            Group {
                Picker(tr("Activity Bars", "活动条"), selection: $meterStyle) {
                    Text(tr("CPU and Memory", "CPU 和内存")).tag(MeterStyle.both)
                    Text(tr("CPU Only", "仅 CPU")).tag(MeterStyle.cpu)
                    Text(tr("Memory Only", "仅内存")).tag(MeterStyle.memory)
                    Text(tr("Off", "关闭")).tag(MeterStyle.off)
                }
                Picker(tr("Network Speed", "网速"), selection: $islandPosition) {
                    Text(tr("Beside the Notch", "刘海两侧")).tag(IslandPosition.sides)
                    Text(tr("Below the Notch", "刘海下方")).tag(IslandPosition.below)
                    Text(tr("Off", "关闭")).tag(IslandPosition.off)
                }
                // Macs without a battery only; a no-op on laptops.
                Picker(tr("Desktop Ring", "桌面圆环"), selection: $desktopRingMode) {
                    Text(tr("Disk Usage", "磁盘占用")).tag(DesktopRingMode.disk)
                    Text("CPU").tag(DesktopRingMode.cpu)
                    Text(tr("Off", "关闭")).tag(DesktopRingMode.off)
                }
                Toggle(tr("Menu Bar Speed", "菜单栏网速"), isOn: $menuBarSpeed)
                Picker(tr("Refresh Every", "刷新频率"), selection: $refreshInterval) {
                    Text(tr("1 second", "1 秒")).tag(1.0)
                    Text(tr("2 seconds", "2 秒")).tag(2.0)
                    Text(tr("5 seconds", "5 秒")).tag(5.0)
                }
                // Named in both languages so it can be found from either.
                Picker(tr("Language (语言)", "语言 (Language)"), selection: $language) {
                    Text(tr("Same as System", "跟随系统")).tag(AppLanguage.system)
                    Text(verbatim: "English").tag(AppLanguage.english)
                    Text(verbatim: "简体中文").tag(AppLanguage.chinese)
                }
                Button(tr("Check for Updates…", "检查更新…")) { checker.checkNow() }
            }
            Group {
                Toggle(tr("Bluetooth", "蓝牙"), isOn: $showBluetooth)
                Toggle(tr("Now Playing", "正在播放"), isOn: $showNowPlaying)
                Toggle(tr("Brightness", "亮度"), isOn: $showBrightness)
                Toggle(tr("Focus", "专注"), isOn: $showFocus)
                Toggle(tr("Status Bar Manager", "状态栏管理"), isOn: $showStatusbarManager)
                Text(verbatim: "LuckyBar \(CustomizeMenu.version)")
            }
            Divider()
            Toggle(tr("Open at Login", "登录时打开"), isOn: Binding(
                get: { Self.openAtLoginEnabled }, set: setOpenAtLogin))
            Divider()
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    /// 13+ asks SMAppService; macOS 12 mirrors our own SMLoginItemSetEnabled write
    /// (SMCopyLoginItems is gone from the SDK, so the system list itself is unreadable
    /// there — a manual change in System Settings won't reflect until we set it again).
    private static var openAtLoginEnabled: Bool {
        if #available(macOS 13, *) { return SMAppService.mainApp.status == .enabled }
        return UserDefaults.standard.bool(forKey: "legacyOpenAtLogin")
    }

    private func setOpenAtLogin(_ enabled: Bool) {
        if #available(macOS 13, *) {
            do {
                if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSAlert(error: error).runModal()
            }
        } else {
            SMLoginItemSetEnabled("com.codepoetica.luckybar.helper" as CFString, enabled)
            UserDefaults.standard.set(enabled, forKey: "legacyOpenAtLogin")
        }
    }
}
