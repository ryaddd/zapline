import XCTest
@testable import ZapCore

final class FreePlanTests: XCTestCase {
    func testGratuitUneSeuleListe() {
        XCTAssertTrue(FreePlan.canAddSource(existing: 0, isPremium: false))
        XCTAssertFalse(FreePlan.canAddSource(existing: 1, isPremium: false))
        // Quelqu'un qui en avait déjà trois avant la version payante les garde, sans pouvoir en ajouter.
        XCTAssertFalse(FreePlan.canAddSource(existing: 3, isPremium: false))
    }

    func testPremiumSansLimite() {
        for count in [0, 1, 2, 10] { XCTAssertTrue(FreePlan.canAddSource(existing: count, isPremium: true)) }
    }
}
