# LuckyBar Intel 支持与功能拓展 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把 fork 版 LuckyBar 变成 Intel 桌面机一等公民：CI universal 发布、macOS 12 下限、桌面圆环、图标网速、温度风扇、Top 进程、多卷磁盘、网速走势图、麦克风、更新检查、刷新频率、无网卡适配。

**Architecture:** 单一 NSStatusItem 菜单栏 app（AppKit + SwiftUI，无 SwiftUI MenuBarExtra）。所有监控数据汇入 `SystemMonitor.snapshot`（@Published，2s 轮询）或 `NetworkSpeed`（1s）；图标绘制在 `StatusIcon.image(for:)` 纯函数；面板在 `PanelView`（SwiftUI）。本机无完整 Xcode：**本地一律 swiftc 直编**（SwiftPM 不可用），测试用 swiftc 直编的独立测试可执行文件；CI 上用 SwiftPM。

**Tech Stack:** Swift 5.8.1 / AppKit / SwiftUI / CoreAudio / CoreWLAN / IOKit (AppleSmartBattery, AppleSMC) / GitHub Actions (macos runner)

**Spec:** `docs/superpowers/specs/2026-12-20-intel-and-extensions-design.md`

## Global Constraints

- 零依赖：`Package.swift` 不引入任何第三方 dependencies
- 本地构建仅 swiftc 直编（CLT-only，Swift 5.8.1，macOS 13 SDK）；CI 用 SwiftPM；swiftc 多 arch = 两条 `-target` 构建 + `lipo`（`-arch` 多值参数 5.8.1 不接受）
- 所有新 UI 文案走 `tr("english", "中文")`
- 新设置全部 UserDefaults / `@AppStorage`；Bundle ID `com.codepoetica.luckybar`
- 版本唯一事实源 = `Support/Info.plist` 的 `CFBundleShortVersionString`；tag `vX.Y.Z` 必须与之一致，CI 断言相等否则 fail
- ad-hoc 签名（`codesign --force --sign -`），不公证；fork 版本从 0.3.0 起（Task 14 才 bump）
- Apple silicon 默认体验不变：`menuBarSpeed` 默认 off；面板新增行默认 on
- 主轮询默认 2s（可调 1/2/5）；Island 网速采样独立 1s；SMC 读值 5s 缓存
- 最终 macOS 下限 12.0（Task 13 前保持 13）；universal = arm64 + x86_64
- commit 用 conventional 前缀（feat:/fix:/chore:），结尾加 `Co-Authored-By: Claude Code <noreply@anthropic.com>`
- 本仓库无独立单测框架：测试 = `Tests/run_tests.sh`（swiftc 直编可执行断言程序，见 Task 1）+ `--preview` PNG 样张 + iMac 实跑

## Review Focus

1. **SMC 不可用/键全 miss**（虚拟机、未来 macOS 改键位）→ 温度/风扇面板显示「—」，不崩溃、不拖慢轮询。Pinned: Task 5 单测——`SMCValue.decode` 对未知 type 与畸形/空字节数组返回 nil（崩溃面收敛在解码层）；`read()` 服务缺失/全键 miss 返回全 nil 是单行 guard，由评审覆盖。
2. **版本串畸形**（tag 缺 `v`、含非数字段、位数不同）→ 不崩溃、不误报更新。Pinned: Task 12 单测——`VersionCompare.compare` 对 `"0.10.0"`/`"0.9.0"`、`"v0.3"`、`"x.y"`、空串的断言。
3. **网卡计数器重置/休眠唤醒**（bytes 回退、时间倒退）→ 速率显示 0，不爆表。Pinned: Task 6 单测——`NetworkSpeed.sample(totals:now:)` 注入回退计数与时间倒退用例（守卫迁移后行为不变）。
4. **卷列表怪形态**（弹出中、网络卷、隐藏系统卷、重复挂载）→ 过滤规则决定去留，UI 不阻塞。Pinned: Task 7 单测——`Volumes.select` 注入 `isRoot/isEjectable/isInternal/hidden` 组合的断言。
5. **macOS 12 编译面**（新增代码误用 13+ API）→ `swiftc -target x86_64-apple-macos12` 编译必须通过。Pinned: Task 13 编译步骤（双 arch × macos12）；Task 3–12 期间每次提交前跑 `Tests/run_tests.sh`（13 SDK 编译即最小防线）。

---

### Task 1: 构建脚本 + 测试基线 + Bundle ID

**Files:**
- Create: `scripts/build-app.sh`、`scripts/assemble-app.sh`、`Tests/run_tests.sh`、`Tests/Tests.swift`、`Tests/TestMain.swift`
- Modify: `Support/Info.plist`（CFBundleIdentifier）、`.gitignore`（忽略 `build/`）
- 参考: `build.sh`（上游，保留不动）、`Support/`（Resources 内容）

**Interfaces:**
- Produces: `scripts/build-app.sh [--universal]` → `build/LuckyBar.app`（x86_64 或 universal）；`scripts/assemble-app.sh <binary-path> [target]` → 组装好的 .app；`Tests/run_tests.sh` → 全部断言通过 exit 0，否则 exit 1。后续所有任务依赖这两个脚本，接口不再变。
- `Tests/TestMain.swift` 提供 `expectEqual<T: Equatable>(_ name: String, _ a: T, _ b: T)`、`expectTrue(_ name: String, _ cond: Bool)`，`Tests/Tests.swift` 定义各 `testXxx()` 函数，TestMain 末尾显式逐个调用并 `exit(failures == 0 ? 0 : 1)`。

