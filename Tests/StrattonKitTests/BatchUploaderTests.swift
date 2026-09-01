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

    private func makeEvent() -> StrattonEvent {
        StrattonEvent(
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
    }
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
