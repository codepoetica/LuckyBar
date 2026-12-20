# 状态栏收敛 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让状态栏收敛为 LuckyBar 一个图标：defaults 一键藏系统图标 + 面板新增蓝牙/正在播放/亮度/专注/状态栏管理（AX 停放第三方图标）区块，全部可恢复。

**Architecture:** 新功能全部做成"模型类 + SwiftUI 区块"两个文件一组（沿 WiFiSection/WiFiSwitcher 模式）；defaults 读写与 AX 停放是唯一跨进程机制；MediaRemote 用 dlopen/dlsym（零链接依赖，本地 swiftc 与 CI SwiftPM 同路）；面板引入 ScrollView。执行分支 `menubar-consolidation`（自 main = ef67a6d 切出）。

**Tech Stack:** Swift 5.8.1 / AppKit / SwiftUI / IOBluetooth / IOKit (IODisplay) / AX (ApplicationServices) / dlopen(MediaRemote) / CFPreferences host 域

**Spec:** `docs/superpowers/specs/2026-12-20-menubar-consolidation-design.md`（含 Builder Check 决议 8 条）

## Global Constraints

- 零第三方依赖；本地 swiftc 直编（`scripts/build-app.sh`），CI SwiftPM；新 C 头沿 CProcBridge 模式（如需）
- 所有新 UI 文案走 `tr("english", "中文")`；新设置 `@AppStorage`/UserDefaults
- G1 键名集**不含 FocusMode 与 ControlCenter**（Builder 决议 1：专注走 G5、CC 主图标是 G5 锚点）；spike 未验证的键一律不写
- G6 只排除 LuckyBar 自身（bundle id `com.codepoetica.luckybar` + Island 窗口）；其余全列出（系统/第三方徽章）
- 权限引导：AX（G5/G6）与蓝牙（G2）被拒时必须显示引导行，禁止静默失效
- 关闭蓝牙电源前必须确认弹窗（Builder 决议 8）；设备连接/断开不确认
- 「状态栏管理」区默认 off（`showStatusbarManager`）；蓝牙/正在播放/亮度/专注数据行默认 on
- commit 用 conventional 前缀 + `Co-Authored-By: Claude Code <noreply@anthropic.com>`

## Review Focus

1. **AX 权限未授**（G5/G6）→ 行显示引导（打开系统设置辅助功能页），不静默失效。Pinned: Task 3/7 — `StatusbarSection.axGuideState(trusted:)` 注入 trusted=false → 返回引导态单测。
2. **蓝牙权限被拒**（G2）→ 引导行而非"无设备"。Pinned: Task 4 — `BluetoothSection.stateFor(authorized:)` 注入 false → 引导态单测。
3. **同 App 多状态项/标题歧义**（G6）→ 跳过该窗口不误藏，面板标记"无法唯一定位"。Pinned: Task 3 — `ParkedItems.match` 三条单测（标题唯一命中/坐标回退/歧义跳过）。
4. **spike 矩阵外的 defaults 键**（G1）→ 拒绝写入（幽灵键污染）。Pinned: Task 2 — `StatusbarDefaultsStore.set(unknownKey)` 断言不落盘单测。
5. **不支持的亮度机器**（G4，Apple Silicon/外置盘）→ 亮度行隐藏，不崩。Pinned: Task 6 — `BrightnessController.isSupported` 注入 service 探测闭包返回 nil → 行隐藏单测。

---

### Task 1: Spike — defaults 键矩阵 + 控制中心 AX 树

**Files:**
- Create: `docs/notes/spike-2026-12-20-menubar-keys.md`（矩阵与 AX 树记录，commit）

**Interfaces:**
- Produces: 实测有效的 defaults 键名集合（喂给 Task 2 的 `knownKeys` 常量）；控制中心专注磁贴的 AX 选择器路径（喂给 Task 7 的 `FocusController`）。本任务零产品代码。

