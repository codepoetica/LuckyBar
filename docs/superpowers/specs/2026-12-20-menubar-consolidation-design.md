# 状态栏收敛（Menu Bar Consolidation）— 设计文档

日期：2026-12-20 · 分支：将基于 `main`（v0.3.1 之后）新开迭代分支 · 前置：v0.3.1 终审修复已发布

## 背景与意图

状态栏图标太多。LuckyBar 的设计初衷就是聚合（电池环/Wi-Fi/音量点），目标是让**状态栏收敛到只留 LuckyBar 一个图标 + 时钟**：系统控制中心系图标一键隐藏，功能吸收进面板；第三方 App 图标按 Bartender 的方式藏（用户已拍板）；被藏的任何图标都能一键恢复。

## 目标 / 非目标 / 反目标

**目标**
- G1 一键收敛：`defaults` 隐藏所有控制中心系系统图标（Wi-Fi/声音/蓝牙/专注/正在播放/Siri/Spotlight/Time Machine）+ `killall ControlCenter` 生效，全程可一键恢复
- G2 蓝牙面板区：设备列表（名称/电量/连接状态）、连接、断开、开关蓝牙（IOBluetooth）
- G3 正在播放区：当前曲目 + 播放/暂停/上/下一首（MediaRemote 私有框架，仅 ad-hoc 分发因此可行）
- G4 亮度滑杆：内置显示器亮度（Intel iMac 走 IOKit IODisplaySetFloatParameter 半公开路径）
- G5 专注模式开关：辅助功能 API 自动操作控制中心菜单（不用私有框架；首次使用引导授辅助功能权限）
- G6 第三方图标隐藏（Bartender 方式）：辅助功能权限 + AX 枚举状态栏图标窗口，用户勾选后把窗口停放到屏外；面板里列出已藏项，逐个可恢复
- G7 持久化：隐藏状态落盘，新图标出现时可再次收敛（监听状态栏窗口变化）

**非目标**
- 时钟隐藏（只能调格式，隐藏是 Bartender 私有 hack 的延伸，不做）
- 吸收第三方 App 的**功能**（ToDesk 远控等无公开 API，见边界讨论）
- Bartender 式多级悬浮条/拖拽排序 UI（只做"隐藏 + 面板恢复列表"）
- 公证、Sparkle（延续既有非目标）

**反目标（出现即算失败）**
- 任何被藏图标无法恢复（恢复路径必须永远可达：面板 + 恢复默认按钮）
- 辅助功能权限未授予时功能静默失效（必须显式引导）
- macOS 升级后 AX 机制失效导致图标永久丢失（停放 = 窗口移位，非删除，重启系统即自然恢复）

## 约束

- 延续全部 v0.3.1 约束（零依赖、swiftc 本地构建、tr() 双语、ad-hoc、12+ 下限）
- 辅助功能权限（AXManualAccessibility 风格引导）只在 G5/G6 需要；G1 无需任何权限
- defaults 键在 Ventura Intel 上的有效性必须先 spike 实测（键名历版有变），不可凭文档
- 私有框架（MediaRemote）以手工桥接接头形式使用，不引入第三方库

## 方案取舍（大结构决策）

### 系统图标隐藏
- ✅ `defaults -currentHost write com.apple.controlcenter "NSStatusItem Visible <key>"` + `killall ControlCenter`：无权限要求、官方同款机制（控制中心设置页就是写这些键）
- ✗ AppleScript/UI 脚本点系统设置：更脆弱
- ⚠️ 键名集（Sound/Battery/WiFi/Bluetooth/FocusMode/NowPlaying/Siri/Spotlight/TimeMachine）以 spike 实测为准，文档键名仅作起点

### 蓝牙
- ✅ IOBluetooth（10.x 起标记 deprecated 但功能完整，Intel 上广泛使用）：设备枚举/连接/断开 + `IOBluetoothPreferenceSetControllerPowerState` 开关
- ✗ CoreBluetooth（BLE only，覆盖不了经典设备如鼠标耳机）

