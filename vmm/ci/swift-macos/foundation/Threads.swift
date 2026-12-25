import Darwin
import FoundationEssentials

public enum Thread {
    final class Work {
        let block: () -> Void
        init(_ block: @escaping () -> Void) { self.block = block }
    }

    public static func detachNewThread(_ block: @escaping () -> Void) {
        var thread: pthread_t?, settings = pthread_attr_t()
        pthread_attr_init(&settings)
        pthread_attr_setdetachstate(&settings, PTHREAD_CREATE_DETACHED)
        let work = Unmanaged.passRetained(Work(block))
        let failed = pthread_create(&thread, &settings, { given in
            Unmanaged<Work>.fromOpaque(given).takeRetainedValue().block()
            return nil
        }, work.toOpaque())
        pthread_attr_destroy(&settings)
        precondition(failed == 0, "no more threads: \(failed)")
    }

    public static func sleep(forTimeInterval seconds: Double) { usleep(UInt32(max(seconds, 0) * 1e6)) }
    public static var isMainThread: Bool { pthread_main_np() == 1 }
}

public protocol NSLocking {
    func lock()
    func unlock()
}

extension NSLocking {
    public func withLock<R>(_ body: () throws -> R) rethrows -> R {
        lock()
        defer { unlock() }
        return try body()
    }
}

open class NSLock: NSLocking, @unchecked Sendable {
    let mutex = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)
    public init() { pthread_mutex_init(mutex, nil) }
    deinit {
        pthread_mutex_destroy(mutex)
        mutex.deallocate()
    }
    public func lock() { pthread_mutex_lock(mutex) }
    public func unlock() { pthread_mutex_unlock(mutex) }
    public func `try`() -> Bool { pthread_mutex_trylock(mutex) == 0 }
}

public final class NSCondition: NSLock, @unchecked Sendable {
    let condition = UnsafeMutablePointer<pthread_cond_t>.allocate(capacity: 1)
    public override init() {
        super.init()
        pthread_cond_init(condition, nil)
    }
    deinit {
        pthread_cond_destroy(condition)
        condition.deallocate()
    }
    public func wait() { pthread_cond_wait(condition, mutex) }
    public func signal() { pthread_cond_signal(condition) }
    public func broadcast() { pthread_cond_broadcast(condition) }
    public func wait(until limit: Date) -> Bool {
        let seconds = limit.timeIntervalSinceNow
        guard seconds > 0 else { return false }
        var rest = timespec(tv_sec: Int(min(seconds, 1e9)), tv_nsec: Int(seconds.truncatingRemainder(dividingBy: 1) * 1e9))
        return pthread_cond_timedwait_relative_np(condition, mutex, &rest) == 0
    }
}

public struct DispatchTime: Sendable {
    let nanoseconds: UInt64
    public static func now() -> DispatchTime { DispatchTime(nanoseconds: clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) }
    public static let distantFuture = DispatchTime(nanoseconds: .max)
    public static func + (time: DispatchTime, seconds: Double) -> DispatchTime { DispatchTime(nanoseconds: time.nanoseconds + UInt64(max(seconds, 0) * 1e9)) }
    public static func + (time: DispatchTime, wait: DispatchTimeInterval) -> DispatchTime { time + wait.seconds }
    var secondsLeft: Double { self.nanoseconds == .max ? .infinity : Double(Int64(bitPattern: nanoseconds &- DispatchTime.now().nanoseconds)) / 1e9 }
}

public enum DispatchTimeInterval: Sendable {
    case seconds(Int), milliseconds(Int)
    var seconds: Double {
        switch self {
        case .seconds(let n): return Double(n)
        case .milliseconds(let n): return Double(n) / 1e3
        }
    }
}

public enum DispatchTimeoutResult: Sendable { case success, timedOut }

public final class DispatchSemaphore: @unchecked Sendable {
    private let changed = NSCondition()
    private var value: Int
    public init(value: Int) { self.value = value }

    @discardableResult public func signal() -> Int {
        changed.withLock { value += 1; changed.signal() }
        return 0
    }
    public func wait() { _ = wait(timeout: .distantFuture) }
    @discardableResult public func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
        changed.withLock {
            while value == 0 {
                let left = timeout.secondsLeft
                if left <= 0 { return .timedOut }
                if left == .infinity { changed.wait() } else { _ = changed.wait(until: Date(timeIntervalSinceNow: left)) }
            }
            value -= 1
            return .success
        }
    }
}

public final class DispatchGroup: @unchecked Sendable {
    private let changed = NSCondition()
    private var inside = 0
    public init() {}

    public func enter() { changed.withLock { inside += 1 } }
    public func leave() { changed.withLock { inside -= 1; if inside == 0 { changed.broadcast() } } }
    public func wait() { _ = wait(timeout: .distantFuture) }
    @discardableResult public func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
        changed.withLock {
            while inside > 0 {
                let left = timeout.secondsLeft
                if left <= 0 { return .timedOut }
                if left == .infinity { changed.wait() } else { _ = changed.wait(until: Date(timeIntervalSinceNow: left)) }
            }
            return .success
        }
    }
}

public final class DispatchQueue: Sendable {
    public static let main = DispatchQueue(), shared = DispatchQueue()
    public static func global() -> DispatchQueue { shared }
    public func async(_ block: @escaping () -> Void) { Thread.detachNewThread(block) }
    public func asyncAfter(deadline: DispatchTime, execute block: @escaping () -> Void) {
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: deadline.secondsLeft)
            block()
        }
    }
}

public protocol DispatchSourceSignal: AnyObject {
    func setEventHandler(handler: (() -> Void)?)
    func resume()
    func cancel()
}

/// Signals by a kqueue of their own and a thread that waits on it, not by the queue that is asked for.
public enum DispatchSource {
    final class Signal: DispatchSourceSignal, @unchecked Sendable {
        private let lock = NSLock(), number: Int32
        private var handler: (() -> Void)?, queue: Int32 = -1

        init(_ number: Int32) { self.number = number }
        func setEventHandler(handler: (() -> Void)?) { lock.withLock { self.handler = handler } }
        func resume() {
            let queue = kqueue()
            guard queue >= 0, lock.withLock({ if self.queue < 0 { self.queue = queue; return true }; return false }) else { return }
            var wanted = [kevent(ident: UInt(number), filter: Int16(EVFILT_SIGNAL), flags: UInt16(EV_ADD), fflags: 0, data: 0, udata: nil),
                          kevent(ident: 0, filter: Int16(EVFILT_USER), flags: UInt16(EV_ADD), fflags: 0, data: 0, udata: nil)]
            kevent(queue, &wanted, 2, nil, 0, nil)
            Thread.detachNewThread { [self] in
                var event = kevent()
                while true {
                    let count = kevent(queue, nil, 0, &event, 1, nil)
                    if count < 0 && errno == EINTR { continue }
                    guard count == 1, event.filter == Int16(EVFILT_SIGNAL) else { break }
                    lock.withLock { handler }?()
                }
                close(queue)
            }
        }
        func cancel() {
            lock.withLock {
                guard queue >= 0 else { return }
                var stop = kevent(ident: 0, filter: Int16(EVFILT_USER), flags: 0, fflags: UInt32(NOTE_TRIGGER), data: 0, udata: nil)
                kevent(queue, &stop, 1, nil, 0, nil)
                queue = -1
            }
        }
    }

    public static func makeSignalSource(signal: Int32, queue: DispatchQueue? = nil) -> DispatchSourceSignal { Signal(signal) }
}

public final class OperationQueue: @unchecked Sendable {
    public var maxConcurrentOperationCount = 1
    public init() {}
}