- [ ] **Step 1: defaults 键矩阵实测**（逐键：写 0 → `killall ControlCenter` → sleep 2 → osascript 重枚举 ControlCenter menu bar → 记录消失与否 → 恢复原值 → `killall ControlCenter`）。候选键：`NSStatusItem Visible {WiFi, Sound, Battery, Bluetooth, NowPlaying, Siri, Spotlight, TimeMachine}`（全部 `-currentHost` 域 `com.apple.controlcenter`）。矩阵写入 spike 文件（键名/写入后 AX 是否消失/是否需要其他键名变体）。
- [ ] **Step 2: 控制中心 AX 树 dump**：osascript 输出 ControlCenter 窗口 3 层 UI 元素树（`window 1` → groups → 静态文本/按钮名称），重点记录专注磁贴的层级与可按属性。写入同一 spike 文件。
- [ ] **Step 3: 确认 G5 锚点可用**：AX 按压控制中心主图标 → 面板出现 → 记录窗口 AX 路径 → 按 Esc 关闭。
- [ ] **Step 4: Commit** `docs: menubar defaults/AX spike matrix`

### Task 2: G1 系统图标收敛 — StatusbarDefaultsStore + 面板状态栏区（系统部分）

**Files:**
- Create: `Sources/LuckyBar/StatusbarDefaults.swift`（模型）
- Create: `Sources/LuckyBar/StatusbarSection.swift`（视图：系统图标开关组 + 「一键收敛/全部恢复」按钮；本任务先只有系统部分）
- Modify: `Sources/LuckyBar/PanelView.swift`（body 引入 ScrollView；`if showStatusbarManager { StatusbarSection(...) }`；CustomizeMenu 加 `Toggle(tr("Status Bar Manager", "状态栏管理"), isOn: $showStatusbarManager)` 并把 version Text 移进 Group 防超 10 子视图）
- Modify: `Support/Info.plist` — 无
- Test: `Tests/Tests.swift`

**Interfaces:**
- Produces:
  - `struct StatusbarDefaultsStore`：`init(defaults: UserDefaults, killall: @escaping () -> Void = defaultKillall)`（defaultKillall = Process 执行 `/usr/bin/killall ControlCenter`）；`var entries: [StatusbarEntry]`（`StatusbarEntry{key, label, visible}`，来自 spike 矩阵的 `knownKeys`）；`func setHidden(_ key: String, _ hidden: Bool)`（未知键拒写）；`func collapseAll()` / `func restoreAll()`（遍历 + killall 回调）
  - `enum StatusbarSection.guideState(trusted: Bool) -> GuideState`（`.none` / `.guide`）——AX 引导态供 Task 3 复用
- 面板新区块开关：`@AppStorage("showStatusbarManager")` 默认 **false**（Builder 决议 7）
- 面板 body 外层改 `ScrollView { VStack {...} }`（`.frame(width: 310)` 保留；高度自适应）

- [ ] **Step 1: 写失败测试**（Tests.swift + main.swift 注册）：

```swift
func testStatusbarDefaultsStore() {
    let suite = UserDefaults(suiteName: "test-statusbar")!
    suite.removePersistentDomain(forName: "test-statusbar")
    var killed = 0
    let store = StatusbarDefaultsStore(defaults: suite, killall: { killed += 1 })
    expectTrue("known keys from spike", store.entries.contains { $0.key == "Sound" })
    store.setHidden("Sound", true)
    expectEqual("hidden writes key", suite.integer(forKey: "NSStatusItem Visible Sound"), 0)
    store.setHidden("MadeUpKey", true) // spike 矩阵外
    expectEqual("unknown key rejected", suite.object(forKey: "NSStatusItem Visible MadeUpKey") as? Int?, nil)
    store.restoreAll()
    expectEqual("restore clears", suite.object(forKey: "NSStatusItem Visible Sound") as? Int?, nil)
    expectTrue("killall called", killed >= 2)
}
func testStatusbarGuideState() {
    expectEqual("trusted → none", StatusbarSection.guideState(trusted: true), StatusbarSection.GuideState.none)
    expectEqual("untrusted → guide", StatusbarSection.guideState(trusted: false), StatusbarSection.GuideState.guide)
}
```

