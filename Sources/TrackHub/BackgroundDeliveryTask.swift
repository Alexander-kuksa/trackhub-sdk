import Foundation

/// At most one bounded background-execution assertion. The system calls are
/// injected, so begin/end/expiry races are tested on every platform; iOS
/// supplies UIApplication's background task. `begin` runs on the main thread
/// while the app enters the background; `end` may come from TrackHub.queue or
/// from the system expiration handler.
@_spi(Testing) public final class BackgroundDeliveryTask: @unchecked Sendable {
    /// Returns the system identifier, or nil when background time is refused.
    public typealias Begin = (_ expiration: @escaping @Sendable () -> Void) -> Int?
    public typealias End = (_ identifier: Int) -> Void

    private enum State: Equatable {
        case idle
        case starting(generation: UInt64)
        case active(generation: UInt64, identifier: Int)
    }

    private let lock = NSLock()
    private let beginSystemTask: Begin
    private let endSystemTask: End
    private var generation: UInt64 = 0
    private var state = State.idle

    public init(begin: @escaping Begin, end: @escaping End) {
        beginSystemTask = begin
        endSystemTask = end
    }

    public var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state != .idle
    }

    /// Returns true when a new assertion began. An active one is reused.
    @discardableResult
    public func begin() -> Bool {
        lock.lock()
        guard state == .idle else {
            lock.unlock()
            return false
        }
        generation &+= 1
        let current = generation
        state = .starting(generation: current)
        lock.unlock()

        // Never hold the lock across the system call: its expiration handler
        // or a concurrent end may run first, and the new task then ends here.
        let identifier = beginSystemTask { [weak self] in self?.expire(generation: current) }

        lock.lock()
        let wanted = state == .starting(generation: current)
        if wanted {
            state = identifier.map { .active(generation: current, identifier: $0) } ?? .idle
        }
        lock.unlock()
        if !wanted, let identifier { endSystemTask(identifier) }
        return wanted && identifier != nil
    }

    /// Ends the current assertion exactly once; completion and expiry may race.
    @discardableResult
    public func end() -> Bool {
        lock.lock()
        let previous = state
        state = .idle
        lock.unlock()
        switch previous {
        case .idle:
            return false
        case .starting:
            return true // begin() ends the identifier it is about to receive.
        case let .active(_, identifier):
            endSystemTask(identifier)
            return true
        }
    }

    private func expire(generation expected: UInt64) {
        lock.lock()
        switch state {
        case let .starting(generation) where generation == expected:
            state = .idle
            lock.unlock()
        case let .active(generation, identifier) where generation == expected:
            state = .idle
            lock.unlock()
            endSystemTask(identifier)
        default:
            lock.unlock()
        }
    }
}
