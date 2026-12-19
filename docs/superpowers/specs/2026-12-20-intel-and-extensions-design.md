# LuckyBar Intel 支持与功能拓展 — 设计文档

日期：2026-12-20 · 分支：`intel-and-extensions` · fork：codepoetica/LuckyBar（上游 KirinAu/LuckyBar v0.2.2, 51b3486）

## 背景与意图

上游 LuckyBar 只分发 arm64-only 的 dmg，README 声明"需要 Apple silicon"。但代码本身全部使用跨架构 API（mach/IOKit/sysctl/CoreWLAN），已在 Intel iMac 2017 (iMac18,3, macOS 13.7, 16GB) 上验证编译+运行正常。作者的 fork 目标：

1. 让**更多 Intel Mac**（包括桌面机）能用上 LuckyBar，从 fork 的 Release 直接安装；
2. 补齐**桌面机（无电池机型）的体验空洞**（圆环现在是装饰品）；
3. 实现盘点出的拓展点（网速入图标、温度风扇、Top 进程、多卷磁盘、麦克风、更新检查等）。

主验证机器：iMac18,3 / Ventura 13.7（x86_64），只装了 Xcode Command Line Tools（Swift 5.8.1，无完整 Xcode）。

## 目标 / 非目标 / 反目标

**目标**
- G0 基线：Intel/CLT 兼容补丁入库；本地可重复构建脚本
- G1 CI：GitHub Actions 在打 tag 时自动构建 universal（arm64+x86_64）app 并打包 dmg，发布到 fork 的 GitHub Release
- G2 macOS 版本下限从 13 降到 **12 (Monterey)**（覆盖更多 Intel 老机型）
- G3 (A1) 无电池机型：菜单栏圆环改画磁盘占用（可切 CPU/关闭）
- G4 (A2) 菜单栏图标右侧显示实时网速文字（↓43K ↑3.3M），可开关
- G5 (A3) 温度与风扇转速（SMC 读取），面板展示行
- G6 (B1) 面板显示 CPU 占用 Top 3 进程
- G7 (B2) 储存空间支持多卷（内置主卷 + 外置卷各一行）
- G8 (B3) 面板新增网络行：当前网速 + 60 秒迷你走势图
- G9 (B4) 麦克风输入音量与静音控制
- G10 (C1) 检查更新：对比 fork 最新 Release，面板提示新版本
- G11 (C2) 刷新频率可调（1/2/5 秒）
- G12 (C3) 无 Wi-Fi 网卡机型：图标与面板正确显示"无 Wi-Fi 设备"

**非目标**
- 公证（notarization）：无 Apple 开发者账号，保持 ad-hoc 签名，用户走「Open Anyway」（与上游一致）
- Sparkle 等自动更新框架、应用内下载更新：只做"检查+跳转 Release 页"
- 风扇调速、单 App 音量混音器、Widget/Shortcuts、Mac App Store
- 上游功能回迁差异：不做上游没有的重构（保持 single NSStatusItem 架构）

**反目标（出现即算失败）**
- 破坏 Apple silicon 上的现有体验（所有改动必须 arch 无关或双 arch 有效）
- 2 秒轮询循环被新增读取拖慢到影响 UI 灵敏度
- 图标可读性下降（网速文字不得挤压电池环/Wi-Fi/音量的绘制空间）

## 约束

- **本地构建链**：无完整 Xcode → SwiftPM 不可用（PlatformPath 错误），本地一律 `swiftc` 直编 + 手工组装 .app（见基线脚本）；CI 上可用 SwiftPM
- **SDK**：本地 macOS 13 SDK（新 API 必须 `#available` 包裹且 13 SDK 无符号时需降级实现）；CI 用最新 Xcode 可编 12 floor
- **零依赖**：不引入第三方库（上游哲学：`Package.swift` 无 dependencies）
- **语言**：所有新 UI 文案走现有 `tr()`（英/简中双份）
- **存储**：新设置全部 `@AppStorage`/UserDefaults，沿用现有 key 风格

## 方案取舍（大结构决策）

### 分发方式
- ✅ **universal 单包 + CI 自动 Release**：一个 dmg 双 arch，GitHub Actions 在 macos runner 上 `swift build --arch x86_64 --arch arm64`（或两次构建 lipo），打 tag 触发。fork 版本号从 0.3.0 起
- ✗ 分 arch 两个 dmg：用户要选择，容易装错
- ✗ Homebrew cask：需要稳定的直链与版本管理，放后续

### macOS 下限
- ✅ **降到 12**：登录自启在 13+ 用 `SMAppService`，12 用 legacy `SMLoginItemSetEnabled` + 内嵌 helper 可执行文件（`Contents/Library/LoginItems/`），`#available(macOS 13,*)` 分流
- ✗ 停在 13：放弃 2015 前后停更 Monterey 的 Intel 机型
- ✗ 降到 11 Big Sur：`NSScreen.safeAreaInsets` / `auxiliaryTopLeftArea` 均为 12+，Island 逻辑依赖它们，成本过高
- ⚠️ 风险标注：本机只有 13.7，legacy helper 路径**编译级验证+代码评审**，真机 12 无法实测；如实现中证明 helper 不可靠，回退方案 = 保持 13 下限并在 Release 说明（此为唯一允许的降级）