- [ ] **Step 2: 跑测试确认失败**（`Tests/run_tests.sh` → no member 'StatusbarDefaultsStore'）
- [ ] **Step 3: 实现**：`StatusbarDefaults.swift`（entries 来自 Task 1 spike 实测键；visible 判定 = `integer(forKey:) == 0` 为 hidden）；`StatusbarSection.swift`（Toggle 行 ×N + 两个按钮行：`tr("Collapse System Icons", "一键收敛")` / `tr("Restore All", "全部恢复")`；`guideState` 静态函数）；PanelView 接 ScrollView + Customize 开关（子视图数：把 `Text(version)` 移入 Group 保持 ≤10）
- [ ] **Step 4: 跑测试通过** + `scripts/build-app.sh` + `--preview` 渲染 panel.png（状态栏管理开启态：Preview 里临时 `UserDefaults.standard.set(true, forKey: "showStatusbarManager")` 后渲染，照 expandOutputs 先例）
- [ ] **Step 5: 实测**：点「一键收敛」→ osascript 重枚举 → 系统图标消失；「全部恢复」→ 复原
- [ ] **Step 6: Commit** `feat: collapse system menu bar icons via defaults`

### Task 3: G6/G7 第三方图标 AX 停放 — ParkedItems + 状态栏区（第三方部分）

**Files:**
- Create: `Sources/LuckyBar/ParkedItems.swift`（模型：AX 枚举 + 停放/恢复 + 持久化）
- Modify: `Sources/LuckyBar/StatusbarSection.swift`（第三方图标行：App 图标 + 名称 + 系统徽章 + 开关；「恢复默认」合并）
- Test: `Tests/Tests.swift`

**Interfaces:**
- Produces:
  - `struct StatusbarItem: Equatable, Identifiable { var id: String; var ownerBundleID: String; var title: String; var position: CGPoint; var isSystem: Bool }`（id = owner+title+坐标哈希）
  - `enum ParkedItems { static func match(parked: [ParkedRecord], item: StatusbarItem) -> ParkedRecord? }`（标题唯一命中 → 坐标回退 → 歧义 nil；`ParkedRecord{ownerBundleID, title, position: CGPoint, parkedAt: Date}` Codable）
  - `final class StatusbarAxEmitter`：`func enumerate() -> [StatusbarItem]`（AX 全枚举，排除 `com.codepoetica.luckybar`）；`func park(_ item: StatusbarItem) -> Bool`（AXPosition → 屏外 `CGPoint(x: -20000, y: -20000 - n*24)`）；`func restore(_ record: ParkedRecord) -> Bool`（AXPosition 回原位）；`var axTrusted: Bool`（`AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt: false])`）
  - 持久化：`ParkedItems.save(_ records: [ParkedRecord], defaults:)` / `load(defaults:) -> [ParkedRecord]`（UserDefaults JSON）
  - G7 重放：`ParkedItems.reapply(items: [StatusbarItem], records: [ParkedRecord], park: (StatusbarItem) -> Bool) -> Int`（纯逻辑：items 里命中 records 的重停放，返回重放数；调用时机 = AppDelegate 启动 + togglePanel 打开面板时）
- [ ] **Step 1: 写失败测试**：

