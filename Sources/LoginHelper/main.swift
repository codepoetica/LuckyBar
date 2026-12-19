import AppKit

/// Launch-at-login helper for macOS 12: launchd starts this tiny LSUIElement
/// app, which brings LuckyBar up if it is not already running, then exits.
/// (13+ uses SMAppService and never runs this.)
let helperBundleID = "com.codepoetica.luckybar.helper"
let mainBundleID = "com.codepoetica.luckybar"

let isLuckyBarRunning = NSWorkspace.shared.runningApplications.contains {
    $0.bundleIdentifier == mainBundleID
}
if !isLuckyBarRunning, let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: mainBundleID) {
    NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration(),
                                       completionHandler: nil)
}
exit(0)
