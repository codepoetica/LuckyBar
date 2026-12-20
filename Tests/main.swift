// Minimal assertion harness (entry point): test functions live in Tests.swift and are
// registered in the call list below.
import Foundation

var failures = 0

func expectEqual<T: Equatable>(_ name: String, _ a: T, _ b: T) {
    if a == b {
        print("PASS \(name)")
    } else {
        print("FAIL \(name): got \(a), want \(b)")
        failures += 1
    }
}

func expectTrue(_ name: String, _ cond: Bool) {
    if cond {
        print("PASS \(name)")
    } else {
        print("FAIL \(name)")
        failures += 1
    }
}

testShortFormat()
testDesktopRingFraction()
testSMCDecode()
testSMCProbeOrder()
testSpeedSample()
testSpeedHistory()
testVolumesSelect()
testProcessCPUPercent()
testVersionCompare()
testSpeedBandWidth()
testIntervalObserver()
testSMCPlausibilityClamp()
testUpdateCheckThrottle()
testStatusbarGuideState()
testParkedItemsMatch()
testParkedItemsSameOwnerAmbiguity()
testRestoreFailuresKeepRecords()
testReplayCancelledByRestoreDuringScan()
testParkedItemsReapplySkipsOffscreen()
testParkedItemsPersistence()
testParkedItemsReapply()
testStatusbarExcludesSelf()
testStatusbarMenuBarAttributeShape()
testStatusWindowParsingAndMatching()
testCollapsePreservesClock()
testStatusbarPositionWriteVerification()
testStatusbarBulkOperationsUseStableSnapshot()
testBluetoothSectionStates()
testBluetoothManagerScanAndPower()
testBluetoothPermissionBecomesReadyAfterActivation()
testBluetoothManagerToggleConnect()
testMediaRemoteSymbolsResolve()
testMediaCommandsAndTrackFormatting()
testBrightnessUnsupported()
testBrightnessRejectsUnreadableService()
testBrightnessRoundtrip()
testFocusUnknownState()
testFocusMatchingAndReadback()
// Later tasks append their testXxx() calls here.

exit(failures == 0 ? 0 : 1)
