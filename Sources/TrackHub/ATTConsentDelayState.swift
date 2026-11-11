import Foundation

/// Serial-queue state for the bounded first-open ATT hold. As with the ODM
/// hold, timer, ATT resolution and app-lifecycle transitions live in one value
/// type, so their races are deterministic and can be regression-tested as a
/// sequence rather than as unrelated predicates.
///
/// The hold only helps while the user is in the app and can still answer
/// Apple's prompt. A suspended process cannot run the timer and a user who
/// leaves may never return, so leaving the foreground always ends it.
@_spi(Testing) public struct ATTConsentDelayState: Equatable {
    private var generation: UUID?
    private var deadline: Date?

    public init() {}

    public var isActive: Bool { generation != nil }

    /// Starts a new generation and invalidates every previous timer.
    public mutating func start(token: UUID, deadline: Date) {
        generation = token
        self.deadline = deadline
    }

    /// ATT was resolved through TrackHub, the app left the foreground, or a
    /// new configuration replaced the hold. True only for the transition that
    /// actually ended an active hold, so concurrent triggers run its effects once.
    @discardableResult
    public mutating func release() -> Bool {
        guard generation != nil else { return false }
        generation = nil
        deadline = nil
        return true
    }

    /// A timer releases only the generation that scheduled it.
    @discardableResult
    public mutating func expire(token: UUID) -> Bool {
        guard generation == token else { return false }
        return release()
    }

    /// Called on didBecomeActive, which also follows Apple's ATT alert, and by
    /// a once-per-second status check: either observes a decision made through
    /// the host's own `ATTrackingManager` call. It also ends a hold whose
    /// wall-clock deadline passed while the process was suspended and its
    /// timer could not run.
    @discardableResult
    public mutating func observe(
        status: TrackHubTrackingAuthorizationStatus,
        now: Date
    ) -> Bool {
        guard isActive else { return false }
        let deadlineElapsed = deadline.map { now >= $0 } ?? true
        guard status != .notDetermined || deadlineElapsed else { return false }
        return release()
    }
}
