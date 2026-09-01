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
                      metadata: nil, eventTime: 1_700_000_000)
    }

    func testEnqueuePeekRemoveRoundTrip() async throws {
        let url = tempURL()
        let q = EventQueue(fileURL: url)
        try await q.enqueue(makeEvent("a"))
        try await q.enqueue(makeEvent("b"))

        let batch = try await q.peek(max: 10)
        XCTAssertEqual(batch.map { $0.event.eventName }, ["a", "b"])

        try await q.remove(ids: [batch[0].id])
        let after = try await q.peek(max: 10)
        XCTAssertEqual(after.map { $0.event.eventName }, ["b"])
    }

    func testPersistsAcrossInstances() async throws {
        let url = tempURL()
        let q1 = EventQueue(fileURL: url)
        try await q1.enqueue(makeEvent("persisted"))

        let q2 = EventQueue(fileURL: url) // simulates app relaunch
        let batch = try await q2.peek(max: 10)
        XCTAssertEqual(batch.map { $0.event.eventName }, ["persisted"])
        XCTAssertEqual(batch.first?.event.eventTime, 1_700_000_000)
        XCTAssertNotNil(batch.first?.id)
    }

    func testMutationsAppendDeltasWithoutRewritingFullSnapshot() async throws {
        let url = tempURL()
        let journalURL = url.appendingPathExtension("journal")
        let queue = EventQueue(fileURL: url)

        try await queue.enqueue(makeEvent("first"))
        let firstAppend = try Data(contentsOf: journalURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        try await queue.enqueue(makeEvent("second"))
        let secondAppend = try Data(contentsOf: journalURL)
        XCTAssertTrue(secondAppend.starts(with: firstAppend))
        XCTAssertGreaterThan(secondAppend.count, firstAppend.count)

        let batch = try await queue.peek(max: 1)
        let firstID = try XCTUnwrap(batch.first?.id)
        try await queue.remove(ids: [firstID])
        let removalAppend = try Data(contentsOf: journalURL)
        XCTAssertTrue(removalAppend.starts(with: secondAppend))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testLoadsQueueWrittenBeforeEventTimeWasAdded() async throws {
        let url = tempURL()
        let legacy = """
        [{"id":"legacy-id","event":{"event_name":"Purchase","device_id":"device"}}]
        """
        try Data(legacy.utf8).write(to: url)

        let queue = EventQueue(fileURL: url)
        let batch = try await queue.peek(max: 10)

        XCTAssertEqual(batch.first?.id, "legacy-id")
        XCTAssertEqual(batch.first?.event.eventName, "Purchase")
        XCTAssertNil(batch.first?.event.eventTime)
    }

    func testCapMaxBatchSize() async throws {
        let q = EventQueue(fileURL: tempURL())
        for i in 0..<60 { try await q.enqueue(makeEvent("e\(i)")) }
        let batch = try await q.peek(max: 50)
        XCTAssertEqual(batch.count, 50)
    }

    func testFailedEnqueueWriteIsReportedAndRetriedFromMemory() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("strk-blocked-\(UUID().uuidString)")
        try Data("not a directory".utf8).write(to: base)
        defer { try? FileManager.default.removeItem(at: base) }

        let url = base.appendingPathComponent("queue.json")
        let queue = EventQueue(fileURL: url)

        do {
            try await queue.enqueue(makeEvent("retained"))
            XCTFail("Expected persistence to fail")
        } catch {
            let retainedCount = await queue.count
            XCTAssertEqual(retainedCount, 1)
        }

        try FileManager.default.removeItem(at: base)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        let retried = try await queue.peek(max: 10)
        XCTAssertEqual(retried.map { $0.event.eventName }, ["retained"])

        let relaunched = EventQueue(fileURL: url)
        let persisted = try await relaunched.peek(max: 10)
        XCTAssertEqual(persisted.map { $0.event.eventName }, ["retained"])
    }

    func testFailedRemovalWriteDoesNotReExposeAcceptedEvent() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("strk-removal-\(UUID().uuidString)", isDirectory: true)
        let url = base.appendingPathComponent("queue.json")
        defer { try? FileManager.default.removeItem(at: base) }

        let queue = EventQueue(fileURL: url)
        try await queue.enqueue(makeEvent("accepted"))
        let initialBatch = try await queue.peek(max: 1)
        let queued = try XCTUnwrap(initialBatch.first)

        try FileManager.default.removeItem(at: base)
        try Data("not a directory".utf8).write(to: base)

        do {
            try await queue.remove(ids: [queued.id])
            XCTFail("Expected persistence to fail")
        } catch {
            let retainedCount = await queue.count
            XCTAssertEqual(retainedCount, 0)
        }

        try FileManager.default.removeItem(at: base)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        let retried = try await queue.peek(max: 10)
        XCTAssertTrue(retried.isEmpty)
        let relaunched = EventQueue(fileURL: url)
        let persisted = try await relaunched.peek(max: 10)
        XCTAssertTrue(persisted.isEmpty)
    }
}