- [ ] **Step 1: 写 `scripts/assemble-app.sh`**（组装逻辑，CI 复用）：参数 = 二进制路径；行为 = 建 `build/LuckyBar.app/Contents/{MacOS,Resources}`，拷二进制到 `Contents/MacOS/LuckyBar`，拷 `Support/AppIcon.icns` 与 `Support/*.lproj` 到 Resources，拷 `Support/Info.plist`，`codesign --force --sign - build/LuckyBar.app`。
- [ ] **Step 2: 写 `scripts/build-app.sh`**：默认 target `x86_64-apple-macos13`；带 `--universal` 时再编 `-target arm64-apple-macos13` 并 `lipo -create` 合并到 `build/LuckyBar.app/Contents/MacOS/LuckyBar`；两个产物都调用 assemble-app.sh 完成组装。上游 `build.sh`/`package.sh` 不动（package.sh 在 Task 2 改）。
- [ ] **Step 3: 写测试骨架**：`Tests/TestMain.swift`（两个 expect 函数 + 逐个调用 + exit code）、`Tests/Tests.swift` 先放一个冒烟用例 `testShortFormat`：`expectEqual("43K", IslandView.shortFormat(43_000))`、`expectEqual("3.3M", IslandView.shortFormat(3_300_000))`。`Tests/run_tests.sh`：`swiftc -O` 编译 `Sources/LuckyBar/*.swift`（**排除 main.swift**）+ `Tests/*.swift` → `/tmp/luckybar-tests` 并运行。
- [ ] **Step 4: 改 `Support/Info.plist`**：`CFBundleIdentifier` → `com.codepoetica.luckybar`（UserDefaults 会重置，fork 首发，可接受）。
- [ ] **Step 5: 验证**：`scripts/build-app.sh` 后 `file build/LuckyBar.app/Contents/MacOS/LuckyBar` 输出 x86_64；`scripts/build-app.sh --universal` 后 `lipo -archs` 输出含 `x86_64 arm64`；`open build/LuckyBar.app` 菜单栏图标出现（几秒后可退出）；`Tests/run_tests.sh` 输出 PASS 且 exit 0。
- [ ] **Step 6: Commit** `chore: build scripts, test harness, fork bundle id`

### Task 2: CI release workflow（tag → universal dmg → GitHub Release）

**Files:**
- Create: `.github/workflows/release.yml`、`Support/DMG-README.md`
- Modify: `package.sh`（DMG 名 + 放入 README）

**Interfaces:**
- Produces: 推 tag `vX.Y.Z` 触发 workflow；Release 附件 `LuckyBar-universal-<ver>.dmg`。Task 14 依赖。
- `package.sh` 新行为：DMG 命名 `LuckyBar-universal-$VERSION.dmg`；staging 目录放入 `Support/DMG-README.md`（文件名 `安装说明-README.txt`）后再 hdiutil。

- [ ] **Step 1: 写 workflow**：`on.push.tags: ["v*"]`，`runs-on: macos-latest`。步骤：checkout → **版本断言**（`/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Support/Info.plist` 与 `${GITHUB_REF_NAME#v}` 相等，不等 `exit 1`）→ `swift build -c release --arch x86_64 --arch arm64` → `scripts/assemble-app.sh .build/release/LuckyBar` → `package.sh` → `softprops/action-gh-release@v2` 上传 `build/LuckyBar-universal-*.dmg`（`fail_on_unmatched_files: true`）。
- [ ] **Step 2: 写 `Support/DMG-README.md`**（≤10 行）：这是通用架构版；Intel/首次打开若被拦，System Settings → Privacy & Security → Open Anyway；来源 codepoetica/LuckyBar fork。
- [ ] **Step 3: 改 `package.sh`**：DMG 名与 README 两处（见 Interfaces）。
- [ ] **Step 4: 验证**：`package.sh` 本地跑通产出 dmg；`python3 -I -c "import yaml,sys;yaml.safe_load(open('.github/workflows/release.yml'));print('yaml ok')"`（本机无 actionlint，yaml 解析 + workflow 步骤人工比对；真实运行在 Task 14）。注意 `package.sh` 末尾仍调用上游 `./build.sh`——改为调用 `scripts/build-app.sh "$@"`（透传 --universal）。
- [ ] **Step 5: Commit** `ci: universal release workflow with version assert`

### Task 3: 桌面机圆环复用（G3/A1）

**Files:**
- Modify: `Sources/LuckyBar/StatusIcon.swift`、`Sources/LuckyBar/SystemMonitor.swift:76`（storage 读取 gate）、`Sources/LuckyBar/PanelView.swift`（CustomizeMenu）、`Sources/LuckyBar/Preview.swift`（补无电池样张）
- Test: `Tests/Tests.swift`

