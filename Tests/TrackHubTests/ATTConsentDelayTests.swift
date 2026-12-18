import Foundation
import XCTest
@testable @_spi(Testing) import TrackHub

/// SDK 3.1.5: the first-open ATT hold never outlives the foreground session
/// that could answer Apple's prompt, and the install it held leaves the device
/// under one bounded background task.
final class ATTConsentDelayTests: XCTestCase {
    private let firstOpen = Date(timeIntervalSince1970: 1_000)
    private let vendorID = "11111111-1111-4111-8111-111111111111"
    private let advertisingID = "22222222-2222-4222-8222-222222222222"

    /// Records the injected UIApplication background-task calls.
    private final class SystemBackgroundTasks {
        private(set) var begun: [Int] = []
        private(set) var ended: [Int] = []
        private(set) var expirations: [@Sendable () -> Void] = []
        var refuse = false
        var duringBegin: (() -> Void)?

        func makeTask() -> BackgroundDeliveryTask {
            BackgroundDeliveryTask(begin: { [unowned self] expiration in
                guard !refuse else { return nil }
                let identifier = begun.count + 1
                begun.append(identifier)
                expirations.append(expiration)
                duringBegin?()
                return identifier
            }, end: { [unowned self] in ended.append($0) })
        }
    }

    private var eligibility: FirstOpenReportEnrichment {
        FirstOpenReportEnrichment(installUid: "install-a",
            expiresAt: firstOpen.addingTimeInterval(FirstOpenReportEnrichment.maximumAge),
            allowAdvertisingId: true)
    }

    private func shouldDelay(
        status: TrackHubTrackingAuthorizationStatus = .notDetermined,
        installAlreadySent: Bool = false,
        integrationTest: Bool = false,
        hasUsageDescription: Bool = true,
        backgroundDeliveryActive: Bool = false
    ) -> Bool {
        TrackHub.shouldDelayFirstSessionForATT(waitingInterval: 120, status: status,
            installAlreadySent: installAlreadySent, integrationTest: integrationTest,
            hasTrackingUsageDescription: hasUsageDescription,
            backgroundDeliveryActive: backgroundDeliveryActive)
    }

    private func keepBackgroundTask(_ hold: ATTConsentDelayState, _ queue: EventQueue) -> Bool {
        TrackHub.shouldKeepFirstOpenBackgroundTask(attConsentDelayActive: hold.isActive,
            installQueued: queue.undeliveredProductionInstall != nil, measurementStopped: false)
    }

    private func body(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
    }

