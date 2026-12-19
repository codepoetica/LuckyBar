import Darwin
import Foundation
#if canImport(CProcBridge)
import CProcBridge // SwiftPM path; local swiftc builds get libproc via bridge.h
#endif

/// A top CPU consumer among the current user's processes.
/// The app has no entitlement to read root processes (proc_pid_rusage returns
/// EPERM there) and the spec rules out `top` parsing and privileged helpers,
/// so the scope is user processes only — the panel says so.
struct TopProcess: Equatable, Identifiable {
    var pid: Int32
    var name: String
    var cpuPercent: Double
    var memBytes: Int64

    var id: Int32 { pid }
}

enum ProcessSampler {
    /// One-core basis, matching Activity Monitor's %CPU: usage µs over wall µs.
    static func cpuPercent(deltaMicros: UInt64, intervalMicros: UInt64) -> Double? {
        guard intervalMicros > 0 else { return nil }
        return Double(deltaMicros) / Double(intervalMicros) * 100
    }
}

/// Stateful sampler keeping the previous per-pid usage sample.
final class ProcessSamplerState {
    private static let limit = 3
    private var previous: [Int32: (totalNanos: UInt64, memBytes: Int64)] = [:]
    private var previousTime: TimeInterval = 0

    func sample(now: TimeInterval) -> [TopProcess] {
        let intervalMicros = UInt64(max(now - previousTime, 0) * 1_000_000)
        defer { previousTime = now }
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { previous = [:]; return [] }
        var pids = [pid_t](repeating: 0, count: Int(count))
        let actual = Int(proc_listallpids(&pids, Int32(count) * Int32(MemoryLayout<pid_t>.size)))
        guard actual > 0 else { previous = [:]; return [] }
        let selfPid = getpid()

        var current: [Int32: (totalNanos: UInt64, memBytes: Int64)] = [:]
        var processes: [TopProcess] = []
        for pid in pids.prefix(actual) where pid > 0 && pid != selfPid {
            // libproc writes the rusage data through the given pointer, the way
            // C callers pass (rusage_info_t *)&struct — so hand it the struct.
            var usage = rusage_info_v4()
            let read = withUnsafeMutablePointer(to: &usage) { structPtr -> Int32 in
                proc_pid_rusage(pid, RUSAGE_INFO_V4,
                                UnsafeMutableRawPointer(structPtr).assumingMemoryBound(to: rusage_info_t?.self))
            }
            guard read == 0 else { continue } // EPERM on root/other-user processes: skip
            let totalNanos = usage.ri_user_time + usage.ri_system_time
            let memBytes = Int64(bitPattern: usage.ri_phys_footprint)
            current[pid] = (totalNanos, memBytes)
            var nameBuffer = [CChar](repeating: 0, count: 128)
            proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            let name = String(cString: nameBuffer, encoding: .utf8) ?? "\(pid)"
            let percent: Double
            if let previousSample = previous[pid], totalNanos >= previousSample.totalNanos {
                // ri_user_time/ri_system_time are nanoseconds on this OS (verified live:
                // one saturated core read ~2e9 per 2s wall clock), so convert to µs.
                let deltaMicros = (totalNanos - previousSample.totalNanos) / 1_000
                percent = ProcessSampler.cpuPercent(deltaMicros: deltaMicros,
                                                    intervalMicros: intervalMicros) ?? 0
            } else {
                percent = 0 // first sighting of the pid: nothing to diff against yet
            }
            processes.append(TopProcess(pid: pid, name: name, cpuPercent: percent, memBytes: memBytes))
        }
        previous = current
        return Array(processes.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(Self.limit))
    }
}
