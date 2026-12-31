import XCTest
@testable import ZapCore

final class M3UTests: XCTestCase {
    let id = UUID()

    func testChannelsAttributesAndHeader() throws {
        let text = """
        \u{FEFF}#EXTM3U url-tvg="http://a.test/g.xml.gz, http://b.test/g.xml"
        #EXTINF:-1 tvg-id="TF1.fr" tvg-logo="http://a.test/tf 1.png" group-title="France, Généraliste" tvg-chno="7",TF1, la chaîne
        #EXTVLCOPT:http-user-agent=Test/2
        http://a.test/tf1.m3u8
        #EXTINF:-1,Sans attribut
        #EXTGRP:Divers
        http://a.test/x
        """
        let catalog = try M3UParser.parse(text, sourceID: id)
        XCTAssertEqual(catalog.channels.count, 2)
        let first = catalog.channels[0]
        XCTAssertEqual(first.name, "TF1, la chaîne")
        XCTAssertEqual(first.group, "France, Généraliste")
        XCTAssertEqual(first.number, 7)
        XCTAssertEqual(first.userAgent, "Test/2")
        XCTAssertEqual(first.logo?.absoluteString, "http://a.test/tf%201.png")
        XCTAssertEqual(catalog.channels[1].group, "Divers")
        XCTAssertNil(catalog.channels[1].userAgent)
        XCTAssertEqual(catalog.epgURLs.count, 2)
    }

    func testWindowsLineEndings() throws {
        let catalog = try M3UParser.parse("#EXTM3U\r\n#EXTINF:-1,A\r\nhttp://a.test/1\r\n", sourceID: id)
        XCTAssertEqual(catalog.channels.map(\.name), ["A"])
        XCTAssertEqual(catalog.channels[0].locator, .direct(URL(string: "http://a.test/1")!))
    }

    func testMoviesAndSeriesAreSeparated() throws {
        let text = """
        #EXTM3U
        #EXTINF:-1 group-title="Films",Un film (2020)
        http://a.test/movie/u/p/1.mkv
        #EXTINF:-1 group-title="Séries",Ma série S01 E01
        http://a.test/series/u/p/2.mkv
        #EXTINF:-1 group-title="Séries",Ma série S01E02 - Le retour
        http://a.test/series/u/p/3.mkv
        """
        let catalog = try M3UParser.parse(text, sourceID: id)
        XCTAssertEqual(catalog.movies.map(\.title), ["Un film (2020)"])
        XCTAssertEqual(catalog.series.count, 1)
        XCTAssertEqual(catalog.series[0].title, "Ma série")
        XCTAssertEqual(catalog.series[0].episodes.map(\.title), ["Épisode 1", "Le retour"])
    }

    func testDuplicatesGetStableDistinctIDs() throws {
        let text = "#EXTM3U\n#EXTINF:-1,A\nhttp://a.test/1\n#EXTINF:-1,A\nhttp://a.test/2"
        let one = try M3UParser.parse(text, sourceID: id).channels.map(\.id)
        XCTAssertEqual(Set(one).count, 2)
        XCTAssertEqual(one, try M3UParser.parse(text, sourceID: id).channels.map(\.id))
    }

    func testHTMLErrorPageIsRejected() {
        XCTAssertThrowsError(try M3UParser.parse("<html>expired</html>", sourceID: id))
    }

    func testLargePlaylistIsFast() throws {
        var text = "#EXTM3U\n"
        for i in 0..<30_000 {
            text += "#EXTINF:-1 tvg-id=\"c\(i)\" tvg-logo=\"http://a.test/\(i).png\" group-title=\"G\(i % 90)\",Chaîne \(i)\nhttp://a.test/\(i).ts\n"
        }
        let start = Date()
        XCTAssertEqual(try M3UParser.parse(text, sourceID: id).channels.count, 30_000)
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
    }
}

final class ReplayTests: XCTestCase {
    let programme = Programme(title: "Film", start: Date(timeIntervalSince1970: 1_700_000_000),
                              end: Date(timeIntervalSince1970: 1_700_003_600))
    let now = Date(timeIntervalSince1970: 1_700_010_000)

    func resolver(zone: String? = nil) -> StreamResolver {
        var source = Source(name: "S", kind: .xtream)
        source.serverTimeZone = zone
        return StreamResolver(source: source, secret: SourceSecret(url: URL(string: "http://h.test:8080")!, username: "u", password: "p"))
    }

