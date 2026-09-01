import XCTest
@testable import StrattonKit

final class PrivacyManifestTests: XCTestCase {
    func testPrivacyManifestIsBundledAndDeclaresTrackingData() throws {
        let url = try XCTUnwrap(StrattonKitResources.privacyManifestURL)
        let data = try Data(contentsOf: url)
        let manifest = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any]
        )

        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, true)
        XCTAssertEqual(manifest["NSPrivacyTrackingDomains"] as? [String], ["app.trymimic.ai"])

        let collected = try XCTUnwrap(
            manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]]
        )
        let declaredTypes = Set(collected.compactMap {
            $0["NSPrivacyCollectedDataType"] as? String
        })
        XCTAssertTrue(declaredTypes.isSuperset(of: [
            "NSPrivacyCollectedDataTypeDeviceID",
            "NSPrivacyCollectedDataTypeUserID",
            "NSPrivacyCollectedDataTypePurchaseHistory",
            "NSPrivacyCollectedDataTypeProductInteraction",
            "NSPrivacyCollectedDataTypeOtherUsageData",
        ]))
        XCTAssertTrue(collected.allSatisfy {
            $0["NSPrivacyCollectedDataTypeLinked"] as? Bool == true
                && $0["NSPrivacyCollectedDataTypeTracking"] as? Bool == true
        })
    }

    func testPrivacyManifestDeclaresUserDefaultsRequiredReason() throws {
        let url = try XCTUnwrap(StrattonKitResources.privacyManifestURL)
        let data = try Data(contentsOf: url)
        let manifest = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any]
        )
        let accessedAPIs = try XCTUnwrap(
            manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]]
        )
        let userDefaults = try XCTUnwrap(accessedAPIs.first {
            $0["NSPrivacyAccessedAPIType"] as? String
                == "NSPrivacyAccessedAPICategoryUserDefaults"
        })

        XCTAssertEqual(userDefaults["NSPrivacyAccessedAPITypeReasons"] as? [String], ["CA92.1"])
    }
}
