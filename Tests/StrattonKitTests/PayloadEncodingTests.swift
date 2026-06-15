import XCTest
@testable import StrattonKit

final class PayloadEncodingTests: XCTestCase {
    func testEncodesOnlyPresentFields() throws {
        let ev = StrattonEvent(
            eventName: "purchase",
            valueCents: 4995,
            currency: "USD",
            externalId: "ord_1",
            clickId: nil,
            deviceID: "dev-1",
            appVersion: "1.0 (1)",
            osVersion: "iOS 18.2",
            metadata: ["k": "v"]
        )
        let data = try JSONEncoder().encode(ev)
        let json = String(data: data, encoding: .utf8)!
        XCTAssertTrue(json.contains("\"event_name\":\"purchase\""))
        XCTAssertTrue(json.contains("\"value_cents\":4995"))
        XCTAssertTrue(json.contains("\"device_id\":\"dev-1\""))
        XCTAssertFalse(json.contains("click_id"), "nil fields must be omitted")
    }

    func testNameConstants() {
        XCTAssertEqual(StrattonEventName.purchase, "Purchase")
        XCTAssertEqual(StrattonEventName.addToCart, "AddToCart")
    }
}
