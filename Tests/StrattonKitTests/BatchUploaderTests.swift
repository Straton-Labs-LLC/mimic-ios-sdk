import XCTest
@testable import StrattonKit

final class BatchUploaderTests: XCTestCase {
    func testUploadIncludesPersistedQueueIDAndOccurrenceTime() async throws {
        let queue = EventQueue(fileURL: temporaryQueueURL())
        try await queue.enqueue(makeEvent())
        let initialBatch = try await queue.peek(max: 1)
        let queued = try XCTUnwrap(initialBatch.first)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        let session = URLSession(configuration: configuration)
        let requestReceived = expectation(description: "request received")
        var requestBody: Data?
        URLProtocolStub.requestHandler = { request in
            requestBody = self.bodyData(from: request)
            requestReceived.fulfill()
            return HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
        }
        defer { URLProtocolStub.requestHandler = nil }

        let config = StrattonConfig(
            publicKey: "px_test",
            secret: "sk_test",
            endpoint: URL(string: "https://example.com/collect")!,
            deviceID: "device-1",
            appVersion: "1.0 (1)",
            osVersion: "iOS 18.2"
        )
        let uploader = BatchUploader(
            configuration: ConfigurationStore(config),
            queue: queue,
            session: session,
            nowSeconds: { 1_800_000_000 }
        )

        await uploader.flush()
        await fulfillment(of: [requestReceived], timeout: 1)

        let body = try XCTUnwrap(requestBody)
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: [[String: Any]]]
        )
        let wireEvent = try XCTUnwrap(json["events"]?.first)
        XCTAssertEqual(wireEvent["event_id"] as? String, queued.id)
        XCTAssertEqual(wireEvent["event_time"] as? Int, 1_700_000_123)
        let remainingCount = await queue.count
        XCTAssertEqual(remainingCount, 0)
    }

    func testRetries408And425AndHonorsRetryAfter() async throws {
        let queue = EventQueue(fileURL: temporaryQueueURL())
        try await queue.enqueue(makeEvent())
        let session = stubbedSession()
        let lock = NSLock()
        var callCount = 0
        URLProtocolStub.requestHandler = { request in
            lock.lock()
            callCount += 1
            let currentCall = callCount
            lock.unlock()

            let status: Int
            let headers: [String: String]?
            switch currentCall {
            case 1:
                status = 408
                headers = ["Retry-After": "7"]
            case 2:
                status = 425
                headers = nil
            default:
                status = 200
                headers = nil
            }
            return HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: status,
                httpVersion: nil,
                headerFields: headers
            )!
        }
        defer { URLProtocolStub.requestHandler = nil }

        let delays = DelayRecorder()
        let uploader = makeUploader(queue: queue, session: session) {
            await delays.record($0)
        }
        await uploader.flush()

        let recordedDelays = await delays.values
        XCTAssertEqual(recordedDelays, [7_000_000_000, 1_000_000_000])
        XCTAssertEqual(callCount, 3)
        let remainingCount = await queue.count
        XCTAssertEqual(remainingCount, 0)
    }

    func testRetryAfterIsCappedToAvoidBlockingFlushIndefinitely() async throws {
        let queue = EventQueue(fileURL: temporaryQueueURL())
        try await queue.enqueue(makeEvent())
        let session = stubbedSession()
        var callCount = 0
        URLProtocolStub.requestHandler = { request in
            callCount += 1
            return HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: callCount == 1 ? 408 : 200,
                httpVersion: nil,
                headerFields: ["Retry-After": "18446744073709551615"]
            )!
        }
        defer { URLProtocolStub.requestHandler = nil }

        let delays = DelayRecorder()
        let uploader = makeUploader(queue: queue, session: session) {
            await delays.record($0)
        }
        await uploader.flush()

        let recordedDelays = await delays.values
        XCTAssertEqual(recordedDelays, [60_000_000_000])
        XCTAssertEqual(callCount, 2)
        let remainingCount = await queue.count
        XCTAssertEqual(remainingCount, 0)
    }

    func testPayloadTooLargeBatchIsSplitWithoutDiscardingEvents() async throws {
        let queue = EventQueue(fileURL: temporaryQueueURL())
        try await queue.enqueue(makeEvent(name: "first"))
        try await queue.enqueue(makeEvent(name: "second"))
        let session = stubbedSession()
        let lock = NSLock()
        var uploadedBatchSizes: [Int] = []
        URLProtocolStub.requestHandler = { request in
            let events = try self.events(in: request)
            lock.lock()
            uploadedBatchSizes.append(events.count)
            lock.unlock()
            return HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: events.count > 1 ? 413 : 200,
                httpVersion: nil,
                headerFields: nil
            )!
        }
        defer { URLProtocolStub.requestHandler = nil }

        let uploader = makeUploader(queue: queue, session: session)
        await uploader.flush()

        XCTAssertEqual(uploadedBatchSizes, [2, 1, 1])
        let remainingCount = await queue.count
        XCTAssertEqual(remainingCount, 0)
    }

    func testValidationFailureIsolatesOnlyRejectedEvent() async throws {
        let queue = EventQueue(fileURL: temporaryQueueURL())
        try await queue.enqueue(makeEvent(name: "Valid"))
        try await queue.enqueue(makeEvent(name: "Invalid"))
        let session = stubbedSession()
        let lock = NSLock()
        var attemptedNames: [[String]] = []
        URLProtocolStub.requestHandler = { request in
            let events = try self.events(in: request)
            let names = events.compactMap { $0["event_name"] as? String }
            lock.lock()
            attemptedNames.append(names)
            lock.unlock()
            return HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: names.contains("Invalid") ? 422 : 200,
                httpVersion: nil,
                headerFields: nil
            )!
        }
        defer { URLProtocolStub.requestHandler = nil }

        let uploader = makeUploader(queue: queue, session: session)
        await uploader.flush()

        XCTAssertEqual(attemptedNames, [["Valid", "Invalid"], ["Valid"], ["Invalid"]])
        let remainingCount = await queue.count
        XCTAssertEqual(remainingCount, 0)
    }

    func testAuthenticationFailureLeavesEntireBatchQueued() async throws {
        let queue = EventQueue(fileURL: temporaryQueueURL())
        try await queue.enqueue(makeEvent(name: "one"))
        try await queue.enqueue(makeEvent(name: "two"))
        let session = stubbedSession()
        var callCount = 0
        URLProtocolStub.requestHandler = { request in
            callCount += 1
            return HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: 401,
                httpVersion: nil,
                headerFields: nil
            )!
        }
        defer { URLProtocolStub.requestHandler = nil }

        let uploader = makeUploader(queue: queue, session: session)
        await uploader.flush()

        XCTAssertEqual(callCount, 1)
        let remainingCount = await queue.count
        XCTAssertEqual(remainingCount, 2)
    }

    private func temporaryQueueURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("strk-uploader-test-\(UUID().uuidString).json")
    }

    private func bodyData(from request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }

        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 1_024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let count = stream.read(buffer, maxLength: bufferSize)
            if count < 0 { return nil }
            if count == 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    private func stubbedSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        return URLSession(configuration: configuration)
    }

    private func makeUploader(
        queue: EventQueue,
        session: URLSession,
        sleep: @escaping @Sendable (UInt64) async -> Void = { _ in }
    ) -> BatchUploader {
        let config = StrattonConfig(
            publicKey: "px_test",
            secret: "sk_test",
            endpoint: URL(string: "https://example.com/collect")!,
            deviceID: "device-1",
            appVersion: "1.0 (1)",
            osVersion: "iOS 18.2"
        )
        return BatchUploader(
            configuration: ConfigurationStore(config),
            queue: queue,
            session: session,
            nowSeconds: { 1_800_000_000 },
            sleep: sleep
        )
    }

    private func events(in request: URLRequest) throws -> [[String: Any]] {
        let body = try XCTUnwrap(bodyData(from: request))
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        return try XCTUnwrap(json["events"] as? [[String: Any]])
    }

    private func makeEvent(name: String = "Purchase") -> StrattonEvent {
        StrattonEvent(
            eventName: name,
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
    }
}

private actor DelayRecorder {
    private(set) var values: [UInt64] = []

    func record(_ value: UInt64) { values.append(value) }
}

private final class URLProtocolStub: URLProtocol {
    static var requestHandler: ((URLRequest) throws -> HTTPURLResponse)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            guard let handler = Self.requestHandler else {
                throw URLError(.badServerResponse)
            }
            let response = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("{}".utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