**Interfaces:**
- Produces: `enum DesktopRingMode: String { case disk, cpu, off }`，`static var current: DesktopRingMode`（key `"desktopRingMode"`，默认 `.disk`）+ `static func desktopRingFraction(_ mode: DesktopRingMode, storage: Usage?, cpu: Double) -> Double?`（disk → storage?.fraction，cpu → cpu，off → nil，均 clamp 0...1）——后续任务不依赖它，但 Preview 与 Customize 依赖枚举。
- `Preview.write` 新增输出 `icons-desktop.png`（无电池 Snapshot 样张）。

- [ ] **Step 1: 写失败测试**：`testDesktopRingFraction`——`desktopRingFraction(.disk, storage: Usage(used: 400, total: 800), cpu: 0.3) == 0.5`；`(.cpu, storage: nil, cpu: 0.3) == 0.3`；`(.off, ...) == nil`；storage nil 且 mode .disk → nil。
- [ ] **Step 2: 跑测试确认失败**：`Tests/run_tests.sh` → FAIL（函数不存在）。
- [ ] **Step 3: 实现**：`DesktopRingMode` 枚举与 `desktopRingFraction` 放 `StatusIcon.swift`；`drawBattery` 无 battery 时改为按 `DesktopRingMode.current` 画环——fraction 取 `desktopRingFraction`，nil 则不画实环（保留暗轨）；颜色 = fraction ≥0.9 systemRed、≥0.75 systemOrange、否则 ink（与 PanelView.UsageRow 一致，走既有 tint 机制）；无 battery 时**不画** power-gap/bolt/百分比（`drawPower` 已有 `guard let battery` 不动）。
- [ ] **Step 4: storage 读取 gate**：`SystemMonitor.refresh` 第 76 行条件 `isPanelOpen || lastStorageRead == nil` 改为 `isPanelOpen || DesktopRingMode.current != .off || lastStorageRead == nil`（仍 30s 缓存）。
- [ ] **Step 5: Customize 加 Picker**（`is_dual` 无关，紧跟「Activity Bars」Picker 风格）：标题 `tr("Desktop Ring", "桌面圆环")`，选项 `tr("Disk Usage","磁盘占用")`/`tr("CPU","CPU")`/`tr("Off","关闭")`，selection `$desktopRingMode`（`@AppStorage("desktopRingMode")`，注意重排子视图数：CustomizeMenu 菜单内 Group 已在 macOS13 补丁中存在，若超 10 个子视图继续并入该 Group）。
- [ ] **Step 6: Preview 补样张**：`icons-desktop.png`——4 个 battery==nil 的 Snapshot（storage 0.2/0.6/0.85/0.95），渲染同 icons.png 布局。
- [ ] **Step 7: 跑测试通过** + `scripts/build-app.sh` + `build/LuckyBar.app/Contents/MacOS/LuckyBar --preview /tmp/lb-preview` 查看 `icons-desktop.png` 圆环正确、无电池机图标不再"满圈装饰"。
- [ ] **Step 8: Commit** `feat: repurpose menu bar ring on Macs without a battery`

### Task 4: 图标网速文字带（G4/A2）

**Files:**
- Modify: `Sources/LuckyBar/main.swift`（NetworkSpeed 所有权 + sink）、`Sources/LuckyBar/Island.swift`（init 注入）、`Sources/LuckyBar/StatusIcon.swift`（文字带）、`Sources/LuckyBar/ActivityMeter.swift`（extraWidth）、`Sources/LuckyBar/PanelView.swift`（Customize 开关）、`Sources/LuckyBar/Preview.swift`（speedtext.png）

**Interfaces:**
- Produces: `Island.init(speed: NetworkSpeed)`（注入替代私有自建）；`StatusIcon.image(for:flash:reservedWidth:speedText:launch:)`（新参数 `speedText: String? = nil`，放在 reservedWidth 之后）；`ActivityMeterView.extraWidth: CGFloat`（默认 0，layout 的 imageWidth 计算加上它）；key `"menuBarSpeed"` 默认 false。
- 宽度约定：speedText 非空时图标额外预留 **58pt**（等宽 9pt 放得下 `↓999K ↑999M`）；AppDelegate 把 `meter.extraWidth` 与 reservedWidth 都加上这 58。

