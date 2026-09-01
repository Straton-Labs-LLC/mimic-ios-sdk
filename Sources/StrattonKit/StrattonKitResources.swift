import Foundation

/// Internal resource access kept in the library target so tests verify the
/// privacy manifest is present in the bundle clients actually receive.
enum StrattonKitResources {
    static let privacyManifestURL = Bundle.module.url(
        forResource: "PrivacyInfo",
        withExtension: "xcprivacy"
    )
}
