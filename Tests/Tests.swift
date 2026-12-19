// Assertions for pure logic. Each testXxx() is called from TestMain.swift.
import Foundation

func testShortFormat() {
    expectEqual("shortFormat 43K", IslandView.shortFormat(43_000), "43K")
    expectEqual("shortFormat 3.3M", IslandView.shortFormat(3_300_000), "3.3M")
}