- [ ] **Step 1: 所有权上移**：`AppDelegate` 增加 `private let islandSpeed = NetworkSpeed()`；`Island.init(speed:)` 注入（删其私有属性）；启停统一由 AppDelegate 的 `private func updateSpeedSources()` 管理——条件 = `menuBarSpeed 开启 || UserDefaults 的 islandPosition != .off`（Island 自身可见性由其 update() 内 start()/stop() 处理，NetworkSpeed.start() 有 `guard timer == nil` 幂等，双入口安全）；在 launch、UserDefaults.didChange 后调用。
- [ ] **Step 2: 绘制**：`StatusIcon.image` 加 `speedText` 参数；非 nil 时在 reservedWidth 区域最右以 9pt `.monospacedDigit` 次级透明度画 `↓43K ↑3.3M`（down 用 `IslandView.shortFormat`，格式 `↓\(shortFormat(down)) ↑\(shortFormat(up))`）；`AppDelegate.drawIcon` 组装 speedText（menuBarSpeed 开启时）并把 58pt 加进 reservedWidth；新增 `monitor.$snapshot` 之外的第二个 sink 订阅 `islandSpeed.$down`/`$up`（`CombineLatest`）驱动重绘。
- [ ] **Step 3: ActivityMeterView.extraWidth**：layout() 的 `imageWidth = StatusIcon.displaySize + Self.width(for: style) + extraWidth`（bars 相对图标位置不变）。
- [ ] **Step 4: Customize 开关**：`Toggle(tr("Menu Bar Speed", "菜单栏网速"), isOn: $menuBarSpeed)`（默认 off）。
- [ ] **Step 5: Preview**：`speedtext.png` 渲染 3 个 canned speedText（"↓43K ↑3.3M"、"↓1.2M ↑88K"、"↓999K ↑999M"）。
- [ ] **Step 6: 验证**：`Tests/run_tests.sh` PASS；`--preview` 出 `speedtext.png` 文字带宽度稳定不抖；实跑：默认关闭时图标与上游一致（Apple silicon 反目标约束）；开关打开后 1s 内出现文字且随流量变化。
- [ ] **Step 7: Commit** `feat: live network speed text in the menu bar icon`

### Task 5: SMC 温度/风扇（G5/A3）

**Files:**
- Create: `Sources/LuckyBar/SMCTemperature.swift`
- Modify: `Sources/LuckyBar/SystemMonitor.swift`（Snapshot 字段 + 5s 缓存拉取）、`Sources/LuckyBar/PanelView.swift`（温度行）
- Test: `Tests/Tests.swift`

**Interfaces:**
- Produces: `struct SMCTemperature`（字段 `cpuTemp: Double?`、`gpuTemp: Double?`、`fanRPM: Int?`，`static func read() -> SMCTemperature`）；解码纯函数 `SMCValue.decode(type: UInt32, bytes: [UInt8]) -> Double?`（`'sp78'` = Int16 大端 /256.0；`'fpe2'` = UInt16 大端 /4.0；`'fp1f'` = UInt16 大端 /2.0；`'ui8'` = 首字节；其他/字节数不符 → nil）。Snapshot 新增 `cpuTemp: Double?`、`gpuTemp: Double?`、`fanRPM: Int?`。
- 键位候选（实现者可按实测增删，注释记录）：cpu `["TC0P","TC0D","TC0E","TC0F","PECI","pACC MTR","Tp01"]`，gpu `["GPU","SGT","PCPC"]`，fan `["F0Ac"]`；每指标取首个命中的键。

- [ ] **Step 1: 写失败测试**：`testSMCDecode`——`decode(type: 0x73703738 /*sp78*/, bytes: [0x12,0x34]) == 4660/256.0`；`decode(type: fpe2, bytes: [0x10,0x00]) == 1024.0`；`decode(type: ui8, bytes: [0x2A]) == 42.0`；未知 type 与 bytes 长度不符 → nil。
- [ ] **Step 2: 跑测试确认失败**。
- [ ] **Step 3: 实现 SMC 读取**：IOKit `IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))` + `IOConnectCallStructMethod` user client 读键（开源通用实现模式，~100 行；key 转 UInt32 四字编码，`kSMCUserClientOpen=0/kSMCUserClientRead=1` 等选择子照通用写法）；`read()` 按候选表探测，命中即用，全 miss 返回全 nil 字段。文件头注释标注键表来源。
- [ ] **Step 4: SystemMonitor 集成**：refresh() 内 5 秒节流（`ProcessInfo.systemUptime` 对比上次）读一次填充 Snapshot 新字段；SMC 服务不存在时静默全 nil。
- [ ] **Step 5: 面板温度行**：CPU 行下追加一行（图标 `"thermometer"`，标题 `tr("Temperature", "温度")`，detail = `CPU 62° · GPU 55° · 1200 RPM`，单值缺失显示 `—`）；`cpuTemp >= 85` 时该行数值红色（`.red`）。
- [ ] **Step 6: 验证**：`Tests/run_tests.sh` PASS；实跑面板出现温度行且数值与 `powermetrics`/活动监视器量级一致（iMac 上 TC0P 应命中）。
- [ ] **Step 7: Commit** `feat: CPU/GPU temperature and fan speed via SMC`

### Task 6: 网速采样可注入 + 面板网络行（G8/B3）

**Files:**
- Modify: `Sources/LuckyBar/NetworkSpeed.swift`、`Sources/LuckyBar/PanelView.swift`（network 行 + init 参数）、`Sources/LuckyBar/Preview.swift`（PanelView 调用点）、`Sources/LuckyBar/main.swift`（PanelView 构造传 speed）
- Test: `Tests/Tests.swift`

**Interfaces:**
- Produces: `NetworkSpeed.sample(totals: [String: (received: UInt64, sent: UInt64)], now: TimeInterval)`（原私有 sample 改为此签名，`sample()` 无参版保留为读实时数据后转调）；`NetworkSpeed.history: [Double]`（`@Published`，下行速率，最多 60 个，最旧先出）；`PanelView.init(monitor:switcher:speed: NetworkSpeed)`（speed 必传，Preview 与 main.swift 调用点同步更新）；`@AppStorage("showNetwork")` 默认 true。

