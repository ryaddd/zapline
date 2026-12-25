import XCTest
@testable import ZapCore

final class VODSortTests: XCTestCase {
    func movie(_ title: String, rating: Double? = nil, day: Double? = nil) -> Movie {
        Movie(id: title, sourceID: UUID(), title: title, group: "G", rating: rating,
              addedAt: day.map { Date(timeIntervalSince1970: $0 * 86_400) }, locator: .direct(URL(string: "http://h.test/a.mp4")!))
    }

    func testOrders() {
        let list = [movie("Orage", rating: 5, day: 1), movie("été"), movie("Abysses", rating: 8, day: 3)]
        XCTAssertEqual(VODSort.standard.sorted(list).map(\.title), ["Orage", "été", "Abysses"])
        XCTAssertEqual(VODSort.title.sorted(list).map(\.title), ["Abysses", "été", "Orage"])
        XCTAssertEqual(VODSort.recent.sorted(list).map(\.title), ["Abysses", "Orage", "été"])
        XCTAssertEqual(VODSort.rating.sorted(list).map(\.title), ["Abysses", "Orage", "été"])
    }
}
