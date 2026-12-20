# 真实窗口重排序隐藏 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 用已截图验证的真实窗口重排序 + 自有扩展状态项，替换 v0.4.0 无效的 AXPosition 隐藏，提供可逆的逐项/批量隐藏与恢复。

**Architecture:** `CGWindowList` 提供真实状态项窗口；`StatusItemMover` 负责 Command 拖动，`StatusItemExpander` 负责 24pt↔10000pt 收缩/扩展，`StatusbarManager` 在单一串行队列中协调严格分区、持久化和重放。隐藏期间启动现有 LoginHelper 的 watchdog，父进程消失时以 `--restore-status-items` 唤起主程序恢复。

**Tech Stack:** Swift 5.8.1 / AppKit / SwiftUI / CoreGraphics CGWindowList & CGEvent / UserDefaults(Codable) / 现有 LoginHelper

**Spec:** `docs/superpowers/specs/2026-12-20-window-reordering-design.md`（含用户确认的 Builder Check 4 项决议）

## Global Constraints

- 零第三方依赖；macOS 12+；本地 swiftc 与 CI SwiftPM 双路径；新 UI 文案全部 `tr("english", "中文")`。
- 禁止恢复 AXPosition 隐藏；禁止只用 AX/frame 或事件返回值宣称视觉成功，真实验收必须查看菜单栏截图。
- 严格分区：隐藏项全在扩展项左侧、未隐藏项全在右侧；允许重排未选项，但必须保持可见及相对顺序，失败回滚。
- 恢复先收缩扩展项，再恢复相对顺序；恢复失败保留记录，进程退出不能遗留不可恢复图标。
- 尊重用户手动布局：外部变化取消当前重放并更新基线；隐藏项被手动移回可见区视为恢复。
- 默认保留时钟与控制中心锚点；单独隐藏控制中心时禁用 Focus 并提示。
- 所有拖动、扩展、恢复、重放串行；用户操作取消未完成重放；歧义项跳过并显示，不取第一个。
- 旧 `parkedStatusItems` 不跨机制重放；新持久化键为 `hiddenStatusItemsV2`。
- commit 使用 conventional 前缀并附 `Co-Authored-By: Claude Code <noreply@anthropic.com>`。

## Review Focus

1. **任意子集与未选项混排** → 严格分区且未选项保持可见/相对顺序。Pinned: Task 3 `PartitionPlanner` 单测 + Task 7 三图标视觉验收。
2. **LuckyBar 被强制终止** → 扩展状态不得困住图标。Pinned: Task 6 watchdog 单测与父进程终止实测。
3. **用户手动改变布局** → 取消重放、更新基线，不反复抢回。Pinned: Task 4 `noteExternalLayoutChange` 单测。
4. **同名/空标题、windowID 变化或歧义** → 不误动其他项目。Pinned: Task 1 匹配单测 + Task 4 歧义持久化单测。
5. **辅助功能未授权或用户正在拖拽** → 不发事件并显示引导/忙碌态。Pinned: Task 2 权限与输入守卫单测。

---

### Task 1: 真实 CGWindowList 模型与身份匹配

**Files:**
- Create: `Sources/LuckyBar/StatusWindow.swift`
- Create: `Sources/LuckyBar/AXTraversal.swift`（Focus 仍需要的 AXExtrasMenuBar 读取工具）
- Modify: `Sources/LuckyBar/FocusController.swift`（改引用 `AXTraversal`，不依赖旧 ParkedItems）
- Test: `Tests/Tests.swift`, `Tests/main.swift`

**Interfaces:**
- Produces:
  - `struct StatusWindowKey: Codable, Hashable { ownerBundleID: String; title: String; occurrence: Int }`
  - `struct StatusWindow: Equatable, Identifiable { windowID: CGWindowID; ownerPID: pid_t; key: StatusWindowKey; frame: CGRect; var id: CGWindowID { windowID } }`
  - `enum StatusWindowStore { static func parse(_ raw: [[String: Any]], selfPID: pid_t, bundleID: (pid_t) -> String?) -> [StatusWindow]; static func match(_ key: StatusWindowKey, in items: [StatusWindow]) -> StatusWindow? }`
  - `enum AXTraversal { static let menuBarAttribute = "AXExtrasMenuBar"; static func menuBars(from: CFTypeRef?) -> [AXUIElement] }`