- [ ] **Step 1: 写失败测试**：`testSpeedSample`——首次注入基线 → down==0；正常增量 → bytes/interval；**计数回退**（received 变小）→ 跳过该接口不计负值；**时间倒退**（now < last.time）→ down==0 不崩溃；`testSpeedHistory`——连续注入 65 个样本后 `history.count == 60` 且首元素是第 6 个样本值。
- [ ] **Step 2: 跑测试确认失败**。
- [ ] **Step 3: 实现**：拆 `sample()` 为可注入版（守卫逻辑原样迁移：接口消失/计数回退跳过、时间倒退返回）；每成功采样 append `down` 进 `history`（60 上限）。
- [ ] **Step 4: 面板网络行**：CPU 行区组内新增（`showNetwork` 控制）：图标 `"network"`，标题 `tr("Network", "网络")`，右侧 `↓43K ↑3.3M`（`IslandView.format` 短版），下方 60 点 SwiftUI `Path` 迷你走势图（`history` 归一化到行高 24pt，下行速率，颜色 `.accentColor`，空 history 画平线）。
- [ ] **Step 5: 调用点**：Preview.swift 的 PanelView 三处构造传 `speed:`（把 line 58 的 `speed` 实例创建提到 Panel 渲染前并 start）；main.swift:134 传 `speed: islandSpeed`。
- [ ] **Step 6: 验证**：`Tests/run_tests.sh` PASS；实跑面板网络行随下载波动，关闭 `showNetwork` 后行消失。
- [ ] **Step 7: Commit** `feat: network speed row with 60s sparkline in panel`

### Task 7: 多卷磁盘（G7/B2）

**Files:**
- Create: `Sources/LuckyBar/Volumes.swift`
- Modify: `Sources/LuckyBar/SystemMonitor.swift`（volumes 字段与抓取）、`Sources/LuckyBar/PanelView.swift`（Storage 区块改多卷）
- Test: `Tests/Tests.swift`

**Interfaces:**
- Produces: `struct VolumeInfo: Equatable { var name: String; var used: Int64; var total: Int64; var isRoot: Bool; var isEjectable: Bool; var isInternal: Bool }` + `enum Volumes { static func select(_ all: [VolumeInfo]) -> [VolumeInfo] }`（过滤规则纯函数：**保留** isRoot 与 isInternal；**排除** isEjectable 且非 isInternal 的网络卷（如 SMB/AFP——isInternal false 且 isEjectable true 的网络卷按 isEjectable 判）与 name 以 `"."` 开头或 `"com.apple.TimeMachine"` 开头的隐藏/备份卷；排序 root 首位、其余按 name 字母序）+ `static func fetch() -> [VolumeInfo]`（`FileManager.mountedVolumeURLs(includingResourceValuesFor:)` + URL resourceValues 取 `volumeName/isRootVolume/isEjectableInternal?…` 实际可用的 key 组合，实现者按 SDK key 名称落定）。Snapshot 新增 `volumes: [VolumeInfo]`（面板打开或 desktopRingMode != .off 时 30s 节流抓取，沿用 `lastStorageRead` 时间戳模式）。

- [ ] **Step 1: 写失败测试**：`testVolumesSelect`——root 保留置首；内置非 root 保留；`isEjectable=true, isInternal=false` 的网络卷排除；`com.apple.TimeMachine…` 排除；`.` 开头排除；其余按名字排序。
- [ ] **Step 2: 跑测试确认失败**。
- [ ] **Step 3: 实现**：`Volumes.swift` 两个函数 + SystemMonitor 集成（抓取放 30s 节流分支内）；原 `readStorage` 保留（root 卷仍走原路径填 `snapshot.storage`，桌面圆环与旧面板依赖它）。
- [ ] **Step 4: 面板**：`showStorage` 区块改为——root 行沿用现 `UsageRow`；其余 `snapshot.volumes` 每卷一行紧凑行（图标 `"externaldrive"`/`"internaldrive"`，名字 + `used of total` caption），区块标题下空行分隔；卷列表为空（只有 root）时与现状完全一致。
- [ ] **Step 5: 验证**：`Tests/run_tests.sh` PASS；实跑（本机插 U 盘/挂载 dmg 可造外置卷）面板出现两行。
- [ ] **Step 6: Commit** `feat: per-volume storage rows`

### Task 8: Top 进程（G6/B1）

**Files:**
- Create: `Sources/LuckyBar/ProcessSampler.swift`
- Modify: `Sources/LuckyBar/SystemMonitor.swift`、`Sources/LuckyBar/PanelView.swift`
- Test: `Tests/Tests.swift`

**Interfaces:**
- Produces: `struct TopProcess: Equatable { var name: String; var cpuPercent: Double; var memBytes: Int64 }`（`cpuPercent` 为单核基准百分比，Activity Monitor 口径）；`enum ProcessSampler { static func cpuPercent(deltaMicros: UInt64, intervalMicros: UInt64) -> Double? }`（interval<=0 或 delta==0 → 0/nil 语义见测试）+ 实例类 `final class ProcessSampler`（无——枚举放纯函数，实例逻辑放 SystemMonitor 内私有采样：`proc_listallpids` → 每 pid `proc_pid_rusage(pid, RUSAGE_INFO_V4, ...)` 取 `ri_user_time+ri_system_time`（微秒）与 `ri_resident_size`，`proc_name(pid,...)` 取名；保留上次 {pid: totalµs} 字典与上次时间戳，窗口内不在场的 pid 丢弃）。Snapshot 新增 `topProcesses: [TopProcess]`（仅面板打开时采样，同现有 `isPanelOpen` gate）。**只统计当前用户进程**（无 entitlement 读 root 进程 EPERM，失败即跳过），面板标签注明。

