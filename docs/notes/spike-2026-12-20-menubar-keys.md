# Spike：defaults 键矩阵 + 控制中心 AX 树（2026-12-20，iMac18,3 / 13.7.8 Intel）

## 一、defaults 隐藏键矩阵（com.apple.controlcenter，-currentHost，"NSStatusItem Visible <key>"）

| 键 | 图标基线可见 | -int 0 | -bool false | 变体键名 | 结论 |
|----|------------|--------|-------------|---------|------|
| Siri | ✓（SystemUIServer） | ✅ 消失 | — | — | **有效**（唯一实测确认） |
| WiFi | ✓ | ❌ | ❌ | Wi-Fi / Now Playing / 无 -currentHost 均无效 | **无效** |
| NowPlaying | ✓ | ❌ | ❌ | "Now Playing" 均无效 | **无效** |
| Spotlight | ✓（独立进程） | ❌ | ❌ | -bool / -global 均无效 | **无效** |
| Sound / Battery / Bluetooth / TimeMachine | ✗（基线不可见） | "消失"为假阳性 | — | — | **无法验证** |

结论：defaults 通道在本 OS 构建上只有 Siri 可验证有效，WiFi/NowPlaying/Spotlight 全变体无效。
**裁定：G1 一键收敛改由 AX 停放机制统一实现（含系统图标），defaults 矩阵仅作记录不再用于产品。**
代价：藏系统图标也需要辅助功能权限（本机已授，引导流程已有）。

## 二、控制中心 AX 树（G5 锚点 + 选择器）

- 开面板：AXPress 控制中心主图标（menu bar item，description 含"控制中心"，按描述遍历定位——按名称索引不到）
- 面板窗口：window 1 > group 1 为磁贴区，磁贴为无 title/help 的 checkbox/button
- **稳定锚点 = AXIdentifier**（与系统语言无关）：
  `controlcenter-wifi` / `controlcenter-focus-modes` / `controlcenter-bluetooth` / `controlcenter-airdrop` / `controlcenter-stagemanager` / `controlcenter-screen-mirroring` / `controlcenter-display-<屏名>` / `controlcenter-volume` / `controlcenter-volume-slider` / `controlcenter-airplay`
- **专注磁贴**：`AXIdentifier == "controlcenter-focus-modes"`，checkbox，`value` 0/1 即开/关（状态可读！），AXPress 切换
- 面板开关状态需重试（点击可切换开关态）：开→检查 window 存在→无则再点，最多 3 次

## 三、G5 锚点确认

控制中心主图标 AXPress 成功打开面板 ✓，专注磁贴经 AXIdentifier 定位成功 ✓（状态读取 + 按压路径均为原生 AX，无私有框架）。