    func channel(_ url: String, _ catchup: Catchup) -> Channel {
        Channel(id: "c", sourceID: UUID(), number: 1, name: "C", group: "G", locator: .direct(URL(string: url)!), catchup: catchup)
    }

    func testXtreamUsesServerTimeZone() {
        var target = channel("http://x.test", Catchup(mode: .xtream, days: 3))
        target.locator = .xtreamLive(id: "42")
        XCTAssertEqual(resolver(zone: "Europe/Paris").replayURL(for: target, programme: programme)?.absoluteString,
                       "http://h.test:8080/timeshift/u/p/60/2023-11-14:23-13/42.ts")
    }

    func testOtherModes() {
        func url(_ link: String, _ mode: Catchup.Mode, _ template: String? = nil) -> String? {
            resolver().replayURL(for: channel(link, Catchup(mode: mode, template: template, days: 3)),
                                 programme: programme, now: now)?.absoluteString
        }
        XCTAssertEqual(url("http://a.test/c?t=1", .shift), "http://a.test/c?t=1&utc=1700000000&lutc=1700010000")
        XCTAssertEqual(url("http://a.test/c/index.m3u8?t=1", .flussonic), "http://a.test/c/index-1700000000-3600.m3u8?t=1")
        XCTAssertEqual(url("http://a.test/c", .append, "?s=${start}&d={duration}"), "http://a.test/c?s=1700000000&d=3600")
        XCTAssertEqual(url("http://a.test/c", .template, "http://b.test/{Y}/{m}/{d}/{H}{M}"), "http://b.test/2023/11/14/2213")
        XCTAssertEqual(url("http://a.test/live/u/p/9.ts", .xtream), "http://a.test/timeshift/u/p/60/2023-11-14:22-13/9.ts")
    }

    func testMovingInsideReplay() {
        // Commence à 22 h 13 min 20 s, dure une heure.
        func move(_ mode: Catchup.Mode, to target: Double, from position: Double = 0, now: Date? = nil) -> (String, Double)? {
            let link = mode == .xtream ? "http://a.test/live/u/p/9.ts" : "http://a.test/c"
            return resolver().replay(of: programme, on: channel(link, Catchup(mode: mode, days: 3)), at: target, leaving: position, now: now ?? self.now)
                .map { ($0.url.absoluteString, $0.start) }
        }
        let exact = move(.shift, to: 300, from: 180)
        XCTAssertEqual(exact?.0, "http://a.test/c?utc=1700000300&lutc=1700010000")
        XCTAssertEqual(exact?.1, 300)
        // À la minute : 5 min 0 s tombe dans la minute 22 h 18, qui commence à 4 min 40 s ; il reste 56 minutes.
        let minute = move(.xtream, to: 300, from: 180)
        XCTAssertEqual(minute?.0, "http://a.test/timeshift/u/p/56/2023-11-14:22-18/9.ts")
        XCTAssertEqual(minute?.1, 280)
        // Avancer un peu ne revient jamais en arrière, et reculer recule.
        XCTAssertEqual(move(.xtream, to: 295, from: 285)?.1, 340)
        XCTAssertEqual(move(.xtream, to: 275, from: 285)?.1, 220)
        XCTAssertEqual(move(.xtream, to: -10, from: 5)?.1, 0)
        // Ni au-delà de la fin, ni au-delà de maintenant.
        XCTAssertEqual(move(.shift, to: 9000)?.1, 3595)
        XCTAssertEqual(move(.shift, to: 3000, now: programme.start.addingTimeInterval(600))?.1, 570)
    }

    func testReplayWindow() {
        let target = channel("http://a.test/c", Catchup(mode: .shift, days: 1))
        XCTAssertTrue(StreamResolver.canReplay(programme, on: target, now: now))
        XCTAssertFalse(StreamResolver.canReplay(programme, on: target, now: now.addingTimeInterval(86_400)))
        XCTAssertFalse(StreamResolver.canReplay(programme, on: target, now: programme.start.addingTimeInterval(-5)))
    }