### 专注模式
- ✅ AX 自动化控制中心菜单（AXUIElement 点按 + 菜单导航）：无私有框架，代价是辅助功能权限 + 菜单结构变化时需适配
- ✗ 私有 FocusKit/MTPrivateFrameworks：更新即碎，拒绝

### 第三方图标隐藏
- ✅ AX 枚举状态栏 status item 窗口（Ice 开源同款机制）→ 选中项的窗口 AXPosition 移到屏外停车位，恢复 = 移回原位（记录原始坐标）
- ✗ NSStatusBar server 私有 API 操作他人进程（更脆弱）
- 边界：只能"藏/恢复窗口位置"，不能移动图标进 LuckyBar 面板（窗口归属权限制，已与用户讨论确认）

## 功能设计（要点）

- **G1 一键收敛/恢复**：面板新增「状态栏」区（或自定菜单项）：列出每个系统图标的开关（当前可见性从 defaults 读），批量收敛/全部恢复按钮；写完 `killall ControlCenter`
- **G2 蓝牙区**：面板 Wi-Fi 区同款交互——设备行（图标+名称+电量+状态），点击连接/断开；顶部蓝牙电源开关；已连接设备沿用现有 BluetoothAudio 闪烁联动
- **G3 正在播放**：面板行：曲名（截断）+ 播放/暂停 + 上一/下一首按钮；`MRMediaRemoteGetNowPlayingInfo` 轮询 2s 复用主循环； bridging header 增加 MediaRemote 声明
- **G4 亮度滑杆**：声音/亮度同款滑杆行；`IOService` 显示器 IODisplayGet/SetFloatParameter；外置显示器（DDC）不做
- **G5 专注开关**：面板开关行；首次点击 → 检测 AX 权限 → 未授则弹引导（打开系统设置对应页）；切换 = AX 点控制中心专注图标 + 菜单项确认；状态读取同路径（或 NSDistributedNotification "com.apple.controlcenterDidChange"）
- **G6 第三方隐藏**：面板「状态栏」区下半部分：枚举到的第三方图标列表（图标截图 + App 名），复选框隐藏/显示；AX 停放坐标持久化；`NSStatusItemWindowsDidChange` 类通知触发重扫描
- **G7 持久化**：隐藏清单存 UserDefaults；启动时 + 收到状态栏变化通知时重放；「恢复默认」清空清单并复位全部窗口与 defaults

## 本机实测清单（2026-12-20，AX 枚举，iMac18,3 / 13.7.8）

AX 枚举已在用户机器上完整跑通（辅助功能权限已授）——G6 的枚举可行性已实证，剩余风险仅在"写入窗口位置"。

| # | 归属进程 | 图标（AX 描述） | 收敛路径 |
|---|---------|----------------|---------|
| 1 | ControlCenter | 时钟 | AX 停放（时钟即 ControlCenter 窗口，可藏；推翻"时钟藏不掉"初判） |
| 2 | ControlCenter | 控制中心 | AX 停放 或 defaults `NSStatusItem Visible ControlCenter` |
| 3 | ControlCenter | Wi‑Fi | defaults（G1）或 AX 停放 |
| 4 | ControlCenter | 播放中 | defaults（G1）或 AX 停放（功能由 G3 吸收） |
| 5 | SystemUIServer | Siri | 系统设置/AX 停放 |
| 6 | SystemUIServer | 状态菜单（待识别归属） | AX 停放；实现期先读其内容识别 |
| 7 | Spotlight | 搜索 | 系统设置/AX 停放 |
| 8-24 | 第三方 ×17+ | cc-switch、PasteManager、tauri-app、Ghost-Downloader-3、Manico、搜狗拼音(TextInputMenuAgent)、OpenVPN Connect、cloud-drive-ui、Karabiner、WeChat、Qoder、抖音、clash-verge、ToDesk、Multica、短剧播放器、DingTalk | AX 停放（G6），面板逐个开关 |

