import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Immutable configuration captured at `Stratton.configure(...)`.
public struct StrattonConfig {
    public let publicKey: String
    /// Per-pixel client token — see README "Security model". Used to HMAC-sign.
    public let secret: String
    public let endpoint: URL
    public let deviceID: String
    public let appVersion: String
    public let osVersion: String

    public init(
        publicKey: String,
        secret: String,
        endpoint: URL,
        deviceID: String,
        appVersion: String,
        osVersion: String
    ) {
        self.publicKey = publicKey
        self.secret = secret
        self.endpoint = endpoint
        self.deviceID = deviceID
        self.appVersion = appVersion
        self.osVersion = osVersion
    }

    static func appVersionString() -> String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        return "\(v) (\(b))"
    }

    static func osVersionString() -> String {
        #if canImport(UIKit)
        return "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
        #else
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        #endif
    }
}
