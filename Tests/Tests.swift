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

func testSMCDecode() {
    expectEqual("sp78 decode", SMCValue.decode(type: 0x7370_3738, bytes: [0x12, 0x34]), 4660.0 / 256.0)
    expectEqual("sp78 negative", SMCValue.decode(type: 0x7370_3738, bytes: [0xFF, 0x00]), -1.0)
    expectEqual("fpe2 decode", SMCValue.decode(type: 0x6670_6532, bytes: [0x10, 0x00]), 1024.0)
    expectEqual("ui8 decode", SMCValue.decode(type: 0x7569_38, bytes: [0x2A]), 42.0)
    expectTrue("unknown type is nil", SMCValue.decode(type: 0x6162_6364, bytes: [1, 2]) == nil)
    expectTrue("short bytes are nil", SMCValue.decode(type: 0x7370_3738, bytes: [0x12]) == nil)
    expectTrue("empty bytes are nil", SMCValue.decode(type: 0x7569_38, bytes: []) == nil)
}

func testSMCProbeOrder() {
    let hit = SMCValue(type: 0x7370_3738, bytes: [0x1E, 0x00]) // 30.0°C
    let onlyGPU = SMCValue(type: 0x7370_3738, bytes: [0x28, 0x00]) // 40.0°C
    // First cpu key that responds wins, even if later keys would also answer.
    let cpuMiss = SMCTemperature.read(lookup: { $0 == "TC0P" ? nil : hit }) // TC0P misses, TC0D hits
    expectEqual("probe falls to second key", cpuMiss.cpuTemp, 30.0)
    let allMiss = SMCTemperature.read(lookup: { _ in nil })
    expectTrue("all keys miss → all nil", allMiss.cpuTemp == nil && allMiss.gpuTemp == nil && allMiss.fanRPM == nil)
    // gpu/fan are independent probes.
    let gpuOnly = SMCTemperature.read(lookup: { $0 == "GPU" ? onlyGPU : nil })
    expectTrue("gpu hit", gpuOnly.gpuTemp == 40.0)
    expectTrue("cpu untouched by gpu hit", gpuOnly.cpuTemp == nil)
}