### 温度来源
- ✅ **SMC user client 直读**（开源成熟做法，~100 行 Swift，无需权限）：CPU 温度探测候选键（Intel: TC0P/TC0D/PECI；Apple Silicon: pACC MTR/Tp01 系列），首个命中者生效；风扇 F0Ac
- ✗ IOKit 热区 API（无公开逐核温度）✗ IOReport（私有框架）

### 网速呈现
- ✅ 图标旁文字带（G4）+ 面板走势图（G8）+ Island 药丸保留：三种并存，用户自选
- ✗ 独立第二个菜单栏图标：违背上游"一个图标"哲学

## 功能设计

### P0 基线
- `scripts/build-app.sh`：swiftc 直编（ Sources/LuckyBar/*.swift ）→ 组装 .app（Resources: AppIcon.icns + *.lproj；Info.plist）→ `codesign --force --sign -`；`--universal` 用两条 per-arch 构建（`swiftc -target x86_64-apple-macos13` + `-target arm64-apple-macos13`）再 `lipo` 合并（builder check 实测可行，全量编译 ~28s；Swift 5.8.1 CLT **不接受** `-arch x86_64 -arch arm64` 多值参数）。上游 `build.sh`（调用 swift build）在本机不可用，保留不动以维持上游 parity
- Bundle ID 从 `local.luckybar` 改为 `com.codepoetica.luckybar`（login helper 需要正式 id；UserDefaults 会重置，fork 首发可接受）
- 提交已有的两个 CLT 兼容补丁（已在分支首提交 470cdc9）

### P1 CI (G1)
- `.github/workflows/release.yml`：on push tag `v*` → macos runner → SwiftPM universal 构建（`swift build -c release --arch x86_64 --arch arm64`）→ 沿用上游 `package.sh` 打 dmg（命名 `LuckyBar-universal-<ver>.dmg`）→ `softprops/action-gh-release` 或 gh CLI 附加到 Release
- **版本 ritual**：Info.plist 的 `CFBundleShortVersionString` 是唯一事实源——发版提交手动 bump，tag `vX.Y.Z` 必须与之一致，CI 断言相等否则 fail loudly；Release 只由 CI 发布（无 prerelease，保证 `releases/latest` 语义）
- DMG 内附简短 README（Intel 用户首次打开需 System Settings → Privacy & Security → Open Anyway）

### A1 桌面圆环 (G3)
- 新设置 `desktopRingMode`：`disk`（默认）| `cpu` | `off`
- `StatusIcon.drawBattery` 泛化为 `drawRing(fraction:color:)`；无 battery 时按模式取 `snapshot.storage.fraction` / `snapshot.cpu`；阈值配色与面板 UsageRow 一致（≥0.75 橙、≥0.9 红）；不画 power-gap/百分比/bolt（无电池语义）
- 桌面机判定 = `snapshot.battery == nil`（Battery 读取在桌面机返回 nil，已有行为）；disk 模式需要 storage 数据——`SystemMonitor` 的 storage 读取从「仅面板打开」放宽为「面板打开或 desktopRingMode != off」（仍 30 秒缓存，builder check 确认 staleness 可接受）

### A2 图标网速 (G4)
- `NetworkSpeed` 实例上移到 `AppDelegate` 持有（当前 Island 私有自建），Island 与图标共用同一实例；`menuBarSpeed` 开启或 Island 可见时 `start()`，两者都关时 `stop()`
- `StatusIcon.image` 新增可选网速文字带：等宽数字 9pt，`↓43K ↑3.3M`（复用 `IslandView.shortFormat`），固定预留宽度（防抖动），排在 ActivityMeter 条之外的最右
- Customize 增加「菜单栏网速」开关；`menuBarSpeed` 默认 **off**（不改变现有 Apple silicon 用户的图标，反目标约束）；面板新增行（网络/麦克风）默认 on，对齐现有 `showMemory`/`showStorage`/`showCPU`

### A3 温度/风扇 (G5)
- 新文件 `SMCTemperature.swift`：IOKit `AppleSMC` user client 封装；`cpuTemp` / `gpuTemp` / `fanRPM` 三个只读值，5 秒缓存；键探测失败返回 nil（面板显示「—」）
- 面板在 CPU 行下新增一行：CPU/GPU 温度 + 风扇转速；CPU ≥ 85°C 时该行数值变红

### B1 Top 进程 (G6)
- **作用域（builder check 实证后定稿）：仅当前用户进程**。无 entitlement 的 ad-hoc 应用读 root/其他用户进程的 `PROC_PIDTASKINFO` 一律 EPERM（launchd/WindowServer 实测）；`ps`/`top` 能看全靠 Apple 签发的 `com.apple.system-task-ports.read`。按约束（零依赖、不拖慢轮询）否掉「`top -l 2` 子进程解析」与「特权 helper」两条替代路。面板标签写明「当前用户进程」，避免"看起来坏掉了"；原「排除 WindowServer 噪声」条目作废（读不到即无需排除）
- `SystemMonitor`：仅面板打开时采样 `proc_listallpids` + `proc_pidinfo`（task ticks delta 计 CPU%、phys_footprint 记内存），快照新增 `topProcesses: [(name, cpu, mem)]` 取 CPU 前 3
- 面板：CPU 行下方紧凑列表（进程名 + CPU% + 内存）

### B2 多卷磁盘 (G7)
- 快照新增 `volumes: [VolumeUsage]`：`FileManager.mountedVolumeURLs` 过滤（跳过系统隐藏卷、Time Machine 备份快照卷），根卷置首，外置/可弹出卷随后；面板打开时读取，30 秒缓存（沿用 `lastStorageRead` 模式）
- 面板：储存空间区块改为每卷一行，行样式沿用 UsageRow

### B3 网络行 (G8)
- `NetworkSpeed` 增加 60 点环形采样缓冲；面板新增「网络」行（在 CPU 行区组内，受 `showNetwork` 开关控制）：当前 ↓/↑ 数值 + SwiftUI `Path` 迷你走势图（下行速率，60 秒）

### B4 麦克风 (G9)
- `AudioVolume` 泛化支持 input scope：默认输入设备的音量与静音；快照新增 `mic` 字段
- 面板：音量行下新增麦克风行（图标/滑杆/静音按钮，样式与输出行一致）；输入设备存在但无软件音量控件时，文案对齐输出行的「无法调节音量」；无输入设备时显示「—」

### C1 检查更新 (G10)
- `UpdateChecker.swift`：启动时（UserDefaults 节流，7 天一次）+ Customize 菜单「检查更新」手动触发；探测 `github.com/codepoetica/LuckyBar/releases/latest` 的 302 `Location` 尾段取 tag（builder check 实证：本机出口 IP 对 api.github.com 长期 403 限流，302 探测不受限）；404/无 Release = 「无更新」（fork 当前零 Release）；版本比较**数值感知**（0.10.0 > 0.9.0）；请求失败静默；有新版 → 面板 footer 上方一行提示 + 点击打开 Releases 页

### C2 刷新频率 (G11)
- `refreshInterval`：1 | 2 | 5 秒（默认 2），Customize Picker；SystemMonitor 重建 timer；Island 网速采样独立保持 1 秒

### C3 无 Wi-Fi 网卡 (G12)
- `WiFi` 枚举新增 `noDevice`（判定 = `CWWiFiClient.shared().interface() == nil`）；图标中央不绘制 Wi-Fi；面板 Wi-Fi 区显示「无 Wi-Fi 设备」替代控件

### P3 macOS 12 下限 (G2)
- `LSMinimumSystemVersion` 12.0；`Package.swift` platforms `.macOS(.v12)`
- 登录自启分流：13+ 保持 `SMAppService`；12 走 `SMLoginItemSetEnabled` + helper **.app bundle**（`Contents/Library/LoginItems/com.codepoetica.luckybar.helper.app`，自带 Info.plist：CFBundleIdentifier 同 `SMLoginItemSetEnabled` 参数、LSUIElement；universal、ad-hoc 签名；职责仅「app 未运行则拉起」——launchd 只拉 bundle，裸 Mach-O 不会被启动）；构建脚本与 CI 同步产出 helper；**回退条款仅在 helper 实证不可靠时触发**（保持 13 下限并在 Release 说明）
- **12 下限 shim 清单（builder check 实测，除 SMAppService 外还有）**：`NSHostingView/NSHostingController.sizingOptions`（Island.swift:86、main.swift:135）需 `#available(macOS 13,*)` 分流或降级为手动 sizing；`safeAreaInsets`/`auxiliaryTop*`/`foregroundStyle`/`monospacedDigit` 均 12+ 无需处理
- 上线前无法真机验证 12 的风险见「方案取舍」的回退条款

## 留给实现者的决定

- SMC 候选键的具体探测顺序与 Intel/AS 键位表；Top 进程的噪声过滤名单；sparkline 视觉细节（颜色/填充）；`tr()` 具体文案；CI action 的具体选型；helper 的 launchd 细节
- 实现顺序建议：P0 → P1 → A1 → A2 → A3 → B3 → B2 → B1 → B4 → C2 → C3 → C1 → P3（每个功能独立 commit，可用 `--preview` 快速验证图标改动）

## 验证方式

1. 本地 `scripts/build-app.sh` 构建 x86_64 → iMac 实跑，逐功能人工核对
2. 图标改动用 `LuckyBar --preview <dir>` 渲染样张（含无电池合成快照）对比
3. CI：打 tag → workflow 绿 → Release 附件 dmg 可下载
4. 回归：预览样张核对有电池机型图标与上游一致；Apple silicon 路径代码评审保证
5. macOS 12：编译通过 + helper 逻辑评审（真机验证标记为「待反馈」）
