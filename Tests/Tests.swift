// Assertions for pure logic. Each testXxx() is called from TestMain.swift.
import Foundation

func testShortFormat() {
    expectEqual("shortFormat 43K", IslandView.shortFormat(43_000), "43K")
    expectEqual("shortFormat 3.3M", IslandView.shortFormat(3_300_000), "3.3M")
}

func testDesktopRingFraction() {
    let half = Usage(used: 400, total: 800)
    expectEqual("ring disk fraction", StatusIcon.desktopRingFraction(.disk, storage: half, cpu: 0.3), 0.5)
    expectEqual("ring cpu fraction", StatusIcon.desktopRingFraction(.cpu, storage: nil, cpu: 0.3), 0.3)
    expectTrue("ring off is nil", StatusIcon.desktopRingFraction(.off, storage: half, cpu: 0.3) == nil)
    expectTrue("ring disk without storage is nil", StatusIcon.desktopRingFraction(.disk, storage: nil, cpu: 0.3) == nil)
    expectTrue("ring clamps cpu", StatusIcon.desktopRingFraction(.cpu, storage: nil, cpu: 1.7)! == 1.0)
}
