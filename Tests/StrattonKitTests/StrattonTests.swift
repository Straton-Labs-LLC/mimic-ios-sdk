import XCTest
@testable import StrattonKit

final class StrattonTests: XCTestCase {
    func testResetIdentityClearsFallbackWithoutOverridingExplicitID() {
        let sdk = makeSDK()

        sdk.identify(externalId: "user-a")
        XCTAssertEqual(sdk.resolvedExternalID(explicit: nil), "user-a")

        sdk.resetIdentity()
        XCTAssertNil(sdk.resolvedExternalID(explicit: nil))
        XCTAssertEqual(sdk.resolvedExternalID(explicit: "event-owner"), "event-owner")
    }

    func testReconfigureStopsPreviousReachabilityMonitor() {
        var monitors: [ReachabilityMonitorSpy] = []
        let sdk = Stratton(
            queueFileURL: temporaryQueueURL(),
            reachabilityFactory: { _ in
                let monitor = ReachabilityMonitorSpy()
                monitors.append(monitor)
                return monitor
            },
            schedulesFlushTimer: false
        )

        sdk.configure(publicKey: "first", secret: "first")
        sdk.configure(publicKey: "second", secret: "second")

        XCTAssertEqual(monitors.count, 2)
        XCTAssertEqual(monitors[0].startCount, 1)
        XCTAssertEqual(monitors[0].stopCount, 1)
        XCTAssertEqual(monitors[1].startCount, 1)
        XCTAssertEqual(monitors[1].stopCount, 0)
    }

    func testReconfigureReusesQueueAndUploaderInstances() throws {
        let sdk = makeSDK()
        sdk.configure(publicKey: "first", secret: "first")

        let firstQueue: EventQueue = try child(named: "queue", of: sdk)
        let firstUploader: BatchUploader = try child(named: "uploader", of: sdk)

        sdk.configure(publicKey: "second", secret: "second")

        let secondQueue: EventQueue = try child(named: "queue", of: sdk)
        let secondUploader: BatchUploader = try child(named: "uploader", of: sdk)
        XCTAssertTrue(firstQueue === secondQueue)
        XCTAssertTrue(firstUploader === secondUploader)
    }

    private func makeSDK() -> Stratton {
        Stratton(
            queueFileURL: temporaryQueueURL(),
            reachabilityFactory: { _ in ReachabilityMonitorSpy() },
            schedulesFlushTimer: false
        )
    }

    private func temporaryQueueURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("strk-sdk-test-\(UUID().uuidString).json")
    }

    private func child<T>(named name: String, of value: Any) throws -> T {
        let child = try XCTUnwrap(Mirror(reflecting: value).children.first { $0.label == name })
        return try XCTUnwrap(child.value as? T)
    }
}

private final class ReachabilityMonitorSpy: ReachabilityMonitoring {
    private(set) var startCount = 0
    private(set) var stopCount = 0

    func start() { startCount += 1 }
    func stop() { stopCount += 1 }
}
