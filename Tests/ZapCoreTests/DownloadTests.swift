import XCTest
@testable import ZapCore

final class DownloadTests: XCTestCase {
    let source = UUID()

    func movie(_ id: String, _ locator: StreamLocator? = nil) -> DownloadItem {
        DownloadItem(movie: Movie(id: id, sourceID: source, title: id, group: "G", locator: locator ?? .xtreamMovie(id: id, ext: "MKV")))
    }

    func episode(_ series: String, _ season: Int, _ number: Int) -> DownloadItem {
        DownloadItem(episode: Episode(id: "\(series)\(season)\(number)", season: season, number: number, title: "E", locator: .xtreamEpisode(id: "1", ext: "mp4")),
                     of: Series(id: series, sourceID: source, title: series, group: "G"))
    }

    func testOnlyOneRunsAtATime() {
        var queue = DownloadQueue()
        queue.add(movie("a")); queue.add(movie("b")); queue.add(movie("a"))
        XCTAssertEqual(queue.items.count, 2)
        XCTAssertEqual(queue.next?.id, "a")
        queue.set("a", .running)
        XCTAssertNil(queue.next)
        queue.set("a", .failed, failure: "réseau")
        XCTAssertEqual(queue.next?.id, "b")
        queue.set("b", .done, bytes: 500)
        XCTAssertNil(queue.next)
        XCTAssertEqual(queue.totalBytes, 500)
    }

    func testNeighbourEpisodes() {
        var queue = DownloadQueue()
        for item in [episode("S", 2, 1), episode("S", 1, 2), episode("S", 1, 1), episode("T", 1, 3)] { queue.add(item) }
        for id in ["S11", "S12", "S21", "T13"] { queue.set(id, .done) }
        XCTAssertEqual(queue.episode(1, from: "S12")?.id, "S21")
        XCTAssertEqual(queue.episode(-1, from: "S12")?.id, "S11")
        XCTAssertNil(queue.episode(1, from: "S21"))
        XCTAssertNil(queue.episode(-1, from: "T13"))
        // Un épisode pas encore téléchargé n'est pas proposé.
        queue.set("S12", .waiting)
        XCTAssertEqual(queue.episode(1, from: "S11")?.id, "S21")
    }

    func testLiveAndHLSAreRefused() {
        var queue = DownloadQueue()
        queue.add(movie("live", .xtreamLive(id: "1")))
        queue.add(movie("hls", .direct(URL(string: "http://a.test/film.m3u8?t=1")!)))
        XCTAssertTrue(queue.items.isEmpty)
        XCTAssertTrue(movie("a").fileName.hasSuffix(".mkv"))
    }

    func testEpisodesAreGroupedAndSorted() {
        var queue = DownloadQueue()
        for item in [episode("B", 2, 1), episode("A", 1, 1), episode("B", 1, 10), episode("B", 1, 2), movie("film")] { queue.add(item) }
        XCTAssertEqual(queue.series.map(\.title), ["B", "A"])
        XCTAssertEqual(queue.series[0].episodes.map(\.id), ["B12", "B110", "B21"])
        XCTAssertEqual(queue.movies.map(\.id), ["film"])
    }

    func testSavedQueueHasNoCredentials() throws {
        var queue = DownloadQueue()
        queue.add(movie("a"))
        let data = try JSONEncoder().encode(queue)
        XCTAssertEqual(try JSONDecoder().decode(DownloadQueue.self, from: data).items, queue.items)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("http"))
    }
}
