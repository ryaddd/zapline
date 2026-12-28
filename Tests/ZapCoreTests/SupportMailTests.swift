import XCTest
@testable import ZapCore

final class SupportMailTests: XCTestCase {
    func testMailPrepare() throws {
        let url = try XCTUnwrap(SupportMail.url(version: "0.5.0 (12)", system: "iOS 26.2", device: "iPhone17,1"))
        XCTAssertTrue(url.absoluteString.hasPrefix("mailto:zapelio.support@gmail.com?subject="), url.absoluteString)
        XCTAssertFalse(url.absoluteString.contains(" "))
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.first?.value, "Problème dans Zapelio 0.5.0 (12)")
        XCTAssertTrue(try XCTUnwrap(items.last?.value).hasSuffix("iOS 26.2\niPhone17,1"))
    }
}