- `parse` 只收 `kCGStatusWindowLevel`，排除 selfPID；按 frame.minX 为同 owner/title 分配 occurrence；`match` 必须唯一，重复 occurrence 返回 nil。CGWindowList 的内部标题与 AX 标识分开处理：控制中心主图标为 `BentoBox`、时钟为 `Clock`，不受系统显示语言影响。

- [ ] **Step 1: 写失败测试**

```swift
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
```

- [ ] **Step 2: 跑 `Tests/run_tests.sh`，确认因 StatusWindowStore 不存在而失败。**
- [ ] **Step 3: 实现 CGWindowList 字典解析、真实枚举和唯一匹配；FocusController 改用 AXTraversal。**
- [ ] **Step 4: 跑 `Tests/run_tests.sh` 全绿；`scripts/build-app.sh` 通过。**
- [ ] **Step 5: Commit** `feat: enumerate real status item windows`

### Task 2: 可逆 Command 拖动与输入守卫

**Files:**
- Create: `Sources/LuckyBar/StatusItemMover.swift`
- Test: `Tests/Tests.swift`, `Tests/main.swift`

**Interfaces:**
- Consumes: Task 1 `StatusWindow`。
- Produces:
  - `enum MoveDestination { case leftOf(StatusWindow); case rightOf(StatusWindow); case point(CGPoint) }`
  - `enum MoveError: Error { case permissionDenied, userInputActive, timeout, verificationFailed }`
  - `struct StatusMoveEvent { static func make(type: CGEventType, location: CGPoint, target: StatusWindow, sourcePID: pid_t) -> CGEvent? }`
  - `final class StatusItemMover { init(axTrusted: @escaping () -> Bool = ..., inputActive: @escaping () -> Bool = ..., post: ..., frameReader: ...); func move(_ item: StatusWindow, to destination: MoveDestination) throws }`
- down 使用目标 windowID/PID、`CGPoint(x: 20000, y: 20000)`、`.maskCommand`；up 使用目标位置，字段含 `.mouseEventWindowUnderMousePointer`、`.mouseEventWindowUnderMousePointerThatCanHandleThisEvent`、raw `0x33`。默认投递为 `postToPid` + `.cgSessionEventTap`，最多 3 次，失败发回退事件。

- [ ] **Step 1: 写失败测试**：事件 flags/字段精确断言；`axTrusted=false` 返回 `.permissionDenied`；`inputActive=true` 返回 `.userInputActive`；首次 frame 验证失败时调用回退且不写成功记录。
- [ ] **Step 2: 跑测试确认失败。**
- [ ] **Step 3: 实现事件构造、输入守卫、postToPid+session、frame 验证和回退。**
- [ ] **Step 4: 单测全绿；本机微信执行原位置记录→左移→反向恢复，保存并查看前后截图，确认可见状态恢复。**
- [ ] **Step 5: Commit** `feat: move status items with reversible drag events`

### Task 3: 严格分区规划与自有扩展状态项

**Files:**
- Create: `Sources/LuckyBar/StatusItemExpander.swift`
- Test: `Tests/Tests.swift`, `Tests/main.swift`

**Interfaces:**
- Consumes: Task 1 `StatusWindow`、Task 2 `MoveDestination`。
- Produces:
  - `struct PartitionPlan { var moves: [(item: StatusWindow, destination: MoveDestination)] }`
  - `enum PartitionPlanner { static func plan(selected: [StatusWindow], all: [StatusWindow], expander: StatusWindow) -> PartitionPlan? }`
  - `final class StatusItemExpander { static let expandedLength: CGFloat = 10000; func prepare() throws -> StatusWindow; func expand(); func shrink(); deinit }`
- 规划不变量：selected 全在 expander 左、未选全在 expander 右、未选相对顺序不变；无法满足返回 nil。`prepare` 用 autosaveName `LuckyBarStatusExpander` 创建约 24pt 自有项并返回真实窗口；`deinit` 必须 shrink。

