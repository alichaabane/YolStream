import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Bounded measurements of completed work. No profiling timer or screen storage.
struct VideoPipelineProfile: Encodable, Sendable {
    struct Summary: Encodable, Sendable {
        private var samples: [Double] = []
        var last: Double? { samples.last }
        var mean: Double? { samples.isEmpty ? nil : samples.reduce(0, +) / Double(samples.count) }
        var p95: Double? { samples.isEmpty ? nil : samples.sorted()[min(samples.count - 1, Int(Double(samples.count) * 0.95))] }
        mutating func add(_ value: Double) {
            guard value.isFinite, (0...60_000).contains(value) else { return }
            samples.append(value); if samples.count > 64 { samples.removeFirst() }
        }
        private enum CodingKeys: CodingKey { case last, mean, p95 }
        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(last, forKey: .last); try c.encodeIfPresent(mean, forKey: .mean); try c.encodeIfPresent(p95, forKey: .p95)
        }
    }
    struct Encoding: Sendable {
        var queue: Double = 0
        var render: Double = 0
        var jpeg: Double = 0
        var completedUptime: Double = 0
    }
    var captureLag = Summary(), workerQueue = Summary(), render = Summary(), jpeg = Summary(), publish = Summary()
    var frameWait = Summary(), httpSend = Summary(), browserFetch = Summary(), browserDecode = Summary(), browserAge = Summary()
}

struct VideoProcessResources: Sendable {
    struct Snapshot: Encodable, Sendable {
        var cpuPercent: Double?
        var residentMiB: Double?
        var sampledAt: Date?
    }
    private(set) var snapshot = Snapshot()
    private var previous: (uptime: Double, cpu: Double)?
    static func cpuPercent(previousCPU: Double, cpu: Double, elapsed: Double) -> Double? {
        guard previousCPU.isFinite, cpu.isFinite, elapsed.isFinite, elapsed > 0, cpu >= previousCPU else { return nil }
        return (cpu - previousCPU) / elapsed * 100 // 100% = one CPU core, all app threads.
    }
    mutating func sample(uptime: Double = ProcessInfo.processInfo.systemUptime) {
        if let previous, uptime - previous.uptime < 1 { return }
        #if canImport(Darwin)
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { snapshot = Snapshot(); return }
        let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        snapshot = Snapshot(cpuPercent: previous.flatMap { Self.cpuPercent(previousCPU: $0.cpu, cpu: cpu, elapsed: uptime - $0.uptime) },
                            residentMiB: result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : nil, sampledAt: .now)
        previous = (uptime, cpu)
        #endif
    }
}