注：声音/蓝牙/电池/专注图标当前未显示（桌面机无电池；Ventura 蓝牙项默认不挂；声音默认隐藏），G1 的 defaults 键位仍需 spike 以覆盖"用户日后打开"的场景。搜狗拼音可另行评估用 TIS 公开 API 做成面板输入源切换区（可选吸收项，默认不做）。

## 留给实现者的决定

- defaults 键位实测矩阵（spike 产出）、AX 停放坐标算法（如 y = -50 排队）、MediaRemote 桥接写法、蓝牙电量键位（Apple 特有 service characteristic）、控制中心 AX 菜单树适配
- 实现顺序建议：spike → G1 → G2 → G6 → G3 → G4 → G5 → G7（权限类功能放后，先交付零权限部分）

## 验证方式

1. 本机 iMac 实测：一键收敛后截图对比状态栏图标数；恢复后逐一回归
2. defaults 键 spike 矩阵作为 G1 的测试依据
3. AX 类功能（G5/G6）以辅助功能权限授权后的实测为准；未授权时验证引导流程
4. 单测沿用 Tests/ harness：收敛键名矩阵、恢复逻辑、隐藏清单持久化可纯逻辑测试
5. `--preview` 样张：面板新增区（蓝牙/正在播放/亮度/专注/状态栏管理）的静态渲染


## Builder Check 决议（2026-12-20，8 问全部定案，无用户必答题）

| # | 问题 | 决议（我的取舍，批准时可否决） |
|---|------|------------------------------|
| 1 | G1 藏掉专注图标后 G5 的 AX 锚点失效 | G5 锚定**控制中心主图标**（它不在 G1 键名集内，收敛后仍在）→ 进入完整控制中心面板导航专注磁贴；G1 键名集**不含 FocusMode**（专注图标留给 G5 自身机制管理，避免双机制打架） |
| 2 | 蓝牙隐私权限（NSBluetoothAlwaysUsageDescription 缺失会 crash） | 接受新增权限弹窗；**懒触发**——首次展开蓝牙区才枚举（升级后首启不弹）；权限被拒时显式引导行（同 WiFiSection 定位权限模式），不显示"无设备" |
| 3 | G6 图标缩略图需屏幕录制权限 | **不引入第二条 TCC**：第三方图标用 NSWorkspace 的 App 图标（零权限且对第三方精确），系统系图标渲染通用 SF Symbol + 名称 |
| 4 | G6 归属过滤规则 | 只排除 LuckyBar 自身（状态项 + Island 窗口）；其余全部列出并打标（系统/第三方徽章）——包括 com.apple 系（ControlCenter/Siri/输入法菜单），输入法菜单也可停放 |
| 5 | G7 隐藏清单身份标识与重放 | 键 = owner bundle ID + AX 标题 + 停放时坐标快照；同 App 多图标按标题匹配、标题歧义按记录坐标、仍歧义跳过并标记；**自动重放**（Bartender 行为）仅作用于 G6 停放项——G1 的 defaults 键是系统偏好本身，天然持久无需重放，也不会跟用户在系统设置里的手动开启打架 |
| 6 | G5 专注状态读取回退 | 可读时实读；不可读显示"状态未知"灰态但可点；**盲切后立即 AX 复读校正显示**，不引入记忆状态 |
| 7 | 新区块 UI 落位与默认可见性 | 全部放**面板**（NSMenu 放不了图标行和开关行）；面板引入 ScrollView（现 310pt 固宽不滚动，新区块后必须滚）；数据行（蓝牙/正在播放/亮度/专注）沿用"新行默认 on"；**「状态栏管理」区默认 off**（管理面非信息面，自定菜单开） |
| 8 | 蓝牙电源关闭会断键鼠 | 关闭蓝牙电源前加一次确认弹窗（文案提示键鼠可能断连）；设备连接/断开不加确认 |