- [ ] **Step 1: 写失败测试**：`testProcessCPUPercent`——delta 500_000µs、interval 2_000_000µs → 25.0；delta 0 → 0；interval 0 → nil（跳过本轮）。
- [ ] **Step 2: 跑测试确认失败**。
- [ ] **Step 3: 实现**：SystemMonitor refresh() 的 `isPanelOpen` 分支里采样，按 cpuPercent 降序取前 3 填 `snapshot.topProcesses`；排除自身 pid（避免自己霸榜）。
- [ ] **Step 4: 面板**：CPU 行下紧凑列表（≤3 行，caption 字号：进程名截断 + `%CPU` 一位小数 + 内存 `ByteCountFormatter` `.memory` 口径）；区块标题 `tr("Top Processes (your user)", "占用 Top 3（当前用户）")`。
- [ ] **Step 5: 验证**：`Tests/run_tests.sh` PASS；实跑：开几个 CPU 密集用户进程（`yes > /dev/null`）上面板能看到；`kernel_task` 不在列表（预期，标签已注明）。
- [ ] **Step 6: Commit** `feat: top CPU processes (current user) in panel`

### Task 9: 麦克风输入（G9/B4）

**Files:**
- Create: `Sources/LuckyBar/AudioInput.swift`
- Modify: `Sources/LuckyBar/SystemMonitor.swift`、`Sources/LuckyBar/PanelView.swift`
- 参考: `AudioVolume.swift`（结构照抄，scope 换 input）

**Interfaces:**
- Produces: `final class AudioInput`（与 AudioVolume 同构：`onChange` 回调、`level: Double?`、`isMuted: Bool`、`setLevel`、`setMuted`、`var hasDevice: Bool`——default input device id == `kAudioObjectUnknown` → false；property 地址用 `kAudioHardwarePropertyDefaultInputDevice` 与 `kAudioDevicePropertyScopeInput`，volume 仍用 `kAudioHardwareServiceDeviceProperty_VirtualMainVolume`）。Snapshot 新增 `micVolume: Double?`、`micMuted: Bool`、`hasMic: Bool`。

- [ ] **Step 1: 实现 AudioInput**：照 AudioVolume 结构逐行改 scope/property（监听 default-input 变化与设备属性变化），无独立测试（CoreAudio 无法离线断言），编译即验证接口。
- [ ] **Step 2: SystemMonitor 集成**：`private let mic = AudioInput()`；init 里 `mic.onChange = { ... refreshMic() }`（照 `audio.onChange` 模式，含初始一次）；`refreshMic()` 填 Snapshot 三字段。
- [ ] **Step 3: 面板麦克风行**：输出行下方对称一行——静音按钮（`"mic.slash.fill"`/`"mic.fill"`）+ Slider（`micVolume` nil 时显示 `tr("No mic volume control", "无法调节麦克风音量")`）+ `hasMic == false` 时整行显示 `tr("No microphone", "无麦克风")`（iMac 有内置麦克风应显示滑杆）。
- [ ] **Step 4: 验证**：`Tests/run_tests.sh` PASS（回归）；实跑：滑杆拖动系统设置里输入音量同步变化、静音按钮切换 `pkill -0` 不炸；无输入设备的场景（拔掉所有输入）显示「无麦克风」。
- [ ] **Step 5: Commit** `feat: microphone input level and mute`

### Task 10: 刷新频率可调（G11/C2）

**Files:**
- Modify: `Sources/LuckyBar/SystemMonitor.swift`（timer 重建）、`Sources/LuckyBar/PanelView.swift`（Customize Picker）

**Interfaces:**
- Produces: `SystemMonitor.setInterval(_ seconds: TimeInterval)`（重建 timer，保留 tolerance 比例 0.2×interval；不在轮询回调内触发重建竞态——直接在 main queue invalidate+新建）；key `"refreshInterval"`，合法值 1/2/5（Double），非法回落 2。

- [ ] **Step 1: 实现**：timer 创建抽成 `private func makeTimer(interval:)`；init 用 UserDefaults 读值（合法性检查 1/2/5）；`setInterval` 存 UserDefaults + 重建。
- [ ] **Step 2: Customize Picker**：`tr("Refresh Every", "刷新频率")`，选项 1s/2s/5s（子视图数注意并入 Group）。
- [ ] **Step 3: 验证**：`Tests/run_tests.sh` PASS（回归）；实跑：切 1s 后 CPU 行肉眼可感更快响应；切 5s 后 Island 网速仍 1s 波动（独立性验证）。
- [ ] **Step 4: Commit** `feat: adjustable poll interval`

### Task 11: 无 Wi-Fi 网卡适配（G12/C3）

