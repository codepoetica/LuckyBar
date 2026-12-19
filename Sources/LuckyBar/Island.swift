import AppKit
import SwiftUI

enum IslandPosition: String { case sides, below, off }

/// Extends the notch to show live network speed, on both sides or below. Clicks pass straight through it.
final class Island {
    static let positionKey = "islandPosition"
    /// Narrow on purpose: menu bar icons start right after the notch.
    static let wingWidth: CGFloat = 44
    private static let textHeight: CGFloat = 22

    private let speed: NetworkSpeed
    private var panel: NSPanel?
    private var shownPosition: IslandPosition?
    /// As requested; the window itself rounds to whole points, so its own frame may differ.
    private var shownFrame: NSRect?
    private var observers: [NSObjectProtocol] = []

    /// The speed instance is shared with the menu bar icon (menu-bar speed text); one sampler.
    init(speed: NetworkSpeed) {
        self.speed = speed
        UserDefaults.standard.register(defaults: [Self.positionKey: IslandPosition.sides.rawValue])
        for name in [UserDefaults.didChangeNotification, NSApplication.didChangeScreenParametersNotification,
                     NSApplication.didBecomeActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in
                // Never update right here: AppKit itself changes defaults in the middle of laying out text,
                // and starting another layout inside that one crashes.
                DispatchQueue.main.async { self?.update() }
            })
        }
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] notification in
                guard let self, let panel = self.panel, notification.object as? NSWindow === panel else { return }
                DispatchQueue.main.async { self.restorePanelFrame() }
            })
        }
        // Entering or leaving full screen switches Spaces. Check again once the animation has ended.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.update()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.update() }
        })
        update()
    }

    /// True while a full-screen app covers the display. Full-screen Spaces have no desktop layer,
    /// while ordinary Spaces keep it even behind maximized windows.
    private static func isFullScreen(_ screen: NSScreen) -> Bool {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[CFString: Any]]
        else { return false }
        let display = CGDisplayBounds(id)
        let icons = Int(CGWindowLevelForKey(.desktopIconWindow))
        return !windows.contains { window in
            guard let layer = window[kCGWindowLayer] as? Int, layer == icons || layer == icons + 1,
                  let dictionary = window[kCGWindowBounds] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary) else { return false }
            return display.contains(CGPoint(x: bounds.midX, y: bounds.midY))
        }
    }

    private func update() {
        let stored = UserDefaults.standard.string(forKey: Self.positionKey) ?? ""
        var position = IslandPosition(rawValue: stored) ?? .sides
        guard position != .off, let screen = Self.screen, !Self.isFullScreen(screen) else {
            speed.stop()
            panel?.orderOut(nil)
            panel = nil
            shownPosition = nil
            shownFrame = nil
            return
        }
        speed.start()
        let notch = Self.barHeight(of: screen)
        if notch == 0 { position = .below } // there are no sides without a notch
        let frame = Self.frame(on: screen, position: position)
        if panel != nil, shownFrame == frame, shownPosition == position {
            restorePanelFrame()
            return
        }
        shownPosition = position
        shownFrame = frame
        let panel = self.panel ?? Self.makePanel()
        let host = NSHostingView(rootView: IslandView(speed: speed, position: position, notchHeight: notch))
        if #available(macOS 13, *) { host.sizingOptions = [] }
        panel.contentView = host
        self.panel = panel
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    private func restorePanelFrame() {
        guard let panel, let shownFrame, panel.isVisible else { return }
        let actual = panel.frame
        // Ignore AppKit's point rounding, but correct a window moved during activation or layout.
        let difference = max(abs(actual.minX - shownFrame.minX), abs(actual.minY - shownFrame.minY),
                             abs(actual.width - shownFrame.width), abs(actual.height - shownFrame.height))
        if difference > 1 { panel.setFrame(shownFrame, display: true) }
    }

    /// The display with a notch, otherwise the main one.
    private static var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    /// The menu bar can be slightly taller than the notch, so match whichever is taller.
    /// Zero on displays without a notch.
    private static func barHeight(of screen: NSScreen) -> CGFloat {
        let notch = screen.safeAreaInsets.top
        return notch > 0 ? max(notch, screen.frame.maxY - screen.visibleFrame.maxY) : 0
    }

    private static func frame(on screen: NSScreen, position: IslandPosition) -> NSRect {
        let full = screen.frame
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            if position == .sides {
                let height = barHeight(of: screen)
                return NSRect(x: left.maxX - wingWidth, y: full.maxY - height,
                              width: right.minX - left.maxX + 2 * wingWidth, height: height)
            }
            let height = barHeight(of: screen) + textHeight
            return NSRect(x: left.maxX, y: full.maxY - height, width: right.minX - left.maxX, height: height)
        }
        // No notch: a pill just under the menu bar.
        let width: CGFloat = 180
        return NSRect(x: full.midX - width / 2, y: screen.visibleFrame.maxY - textHeight - 4,
                      width: width, height: textHeight)
    }

    private static func makePanel() -> NSPanel {
        let panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        return panel
    }
}