```swift
func testParkedItemsMatch() {
    let p1 = ParkedRecord(ownerBundleID: "a", title: "A", position: CGPoint(x: 100, y: 0), parkedAt: Date())
    let p2 = ParkedRecord(ownerBundleID: "b", title: "A", position: CGPoint(x: 200, y: 0), parkedAt: Date())
    let item = StatusbarItem(id: "x", ownerBundleID: "b", title: "A", position: CGPoint(x: 200, y: 0), isSystem: false)
    expectEqual("title ambiguous → position wins", ParkedItems.match(parked: [p1, p2], item: item)?.position, CGPoint(x: 200, y: 0))
    let unique = StatusbarItem(id: "y", ownerBundleID: "c", title: "B", position: .zero, isSystem: false)
    expectTrue("no record → nil", ParkedItems.match(parked: [p1], item: unique) == nil)
}
func testParkedItemsPersistence() {
    let suite = UserDefaults(suiteName: "test-parked")!
    suite.removePersistentDomain(forName: "test-parked")
    let records = [ParkedRecord(ownerBundleID: "a", title: "A", position: CGPoint(x: 1, y: 2), parkedAt: Date(timeIntervalSince1970: 100))]
    ParkedItems.save(records, defaults: suite)
    expectEqual("roundtrip", ParkedItems.load(defaults: suite), records)
}
func testParkedItemsReapply() {
    let record = ParkedRecord(ownerBundleID: "a", title: "A", position: CGPoint(x: 1, y: 2), parkedAt: Date())
    let hit = StatusbarItem(id: "x", ownerBundleID: "a", title: "A", position: CGPoint(x: 500, y: 0), isSystem: false)
    let miss = StatusbarItem(id: "y", ownerBundleID: "z", title: "Z", position: CGPoint(x: 500, y: 0), isSystem: false)
    var parked: [String] = []
    let count = ParkedItems.reapply(items: [hit, miss], records: [record],
                                    park: { item in parked.append(item.title); return true })
    expectEqual("reapply parks only matches", count, 1)
    expectEqual("reapply parked the hit", parked, ["A"])
}
```

- [ ] **Step 2: 跑测试确认失败**
- [ ] **Step 3: 实现**：`ParkedItems.swift`（AX 枚举照 Task 1 osascript 路径翻译成 AXUIElement C 调用：`AXUIElementCreateSystemWide`/per-process + `kAXMenuBarAttribute`；停放 = `AXUIElementSetAttributeValue(kAXPositionAttribute)`；排除自身；系统/第三方徽章按 bundle id 前缀 `com.apple.`）；StatusbarSection 第三方行（`NSRunningApplication(processIdentifier:)` 取 App 图标，系统项渲染 SF Symbol + 名称）
- [ ] **Step 4: 跑测试通过** + 实测：面板勾选 WeChat → 图标消失；取消勾选 → 复位；`Tests/run_tests.sh` 全绿
- [ ] **Step 5: Commit** `feat: park third-party status items via accessibility`

### Task 4: G2 蓝牙面板区

**Files:**
- Create: `Sources/LuckyBar/BluetoothManager.swift`（模型）
- Create: `Sources/LuckyBar/BluetoothSection.swift`（视图）
- Modify: `Support/Info.plist`（+`NSBluetoothAlwaysUsageDescription`，tr 不适用于 plist：`Bluetooth devices appear here so you can connect or disconnect them. Your device data is not collected.` + 中文副本任选其一，写入英文与中文本地化 InfoPlist.strings 不在本任务——只加英文键）
- Modify: `Sources/LuckyBar/PanelView.swift`（`if showBluetooth { BluetoothSection(...) }`，置 Wi-Fi 区后）
- Test: `Tests/Tests.swift`

**Interfaces:**
- Produces:
  - `final class BluetoothManager: ObservableObject`：`@Published private(set) var state: State`（`enum State { case needsPermission, denied, ready([BTDevice]) }`；`BTDevice{name, connected, batteryPercent: Int?, device: IOBluetoothDevice}`）；`func scan()`（首次调用触发 IOBluetooth 枚举 = TCC 弹窗点）；`func toggleConnect(_ device: BTDevice)`；`func setBluetoothPower(_ on: Bool)`；`var poweredOn: Bool`
  - 电源关闭确认：视图层 `NSAlert` 确认后调 `setBluetoothPower(false)`（Builder 决议 8）
- [ ] **Step 1: 写失败测试**：

