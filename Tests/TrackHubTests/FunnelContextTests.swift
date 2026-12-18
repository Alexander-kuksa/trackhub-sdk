import XCTest
@testable import TrackHub

final class FunnelContextTests: XCTestCase {
    func testTwoIndependentOrdersAndWebJourney() throws {
        let image = TrackHubFunnelContext(feature: "image", placement: "editor", funnel: "ad_demo",
                                          acquisition: "web", sku: "image.week", attempt: "first")
        let video = TrackHubFunnelContext(feature: "video", placement: "export", acquisition: "web",
                                          sku: "video.week", attempt: "second")
        let b = try XCTUnwrap(video.parameters(order: "22", product: "video.week"))
        let a = try XCTUnwrap(image.parameters(order: "11", product: "image.week"))
        XCTAssertEqual(a["order"] as? String, "11")
        XCTAssertEqual(a["attempt"] as? String, "first")
        XCTAssertEqual(b["attempt"] as? String, "second")
        XCTAssertEqual(b["outcome"] as? String, "success")
        XCTAssertEqual(b["feature"] as? String, "video")
        XCTAssertNil(image.parameters(order: "22", product: "video.week"))
        let event = try XCTUnwrap(image.eventParameters("pw_shown"))
        XCTAssertNil(event["order"])
        XCTAssertEqual(event["acquisition"] as? String, "web")
        XCTAssertEqual(event["placement"] as? String, "editor")
        XCTAssertTrue(JSONSerialization.isValidJSONObject(event))
    }

    func testLabelsAreBoundedAndCannotCarryLinks() {
        XCTAssertNil(TrackHubFunnelContext(feature: "https://private").eventParameters("open"))
        XCTAssertNil(TrackHubFunnelContext(feature: String(repeating:"a", count:65)).parameters())
        XCTAssertNil(TrackHubFunnelContext().eventParameters("purchase_cta_tapped"))
        XCTAssertNil(TrackHubFunnelContext().eventParameters("th_order_context"))
        XCTAssertNil(TrackHubFunnelContext().eventParameters("bad:name"))
        XCTAssertNotNil(TrackHubFunnelContext().eventParameters("feature_selected"))
    }

    func testNonPurchaseStatesHaveNoOrder() {
        for status in [TrackHubFunnelContext.Outcome.pending, .cancelled, .failed, .restored] {
            let context = TrackHubFunnelContext(attempt: "check", outcome: status)
            XCTAssertNil(context.parameters(order:"123",product:"video.week"))
            XCTAssertEqual(context.eventParameters("result")?["outcome"] as? String, status.rawValue)
        }
        XCTAssertNil(TrackHubFunnelContext().parameters(order: "1", product: "p"))
    }
}
