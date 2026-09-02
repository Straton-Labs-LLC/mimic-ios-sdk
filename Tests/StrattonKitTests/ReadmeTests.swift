import XCTest

final class ReadmeTests: XCTestCase {
    func testSwiftPackageManagerInstructionsUseMimicRepositoryURL() throws {
        let readmeURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("README.md")
        let readme = try String(contentsOf: readmeURL, encoding: .utf8)

        XCTAssertTrue(
            readme.contains("https://github.com/Straton-Labs-LLC/mimic-ios-sdk")
        )
        XCTAssertFalse(
            readme.contains("https://github.com/Straton-Labs-LLC/stratton-ios-sdk")
        )
    }
}