```swift
func testBluetoothSectionStates() {
    expectEqual("unauthorized → guide", BluetoothSection.stateFor(authorized: false, devices: []), .guide)
    expectEqual("authorized empty → empty", BluetoothSection.stateFor(authorized: true, devices: []), .empty)
    expectEqual("authorized with devices → ready", BluetoothSection.stateFor(authorized: true, devices: [BTDevice(name: "x", connected: false, batteryPercent: nil, device: nil)]), .ready)
}
```

- [ ] **Step 2: 跑测试确认失败**
- [ ] **Step 3: 实现**：IOBluetooth 枚举（`IOBluetoothDevice.incomingDevices()`/最近设备）+ 电量读取（Apple 设备 battery characteristic，探测失败 nil）；视图三态（引导/空/列表 + 电源开关行）；懒触发：区块首次 `onAppear` 才 `scan()`
- [ ] **Step 4: 跑测试通过** + 实测：展开蓝牙区弹 TCC → 允许 → 设备列表出现 → 断开/连接耳机生效；关电源弹确认
- [ ] **Step 5: Commit** `feat: bluetooth device management section`

### Task 5: G3 正在播放区

**Files:**
- Create: `Sources/LuckyBar/MediaNowPlaying.swift`
- Modify: `Sources/LuckyBar/PanelView.swift`（`if showNowPlaying { NowPlayingRow(...) }`，置网络行后）
- Test: `Tests/Tests.swift`

**Interfaces:**
- Produces: `final class MediaNowPlaying: ObservableObject`：`@Published private(set) var track: String?`、`@Published private(set) var isPlaying: Bool?`；`func start()`（dlopen `/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote`，dlsym `MRMediaRemoteGetNowPlayingInfo`/`MRMediaRemoteSendCommand`，2s 轮询复用主 RunLoop）；`func stop()`；`func togglePlayPause()`（`kMRSendCommandPlayPause`? 实际常量取 `kMRPlay`？——实现者按头文件常量定，dlsym 取 `MRMediaRemoteSendCommand` 传 play/pause 命令值）
- [ ] **Step 1: 写失败测试**：

```swift
func testMediaRemoteSymbolsResolve() {
    expectTrue("MediaRemote dlopen", MediaNowPlaying.frameworkLoaded)
    expectTrue("GetNowPlayingInfo symbol", MediaNowPlaying.getNowPlayingInfoFn != nil)
    expectTrue("SendCommand symbol", MediaNowPlaying.sendCommandFn != nil)
}
```

- [ ] **Step 2: 跑测试确认失败**
- [ ] **Step 3: 实现**（dlopen/dlsym + 2s 轮询；`start/stop` 挂到 `updateSpeedSources` 同款面板开合时机——`popover.isShown` 已含）
- [ ] **Step 4: 跑测试通过** + 实测：抖音/音乐播放时面板显示曲名且播放/暂停生效
- [ ] **Step 5: Commit** `feat: now playing row via MediaRemote`

### Task 6: G4 亮度滑杆

**Files:**
- Create: `Sources/LuckyBar/BrightnessController.swift`
- Modify: `Sources/LuckyBar/PanelView.swift`（`if showBrightness, brightness.supported { BrightnessRow(...) }`，置声音行后）
- Test: `Tests/Tests.swift`

**Interfaces:**
- Produces: `final class BrightnessController: ObservableObject`：`init(serviceProbe: (() -> IOService?) = Self.defaultProbe)`（注入点）；`var supported: Bool`；`@Published var level: Double`（get 经 `IODisplayGetFloatParameter`，set 经 `IODisplaySetFloatParameter`，key `"brightness"`）；探测失败（无 IODisplayConnect，如 Apple Silicon 内建屏）→ `supported=false`
- [ ] **Step 1: 写失败测试**：

```swift
func testBrightnessUnsupported() {
    let none = BrightnessController(serviceProbe: { nil })
    expectTrue("no display service → unsupported", !none.supported)
}
func testBrightnessRoundtrip() {
    let real = BrightnessController() // iMac 内建屏：支持
    expectTrue("supported on this Mac", real.supported)
    if real.supported {
        let original = real.level
        real.level = 0.8
        expectTrue("set then get roundtrip", abs(real.level - 0.8) < 0.05)
        real.level = original
    }
}
```

