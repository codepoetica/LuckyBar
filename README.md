<img src="Design/luckybar-app-icon-1024.png" width="112" alt="LuckyBar icon">

# LuckyBar

**English** | [简体中文](README.zh-CN.md)

One menu bar icon for battery (ring), Wi-Fi (center) and volume (four dots).
Click it for memory, storage, CPU, Wi-Fi, battery and volume.

## This fork (codepoetica)

Adds Intel support (universal builds, macOS 12+), a desktop-friendly menu bar ring
(disk/CPU instead of battery), menu-bar network speed text, CPU/GPU temperature and
fan speed, top processes, per-volume storage, a network sparkline, microphone
controls and an update check. Grab a universal dmg from
[Releases](https://github.com/codepoetica/LuckyBar/releases) — same install steps as below.
Build it yourself with `scripts/build-app.sh --universal` (needs only the Xcode Command
Line Tools, works on Intel).

## Install (upstream)

Needs a Mac with Apple silicon and macOS 13 or later. It has only been tested on macOS 27.

1. Download `LuckyBar-<version>.dmg` from the [Releases page](https://github.com/KirinAu/LuckyBar/releases), open it, and drag LuckyBar to Applications.
2. Open it. This build is not notarized by Apple, so macOS blocks the first launch.
3. Go to System Settings > Privacy & Security and click **Open Anyway** next to LuckyBar.

You can also build it yourself, which avoids that warning.

## Build

- Build: `./build.sh` (needs only the Xcode Command Line Tools)
- Run: `open build/LuckyBar.app`
- Package as a disk image: `./package.sh`
- Draw sample icons and the panel to PNG: `build/LuckyBar.app/Contents/MacOS/LuckyBar --preview <folder>`

## The icon

- **Ring:** battery level. Green on external power, yellow in Low Power Mode, red at 20% or below.
- **Top of the ring:** a bolt while charging, a plug when connected but not charging, the percentage on battery power.
- **Center:** Wi-Fi signal. When Bluetooth headphones connect, their symbol appears here in blue for about two seconds.
- **Dots:** volume.
- **Bars beside the icon:** CPU (left) and memory (right). The memory bar turns orange or red when macOS reports
  memory pressure. Change them with Customize > Activity Bars.

## The panel

- **Wi-Fi:** click the row to list nearby networks and switch. macOS asks for Location permission to show network
  names. Passwords you choose to remember are kept in your login keychain ("LuckyBar Wi-Fi"); otherwise they are
  only passed to macOS.
- **Bluetooth:** lists paired and recent devices, their connection state and available battery levels. Connect or
  disconnect a device, or switch Bluetooth power (with confirmation before turning it off). Bluetooth permission is requested only when this section first appears.
- **Now Playing:** shows the current track with play/pause, previous and next controls.
- **Brightness and Focus:** adjust the built-in display on supported Intel Macs and read or toggle Focus through Control Center. Focus requires Accessibility permission.
- **Status Bar Manager:** enable it in Customize to park system and third-party status items off screen, restore them
  individually or all at once, and reapply your hidden items at launch, when the panel opens, and when apps launch or quit. This requires Accessibility permission; hidden items can always be recovered with Restore All or by restarting macOS.
- **Volume:** the arrow lists sound outputs to switch between.
- **Customize:** choose panel sections, language (same as system, English or Simplified Chinese) and Open at Login.

## Network speed

Black strips beside or below the notch show live download and upload speed. K and M mean KB/s and MB/s. Clicks pass
through them, and they hide while an app is in full screen. Move or hide them with Customize > Network Speed.

## Credits

Inspired by the iPhone Duo's combined status bar icon. The icon design also draws on
[Status Trio](https://github.com/lingyired/status-trio), an open source app with the same idea; the code is written from scratch.
Logo files are in `Design/`; rebuild them with `python3 Design/build_logo.py` (needs Google Chrome).

## License

[MIT](LICENSE)