- [ ] **Step 1: 写失败测试**：混排三图标时 selected 全部分配左侧目的地、未选保持原相对顺序；冲突输入返回 nil；长度常量为 10000。
- [ ] **Step 2: 跑测试确认失败。**
- [ ] **Step 3: 实现 PartitionPlanner 与 NSStatusItem 扩展/收缩，隔离 Preferred Position 偏好键。**
- [ ] **Step 4: 单测全绿；微信左移到 expander 后扩展，截图确认消失；收缩后截图确认重新可见。**
- [ ] **Step 5: Commit** `feat: hide reordered items with expanding status item`

### Task 4: 串行协调器、持久化与手动布局冲突

**Files:**
- Create: `Sources/LuckyBar/StatusbarCoordinator.swift`（`StatusbarManager` 新实现）
- Modify: `Sources/LuckyBar/StatusbarSection.swift`（保留视图，删除 AX 模型）
- Modify: `Sources/LuckyBar/main.swift`（启动/面板/工作区通知统一调用新 manager）
- Test: `Tests/Tests.swift`, `Tests/main.swift`

**Interfaces:**
- Consumes: Task 1–3 的 store/mover/expander/planner。
- Produces:
  - `struct HiddenStatusItemRecord: Codable, Equatable { key: StatusWindowKey; leftNeighbor: StatusWindowKey?; rightNeighbor: StatusWindowKey?; originalFrame: CGRect; hiddenAt: Date }`
  - `final class StatusbarManager: ObservableObject { @Published private(set) var items: [StatusWindow]; @Published private(set) var hiddenRecords: [HiddenStatusItemRecord]; @Published private(set) var errorMessage: String?; @Published private(set) var ambiguousKeys: Set<StatusWindowKey>; @Published private(set) var controlCenterHidden: Bool; func refresh(); func toggle(_: StatusWindow); func collapseAll(); func restoreAll(); func requestReplay(); func noteExternalLayoutChange() }`
- 持久化 `hiddenStatusItemsV2`；初始化删除旧 `parkedStatusItems` 且不重放。隐藏记录仅在真实验证后写入；恢复先 shrink，失败记录保留。所有操作同一 queue，restore 取消 replay。

- [ ] **Step 1: 写失败测试**：恢复失败保留 V2 记录；长扫描中 restore 取消 replay；`noteExternalLayoutChange` 更新基线；手动出现的隐藏项移除记录；重复 key 进入 ambiguousKeys。
- [ ] **Step 2: 跑测试确认失败。**
- [ ] **Step 3: 实现串行协调器、Codable 迁移、严格分区执行、恢复优先收缩及冲突处理。**
- [ ] **Step 4: 全量单测全绿；真实微信逐项隐藏/恢复后 V2 记录与可见状态一致。**
- [ ] **Step 5: Commit** `feat: coordinate reversible status item layout`

### Task 5: 面板迁移、系统项边界与旧 AX 删除

**Files:**
- Modify: `Sources/LuckyBar/StatusbarSection.swift`（新 key 列表、歧义/错误/系统徽章）
- Modify: `Sources/LuckyBar/PanelView.swift`（`controlCenterHidden` 时禁用 Focus 并提示）
- Modify: `Sources/LuckyBar/Preview.swift`
- Delete: `Sources/LuckyBar/ParkedItems.swift`
- Test: `Tests/Tests.swift`, `Tests/main.swift`

**Interfaces:**
- Consumes: Task 4 manager 的全部 Published 状态。
- 默认 `collapseAll` 排除 `ownerBundleID == "com.apple.controlcenter" && title == "Clock"` 的时钟与 `title == "BentoBox"` 的控制中心；单独隐藏控制中心将 `controlCenterHidden=true`，Focus 行禁用并显示 `tr("Restore Control Center to use Focus", "恢复控制中心后可使用专注")`。
- `AXTraversal` 保留给 Focus；不得残留 `StatusbarAxEmitter`、`ParkedRecord` 或 AXPosition 写入。