    private func json(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func withQueue(_ body: (EventQueue, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("trackhub-att-hold-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("queue.json")
        try body(EventQueue(url: url), url)
    }

    // MARK: - No NSUserTrackingUsageDescription

    func testNoHoldStartsWithoutTrackingUsageDescription() {
        let missing: [Any?] = [nil, "", " \n\t ", 42, ["Measures ads"]]
        for value in missing {
            XCTAssertFalse(TrackHub.hasTrackingUsageDescription(value), "\(String(describing: value))")
        }
        XCTAssertTrue(TrackHub.hasTrackingUsageDescription("Measures which ad brought you here."))
        XCTAssertFalse(shouldDelay(hasUsageDescription: false))
        XCTAssertTrue(shouldDelay(hasUsageDescription: true))
        // The other gates are unchanged.
        XCTAssertFalse(shouldDelay(status: .denied))
        XCTAssertFalse(shouldDelay(installAlreadySent: true))
        XCTAssertFalse(shouldDelay(integrationTest: true))
    }

    // MARK: - didBecomeActive

    func testDidBecomeActiveReleasesHoldOnceATTIsResolvedByAnyCaller() {
        let resolved: [TrackHubTrackingAuthorizationStatus] = [.authorized, .denied, .restricted, .unavailable]
        for status in resolved {
            var hold = ATTConsentDelayState()
            let timer = UUID()
            hold.start(token: timer, deadline: firstOpen.addingTimeInterval(120))
            // Apple's alert itself resigns and re-activates the app; while it
            // is unanswered the hold continues.
            XCTAssertFalse(hold.observe(status: .notDetermined,
                now: firstOpen.addingTimeInterval(5)))
            XCTAssertTrue(hold.isActive)
            // A prompt presented through ATTrackingManager has no TrackHub callback.
            XCTAssertTrue(hold.observe(status: status,
                now: firstOpen.addingTimeInterval(6)), "\(status)")
            XCTAssertFalse(hold.isActive)
            // Later triggers cannot repeat the release side effects.
            XCTAssertFalse(hold.observe(status: status, now: firstOpen.addingTimeInterval(7)))
            XCTAssertFalse(hold.release())
            XCTAssertFalse(hold.expire(token: timer))
        }
    }

    func testDidBecomeActiveEndsHoldWhoseDeadlinePassedWhileSuspended() {
        var hold = ATTConsentDelayState()
        let timer = UUID()
        let deadline = firstOpen.addingTimeInterval(120)
        hold.start(token: timer, deadline: deadline)
        XCTAssertFalse(hold.observe(status: .notDetermined,
            now: deadline.addingTimeInterval(-0.001)))
        XCTAssertTrue(hold.isActive)
        XCTAssertTrue(hold.observe(status: .notDetermined, now: deadline))
        XCTAssertFalse(hold.isActive)
        // The suspended timer may still fire after resume; it is inert.
        XCTAssertFalse(hold.expire(token: timer))
    }

    func testTimerReleasesOnlyTheGenerationThatScheduledIt() {
        var hold = ATTConsentDelayState()
        let replaced = UUID()
        let current = UUID()
        hold.start(token: replaced, deadline: firstOpen.addingTimeInterval(120))
        hold.start(token: current, deadline: firstOpen.addingTimeInterval(120))
        XCTAssertFalse(hold.expire(token: replaced))
        XCTAssertTrue(hold.isActive)
        XCTAssertTrue(hold.expire(token: current))
        XCTAssertFalse(hold.isActive)
    }

    // MARK: - Leaving the app during the hold

    func testBackgroundTimeIsRequestedOnlyBeforeTheInstallIsAcknowledged() {
        XCTAssertTrue(TrackHub.shouldBeginFirstOpenBackgroundTask(
            installAcknowledged: false, privacyStopped: false, runtimeCircuitOpen: false))
        XCTAssertFalse(TrackHub.shouldBeginFirstOpenBackgroundTask(
            installAcknowledged: true, privacyStopped: false, runtimeCircuitOpen: false))
        XCTAssertFalse(TrackHub.shouldBeginFirstOpenBackgroundTask(
            installAcknowledged: false, privacyStopped: true, runtimeCircuitOpen: false))
        XCTAssertFalse(TrackHub.shouldBeginFirstOpenBackgroundTask(
            installAcknowledged: false, privacyStopped: false, runtimeCircuitOpen: true))

        // Kept while the hold will build the install or the install is queued.
        XCTAssertTrue(TrackHub.shouldKeepFirstOpenBackgroundTask(
            attConsentDelayActive: true, installQueued: false, measurementStopped: false))
        XCTAssertTrue(TrackHub.shouldKeepFirstOpenBackgroundTask(
            attConsentDelayActive: false, installQueued: true, measurementStopped: false))
        XCTAssertFalse(TrackHub.shouldKeepFirstOpenBackgroundTask(
            attConsentDelayActive: false, installQueued: false, measurementStopped: false))
        XCTAssertFalse(TrackHub.shouldKeepFirstOpenBackgroundTask(
            attConsentDelayActive: true, installQueued: true, measurementStopped: true))
    }

    func testRepeatedStartCannotRestartTheHoldDuringBackgroundDelivery() {
        let system = SystemBackgroundTasks()
        let task = system.makeTask()
        XCTAssertTrue(shouldDelay(backgroundDeliveryActive: task.isActive))
        // didEnterBackground released the hold and is delivering the install;
        // a start() made now (for example a bundle reload) must not stall it.
        XCTAssertTrue(task.begin())
        XCTAssertFalse(shouldDelay(backgroundDeliveryActive: task.isActive))
        XCTAssertTrue(task.end())
        XCTAssertTrue(shouldDelay(backgroundDeliveryActive: task.isActive))
    }

    func testLeavingDuringHoldSendsInstallFirstUnderOneBackgroundTask() throws {
        try withQueue { queue, url in
            var hold = ATTConsentDelayState()
            let timer = UUID()
            hold.start(token: timer, deadline: firstOpen.addingTimeInterval(120))
            // While held, the session is durable but the install is not built.
            let session = PendingReport(id: "session", path: "sdk/session", body: try body([
                "install_uid": "install-a", "session_uid": "session-a",
                "started_at": "2026-11-02T00:00:01Z", "gclid": "original-click",
                "device_id": vendorID, "device_id_type": "idfv", "limit_ad_tracking": true,
            ]), createdAt: firstOpen.addingTimeInterval(1), kind: nil, firstOpenEnrichment: eligibility)
            XCTAssertNotNil(queue.enqueue(session))
            XCTAssertNil(queue.undeliveredProductionInstall)

            // didEnterBackground, main thread: background time comes first ...
            let system = SystemBackgroundTasks()
            let task = system.makeTask()
            XCTAssertTrue(task.begin())
            XCTAssertTrue(keepBackgroundTask(hold, queue))
            // ... then TrackHub.queue closes the hold and queues the install.
            XCTAssertTrue(hold.release())
            let install = PendingReport(id: "install", path: "install", body: try body([
                "install_uid": "install-a", "occurred_at": "2026-11-02T00:00:00Z",
                "device_id": vendorID, "device_id_type": "idfv", "limit_ad_tracking": true,
            ]), createdAt: firstOpen.addingTimeInterval(30), kind: "production_install", dedupeKey: "install")
            XCTAssertNotNil(queue.enqueue(install))
            // A late ATT callback or the resumed timer is inert.
            XCTAssertFalse(hold.release())
            XCTAssertFalse(hold.expire(token: timer))
            XCTAssertTrue(keepBackgroundTask(hold, queue))

            // Install first; its exact body is persisted before HTTP.
            let sentInstall = try XCTUnwrap(queue.prepareNextForDispatch { _ in nil })
            XCTAssertEqual(sentInstall.id, install.id)
            XCTAssertTrue(sentInstall.hasBeenDispatched)
            // A late ODM refresh cannot rewrite the attempted install.
            XCTAssertEqual(queue.enqueue(PendingReport(path: "install", body: try body([
                "install_uid": "install-a", "odm_info": "late-odm",
            ]), kind: "production_install", dedupeKey: "install")), install.id)
            XCTAssertEqual(EventQueue(url: url).undeliveredProductionInstall?.body, sentInstall.body)
            // A transport retry keeps both the background time and the bytes.
            XCTAssertTrue(queue.markRetry(id: install.id, attempts: 1, nextAttemptAt: firstOpen.addingTimeInterval(31)))
            XCTAssertTrue(keepBackgroundTask(hold, queue))
            let retry = try XCTUnwrap(queue.prepareNextForDispatch {
                _ in XCTFail("An attempted install must not be enriched"); return nil
            })
            XCTAssertEqual(retry.body, sentInstall.body)

            // Accepted: the install leaves and background time ends exactly once.
            XCTAssertTrue(queue.remove(id: install.id))
            XCTAssertFalse(keepBackgroundTask(hold, queue))
            XCTAssertTrue(task.end())
            XCTAssertFalse(task.end())
            system.expirations.forEach { $0() }
            XCTAssertEqual(system.begun, [1])
            XCTAssertEqual(system.ended, [1])

            // The session buffered during the hold still gets current signals
            // at its first dispatch; identity, time and click are unchanged.
            let signals: [String: Any] = [
                "odm_info": "late-odm", "device_id": vendorID,
                "device_id_type": "idfv", "limit_ad_tracking": true,
            ]
            let sentSession = try XCTUnwrap(queue.prepareNextForDispatch {
                $0.firstOpenEnrichment?.bodyForFirstDispatch(report: $0, currentInstallUid: "install-a",
                    signals: signals, measurementAllowed: true, now: self.firstOpen.addingTimeInterval(40))
            })
            let sessionBody = try json(sentSession.body)
            XCTAssertEqual(sentSession.id, session.id)
            XCTAssertEqual(sessionBody["odm_info"] as? String, "late-odm")
            XCTAssertEqual(sessionBody["session_uid"] as? String, "session-a")
            XCTAssertEqual(sessionBody["started_at"] as? String, "2026-11-02T00:00:01Z")
            XCTAssertEqual(sessionBody["gclid"] as? String, "original-click")
        }
    }

    func testOdmCompletingInBackgroundStillReachesTheUnsentInstall() throws {
        try withQueue { queue, _ in
            var hold = ATTConsentDelayState()
            hold.start(token: UUID(), deadline: firstOpen.addingTimeInterval(120))
            var odm = GoogleOdmDeliveryState()
            let fetch = UUID()
            odm.start(token: fetch, delayDelivery: true)
            // Leaving ends only the ATT hold; the bounded ODM wait continues
            // while the background task keeps the process running.
            XCTAssertTrue(hold.release())
            XCTAssertTrue(odm.deliveryDelayActive)
            let install = PendingReport(id: "install", path: "install",
                body: try body(["install_uid": "install-a"]), kind: "production_install", dedupeKey: "install")
            XCTAssertNotNil(queue.enqueue(install))
            XCTAssertTrue(keepBackgroundTask(hold, queue))

            XCTAssertEqual(
                odm.complete(token: fetch, privacyStopped: false, runtimeCircuitOpen: false, hasValidInfo: true),
                .completed(cacheAndRefreshInstall: true, releasedDeliveryHold: true)
            )
            // reportInstallIfNeeded refreshes the same durable install in place.
            XCTAssertEqual(queue.enqueue(PendingReport(path: "install", body: try body([
                "install_uid": "install-a", "odm_info": "odm-info",
            ]), kind: "production_install", dedupeKey: "install")), install.id)
            let sent = try XCTUnwrap(queue.prepareNextForDispatch { _ in nil })
            XCTAssertEqual(sent.id, install.id)
            XCTAssertEqual(try json(sent.body)["odm_info"] as? String, "odm-info")
        }
    }

    func testHostAuthorizedATTSeenOnDidBecomeActiveLetsBufferedEventMatchInstall() throws {
        try withQueue { queue, _ in
            var hold = ATTConsentDelayState()
            hold.start(token: UUID(), deadline: firstOpen.addingTimeInterval(120))
            // Created while ATT was undetermined, so it may receive an IDFA.
            XCTAssertNotNil(queue.enqueue(PendingReport(id: "event", path: "sdk/track", body: try body([
                "install_uid": "install-a", "client_event_id": "event-a", "event_name": "ob_shown",
                "device_id": vendorID, "device_id_type": "idfv", "limit_ad_tracking": true,
            ]), createdAt: firstOpen.addingTimeInterval(2), firstOpenEnrichment: eligibility)))
            XCTAssertTrue(hold.observe(status: .authorized, now: firstOpen.addingTimeInterval(20)))

            let signals: [String: Any] = [
                "odm_info": "odm-info", "device_id": advertisingID,
                "device_id_type": "idfa", "limit_ad_tracking": false,
            ]
            var installObject: [String: Any] = ["install_uid": "install-a", "occurred_at": "2026-11-02T00:00:00Z"]
            signals.forEach { installObject[$0.key] = $0.value }
            XCTAssertNotNil(queue.enqueue(PendingReport(id: "install", path: "install", body: try body(installObject),
                createdAt: firstOpen.addingTimeInterval(20), kind: "production_install", dedupeKey: "install")))
            let enrich: (PendingReport) -> Data? = {
                $0.firstOpenEnrichment?.bodyForFirstDispatch(report: $0, currentInstallUid: "install-a",
                    signals: signals, measurementAllowed: true, now: self.firstOpen.addingTimeInterval(21))
            }
            let sentInstall = try XCTUnwrap(queue.prepareNextForDispatch(enrich: enrich))
            XCTAssertEqual(sentInstall.id, "install")
            XCTAssertTrue(queue.remove(id: sentInstall.id))
            let sentEvent = try XCTUnwrap(queue.prepareNextForDispatch(enrich: enrich))
            let installBody = try json(sentInstall.body)
            let eventBody = try json(sentEvent.body)
            for key in ["odm_info", "device_id", "device_id_type", "limit_ad_tracking"] {
                XCTAssertEqual(eventBody[key] as? NSObject, installBody[key] as? NSObject, key)
            }
            XCTAssertEqual(eventBody["client_event_id"] as? String, "event-a")
        }
    }

    // MARK: - Background task primitive

    func testBackgroundTaskBeginsOnceAndEndsExactlyOnce() {
        let system = SystemBackgroundTasks()
        let task = system.makeTask()
        XCTAssertFalse(task.isActive)
        XCTAssertTrue(task.begin())
        XCTAssertTrue(task.isActive)
        // Re-entering the background while the install is in flight reuses it.
        XCTAssertFalse(task.begin())
        XCTAssertTrue(task.end())
        XCTAssertFalse(task.end())
        XCTAssertFalse(task.isActive)
        XCTAssertEqual(system.begun, [1])
        XCTAssertEqual(system.ended, [1])
        // A later background period gets a fresh assertion.
        XCTAssertTrue(task.begin())
        XCTAssertTrue(task.end())
        XCTAssertEqual(system.ended, [1, 2])
    }

    func testExpiryEndsTaskAndLaterCompletionOrStaleExpiryIsInert() {
        let system = SystemBackgroundTasks()
        let task = system.makeTask()
        XCTAssertTrue(task.begin())
        system.expirations[0]()
        XCTAssertFalse(task.isActive)
        // The install completes after iOS already reclaimed the time.
        XCTAssertFalse(task.end())
        XCTAssertEqual(system.ended, [1])
        XCTAssertTrue(task.begin())
        // The first task's handler cannot end the second task.
        system.expirations[0]()
        XCTAssertTrue(task.isActive)
        XCTAssertTrue(task.end())
        XCTAssertEqual(system.ended, [1, 2])
    }

    func testRefusedBackgroundTimeLeavesNothingToEnd() {
        let system = SystemBackgroundTasks()
        system.refuse = true
        let task = system.makeTask()
        XCTAssertFalse(task.begin())
        XCTAssertFalse(task.isActive)
        XCTAssertFalse(task.end())
        XCTAssertTrue(system.ended.isEmpty)
        system.refuse = false
        XCTAssertTrue(task.begin())
    }

    func testExpiryOrCompletionDuringBeginEndsTheNewTaskOnce() {
        let expiringSystem = SystemBackgroundTasks()
        let expiring = expiringSystem.makeTask()
        expiringSystem.duringBegin = { expiringSystem.expirations.last?() }
        XCTAssertFalse(expiring.begin())
        XCTAssertFalse(expiring.isActive)
        XCTAssertEqual(expiringSystem.ended, [1])

        let completingSystem = SystemBackgroundTasks()
        let completing = completingSystem.makeTask()
        completingSystem.duringBegin = { XCTAssertTrue(completing.end()) }
        XCTAssertFalse(completing.begin())
        XCTAssertFalse(completing.isActive)
        XCTAssertEqual(completingSystem.ended, [1])
    }

    func testConcurrentCompletionAndExpiryEndEachTaskExactlyOnce() {
        let lock = NSLock()
        var begun: [Int] = []
        var ended: [Int] = []
        var expirations: [Int: @Sendable () -> Void] = [:]
        let task = BackgroundDeliveryTask(begin: { expiration in
            lock.lock()
            defer { lock.unlock() }
            begun.append(begun.count + 1)
            expirations[begun.count] = expiration
            return begun.count
        }, end: { identifier in
            lock.lock()
            ended.append(identifier)
            lock.unlock()
        })
        for round in 1...200 {
            XCTAssertTrue(task.begin())
            lock.lock()
            let expiry = expirations[round]!
            lock.unlock()
            // TrackHub.queue completion and the main-thread expiry handler race.
            DispatchQueue.concurrentPerform(iterations: 4) { index in
                if index.isMultiple(of: 2) { task.end() } else { expiry() }
            }
            XCTAssertFalse(task.isActive)
        }
        XCTAssertEqual(begun, Array(1...200))
        XCTAssertEqual(ended.sorted(), begun)
    }
}
