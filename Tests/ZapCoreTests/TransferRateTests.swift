import XCTest
@testable import ZapCore

final class TransferRateTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 0)

    func testTempsRestant() throws {
        var rate = TransferRate()
        rate.add(0, at: start)
        rate.add(1_000, at: start.addingTimeInterval(1))
        XCTAssertNil(rate.remaining(total: 100_000), "Trop tôt pour une estimation")
        rate.add(10_000, at: start.addingTimeInterval(10))
        XCTAssertEqual(try XCTUnwrap(rate.remaining(total: 100_000)), 90, accuracy: 0.01)
        XCTAssertNil(rate.remaining(total: -1), "Taille inconnue")
        XCTAssertEqual(try XCTUnwrap(rate.bytesPerSecond), 1_000, accuracy: 0.01)
    }

    func testSeulesLesDernieresSecondesComptent() throws {
        var rate = TransferRate(window: 10)
        for second in 0...60 { rate.add(Int64(second * 1_000), at: start.addingTimeInterval(Double(second))) }
        for second in 61...80 { rate.add(Int64(60_000 + (second - 60) * 100), at: start.addingTimeInterval(Double(second))) }
        XCTAssertEqual(try XCTUnwrap(rate.bytesPerSecond), 100, accuracy: 0.01)
    }

    func testConnexionArretee() {
        var rate = TransferRate()
        for second in 0...30 { rate.add(500, at: start.addingTimeInterval(Double(second))) }
        XCTAssertNil(rate.remaining(total: 1_000))
    }

    func testTexte() {
        XCTAssertEqual(TransferRate.label(20), "moins d'une minute")
        XCTAssertEqual(TransferRate.label(61), "encore 2 min")
        XCTAssertEqual(TransferRate.label(3_600), "encore 1 h 00")
        XCTAssertEqual(TransferRate.label(3_900), "encore 1 h 05")
    }
}
