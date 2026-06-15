import XCTest
@testable import StrattonKit

final class EventQueueTests: XCTestCase {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("strk-test-\(UUID().uuidString).json")
    }

    private func makeEvent(_ name: String) -> StrattonEvent {
        StrattonEvent(eventName: name, valueCents: nil, currency: nil, externalId: nil,
                      clickId: nil, deviceID: "d", appVersion: "1", osVersion: "iOS",
                      metadata: nil)
    }

    func testEnqueuePeekRemoveRoundTrip() async throws {
        let url = tempURL()
        let q = EventQueue(fileURL: url)
        await q.enqueue(makeEvent("a"))
        await q.enqueue(makeEvent("b"))

        let batch = await q.peek(max: 10)
        XCTAssertEqual(batch.map { $0.event.eventName }, ["a", "b"])

        await q.remove(ids: [batch[0].id])
        let after = await q.peek(max: 10)
        XCTAssertEqual(after.map { $0.event.eventName }, ["b"])
    }

    func testPersistsAcrossInstances() async throws {
        let url = tempURL()
        let q1 = EventQueue(fileURL: url)
        await q1.enqueue(makeEvent("persisted"))

        let q2 = EventQueue(fileURL: url) // simulates app relaunch
        let batch = await q2.peek(max: 10)
        XCTAssertEqual(batch.map { $0.event.eventName }, ["persisted"])
    }

    func testCapMaxBatchSize() async throws {
        let q = EventQueue(fileURL: tempURL())
        for i in 0..<60 { await q.enqueue(makeEvent("e\(i)")) }
        let batch = await q.peek(max: 50)
        XCTAssertEqual(batch.count, 50)
    }
}