**Files:**
- Modify: `Sources/LuckyBar/SystemMonitor.swift`（readWiFi）、`Sources/LuckyBar/StatusIcon.swift`（drawWiFi）、`Sources/LuckyBar/WiFiSection.swift`、`Sources/LuckyBar/Preview.swift`（noDevice 样张）

**Interfaces:**
- Produces: `WiFi` 枚举新增 `case noDevice`；判定 = `CWWiFiClient.shared().interface() == nil` → `.noDevice`（区别于现有 `.off` = interface 存在但 powerOn false）。

- [ ] **Step 1: 枚举与判定**：readWiFi 首分支改为 `guard let interface = ... else { return .noDevice }`；`powerOn()` false 保持 `.off`。
- [ ] **Step 2: 图标**：`drawWiFi` 对 `.noDevice` **不绘制**任何 Wi-Fi 笔画（中央留白，圆环与音量点不动）；`.off` 斜杠行为不变。
- [ ] **Step 3: 面板**：WiFiSection `summary` 加 `.noDevice → tr("No Wi-Fi device", "无 Wi-Fi 设备")`；`details` 在 noDevice 时隐藏电源开关/扫描/网络列表，只显示说明行；`details` 顶部 `state == .off` 类条件改用「不等于 .noDevice」口径核对每一处（含 row 图标 `wifi.slash` 的条件）。
- [ ] **Step 4: Preview**：icons-desktop.png 或 icons.png 追加一个 `.noDevice` 样张。
- [ ] **Step 5: 验证**：`Tests/run_tests.sh` PASS；`--preview` 样张确认中央留白版本；实跑回归（本机有网卡，显示正常即回归通过）。
- [ ] **Step 6: Commit** `feat: handle Macs without a Wi-Fi device`

### Task 12: 检查更新（G10/C1）

**Files:**
- Create: `Sources/LuckyBar/UpdateChecker.swift`
- Modify: `Sources/LuckyBar/main.swift`（构造 + 传入 PanelView）、`Sources/LuckyBar/PanelView.swift`（footer 横幅 + Customize 菜单项）
- Test: `Tests/Tests.swift`

**Interfaces:**
- Produces: `enum VersionCompare { static func compare(_ a: String, _ b: String) -> ComparisonResult }`（按 `.` 分段 Int 比较，缺段补 0，非数字段按 0，前缀 `v` 容忍）；`final class UpdateChecker: ObservableObject`（`@Published var newerVersion: String?`、`var isChecking = false`；`func checkNow()`：GET `https://github.com/codepoetica/LuckyBar/releases/latest`，**302** 时从 `Location` 尾段取 tag 剥 `v` 与本地 `CFBundleShortVersionString` 数值比较，新 → newerVersion；**200/404/网络失败 → 静默**；启动节流 key `"lastUpdateCheck"` 7 天，由 AppDelegate `applicationDidFinishLaunching` 调 `checkIfNeeded()`）。`PanelView.init(monitor:switcher:speed:checker: UpdateChecker)`（默认参数 `UpdateChecker()` 保 Preview 兼容）。

- [ ] **Step 1: 写失败测试**：`testVersionCompare`——`("0.10.0","0.9.0") == .orderedDescending`；`("0.3.0","0.3.0") == .orderedSame`；`("v0.4","0.4.0") == .orderedSame`；`("0.3","0.3.0") == .orderedSame`；`("x.y","0.1.0") == .orderedAscending`（非数字段按 0）；`("","0.1") == .orderedAscending`。
- [ ] **Step 2: 跑测试确认失败**。
- [ ] **Step 3: 实现**：VersionCompare + UpdateChecker（URLSession shared，`timeoutIntervalForRequest = 10`；只认 302 的 Location；其余全部静默 return；手动 `checkNow()` 同逻辑）。
- [ ] **Step 4: 接线**：AppDelegate 创建并 `checkIfNeeded()`；PanelView footer 上方横幅（`if let v = checker.newerVersion`）：`Button(tr("LuckyBar \(v) available — click to update", "新版本 \(v) 可用 — 点击更新"))` → open `https://github.com/codepoetica/LuckyBar/releases`；Customize 菜单加 `Button(tr("Check for Updates…", "检查更新…")) { checker.checkNow() }`。
- [ ] **Step 5: 验证**：`Tests/run_tests.sh` PASS；实跑 `checkNow()`（fork 尚无 Release → 404 → 静默无横幅 = 预期行为）。
- [ ] **Step 6: Commit** `feat: check fork releases for updates`

### Task 13: macOS 12 下限（G2/P3）

**Files:**
- Create: `Sources/LoginHelper/main.swift`、`Support/LoginHelper-Info.plist`
- Modify: `Support/Info.plist`（LSMinimumSystemVersion 12.0）、`Package.swift`（platforms `.v12` + executableTarget `LuckyBarLoginHelper`）、`Sources/LuckyBar/PanelView.swift`（SMAppService 分流）、`Sources/LuckyBar/main.swift:135` 与 `Sources/LuckyBar/Island.swift:86`（sizingOptions 分流）、`scripts/build-app.sh`（编 helper + 嵌入）、`Tests/run_tests.sh`（排除 LoginHelper）