- [ ] **Step 1: 写失败测试**：默认排除时钟/控制中心；`controlCenterHidden` 驱动 Focus disabled；旧持久化键不加载。
- [ ] **Step 2: 跑测试确认失败。**
- [ ] **Step 3: 完成 UI 迁移并删除旧 AX 文件及对应旧 AX 单测；更新 Preview 新模型样张。**
- [ ] **Step 4: `Tests/run_tests.sh` 全绿；`rg 'StatusbarAxEmitter|AXPosition|ParkedRecord' Sources` 无结果；构建通过。**
- [ ] **Step 5: Commit** `feat: integrate real status window manager`

### Task 6: 隐藏期间 watchdog 与退出恢复

**Files:**
- Create: `Sources/LoginHelper/Watchdog.swift`
- Modify: `Sources/LoginHelper/main.swift`
- Create: `Sources/LuckyBar/StatusItemWatchdog.swift`
- Modify: `Sources/LuckyBar/main.swift`（`--restore-status-items` 启动路径；隐藏状态启停 watchdog）
- Modify: `Tests/run_tests.sh`（额外编译 `Sources/LoginHelper/Watchdog.swift`，不含 helper main）
- Modify: `scripts/build-app.sh`（`compileHelper` 编译 `Sources/LoginHelper` 下全部 `.swift`）
- Test: `Tests/Tests.swift`, `Tests/main.swift`

**Interfaces:**
- `enum WatchdogAction { static func parse(_ arguments: [String]) -> WatchdogAction? }`，支持 `--watchdog <parentPID>` 与正常登录启动两种路径。
- `final class StatusItemWatchdog { func start(parentPID: pid_t) throws; func stop() }`：调用已嵌入的 `Contents/Library/LoginItems/com.codepoetica.luckybar.helper.app`。
- helper 每秒检查父进程；父进程消失时 `open -g /Applications/LuckyBar.app --args --restore-status-items`（开发构建使用 Bundle.main 对应 URL）并退出。主程序恢复完成后，若带该参数则退出；启动时禁止先重放隐藏清单。

- [ ] **Step 1: 写失败测试**：参数解析、父进程存活不动作、父进程消失触发 restore、正常登录行为不回归。
- [ ] **Step 2: 跑测试确认失败。**
- [ ] **Step 3: 实现 watchdog 启停、helper 监测与主程序恢复启动路径。**
- [ ] **Step 4: 单测全绿；隐藏微信后强制终止 LuckyBar，截图确认图标恢复；随后正常启动无重复恢复/隐藏循环。**
- [ ] **Step 5: Commit** `feat: restore status items after parent termination`

### Task 7: 批量视觉验收、文档与 v0.4.1

**Files:**
- Modify: `README.md`, `README.zh-CN.md`
- Modify: `Support/Info.plist`（0.4.0 → 0.4.1，CFBundleVersion 8）
- Create: `docs/notes/2026-12-20-window-reordering-validation.md`（真实截图与结果清单）
- Test: `Tests/Tests.swift`, `Tests/main.swift`

- [ ] **Step 1: 全量单测与静态检查**：`Tests/run_tests.sh` 全绿；`git diff --check`；无 AXPosition 残留。
- [ ] **Step 2: 构建与样张**：`scripts/build-app.sh --universal` 并 `lipo -info` 验证双架构；渲染 `panel.png`/`features.png`；CI SwiftPM 命令若受本机 PlatformPath 限制则明确记录，不能声称已验证。
- [ ] **Step 3: 视觉巡检**：至少三个第三方图标逐项/全部隐藏和恢复；未选项、时钟、LuckyBar 不错位；查看并保存真实截图。辅助功能拒绝、用户拖拽中、目标消失均显示对应状态。
- [ ] **Step 4: 生命周期巡检**：第三方应用重启、LuckyBar 重启、正常退出和强制终止；控制中心隐藏时 Focus 禁用、恢复后可用。多显示器/其他 macOS 版本未测则明确写入文档。
- [ ] **Step 5: 更新文档与版本，Commit** `chore: release 0.4.1`。**推送、打 tag、Release 和分支合流必须先获得用户确认。**
