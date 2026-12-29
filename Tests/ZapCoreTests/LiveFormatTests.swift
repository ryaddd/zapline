import XCTest
@testable import ZapCore

final class LiveFormatTests: XCTestCase {
    private func hls(_ text: String) -> String? { LiveFormat.hls(for: URL(string: text)!)?.absoluteString }

    func testAdressesXtream() {
        XCTAssertEqual(hls("http://s:8080/live/moi/code/12.ts"), "http://s:8080/live/moi/code/12.m3u8")
        XCTAssertEqual(hls("http://s:8080/moi/code/12"), "http://s:8080/live/moi/code/12.m3u8")
        XCTAssertEqual(hls("http://s/moi/code/12.ts"), "http://s/live/moi/code/12.m3u8")
        XCTAssertEqual(hls("http://s/a%2Fb/c%23d/12.ts"), "http://s/live/a%2Fb/c%23d/12.m3u8")
        XCTAssertEqual(hls("https://s/chaine/index.m3u8?cle=1"), "https://s/chaine/index.m3u8?cle=1")
    }

    func testAdressesInconnues() {
        XCTAssertNil(hls("http://s/movie/moi/code/12.mkv"))
        XCTAssertNil(hls("http://s/movie/moi/code/12"))
        XCTAssertNil(hls("http://s/chaines/sport/direct.ts"))
        XCTAssertNil(hls("http://s/moi/code/12.ts?cle=1"))
        XCTAssertNil(hls("udp://239.0.0.1:1234"))
        XCTAssertNil(hls("file:///a/b/12.ts"))
    }

    func testMemoire() {
        let source = UUID(), other = UUID()
        var history = LiveHistory()
        history.failed(channel: "1", source: source)
        XCTAssertFalse(history.triesHLS(channel: "1", source: source))
        XCTAssertTrue(history.triesHLS(channel: "2", source: source))
        for channel in ["1", "1", "2", "3"] { history.failed(channel: channel, source: source) }
        XCTAssertFalse(history.triesHLS(channel: "4", source: source))
        XCTAssertTrue(history.triesHLS(channel: "4", source: other))
        // Une seule réussite suffit à savoir que ce fournisseur propose le HLS.
        history.worked(source: source)
        XCTAssertTrue(history.triesHLS(channel: "4", source: source))
        XCTAssertFalse(history.triesHLS(channel: "3", source: source))
    }
}