**Interfaces:**
- Produces: helper bundle `build/LuckyBar.app/Contents/Library/LoginItems/com.codepoetica.luckybar.helper.app`（Info.plist：CFBundleIdentifier = `com.codepoetica.luckybar.helper`、CFBundleName `LuckyBar Login Helper`、LSUIElement true；universal、ad-hoc 签名）。`Package.swift` 新 target 后 CI `swift build --arch x86_64 --arch arm64` 同时产出两个二进制（Task 2 workflow 的 assemble 步骤在 Task 14 前补 helper 组装——实现时同步改 workflow，保持 CI 可绿）。
- LoginHelper main 行为（全部逻辑）：启动即查 `NSWorkspace.shared.runningApplications` 是否存在 bundleIdentifier == `com.codepoetica.luckybar` 的 app；不存在 → `NSWorkspace.shared.launchApplication`（或 `openApplicationAt:configuration:` 按 12 可用 API 落定）主 app；随后退出。
- 「登录时打开」分流（PanelView `setOpenAtLogin` 与 Toggle binding）：`if #available(macOS 13, *)` → SMAppService（现状）；else → `SMLoginItemSetEnabled("com.codepoetica.luckybar.helper", enabled)`（deprecation 警告用 availability 分支隔离）；状态读取 else 分支用 NSWorkspace 查 helper 是否在 login items 列表（`SMCopyLoginItems()`）——实现者按 12 SDK 可用 API 落定，注释写明。
- sizingOptions：两处 `host.sizingOptions = …` 包 `if #available(macOS 13, *)`；else 分支不设（popover 自然 sizing）。
- **构建顺序调整**：`scripts/build-app.sh` 改为双 target 编译——主 app `-target …macos12`（不再 13），helper 同 target；`Tests/run_tests.sh` 的源文件 find 排除 `Sources/LoginHelper`（它有自己的 main 入口，混编会重复 main）。

- [ ] **Step 1: 编译面测试（失败先行）**：跑 `swiftc -O -target x86_64-apple-macos12`（主 app 源，含 panel/island）→ **预期 FAIL**（sizingOptions/SMAppService）。
- [ ] **Step 2: 加 shim**：sizingOptions 两处 `#available(macOS 13, *)` 分流；PanelView SMAppService 分支化。
- [ ] **Step 3: helper**：写 `Sources/LoginHelper/main.swift` + `Support/LoginHelper-Info.plist`；`Package.swift` 加 target（platforms 同步 `.v12`）；build-app.sh 组装 helper .app 并嵌入 `Contents/Library/LoginItems/`（assemble-app.sh 同步加该步骤，CI 复用）。
- [ ] **Step 4: 下限落定**：Info.plist `LSMinimumSystemVersion` → 12.0；build-app.sh/assemble-app.sh 的 `-target` 全部 macos12。
- [ ] **Step 5: 验证**：`swiftc -O -target x86_64-apple-macos12` 与 `-target arm64-apple-macos12` 均 PASS（编译级 = 本任务测试）；`Tests/run_tests.sh` PASS；`scripts/build-app.sh --universal` 后 `lipo -archs` 双 arch；helper.app 结构 `plutil -p` 核对；实跑 Ventura 主 app 与登录自启（13+ 路径）回归通过。
- [ ] **Step 6: 同步 workflow**：Task 2 的 workflow 组装步骤补 helper（assemble-app.sh 已含，确认 `.build/release/` 里 `LuckyBarLoginHelper` 被拷进 bundle）。
- [ ] **Step 7: Commit** `feat: macOS 12 support with legacy login helper`
- ⚠️ 真机 12 无法实测（本机 13.7）：回退条款 = helper 实证不可靠时保持 13 下限并 Release 说明。

### Task 14: 发布 v0.3.0

**Files:**
- Modify: `Support/Info.plist`（CFBundleShortVersionString 0.3.0、CFBundleVersion 5）
- Update: `docs/superpowers/specs/…` 不动；`README.md` 加 fork 说明段（可选，一段：这是带 Intel 支持的 fork，Release 直链）

- [ ] **Step 1: 本地终验**：`scripts/build-app.sh --universal` → `lipo -archs` 双 arch；`Tests/run_tests.sh` PASS；`package.sh` 产出 `build/LuckyBar-universal-0.3.0.dmg`；装到 /Applications 实跑全功能巡检（圆环/网速/温度/面板四行/麦克风/更新检查——fork 无 Release 应静默）。
- [ ] **Step 2: Commit** `chore: release 0.3.0`。
- [ ] **Step 3: 推送**：`git push -u origin intel-and-extensions`；`git tag v0.3.0 && git push origin v0.3.0`。**若 push 401/需要凭据**：停下来让用户手动 `git push`（或 `! git push`），拿到推送成功再继续。
- [ ] **Step 4: 验证 CI 与 Release**：等 Actions 跑完（用户可看 https://github.com/codepoetica/LuckyBar/actions ）；完成后用 302 探测确认 `releases/latest` 已指到 v0.3.0；app 内「检查更新」手动触发 → 应提示 0.3.0（与本地版本相同 → 不提示，正确语义是「已是最新」无横幅）；下载 dmg 装一遍 ad-hoc 直装路径。
- [ ] **Step 5: Commit**（如 README 有改动）`docs: fork readme`。
