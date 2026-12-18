import Foundation
import XCTest
@testable @_spi(Testing) import TrackHub

final class GoogleOdmDeliveryStateTests: XCTestCase {
    func testLateCompletionAfterTimeoutIsConsumedExactlyOnce() {
        var state = GoogleOdmDeliveryState()
        let generation = UUID()
        state.start(token: generation, delayDelivery: true)
        XCTAssertTrue(state.expire(token: generation))
        XCTAssertFalse(state.expire(token: generation))
        XCTAssertEqual(state.complete(token: generation, privacyStopped: false,
            runtimeCircuitOpen: false, hasValidInfo: true),
            .completed(cacheAndRefreshInstall: true, releasedDeliveryHold: false))
        XCTAssertEqual(state.complete(token: generation, privacyStopped: false,
            runtimeCircuitOpen: false, hasValidInfo: true), .stale)
        XCTAssertFalse(state.deliveryDelayActive)
    }

    func testStaleTimeoutAndCompletionCannotReleaseNewGenerationHold() {
        var state = GoogleOdmDeliveryState()
        let old = UUID()
        let current = UUID()
        state.start(token: old, delayDelivery: true)
        state.start(token: current, delayDelivery: true)
        XCTAssertFalse(state.expire(token: old))
        XCTAssertEqual(state.complete(token: old, privacyStopped: false,
            runtimeCircuitOpen: false, hasValidInfo: true), .stale)
        XCTAssertTrue(state.deliveryDelayActive)
        XCTAssertEqual(state.complete(token: current, privacyStopped: false,
            runtimeCircuitOpen: false, hasValidInfo: true),
            .completed(cacheAndRefreshInstall: true, releasedDeliveryHold: true))
        XCTAssertFalse(state.expire(token: current))
    }

    func testPrivacyCancellationMakesOutstandingProviderCallbackInert() {
        var state = GoogleOdmDeliveryState()
        let generation = UUID()
        state.start(token: generation, delayDelivery: true)
        state.cancel()
        XCTAssertFalse(state.deliveryDelayActive)
        XCTAssertFalse(state.expire(token: generation))
        // Even if the caller no longer reports a stop, cancellation itself
        // prevents an old callback from recreating erased measurement state.
        XCTAssertEqual(state.complete(token: generation, privacyStopped: false,
            runtimeCircuitOpen: false, hasValidInfo: true), .stale)
    }

    func testBlockedOrEmptyCompletionsReleaseHoldWithoutCachingOrAcceptingDuplicates() {
        for (privacyStopped, runtimeCircuitOpen, hasValidInfo) in [
            (true, false, true), (false, true, true), (false, false, false),
        ] {
            for delayDelivery in [true, false] {
                var state = GoogleOdmDeliveryState()
                let generation = UUID()
                state.start(token: generation, delayDelivery: delayDelivery)
                XCTAssertEqual(state.complete(token: generation, privacyStopped: privacyStopped,
                    runtimeCircuitOpen: runtimeCircuitOpen, hasValidInfo: hasValidInfo),
                    .completed(cacheAndRefreshInstall: false, releasedDeliveryHold: delayDelivery))
                XCTAssertFalse(state.deliveryDelayActive)
                XCTAssertEqual(state.complete(token: generation, privacyStopped: false,
                    runtimeCircuitOpen: false, hasValidInfo: true), .stale)
            }
        }
    }
}
