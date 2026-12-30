import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum SourceError: LocalizedError, Equatable {
    case badAddress
    case badCredentials
    case accountInactive(String)
    case http(Int)
    case unexpectedAnswer

    public var errorDescription: String? {
        switch self {
        case .badAddress: return "Cette adresse n'est pas valide."
        case .badCredentials: return "Le serveur refuse ces identifiants."
        case .accountInactive(let status): return "Le serveur répond que ce compte n'est pas actif (\(status))."
        case .http(let code): return "Le serveur a répondu avec l'erreur \(code)."
        case .unexpectedAnswer: return "La réponse du serveur est illisible."
        }
    }
}

public struct XtreamAccount: Sendable {
    public var status: String
    public var expiresAt: Date?
    public var maxConnections: Int?
    public var timeZone: String?
}

public struct XtreamClient: Sendable {
    public typealias Fetch = @Sendable (URL) async throws -> Data

    public let server: URL
    public let username: String
    public let password: String
    private let fetch: Fetch

    public init?(secret: SourceSecret, fetch: @escaping Fetch = HTTP.data) {
        guard let username = secret.username, let password = secret.password else { return nil }
        self.server = secret.url
        self.username = username
        self.password = password
        self.fetch = fetch
    }

    // MARK: - Adresses

    func apiURL(action: String? = nil, _ extra: [String: String] = [:]) -> URL {
        var items = [URLQueryItem(name: "username", value: username), URLQueryItem(name: "password", value: password)]
        if let action { items.append(URLQueryItem(name: "action", value: action)) }
        items += extra.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return url("player_api.php", items)
    }

    public var guideURL: URL {
        url("xmltv.php", [URLQueryItem(name: "username", value: username), URLQueryItem(name: "password", value: password)])
    }

