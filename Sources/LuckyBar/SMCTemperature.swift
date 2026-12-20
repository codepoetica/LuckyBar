import Foundation
import IOKit

/// One raw SMC key reading; decode is pure so tests can pin the encodings.
struct SMCValue {
    var type: UInt32
    var bytes: [UInt8]

    /// 'sp78' = signed 8.8, 'fpe2' = unsigned 14.2, 'fp1f' = unsigned 15.1, 'ui8' = byte.
    /// Unknown types and malformed byte counts return nil rather than guessing.
    static func decode(type: UInt32, bytes: [UInt8]) -> Double? {
        func be16(_ b: [UInt8]) -> Int32 { (Int32(b[0]) << 8) | Int32(b[1]) }
        switch type {
        case 0x7370_3738: // 'sp78'
            guard bytes.count >= 2 else { return nil }
            return Double(Int16(truncatingIfNeeded: be16(bytes))) / 256.0
        case 0x6670_6532: // 'fpe2'
            guard bytes.count >= 2 else { return nil }
            return Double(be16(bytes)) / 4.0
        case 0x6670_3166: // 'fp1f'
            guard bytes.count >= 2 else { return nil }
            return Double(be16(bytes)) / 2.0
        case 0x7569_38: // 'ui8'
            guard let first = bytes.first else { return nil }
            return Double(first)
        default:
            return nil
        }
    }
}

/// IOKit user client for AppleSMC, following the well-known open-source layout
/// (SMC-Fuzzer and its ports). Keys are exactly four ASCII bytes.
final class SMCConnection {
    static let shared = SMCConnection()

    private let readSelector: UInt32 = 2
    private let readKeyInfo: UInt8 = 9
    private var connection: io_connect_t = 0
    private var opened = false

    /// Canonical C layout of AppleSMC's SMCKeyData_t (sizeof 80), cross-checked
    /// against osx-cpu-temp's smc.h after the earlier hand-built 76-byte guess was
    /// rejected by the kernel with kIOReturnBadArgument.
    /// 0-3 key LE | 4-11 vers | 12-27 pLimit | 28-39 keyInfo (dataSize@28,
    /// dataType@32) | 40 result | 41 status | 42 data8 | 44 data32 | 48-79 dataBytes.
    enum ParamLayout {
        static let size = 80
        static let dataSize = 28
        static let dataType = 32
        static let data8 = 42
        static let dataBytes = 48
        static let result = 40
        static let readKey: UInt8 = 5
        static let readKeyInfo: UInt8 = 9
    }

