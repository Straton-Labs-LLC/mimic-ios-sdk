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
            metadata: ["k": "v"],
            eventTime: 1_700_000_123
        )
        let queued = QueuedEvent(id: "stable-event-id", event: ev)
        let data = try JSONEncoder().encode(StrattonWireEvent(queuedEvent: queued))
        let json = String(data: data, encoding: .utf8)!
        XCTAssertTrue(json.contains("\"event_id\":\"stable-event-id\""))
        XCTAssertTrue(json.contains("\"event_name\":\"purchase\""))
        XCTAssertTrue(json.contains("\"event_time\":1700000123"))
        XCTAssertTrue(json.contains("\"value_cents\":4995"))
        XCTAssertTrue(json.contains("\"device_id\":\"dev-1\""))
        XCTAssertFalse(json.contains("click_id"), "nil fields must be omitted")
    }

    func testQueueIDAndOccurrenceTimeRemainStableAcrossRetryEncoding() throws {
        let event = StrattonEvent(
            eventName: "Purchase",
            valueCents: 4995,
            currency: "USD",
            externalId: "order-1",
            clickId: nil,
            deviceID: "device-1",
            appVersion: "1.0 (1)",
            osVersion: "iOS 18.2",
            metadata: nil,
            eventTime: 1_700_000_123
        )
        let queued = QueuedEvent(id: "queue-uuid", event: event)
        let encoder = JSONEncoder()

        let firstAttempt = try encoder.encode(
            StrattonBatch(events: [StrattonWireEvent(queuedEvent: queued)])
        )
        let retryAttempt = try encoder.encode(
            StrattonBatch(events: [StrattonWireEvent(queuedEvent: queued)])
        )

        let firstPayload = try XCTUnwrap(
            JSONSerialization.jsonObject(with: firstAttempt) as? NSDictionary
        )
        let retryPayload = try XCTUnwrap(
            JSONSerialization.jsonObject(with: retryAttempt) as? NSDictionary
        )
        XCTAssertEqual(firstPayload, retryPayload)

        let payload = try XCTUnwrap(retryPayload as? [String: [[String: Any]]])
        let wireEvent = try XCTUnwrap(payload["events"]?.first)
        XCTAssertEqual(wireEvent["event_id"] as? String, "queue-uuid")
        XCTAssertEqual(wireEvent["event_time"] as? Int, 1_700_000_123)
    }

    func testNameConstants() {
        XCTAssertEqual(StrattonEventName.purchase, "Purchase")
        XCTAssertEqual(StrattonEventName.addToCart, "AddToCart")
    }
}
