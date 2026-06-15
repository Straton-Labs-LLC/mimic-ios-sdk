import Foundation
import CryptoKit

/// HMAC-SHA256 over "\(timestamp).\(body)", hex-encoded. MUST match the server's
/// signPayload() in apps/web/lib/pixel-hmac.ts.
enum HMACSigner {
    static func sign(secret: String, timestamp: Int, body: String) -> String {
        let key = SymmetricKey(data: Data(secret.utf8))
        let mac = HMAC<SHA256>.authenticationCode(
            for: Data("\(timestamp).\(body)".utf8),
            using: key
        )
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    /// The full `X-Stratton-Signature` header value.
    static func header(secret: String, timestamp: Int, body: String) -> String {
        "t=\(timestamp),v1=\(sign(secret: secret, timestamp: timestamp, body: body))"
    }
}
