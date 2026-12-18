import Foundation
import XCTest
@testable @_spi(Testing) import TrackHub

final class CrashContainmentTests: XCTestCase {
    func testCyclicFoundationContainersAreRejectedWithoutRecursiveSerialization() {
        let cycle = NSMutableDictionary()
        cycle.setObject(cycle, forKey: "self" as NSString)
        defer { cycle.removeAllObjects() }
        XCTAssertNil(EventParameterSnapshot.copy(["cycle": cycle]))
        let array = NSMutableArray()
        array.add(array)
        defer { array.removeAllObjects() }
        XCTAssertNil(EventParameterSnapshot.copy(["array": array]))
    }

    func testParameterSnapshotBoundsAndDetachesMutableContainers() {
        let array = NSMutableArray(array: [true, NSNull(), 7])
        let shared = NSMutableDictionary(dictionary: ["values": array])
        let snapshot = EventParameterSnapshot.copy(["a": shared, "b": shared])
        array.add("late"); shared["extra"] = true
        let first = snapshot?["a"] as? [String: Any]
        XCTAssertEqual((first?["values"] as? [Any])?.count, 3)
        XCTAssertNil(first?["extra"])
        XCTAssertNotNil(snapshot?["b"])
        XCTAssertNil(EventParameterSnapshot.copy(["large": String(repeating: "x", count: 65537)]))
        XCTAssertNil(EventParameterSnapshot.copy(["wide": Array(repeating: 0, count: 3000)]))
        XCTAssertNil(EventParameterSnapshot.copy(["nan": Double.nan]))
        XCTAssertNil(EventParameterSnapshot.copy(["unsupported": Date()]))
        var deep: Any = "leaf"
        for _ in 0..<100 { deep = ["next": deep] }
        XCTAssertNil(EventParameterSnapshot.copy(["deep": deep]))
    }

    func testConversionEncodingDoesNotTrapOnExtremeIntegers() {
        func fine(low: Int, high: Int, revenue: Int) -> Int? {
            ConversionEncoder.encode(schema: .init(schemaVersion: 1, rules: [
                .init(from: 0, to: 63, event: "purchase", revenueLowCents: low, revenueHighCents: high)
            ]), event: "purchase", revenueCents: revenue)?.fine
        }
        XCTAssertEqual(fine(low: .min, high: .max, revenue: 0), 32)
        XCTAssertEqual(fine(low: .min, high: .min + 1, revenue: .max), 63)
        XCTAssertEqual(fine(low: .max - 1, high: .max, revenue: .max), 63)
        XCTAssertEqual(fine(low: .max - 1, high: .max, revenue: .min), 0)
    }

    func testCorruptFineRangesAndCoarseValuesAreRejected() {
        for rule in [
            ConversionSchema.Rule(from: .min, to: .max, event: "event"),
            .init(from: 64, to: 64, event: "event"),
            .init(from: 5, to: 4, event: "event"),
            .init(from: 0, to: 3, event: "event", coarse: "invalid"),
        ] {
            XCTAssertNil(ConversionEncoder.encode(schema: .init(schemaVersion: 1, rules: [rule]), event: "event", revenueCents: .max))
        }
    }

    func testBoundedReadAcceptsExactLimitAndRejectsSparseOversizedFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("hello".utf8).write(to: url)
        XCTAssertEqual(try BoundedFile.read(url, maxBytes: 5), Data("hello".utf8))
        XCTAssertThrowsError(try BoundedFile.read(url, maxBytes: 4))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 128 * 1024 * 1024)
        try handle.close()
        XCTAssertThrowsError(try BoundedFile.read(url, maxBytes: 64)) { error in
            guard case BoundedFile.Failure.oversized = error else { return XCTFail("Wrong error") }
        }
    }

    func testUnreadableQueueRecoveryStillEnforcesSizeLimit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = directory.appendingPathComponent("queue.json")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let queue = EventQueue(maxBytes: 1024, url: file)
        try FileManager.default.removeItem(at: file)
        try Data(repeating: 32, count: 4096).write(to: file)
        XCTAssertNotNil(queue.enqueue(PendingReport(path: "sdk/track", body: Data("{}".utf8), createdAt: Date())))
        XCTAssertEqual(queue.count, 1)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains { $0.contains(".corrupt-") })
        XCTAssertLessThanOrEqual(try Data(contentsOf: file).count, 1024)
    }
}