- [ ] **Step 2: 跑测试确认失败**
- [ ] **Step 3: 实现**（`IOServiceMatching("IODisplayConnect")` 首个服务 + `IODisplayGetFloatParameter/SetFloatParameter`，key `"brightness"`；探测失败 supported=false；亮度行复用音量行样式）
- [ ] **Step 4: 跑测试通过** + 实测滑杆拖动屏幕亮度变化
- [ ] **Step 5: Commit** `feat: display brightness slider`

### Task 7: G5 专注模式开关

**Files:**
- Create: `Sources/LuckyBar/FocusController.swift`
- Modify: `Sources/LuckyBar/PanelView.swift`（`if showFocus { FocusRow(...) }`，置亮度行后）
- Test: `Tests/Tests.swift`

**Interfaces:**
- Produces: `final class FocusController: ObservableObject`：`@Published private(set) var knownState: Bool?`（nil = 状态未知）；`init(axTrustedStub: Bool? = nil)`（nil = 走真实 `AXIsProcessTrusted()`，测试注入 false）；`func toggle()`（AX：按压控制中心主图标 → 定位专注磁贴 → 按压 → 读回状态校正 `knownState`；选择器路径来自 Task 1 spike 记录）；未授 AX 权限 → `knownState` nil 且 toggle 触发引导（视图层处理）
- [ ] **Step 1: 写失败测试**：

```swift
func testFocusUnknownState() {
    let c = FocusController(axTrustedStub: false)
    expectTrue("untrusted → state unknown", c.knownState == nil)
    expectTrue("toggle without AX does not throw", { c.toggle(); return true }())
}
```

- [ ] **Step 2: 跑测试确认失败**
- [ ] **Step 3: 实现**（AX 树遍历函数复用 Task 3 的 `StatusbarAxEmitter` 私有 AX 工具——提取 `AXTraversal.swift` 公共小工具或直接引用；专注磁贴定位用 spike 记录的 identifier/层级 + 静态文本匹配双保险；面板行：图标 `"moonshield"`? 用 `"sparkles"`/`"moon.fill"` 实现者定 + 状态文本 `tr("On", "已开启")/tr("Off", "已关闭")/tr("Unknown", "状态未知")`）
- [ ] **Step 4: 跑测试通过** + 实测：面板点击开关 → 系统专注状态切换 → 图标显示同步
- [ ] **Step 5: Commit** `feat: focus mode toggle via control center accessibility`

### Task 8: 收尾集成 + 发布 v0.4.0

**Files:**
- Modify: `Sources/LuckyBar/PanelView.swift`（各新区块 `@AppStorage` 开关：showBluetooth/showNowPlaying/showBrightness/showFocus 默认 true；CustomizeMenu 加 4 个 Toggle——**子视图数重排**：Group A{bars,net,ring,menuSpeed,refresh,lang,checkUpdates} + Group B{bluetooth,nowplaying,brightness,focus,statusbarManager,Text(version)}，顶层 = 4T + D + GA + GB + D + Tlogin + D = 10）
- Modify: `Support/Info.plist`（0.3.1 → **0.4.0**，CFBundleVersion 7）
- Modify: `README.md`（收敛功能一段）

- [ ] **Step 1: 全量验证**：`Tests/run_tests.sh` 全绿；`scripts/build-app.sh --universal` 双 arch；`--preview` 渲染全部新区块样张
- [ ] **Step 2: 实测巡检**：一键收敛 → 状态栏只剩 LuckyBar + 时钟（或勾选保留项）→ 面板内蓝牙/正在播放/亮度/专注全部可用 → 「全部恢复」回归
- [ ] **Step 3: Commit** `chore: release 0.4.0` → push 分支 → tag `v0.4.0` → CI → Release 产物验证（302 探测）
- [ ] **Step 4: 分支流**：按既定流程 `intel-and-extensions` → `release` → `main`（临时 worktree，--no-ff merge commit）