    func testPastProgrammesFallBack() {
        let target = channel("http://a.test/c", Catchup(mode: .shift, days: 1))
        let hour = Date(timeIntervalSince1970: 1_699_999_200)
        let now = hour.addingTimeInterval(2.5 * 3600)
        func shown(_ guide: Guide, _ archive: [Programme] = [], on channel: Channel, at start: Date) -> [Programme] {
            Replay.programmes(guide: guide, archive: archive, channel: channel, from: start, to: start.addingTimeInterval(3 * 3600), now: now)
        }
        let film = Programme(title: "Film", start: hour, end: hour.addingTimeInterval(3600))
        let known = Guide(programmes: [:], idsByName: [:])
        // Sans guide : des tranches d'une heure déjà finies, puis la liste du serveur dès qu'elle existe.
        XCTAssertEqual(shown(known, on: target, at: hour).map(\.start), [hour, hour.addingTimeInterval(3600)])
        XCTAssertEqual(shown(known, [film], on: target, at: hour), [film])
        // Le guide passe toujours en premier, et rien n'est inventé au-delà de ce qui est gardé, dans le futur, ou sans replay.
        let guide = Guide(programmes: ["x": [film]], idsByName: [target.name.channelKey: "x"])
        XCTAssertEqual(shown(guide, [Programme(title: "Autre", start: hour, end: now)], on: target, at: hour), [film])
        // Un guide qui commence en cours de journée est complété par ce qui précède.
        let before = Programme(title: "Avant", start: hour.addingTimeInterval(-3600), end: hour)
        XCTAssertEqual(shown(guide, [before], on: target, at: hour.addingTimeInterval(-3600)), [before, film])
        XCTAssertTrue(shown(known, on: target, at: hour.addingTimeInterval(-3 * 86_400)).isEmpty)
        XCTAssertTrue(shown(known, on: target, at: now.addingTimeInterval(3600)).isEmpty)
        var plain = target
        plain.catchup = nil
        XCTAssertTrue(shown(known, on: plain, at: hour).isEmpty)
    }

    func testSearchInGuide() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func show(_ title: String, _ from: Double, _ to: Double) -> Programme {
            Programme(title: title, start: now.addingTimeInterval(from * 3600), end: now.addingTimeInterval(to * 3600))
        }
        var plain = channel("http://a.test/c", Catchup(mode: .shift, days: 1))
        plain.catchup = nil
        plain.epgID = "a"
        var kept = channel("http://a.test/d", Catchup(mode: .shift, days: 1))
        kept.epgID = "a"
        var other = plain
        other.epgID = "b"
        let guide = Guide(programmes: ["a": [show("L'Été indien", -3, -2), show("Journal", -2, 1), show("Été : la suite", 1, 2), show("Été ancien", -50, -49)],
                                       "b": [show("Été perdu", -5, -4), show("Été en direct", -1, 1)]], idsByName: [:])
        let found = GuideSearch(SearchQuery("ete"), guide: guide, channels: [plain, kept, other], now: now)
        XCTAssertEqual(found.past.map(\.programme.title), ["L'Été indien"])
        XCTAssertNotNil(found.past.first?.channel.catchup)
        XCTAssertEqual(found.live.map(\.programme.title), ["Été en direct"])
        XCTAssertEqual(found.upcoming.map(\.programme.title), ["Été : la suite"])
        XCTAssertTrue(GuideSearch(SearchQuery("zzz"), guide: guide, channels: [kept], now: now).isEmpty)
    }

    func testLiveAddresses() {
        XCTAssertEqual(resolver().urls(for: .xtreamLive(id: "5")).map(\.absoluteString),
                       ["http://h.test:8080/live/u/p/5.ts", "http://h.test:8080/live/u/p/5.m3u8"])
    }
}

final class DetectorTests: XCTestCase {
    func testGetPhpLinkBecomesXtreamAccount() {
        let found = SourceDetector.detect(" http://h.test:8080/get.php?username=bob&password=p%2B1&type=m3u_plus&output=ts ")
        XCTAssertEqual(found?.kind, .xtream)
        XCTAssertEqual(found?.secret, SourceSecret(url: URL(string: "http://h.test:8080")!, username: "bob", password: "p+1"))
    }

    func testPlainPlaylistAndServer() {
        XCTAssertEqual(SourceDetector.detect("https://a.test/list.m3u")?.kind, .m3u)
        XCTAssertEqual(SourceDetector.server(from: "h.test:8080/")?.absoluteString, "http://h.test:8080")
        XCTAssertNil(SourceDetector.detect("   "))
        XCTAssertNil(SourceDetector.detect("file:///etc/passwd"))
    }
}