    private func open() -> Bool {
        if opened { return true }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return false }
        opened = true
        return true
    }

    deinit {
        if opened {
            var empty = [UInt8](repeating: 0, count: ParamLayout.size)
            var out = [UInt8](repeating: 0, count: ParamLayout.size)
            var outSize = ParamLayout.size
            IOConnectCallStructMethod(connection, 1, &empty,
                                      ParamLayout.size, &out, &outSize)
            IOServiceClose(connection)
        }
    }

    /// Raw bytes and type for a four-character key; nil when the key is missing or SMC is unavailable.
    /// Some macOS builds reject SMC reads for unprivileged processes outright; callers must treat
    /// nil as "no data", never retry forever.
    func read(key: String) -> SMCValue? {
        let utf8 = Array(key.utf8)
        guard utf8.count == 4, open() else { return nil }
        func le32(_ value: UInt32, into buffer: inout [UInt8]) {
            buffer[0] = UInt8(value & 0xFF); buffer[1] = UInt8((value >> 8) & 0xFF)
            buffer[2] = UInt8((value >> 16) & 0xFF); buffer[3] = UInt8((value >> 24) & 0xFF)
        }
        var input = [UInt8](repeating: 0, count: ParamLayout.size)
        le32((UInt32(utf8[0]) << 24) | (UInt32(utf8[1]) << 16) | (UInt32(utf8[2]) << 8) | UInt32(utf8[3]),
             into: &input)
        var output = [UInt8](repeating: 0, count: ParamLayout.size)
        var outputSize = ParamLayout.size

        // Phase 1: key info — the kernel returns dataSize/type and REQUIRES dataSize
        // to be echoed back before phase 2 will hand over bytes (otherwise 0x89).
        input[ParamLayout.data8] = ParamLayout.readKeyInfo
        let infoKR = IOConnectCallStructMethod(connection, readSelector, &input,
                                               ParamLayout.size, &output, &outputSize)
        guard infoKR == KERN_SUCCESS, output[ParamLayout.result] == 0 else { return nil }
        let dataSizeValue = output.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: ParamLayout.dataSize, as: UInt32.self)
        }
        let dataType = output.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: ParamLayout.dataType, as: UInt32.self)
        }
        // The kernel hands dataType back as a native UInt32 whose VALUE is the
        // big-endian ASCII ("sp78" = 0x7370_3738), matching the decode constants.

        // Phase 2: read the bytes, echoing dataSize back.
        input[ParamLayout.dataSize] = UInt8(dataSizeValue & 0xFF)
        input[ParamLayout.dataSize + 1] = UInt8((dataSizeValue >> 8) & 0xFF)
        input[ParamLayout.dataSize + 2] = UInt8((dataSizeValue >> 16) & 0xFF)
        input[ParamLayout.dataSize + 3] = UInt8((dataSizeValue >> 24) & 0xFF)
        input[ParamLayout.data8] = ParamLayout.readKey
        output = [UInt8](repeating: 0, count: ParamLayout.size)
        outputSize = ParamLayout.size
        let kr = IOConnectCallStructMethod(connection, readSelector, &input,
                                           ParamLayout.size, &output, &outputSize)
        guard kr == KERN_SUCCESS, output[ParamLayout.result] == 0 else { return nil }
        let dataSize = Int(dataSizeValue)
        guard dataSize > 0, ParamLayout.dataBytes + dataSize <= ParamLayout.size else { return nil }
        return SMCValue(type: dataType, bytes: Array(output[ParamLayout.dataBytes ..< ParamLayout.dataBytes + dataSize]))
    }
}

/// Where the power is going right now, read from SMC: CPU/GPU temperatures and fan speed.
struct SMCTemperature: Equatable {
    var cpuTemp: Double?
    var gpuTemp: Double?
    var fanRPM: Int?

    /// Keys differ between Intel and Apple Silicon; the first one that answers wins.
    /// SMC keys are exactly four bytes, so longer candidate names are illegal.
    static let cpuKeys = ["TC0P", "TC0D", "TC0E", "TC0F", "PECI", "Tp01", "pACC"]
    static let gpuKeys = ["TG0P", "TG0D", "GPU", "SGT", "PCPC", "PCGC"]
    static let fanKeys = ["F0Ac"]

    /// `lookup` defaults to the live SMC connection; tests inject canned values.
    /// Implausible decodings (a struct-layout mismatch would read garbage) degrade to nil —
    /// temperatures outside -60...200 °C and fan speeds outside 0...20000 RPM are discarded.
    static func read(lookup: (String) -> SMCValue? = { SMCConnection.shared.read(key: $0) }) -> SMCTemperature {
        func first(_ keys: [String], plausible: (Double) -> Bool) -> Double? {
            for key in keys {
                guard let value = lookup(key), let decoded = SMCValue.decode(type: value.type, bytes: value.bytes),
                      plausible(decoded) else { continue }
                return decoded
            }
            return nil
        }
        return SMCTemperature(cpuTemp: first(cpuKeys) { (-60.0...200.0).contains($0) },
                              gpuTemp: first(gpuKeys) { (-60.0...200.0).contains($0) },
                              fanRPM: first(fanKeys) { (0.0...20000.0).contains($0) }.map { Int($0.rounded()) })
    }
}
