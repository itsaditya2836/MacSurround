#if canImport(os)
import os
#else
import Foundation
#endif

/// A small lock that is safe to take briefly on the audio thread.
public final class Lock: @unchecked Sendable {
    #if canImport(os)
    private let raw: UnsafeMutablePointer<os_unfair_lock_s>
    public init() {
        raw = .allocate(capacity: 1)
        raw.initialize(to: os_unfair_lock_s())
    }
    deinit { raw.deallocate() }
    @inline(__always) public func lock() { os_unfair_lock_lock(raw) }
    @inline(__always) public func unlock() { os_unfair_lock_unlock(raw) }
    #else
    private let raw = NSLock()
    public init() {}
    public func lock() { raw.lock() }
    public func unlock() { raw.unlock() }
    #endif

    @inline(__always) public func sync<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
