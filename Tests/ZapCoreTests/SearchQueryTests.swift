import XCTest
@testable import ZapCore

final class SearchQueryTests: XCTestCase {
    let titles = ["FR| La Forêt noire", "Noir désir", "Forêt", "Le Lac"]

    func find(_ text: String) -> [String] { SearchQuery(text).filter(titles) { $0 } }

    func testIgnoresAccentsCaseAndWordOrder() {
        XCTAssertEqual(find("NOIRE foret"), ["FR| La Forêt noire"])
        XCTAssertEqual(find("désert"), [])
    }

    func testTitlesStartingWithTheTextComeFirst() {
        XCTAssertEqual(find(" forêt "), ["Forêt", "FR| La Forêt noire"])
    }

    func testBlankTextKeepsEverything() {
        XCTAssertTrue(SearchQuery("  ").isEmpty)
        XCTAssertEqual(find("  "), titles)
    }
}
