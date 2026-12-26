import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// uvm-vmm's pause: SIGUSR1 stops every processor, waits until the disks' requests are written and flushed, then makes
/// the file that UVM_VMM_PAUSED names; SIGUSR2 removes it and resumes. PAUSE is OK only once that file is there.
public struct VMPause: Sendable {
    public static let environmentName = "UVM_VMM_PAUSED"
    public static let restless = "ERR the VM didn't come to rest; its disk may still change"
    public let marker: URL
    public var timeout: TimeInterval

    public init(directory: URL, timeout: TimeInterval = 8) {
        marker = directory.appendingPathComponent("paused")
        self.timeout = timeout
    }

    public var environment: [String: String] { [Self.environmentName: marker.path] }

    public var isPaused: Bool { access(marker.path, F_OK) == 0 }

    /// The control command's answer.
    public func pause(pid: pid_t?) -> String {
        guard let pid, pid > 0 else { return "ERR the VMM is not running" }
        unlink(marker.path)
        guard kill(pid, SIGUSR1) == 0 else { return "ERR \(String(cString: strerror(errno)))" }
        let deadline = Date().addingTimeInterval(timeout)
        while !isPaused {
            if kill(pid, 0) != 0 { return "ERR the VMM is not running" }
            if Date() >= deadline { return Self.restless }
            usleep(10_000)
        }
        return "OK"
    }

    public func resume(pid: pid_t?) -> String {
        guard let pid, pid > 0 else { return "ERR the VMM is not running" }
        guard kill(pid, SIGUSR2) == 0 else { return "ERR \(String(cString: strerror(errno)))" }
        unlink(marker.path)
        return "OK"
    }
}
