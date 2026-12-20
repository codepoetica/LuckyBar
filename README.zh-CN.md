<img src="Design/luckybar-app-icon-1024.png" width="112" alt="LuckyBar 图标">

# LuckyBar

[English](README.md) | **简体中文**

一个菜单栏图标，同时显示电池（圆环）、Wi-Fi（中间）和音量（四个点）。
点击它可以查看内存、储存空间、CPU、Wi-Fi、电池和音量。

## 安装

需要 Apple 芯片的 Mac 和 macOS 13 或更高版本。目前只在 macOS 27 上测试过。

1. 在 [Releases 页面](https://github.com/KirinAu/LuckyBar/releases)下载 `LuckyBar-<版本号>.dmg`，打开后把 LuckyBar 拖到“应用程序”（Applications）文件夹。
2. 打开它。这个版本没有经过 Apple 公证，所以第一次打开会被 macOS 拦下。
3. 前往“系统设置”>“隐私与安全性”，点击 LuckyBar 旁边的**仍要打开**。

也可以自己构建，这样不会出现上面的提示。

## 构建

- 构建：`./build.sh`（只需要 Xcode 命令行工具）
- 运行：`open build/LuckyBar.app`
- 打包成 dmg：`./package.sh`
- 把示例图标和面板导出为 PNG：`build/LuckyBar.app/Contents/MacOS/LuckyBar --preview <文件夹>`

## 图标

- **圆环：** 电池电量。接通电源时为绿色，低电量模式时为黄色，电量不高于 20% 时为红色。
- **圆环顶部：** 充电时显示闪电，接通电源但未充电时显示插头，使用电池时显示电量百分比。
- **中间：** Wi-Fi 信号。蓝牙耳机连接时，这里会显示约两秒的蓝色耳机图标。
- **四个点：** 音量。
- **图标旁的竖条：** CPU（左）和内存（右）。macOS 报告内存压力时，内存条会变成橙色或红色。
  可以在“自定”>“活动条”中更改。

## 面板

- **Wi-Fi：** 点击这一行可以列出附近的网络并切换。macOS 需要定位权限才能显示网络名称。
  你选择记住的密码保存在登录钥匙串中（“LuckyBar Wi-Fi”）；不记住的密码只会交给 macOS。
- **蓝牙：** 显示已配对和最近使用的设备、连接状态及可读取的电量，可连接、断开或开关蓝牙电源（关闭前需要确认）。此区块首次出现时才请求蓝牙权限。
- **正在播放：** 显示当前曲目，支持播放/暂停、上一首和下一首。
- **亮度与专注：** 在支持的 Intel Mac 内建显示器上调节亮度，并通过控制中心读取或切换专注模式；专注功能需要辅助功能权限。
- **说明：** 不支持隐藏其他应用的菜单栏图标（Bartender 式）。macOS 13 的公开 API 无法可靠移动或隐藏其他进程的状态栏图标，早期实验性版本中的该功能已在 0.4.1 移除。
- **音量：** 点击箭头可以切换声音输出设备。
- **自定：** 选择面板显示的内容、语言（跟随系统、English 或简体中文），以及是否登录时打开。

## 网速

刘海两侧或下方的黑色区域会显示实时下载和上传速度。K 和 M 分别表示 KB/s 和 MB/s。
它不会挡住鼠标点击，有 App 全屏时会自动隐藏。可以在“自定”>“网速”中更改位置或关闭。

## 致谢

灵感来自 iPhone Duo 的合并状态栏图标。图标设计也参考了同类开源项目
[Status Trio](https://github.com/lingyired/status-trio)，代码为重新编写。
Logo 文件在 `Design/` 中，可以用 `python3 Design/build_logo.py` 重新生成（需要 Google Chrome）。

## 许可证

[MIT](LICENSE)
