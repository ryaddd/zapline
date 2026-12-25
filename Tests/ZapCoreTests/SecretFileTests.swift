import XCTest
@testable import ZapCore

final class SecretFileTests: XCTestCase {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var path: String { folder.appendingPathComponent("sources.secret").path }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func secret(_ name: String) -> SourceSecret {
        SourceSecret(url: URL(string: "http://h.test:8080")!, username: name, password: "p")
    }

    func testRoundTripDeleteAndPrivateFile() throws {
        let (a, b) = (UUID(), UUID())
        XCTAssertNil(SecretFile(folder: folder).load(a))
        try SecretFile(folder: folder).save(secret("a"), for: a)
        try SecretFile(folder: folder).save(secret("b"), for: b)
        XCTAssertEqual(SecretFile(folder: folder).load(a), secret("a"))
        XCTAssertEqual(SecretFile(folder: folder).load(b), secret("b"))
        let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        try SecretFile(folder: folder).delete(a)
        XCTAssertNil(SecretFile(folder: folder).load(a))
        XCTAssertEqual(SecretFile(folder: folder).load(b), secret("b"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["sources.secret"])
    }

    func testDamagedFileIsNotOverwritten() throws {
        try SecretFile(folder: folder).save(secret("a"), for: UUID())
        try Data("abîmé".utf8).write(to: URL(fileURLWithPath: path))
        XCTAssertThrowsError(try SecretFile(folder: folder).save(secret("b"), for: UUID()))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data("abîmé".utf8))
    }
}
