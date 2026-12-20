import AppKit
import ApplicationServices
import Combine
import SwiftUI

final class FocusController: ObservableObject {
    @Published private(set) var knownState: Bool?

    private let trusted: () -> Bool
    private let driver = AXFocusDriver()
    private let queue = DispatchQueue(label: "com.codepoetica.luckybar.focus", qos: .userInitiated)

    var axTrusted: Bool { trusted() }

    init(axTrustedStub: Bool? = nil) {
        if let axTrustedStub {
            trusted = { axTrustedStub }
        } else {
            trusted = {
                AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary)
            }
        }
    }

    func refresh() {
        guard axTrusted else {
            publish(nil)
            return
        }
        queue.async { [weak self] in
            guard let self else { return }
            let state = driver.readFocusState()
            publish(state)
        }
    }

    func toggle() {
        guard axTrusted else {
            publish(nil)
            return
        }
        queue.async { [weak self] in
            guard let self else { return }
            let state = Self.stateAfterToggle(trusted: true, operation: driver.toggleFocus)
            publish(state)
        }
    }

    static func stateAfterToggle(trusted: Bool, operation: () -> Bool?) -> Bool? {
        trusted ? operation() : nil
    }

    static func isFocusTile(identifier: String?, title: String?, description: String?, role: String?) -> Bool {
        if identifier == "controlcenter-focus-modes" { return true }
        guard role == "AXCheckBox" || role == "AXButton" else { return false }
        let labels = [title, description].compactMap { $0?.lowercased() }
        return labels.contains { $0.contains("focus") || $0.contains("专注") }
    }

    static func isControlCenterAnchor(identifier: String?, title: String?, description: String?) -> Bool {
        if identifier == "com.apple.menuextra.controlcenter" { return true }
        let labels = [title, description].compactMap { $0 }
        return labels.contains {
            $0.contains("控制中心") || $0.localizedCaseInsensitiveContains("control center")
                || $0.localizedCaseInsensitiveContains("control centre")
        }
    }

    private func publish(_ state: Bool?) {
        if Thread.isMainThread {
            knownState = state
        } else {
            DispatchQueue.main.async { [weak self] in self?.knownState = state }
        }
    }
}

private final class AXFocusDriver {
    func readFocusState() -> Bool? {
        withFocusTile { Self.value(of: $0) }
    }

    func toggleFocus() -> Bool? {
        withFocusTile { tile in
            let before = Self.value(of: tile)
            guard AXUIElementPerformAction(tile, kAXPressAction as CFString) == .success else { return before }
            for _ in 0..<20 {
                let current = Self.value(of: tile)
                if current != nil && current != before { return current }
                Thread.sleep(forTimeInterval: 0.05)
            }
            return Self.value(of: tile)
        }
    }

    private func withFocusTile(_ body: (AXUIElement) -> Bool?) -> Bool? {
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.apple.controlcenter"
        }) else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        if let tile = Self.findTile(in: element) { return body(tile) }
        guard let anchor = Self.controlCenterAnchor(in: element) else { return nil }
        defer { _ = AXUIElementPerformAction(anchor, kAXPressAction as CFString) }

        for attempt in 0..<3 {
            if AXUIElementPerformAction(anchor, kAXPressAction as CFString) != .success { return nil }
            for _ in 0..<20 {
                if let tile = Self.findTile(in: element) { return body(tile) }
                Thread.sleep(forTimeInterval: 0.05)
            }
            if attempt < 2 {
                _ = AXUIElementPerformAction(anchor, kAXPressAction as CFString)
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        return nil
    }

    private static func controlCenterAnchor(in app: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, StatusbarAxEmitter.menuBarAttribute as CFString, &value) == .success else {
            return nil
        }
        for bar in StatusbarAxEmitter.menuBars(from: value) {
            for child in children(of: bar) {
                let title = string(child, kAXTitleAttribute)
                let description = string(child, kAXDescriptionAttribute)
                if FocusController.isControlCenterAnchor(identifier: string(child, "AXIdentifier"),
                                                         title: title, description: description) {
                    return child
                }
            }
        }
        return nil
    }

    private static func findTile(in app: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        for window in windows {
            if let match = search(window, depth: 0) { return match }
        }
        return nil
    }

    private static func search(_ element: AXUIElement, depth: Int) -> AXUIElement? {
        if FocusController.isFocusTile(identifier: string(element, "AXIdentifier"),
                                       title: string(element, kAXTitleAttribute),
                                       description: string(element, kAXDescriptionAttribute),
                                       role: string(element, kAXRoleAttribute)) {
            return element
        }
        guard depth < 12 else { return nil }
        for child in children(of: element) {
            if let match = search(child, depth: depth + 1) { return match }
        }
        return nil
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else {
            return []
        }
        return value as? [AXUIElement] ?? []
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func value(of element: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success else {
            return nil
        }
        return (value as? NSNumber)?.boolValue
    }
}

struct FocusRow: View {
    @ObservedObject var focus: FocusController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "moon.fill").frame(width: 20)
                Text(tr("Focus", "专注")).fontWeight(.medium)
                Spacer()
                Text(statusText).font(.caption).foregroundStyle(.secondary)
                Toggle(tr("Focus mode", "专注模式"), isOn: Binding(
                    get: { focus.knownState ?? false }, set: { _ in requestToggle() }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
            }
            if !focus.axTrusted { permissionGuide }
        }
        .onAppear { focus.refresh() }
    }

    private var statusText: String {
        guard let state = focus.knownState else { return tr("Unknown", "状态未知") }
        return state ? tr("On", "已开启") : tr("Off", "已关闭")
    }

    private var permissionGuide: some View {
        HStack {
            Text(tr("Accessibility permission is needed to read Focus.", "需要辅助功能权限才能读取专注状态。"))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(tr("Allow…", "允许…")) { openAccessibilitySettings() }
                .buttonStyle(.plain).font(.caption)
        }
    }

    private func requestToggle() {
        if focus.axTrusted { focus.toggle() } else { openAccessibilitySettings() }
    }

    private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