private final class IslandPanel: NSPanel {
    // Otherwise AppKit pushes the window below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

struct IslandView: View {
    @ObservedObject var speed: NetworkSpeed
    let position: IslandPosition
    let notchHeight: CGFloat

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(shape.fill(.black))
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var content: some View {
        if position == .sides {
            HStack(spacing: 0) {
                compact("arrow.down", speed.down, .green)
                Spacer(minLength: 0)
                compact("arrow.up", speed.up, .cyan)
            }
        } else {
            below
        }
    }

    private var below: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: notchHeight)
            HStack(spacing: 0) {
                reading("arrow.down", speed.down, .green)
                reading("arrow.up", speed.up, .cyan)
            }
            .frame(maxHeight: .infinity)
            .padding(.horizontal, 8)
        }
    }

    /// Square at the top so it merges with the notch; fully rounded without one.
    private var shape: some Shape { IslandShape(roundTop: notchHeight == 0) }

    private func compact(_ icon: String, _ value: Double, _ color: Color) -> some View {
        HStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 7, weight: .heavy)).foregroundColor(color)
            Text(Self.shortFormat(value)).font(.system(size: 10, weight: .semibold)).monospacedDigit()
                .foregroundColor(.white).lineLimit(1).fixedSize()
        }
        .frame(width: Island.wingWidth)
    }

    /// "43K", "3.3M": kilobytes or megabytes per second.
    static func shortFormat(_ bytes: Double) -> String {
        if bytes < 999_500 { return "\(Int((bytes / 1000).rounded()))K" }
        let mb = bytes / 1_000_000
        return mb < 99.95 ? String(format: "%.1fM", mb) : "\(Int(mb.rounded()))M"
    }

    private func reading(_ icon: String, _ value: Double, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 8, weight: .heavy)).foregroundColor(color)
            Text(Self.format(value)).font(.system(size: 11, weight: .medium)).monospacedDigit()
                .foregroundColor(.white).lineLimit(1).fixedSize()
        }
        .frame(maxWidth: .infinity)
    }

    static func format(_ bytes: Double) -> String {
        if bytes < 999_500 { return "\(Int((bytes / 1000).rounded())) KB/s" }
        let mb = bytes / 1_000_000
        return mb < 99.95 ? String(format: "%.1f MB/s", mb) : "\(Int(mb.rounded())) MB/s"
    }
}

private struct IslandShape: Shape {
    let roundTop: Bool
    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 11
        // Without rounded top corners, start the rounded rect above the visible area.
        let top = roundTop ? rect.minY : rect.minY - 2 * r
        let box = CGRect(x: rect.minX, y: top, width: rect.width, height: rect.maxY - top)
        return Path(roundedRect: box, cornerRadius: r, style: .continuous)
    }
}