final class XtreamTests: XCTestCase {
    func client(_ answers: [String: String]) -> XtreamClient {
        XtreamClient(secret: SourceSecret(url: URL(string: "http://h.test")!, username: "a+b", password: "p&q")) { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let action = items.first { $0.name == "action" }?.value ?? "account"
            guard let answer = answers[action] else { throw SourceError.http(404) }
            return Data(answer.utf8)
        }!
    }

    func testCredentialsAreEscaped() {
        XCTAssertEqual(client([:]).apiURL(action: "x").absoluteString,
                       "http://h.test/player_api.php?username=a%2Bb&password=p%26q&action=x")
    }

    func testAccount() async throws {
        let account = try await client(["account": #"{"user_info":{"auth":1,"status":"Active","exp_date":"1800000000","max_connections":"2"},"server_info":{"timezone":"Europe/Paris"}}"#]).account()
        XCTAssertEqual(account.maxConnections, 2)
        XCTAssertEqual(account.timeZone, "Europe/Paris")
        XCTAssertEqual(account.expiresAt, Date(timeIntervalSince1970: 1_800_000_000))
    }

    func testRefusedAndExpiredAccounts() async {
        await assertThrows(.badCredentials, #"{"user_info":{"auth":0}}"#)
        await assertThrows(.accountInactive("Expired"), #"{"user_info":{"auth":1,"status":"Expired"}}"#)
    }

    private func assertThrows(_ expected: SourceError, _ json: String) async {
        do {
            _ = try await client(["account": json]).account()
            XCTFail("aucune erreur")
        } catch {
            XCTAssertEqual(error as? SourceError, expected)
        }
    }

    func testCatalogToleratesMixedTypesAndMissingVOD() async throws {
        let source = UUID()
        let catalog = try await client([
            "get_live_categories": #"[{"category_id":"1","category_name":"France"}]"#,
            "get_live_streams": #"[{"num":3,"name":"TF1","stream_id":10,"category_id":1,"stream_icon":"","epg_channel_id":null,"tv_archive":"1","tv_archive_duration":"5"},{"name":null},"bad"]"#,
            "get_series": "[]",
        ]).catalog(sourceID: source)
        XCTAssertEqual(catalog.channels.count, 1)
        XCTAssertEqual(catalog.channels[0].group, "France")
        XCTAssertEqual(catalog.channels[0].number, 3)
        XCTAssertNil(catalog.channels[0].logo)
        XCTAssertEqual(catalog.channels[0].catchup, Catchup(mode: .xtream, days: 5))
        XCTAssertTrue(catalog.movies.isEmpty)
    }

    func testRatings() async throws {
        let catalog = try await client([
            "get_live_streams": "[]",
            "get_vod_streams": #"[{"name":"A","stream_id":1,"rating":"7.4"},{"name":"B","stream_id":2,"rating":"6,5"},{"name":"C","stream_id":3,"rating":"","rating_5based":4.1},{"name":"D","stream_id":4,"rating":0,"rating_5based":0}]"#,
            "get_series": #"[{"name":"S","series_id":1,"rating":8}]"#,
        ]).catalog(sourceID: UUID())
        XCTAssertEqual(catalog.movies.map(\.rating), [7.4, 6.5, 8.2, nil])
        XCTAssertEqual(catalog.series.map(\.rating), [8])
    }

    func testArchive() async throws {
        let title = Data("Journal & météo".utf8).base64EncodedString()
        let found = try await client(["get_simple_data_table": """
        {"epg_listings":[{"title":"\(title)","description":"","start_timestamp":"1700000000","stop_timestamp":1700003600,"has_archive":1},
        {"title":"\(title)","start_timestamp":"1700003600","stop_timestamp":"1700007200","has_archive":0},{"title":"x"}]}
        """]).archive(streamID: "10")
        XCTAssertEqual(found, [Programme(title: "Journal & météo", start: Date(timeIntervalSince1970: 1_700_000_000), end: Date(timeIntervalSince1970: 1_700_003_600))])
        let empty = try await client(["get_simple_data_table": "[]"]).archive(streamID: "10")
        XCTAssertTrue(empty.isEmpty)
    }

    func testEpisodesInBothShapes() async throws {
        let list = #"[{"id":"2","episode_num":2,"season":1,"title":"B","container_extension":"mkv","info":[]},{"id":1,"episode_num":"1","season":"1","title":"A"}]"#
        for episodes in [#"{"1":\#(list)}"#, "[\(list)]"] {
            let found = try await client(["get_series_info": "{\"episodes\":\(episodes)}"]).episodes(seriesID: "9", sourceID: UUID())
            XCTAssertEqual(found.map(\.title), ["A", "B"])
            XCTAssertEqual(found[1].locator, .xtreamEpisode(id: "2", ext: "mkv"))
        }
    }
}

final class GuideTests: XCTestCase {
    let xml = """
    <?xml version="1.0" encoding="UTF-8"?><tv>
    <channel id="TF1.fr"><display-name>TF1</display-name></channel>
    <channel id="arte"><display-name>Arte HD</display-name></channel>
    <programme start="20261225200000 +0100" stop="20261225210000 +0100" channel="TF1.fr"><title>Journal &amp; météo</title><desc>Infos</desc></programme>
    <programme start="20261225210000 +0100" stop="20261225230000 +0100" channel="TF1.fr"><title>Film</title></programme>
    <programme start="20261225190000 +0000" stop="20261225200000 +0000" channel="arte"><title>Docu</title></programme>
    <programme start="20261225190000 +0000" stop="20261225200000 +0000" channel="inconnue"><title>Non</title></programme>
    <programme start="20250101190000 +0000" stop="20250101200000 +0000" channel="arte"><title>Vieux</title></programme>
    </tv>
    """
    let date = GuideLoader.parseDate("20261225203000 +0100")!

    func channel(_ name: String, _ epg: String?) -> Channel {
        Channel(id: name, sourceID: UUID(), number: 1, name: name, group: "G", epgID: epg,
                locator: .direct(URL(string: "http://a.test")!))
    }

    func load(_ data: Data) throws -> Guide {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return try GuideLoader.load(file: file, channels: [channel("TF1 FHD", "tf1.FR"), channel("FR| ARTE 4K", nil)],
                                    from: date.addingTimeInterval(-86_400), to: date.addingTimeInterval(86_400))
    }

    func testDates() {
        XCTAssertEqual(GuideLoader.parseDate("20261225203000 +0100")?.timeIntervalSince1970, 1_798_227_000)
        XCTAssertEqual(GuideLoader.parseDate("20240229000000")?.timeIntervalSince1970, 1_709_164_800)
        XCTAssertEqual(GuideLoader.parseDate("202612252030 -0530")?.timeIntervalSince1970, 1_798_250_400)
        XCTAssertNil(GuideLoader.parseDate("demain"))
    }

    func testNowNextAndMatching() throws {
        let guide = try load(Data(xml.utf8))
        XCTAssertEqual(guide.programmeCount, 3)
        let tf1 = guide.nowAndNext(for: channel("TF1 FHD", "TF1.fr"), at: date)
        XCTAssertEqual(tf1.now?.title, "Journal & météo")
        XCTAssertEqual(tf1.now?.progress(at: date), 0.5)
        XCTAssertEqual(tf1.next?.title, "Film")
        XCTAssertEqual(guide.nowAndNext(for: channel("FR| ARTE 4K", nil), at: date).now?.title, "Docu")
        XCTAssertNil(guide.nowAndNext(for: channel("Inconnue", nil), at: date).now)
        XCTAssertEqual(guide.programmes(for: channel("TF1", "tf1.fr"), from: date, to: date.addingTimeInterval(60)).count, 1)
    }

    func testGzipAndTruncatedFiles() throws {
        let plain = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(xml.utf8).write(to: plain)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["gzip", plain.path]
        try process.run()
        process.waitUntilExit()
        let zipped = plain.appendingPathExtension("gz")
        defer { try? FileManager.default.removeItem(at: zipped) }
        XCTAssertEqual(try load(Data(contentsOf: zipped)).programmeCount, 3)
        XCTAssertEqual(try load(Data(xml.utf8.dropLast(8))).programmeCount, 3)
        XCTAssertThrowsError(try load(Data("pas du xml".utf8)))
    }
}

final class LibraryTests: XCTestCase {
    func testStopResuming() {
        var library = UserLibrary()
        for (id, series, position) in [("e1", "s", 2390.0), ("e2", "s", 600), ("e3", "s", 60), ("f1", "autre", 600)] {
            library.startedEpisodes[id] = StartedEpisode(episode: Episode(id: id, season: 1, number: 1, title: id, locator: .xtreamEpisode(id: id, ext: "mp4")), seriesID: series)
            library.record(id, position: position, duration: 2400)
        }
        library.record("film", position: 600, duration: 6000)
        library.stopResuming("e2")
        XCTAssertEqual(Set(library.continueWatching), ["f1", "film"], "Toute la série part, le reste ne bouge pas")
        XCTAssertEqual(library.progress["e1"]?.isFinished, true, "Un épisode terminé reste coché")
        library.stopResuming("film")
        XCTAssertEqual(library.continueWatching, ["f1"])
    }

    func testNextEpisodeInContinueWatching() throws {
        let episodes = (1...3).map { Episode(id: "e\($0)", season: 1, number: $0, title: "\($0)", locator: .xtreamEpisode(id: "\($0)", ext: "mp4")) }
        var library = UserLibrary()
        func watch(_ index: Int, to position: Double) {
            library.startedEpisodes[episodes[index].id] = StartedEpisode(episode: episodes[index], seriesID: "s")
            library.record(episodes[index].id, position: position, duration: 2400)
        }
        watch(0, to: 2390)
        library.queueNext(episodes[1], seriesID: "s")
        XCTAssertEqual(library.continueWatching, ["e2"])
        XCTAssertNil(library.resumePosition("e2"), "Il part du début")
        library = try JSONDecoder().decode(UserLibrary.self, from: JSONEncoder().encode(library))
        library.record("e1", position: 2395, duration: 2400)
        XCTAssertEqual(library.continueWatching, ["e2"], "La fin du générique ne l'enlève pas")

        library.stopResuming("e2")
        XCTAssertEqual(library.continueWatching, [], "La croix le retire")
        XCTAssertEqual(library.progress["e1"]?.isFinished, true)

        library.queueNext(episodes[1], seriesID: "s")
        watch(2, to: 600)
        XCTAssertEqual(library.continueWatching, ["e3"], "Un autre épisode commencé prend sa place")
        watch(1, to: 2390)
        library.queueNext(episodes[2], seriesID: "s")
        XCTAssertEqual(library.resumePosition("e3"), 600, "Déjà commencé, il garde sa position")
        watch(2, to: 2390)
        library.queueNext(episodes[2], seriesID: "s")
        XCTAssertEqual(library.continueWatching, [], "Déjà vu, il garde sa coche")
    }

    func testProgressFavoritesAndForget() throws {
        var library = UserLibrary()
        library.record("a", position: 600, duration: 6000, now: Date(timeIntervalSince1970: 1))
        library.record("b", position: 5900, duration: 6000)
        library.record("c", position: 100, duration: 6000, now: Date(timeIntervalSince1970: 2))
        library.record("d", position: 3, duration: 6000)
        XCTAssertEqual(library.continueWatching, ["c", "a"])
        XCTAssertEqual(library.resumePosition("a"), 600)
        XCTAssertNil(library.resumePosition("b"))

        library.toggleFavorite("x"); library.toggleFavorite("y"); library.toggleFavorite("x")
        XCTAssertEqual(library.favorites, ["y"])
        library.markWatched(channel: "1"); library.markWatched(channel: "2"); library.markWatched(channel: "1")
        XCTAssertEqual(library.recentChannels, ["1", "2"])

        let source = UUID()
        library.toggleFavorite("\(source.uuidString)/live/1")
        library.activeSource = source
        library.forget(source: UUID())
        XCTAssertEqual(library.activeSource, source)
        library.forget(source: source)
        XCTAssertNil(library.activeSource)
        XCTAssertEqual(library.favorites, ["y"])
    }

    func testLibraryFromFirstVersionIsStillReadable() throws {
        let old = #"{"favorites":["a"],"recentChannels":["b"],"progress":{},"hiddenGroups":["G"]}"#
        let library = try JSONDecoder().decode(UserLibrary.self, from: Data(old.utf8))
        XCTAssertEqual(library.favorites, ["a"])
        XCTAssertEqual(library.hiddenGroups, ["G"])
        XCTAssertTrue(library.startedEpisodes.isEmpty)
        XCTAssertNil(library.activeSource)
    }

    func testDiskRoundTrip() throws {
        let store = try DiskStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.folder) }
        let catalog = try M3UParser.parse("#EXTM3U\n#EXTINF:-1,A\nhttp://a.test/1", sourceID: UUID())
        try store.save(catalog, as: "c.json")
        XCTAssertEqual(store.load(Catalog.self, from: "c.json")?.channels, catalog.channels)
        XCTAssertNil(store.load(Catalog.self, from: "absent.json"))
    }
}
