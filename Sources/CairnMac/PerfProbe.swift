import Darwin
import Foundation

/// Main-thread responsiveness probe for the debug bridge (`tools/bench-ui.sh`).
/// A background thread posts to the main queue every 5 ms and records how long each post waited,
/// so a wait is how long the main thread was busy: the longest one is the worst hang.
final class PerfProbe: @unchecked Sendable {
    static let shared = PerfProbe()

    private let lock = NSLock()
    private var waits: [Double] = []
    private var started = false
    /// While paused the probe sends nothing, so idle CPU can be measured without it.
    var isPaused = false

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard !started else { return }
        started = true
        let thread = Thread { [self] in
            while true {
                if self.isPaused { usleep(5_000); continue }
                let sent = DispatchTime.now().uptimeNanoseconds
                let done = DispatchSemaphore(value: 0)
                DispatchQueue.main.async {
                    let waited = Double(DispatchTime.now().uptimeNanoseconds - sent) / 1e6
                    self.lock.lock()
                    self.waits.append(waited)
                    self.lock.unlock()
                    done.signal()
                }
                done.wait()
                usleep(5_000)
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func reset() {
        lock.lock()
        waits.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    /// Worst main-thread wait, how many waits passed 50 and 100 ms, and the time spent in them.
    func report() -> [String: Double] {
        lock.lock()
        let all = waits
        lock.unlock()
        let hangs = all.filter { $0 > 50 }
        return [
            "samples": Double(all.count),
            "maxStallMs": all.max() ?? 0,
            "stallsOver50": Double(hangs.count),
            "stallsOver100": Double(all.filter { $0 > 100 }.count),
            "hangMs": hangs.reduce(0, +),
            "rssMB": Self.rssMB(),
            "cpuMs": Self.cpuMs(),
        ]
    }

    static func rssMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
    }

    static func cpuMs() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func ms(_ t: timeval) -> Double { Double(t.tv_sec) * 1000 + Double(t.tv_usec) / 1000 }
        return ms(usage.ru_utime) + ms(usage.ru_stime)
    }
}
