import XCTest
@testable import StrattonKit

final class HMACSignerTests: XCTestCase {
    func testHexIsDeterministicAnd64Chars() {
        let a = HMACSigner.sign(secret: "sk_live_x", timestamp: 1700000000, body: "{}")
        let b = HMACSigner.sign(secret: "sk_live_x", timestamp: 1700000000, body: "{}")
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.count, 64)
        XCTAssertTrue(a.allSatisfy { "0123456789abcdef".contains($0) })
    }

    func testSensitiveToEveryInput() {
        let base = HMACSigner.sign(secret: "s", timestamp: 1, body: "x")
        XCTAssertNotEqual(base, HMACSigner.sign(secret: "s2", timestamp: 1, body: "x"))
        XCTAssertNotEqual(base, HMACSigner.sign(secret: "s", timestamp: 2, body: "x"))
        XCTAssertNotEqual(base, HMACSigner.sign(secret: "s", timestamp: 1, body: "y"))
    }

    func testHeaderFormat() {
        let h = HMACSigner.header(secret: "s", timestamp: 42, body: "{}")
        XCTAssertTrue(h.hasPrefix("t=42,v1="))
        XCTAssertEqual(h.split(separator: ",").count, 2)
    }

    // Cross-language parity: this exact (secret, t, body) must equal the value
    // produced by Plan 1's signPayload(). Regenerate with:
    //   node -e "const c=require('crypto');console.log(c.createHmac('sha256','sk_test').update('1700000000.{\"event_name\":\"purchase\"}').digest('hex'))"
    func testKnownVectorMatchesServer() {
        let sig = HMACSigner.sign(
            secret: "sk_test",
            timestamp: 1700000000,
            body: "{\"event_name\":\"purchase\"}"
        )
        // Replace with the node-computed value during implementation if the
        // build environment differs; CryptoKit + Node use identical HMAC-SHA256.
        XCTAssertEqual(sig, "15c912e7b424b54ab6e6caa03ac1e12c1545bea571a9989529ecd3343ab03305")
        XCTAssertEqual(sig.count, 64)
    }
}