    private func url(_ path: String, _ items: [URLQueryItem]) -> URL {
        var components = URLComponents(url: server.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = items
        // URLComponents laisse « + » tel quel, et PHP le lit comme une espace.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }

    // MARK: - Appels

    public func account() async throws -> XtreamAccount {
        guard let root = try JSONSerialization.jsonObject(with: try await fetch(apiURL())) as? [String: Any],
              let user = root["user_info"] as? [String: Any] else { throw SourceError.unexpectedAnswer }
        guard int(user["auth"]) != 0 else { throw SourceError.badCredentials }
        let status = string(user["status"]) ?? "Active"
        guard ["active", "trial"].contains(status.lowercased()) else { throw SourceError.accountInactive(status) }
        let info = root["server_info"] as? [String: Any]
        return XtreamAccount(status: status, expiresAt: date(user["exp_date"]),
                             maxConnections: int(user["max_connections"]), timeZone: string(info?["timezone"]))
    }

    public func catalog(sourceID: UUID) async throws -> Catalog {
        async let liveGroups = categories("get_live_categories")
        async let movieGroups = categories("get_vod_categories")
        async let seriesGroups = categories("get_series_categories")
        async let live = list("get_live_streams")
        // Beaucoup d'abonnements n'ont ni films ni séries : leur absence ne doit pas bloquer le direct.
        async let movies = try? list("get_vod_streams")
        async let series = try? list("get_series")

        let prefix = sourceID.uuidString
        let liveNames = (try? await liveGroups) ?? [:]
        let movieNames = (try? await movieGroups) ?? [:]
        let seriesNames = (try? await seriesGroups) ?? [:]
        func group(_ item: [String: Any], _ names: [String: String]) -> String {
            string(item["category_id"]).flatMap { names[$0] } ?? "Sans catégorie"
        }

        var catalog = Catalog()
        for (index, item) in try await live.enumerated() {
            guard let id = string(item["stream_id"]), let name = string(item["name"]) else { continue }
            let days = int(item["tv_archive_duration"]) ?? 0
            let hasArchive = int(item["tv_archive"]) == 1 && days > 0
            catalog.channels.append(Channel(
                id: "\(prefix)/live/\(id)", sourceID: sourceID, number: int(item["num"]) ?? index + 1, name: name,
                logo: link(item["stream_icon"]), group: group(item, liveNames), epgID: string(item["epg_channel_id"]),
                locator: .xtreamLive(id: id), catchup: hasArchive ? Catchup(mode: .xtream, days: days) : nil))
        }
        for item in await movies ?? [] {
            guard let id = string(item["stream_id"]), let name = string(item["name"]) else { continue }
            catalog.movies.append(Movie(
                id: "\(prefix)/movie/\(id)", sourceID: sourceID, title: name, poster: link(item["stream_icon"]),
                group: group(item, movieNames), rating: rating(item), addedAt: date(item["added"]),
                locator: .xtreamMovie(id: id, ext: string(item["container_extension"]) ?? "mp4")))
        }
        for item in await series ?? [] {
            guard let id = string(item["series_id"]), let name = string(item["name"]) else { continue }
            catalog.series.append(Series(
                id: "\(prefix)/series/\(id)", sourceID: sourceID, title: name, poster: link(item["cover"]),
                group: group(item, seriesNames), plot: string(item["plot"]), rating: rating(item),
                updatedAt: date(item["last_modified"]), xtreamID: id))
        }
        return catalog
    }

    public func episodes(seriesID: String, sourceID: UUID) async throws -> [Episode] {
        let data = try await fetch(apiURL(action: "get_series_info", ["series_id": seriesID]))
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SourceError.unexpectedAnswer
        }
        // Selon les serveurs : { "1": [...], "2": [...] } ou [[...], [...]].
        let lists: [Any]
        if let bySeason = root["episodes"] as? [String: Any] {
            lists = Array(bySeason.values)
        } else {
            lists = root["episodes"] as? [Any] ?? []
        }
        return lists.flatMap { $0 as? [[String: Any]] ?? [] }.compactMap { item -> Episode? in
            guard let id = string(item["id"]) else { return nil }
            let info = item["info"] as? [String: Any]
            let number = int(item["episode_num"]) ?? 0
            return Episode(id: "\(sourceID.uuidString)/episode/\(id)", season: int(item["season"]) ?? 1, number: number,
                           title: string(item["title"]) ?? "Épisode \(number)", plot: string(info?["plot"]),
                           image: link(info?["movie_image"]), duration: string(info?["duration"]),
                           locator: .xtreamEpisode(id: id, ext: string(item["container_extension"]) ?? "mp4"))
        }
        .sorted { ($0.season, $0.number) < ($1.season, $1.number) }
    }

    public func movieDetails(id: String) async throws -> MovieDetails {
        let data = try await fetch(apiURL(action: "get_vod_info", ["vod_id": id]))
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let info = root?["info"] as? [String: Any] ?? [:]
        let backdrop = (info["backdrop_path"] as? [Any])?.first ?? info["backdrop_path"]
        return MovieDetails(plot: string(info["plot"]) ?? string(info["description"]),
                            cast: string(info["cast"]) ?? string(info["actors"]), director: string(info["director"]),
                            genre: string(info["genre"]), releaseDate: string(info["releasedate"]) ?? string(info["release_date"]),
                            duration: string(info["duration"]), backdrop: link(backdrop))
    }

    /// Les programmes d'une chaîne, jours passés compris. Beaucoup de guides XMLTV, eux, ne commencent qu'aujourd'hui.
    public func archive(streamID: String) async throws -> [Programme] {
        let data = try await fetch(apiURL(action: "get_simple_data_table", ["stream_id": streamID]))
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let items = (root?["epg_listings"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        // Le serveur marque souvent ce qu'il a vraiment gardé.
        let kept = items.filter { int($0["has_archive"]) == 1 }
        return (kept.isEmpty ? items : kept).compactMap { item -> Programme? in
            guard let start = date(item["start_timestamp"]), let end = date(item["stop_timestamp"]), end > start else { return nil }
            return Programme(title: base64(item["title"]) ?? "Programme sans titre", summary: base64(item["description"]), start: start, end: end)
        }
    }

    private func categories(_ action: String) async throws -> [String: String] {
        try await list(action).reduce(into: [:]) { names, item in
            if let id = string(item["category_id"]), let name = string(item["category_name"]) { names[id] = name }
        }
    }

    private func list(_ action: String) async throws -> [[String: Any]] {
        guard let items = try JSONSerialization.jsonObject(with: try await fetch(apiURL(action: action))) as? [Any] else {
            throw SourceError.unexpectedAnswer
        }
        return items.compactMap { $0 as? [String: Any] }
    }
}

// Les serveurs Xtream mélangent textes, nombres et null pour un même champ.

private func string(_ value: Any?) -> String? {
    let text: String?
    switch value {
    case let value as String: text = value
    case let value as NSNumber: text = value.stringValue
    default: text = nil
    }
    return text?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
}

/// Titres et résumés arrivent en base64, sauf sur quelques serveurs.
private func base64(_ value: Any?) -> String? {
    guard let text = string(value) else { return nil }
    guard let decoded = Data(base64Encoded: text).flatMap({ String(data: $0, encoding: .utf8) }) else { return text }
    return decoded.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
}

private func int(_ value: Any?) -> Int? { string(value).flatMap { Int($0) } }

/// Note sur dix. Certains serveurs l'écrivent avec une virgule, ou ne donnent que celle sur cinq.
private func rating(_ item: [String: Any]) -> Double? {
    func number(_ key: String) -> Double? {
        string(item[key]).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }.flatMap { $0 > 0 ? $0 : nil }
    }
    return number("rating") ?? number("rating_5based").map { $0 * 2 }
}

private func date(_ value: Any?) -> Date? {
    string(value).flatMap { TimeInterval($0) }.map { Date(timeIntervalSince1970: $0) }
}

private func link(_ value: Any?) -> URL? { string(value).flatMap(M3UParser.makeURL) }

public enum HTTP {
    public static let userAgent = "Zapelio/1.0"

    public static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    @Sendable public static func data(from url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request(url))
        try check(response)
        return data
    }

    /// Télécharge sur disque : un guide TV peut peser plusieurs centaines de Mo.
    public static func download(from url: URL, to destination: URL) async throws {
        let (file, response) = try await URLSession.shared.download(for: request(url))
        defer { try? FileManager.default.removeItem(at: file) }
        try check(response)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: file, to: destination)
    }

    private static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        if http.statusCode == 401 || http.statusCode == 403 { throw SourceError.badCredentials }
        guard (200..<300).contains(http.statusCode) else { throw SourceError.http(http.statusCode) }
    }
}
