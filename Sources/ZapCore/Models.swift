import Foundation

/// Une source ajoutée par l'utilisateur. Les données sensibles (`SourceSecret`) sont gardées à part.
public struct Source: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case m3u, xtream, file }

    public var id: UUID
    public var name: String
    public var kind: Kind
    public var epgURL: URL?
    public var serverTimeZone: String?
    public var expiresAt: Date?
    public var maxConnections: Int?

    public init(id: UUID = UUID(), name: String, kind: Kind, epgURL: URL? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.epgURL = epgURL
    }
}

/// Adresse et identifiants d'une source.
public struct SourceSecret: Codable, Hashable, Sendable {
    public var url: URL
    public var username: String?
    public var password: String?

    public init(url: URL, username: String? = nil, password: String? = nil) {
        self.url = url
        self.username = username
        self.password = password
    }
}

/// Où se trouve un flux. Pour Xtream on ne garde que l'identifiant : l'adresse complète contient
/// le mot de passe, elle n'est donc construite qu'au moment de la lecture.
public enum StreamLocator: Codable, Hashable, Sendable {
    case direct(URL)
    case xtreamLive(id: String)
    case xtreamMovie(id: String, ext: String)
    case xtreamEpisode(id: String, ext: String)
}

public struct Catchup: Codable, Hashable, Sendable {
    public enum Mode: String, Codable, Sendable { case xtream, template, append, shift, flussonic }
    public var mode: Mode
    public var template: String?
    public var days: Int

    public init(mode: Mode, template: String? = nil, days: Int) {
        self.mode = mode
        self.template = template
        self.days = days
    }
}

public struct Channel: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var sourceID: UUID
    public var number: Int
    public var name: String
    public var logo: URL?
    public var group: String
    public var epgID: String?
    public var locator: StreamLocator
    public var catchup: Catchup?
    public var userAgent: String?
    public var referrer: String?

    public init(id: String, sourceID: UUID, number: Int, name: String, logo: URL? = nil, group: String,
                epgID: String? = nil, locator: StreamLocator, catchup: Catchup? = nil,
                userAgent: String? = nil, referrer: String? = nil) {
        self.id = id
        self.sourceID = sourceID
        self.number = number
        self.name = name
        self.logo = logo
        self.group = group
        self.epgID = epgID
        self.locator = locator
        self.catchup = catchup
        self.userAgent = userAgent
        self.referrer = referrer
    }
}

public struct Movie: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var sourceID: UUID
    public var title: String
    public var poster: URL?
    public var group: String
    public var rating: Double?
    public var addedAt: Date?
    public var locator: StreamLocator

    public init(id: String, sourceID: UUID, title: String, poster: URL? = nil, group: String,
                rating: Double? = nil, addedAt: Date? = nil, locator: StreamLocator) {
        self.id = id
        self.sourceID = sourceID
        self.title = title
        self.poster = poster
        self.group = group
        self.rating = rating
        self.addedAt = addedAt
        self.locator = locator
    }
}

public struct MovieDetails: Hashable, Sendable {
    public var plot: String?
    public var cast: String?
    public var director: String?
    public var genre: String?
    public var releaseDate: String?
    public var duration: String?
    public var backdrop: URL?
}

public struct Episode: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var season: Int
    public var number: Int
    public var title: String
    public var plot: String?
    public var image: URL?
    public var duration: String?
    public var locator: StreamLocator

    public init(id: String, season: Int, number: Int, title: String, plot: String? = nil,
                image: URL? = nil, duration: String? = nil, locator: StreamLocator) {
        self.id = id
        self.season = season
        self.number = number
        self.title = title
        self.plot = plot
        self.image = image
        self.duration = duration
        self.locator = locator
    }
}

public struct Series: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var sourceID: UUID
    public var title: String
    public var poster: URL?
    public var group: String
    public var plot: String?
    public var rating: Double?
    public var updatedAt: Date?
    /// Renseigné pour Xtream : les épisodes sont alors chargés à l'ouverture de la fiche.
    public var xtreamID: String?
    public var episodes: [Episode]

    public init(id: String, sourceID: UUID, title: String, poster: URL? = nil, group: String,
                plot: String? = nil, rating: Double? = nil, updatedAt: Date? = nil, xtreamID: String? = nil, episodes: [Episode] = []) {
        self.id = id
        self.sourceID = sourceID
        self.title = title
        self.poster = poster
        self.group = group
        self.plot = plot
        self.rating = rating
        self.updatedAt = updatedAt
        self.xtreamID = xtreamID
        self.episodes = episodes
    }
}

public struct Catalog: Codable, Sendable {
    public var channels: [Channel]
    public var movies: [Movie]
    public var series: [Series]
    /// Guides annoncés par la playlist (`url-tvg`).
    public var epgURLs: [URL]
    public var fetchedAt: Date

    public init(channels: [Channel] = [], movies: [Movie] = [], series: [Series] = [],
                epgURLs: [URL] = [], fetchedAt: Date = Date()) {
        self.channels = channels
        self.movies = movies
        self.series = series
        self.epgURLs = epgURLs
        self.fetchedAt = fetchedAt
    }

    public var isEmpty: Bool { channels.isEmpty && movies.isEmpty && series.isEmpty }
}

public struct Programme: Hashable, Identifiable, Sendable {
    public var title: String
    public var subtitle: String?
    public var summary: String?
    public var category: String?
    public var start: Date
    public var end: Date

    public var id: String { "\(Int(start.timeIntervalSince1970))-\(title)" }
    public var duration: TimeInterval { end.timeIntervalSince(start) }

    public init(title: String, subtitle: String? = nil, summary: String? = nil, category: String? = nil,
                start: Date, end: Date) {
        self.title = title
        self.subtitle = subtitle
        self.summary = summary
        self.category = category
        self.start = start
        self.end = end
    }

    public func isLive(at date: Date) -> Bool { start <= date && date < end }

    public func progress(at date: Date) -> Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, date.timeIntervalSince(start) / duration))
    }
}

extension Sequence {
    /// Valeurs uniques, dans l'ordre d'apparition.
    public func uniqued<Key: Hashable>(by key: (Element) -> Key) -> [Key] {
        var seen = Set<Key>()
        return map(key).filter { seen.insert($0).inserted }
    }
}

extension Array where Element: Identifiable {
    /// L'élément placé `step` rangs après celui-ci, s'il existe.
    public func neighbour(_ step: Int, of id: Element.ID) -> Element? {
        guard let index = firstIndex(where: { $0.id == id }), indices.contains(index + step) else { return nil }
        return self[index + step]
    }
}

extension String {
    /// Forme comparable : sans accents, sans casse.
    public var searchKey: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    }

    /// Nom de chaîne réduit à l'essentiel, pour rapprocher playlist et guide (« FR| TF1 FHD » devient « tf1 »).
    public var channelKey: String {
        var text = searchKey
        if let bar = text.firstIndex(where: { $0 == "|" || $0 == ":" }),
           text.distance(from: text.startIndex, to: bar) <= 4 {
            text = String(text[text.index(after: bar)...])
        }
        let noise: Set<String> = ["hd", "fhd", "uhd", "sd", "4k", "8k", "hevc", "h265", "h264", "1080p", "720p", "raw", "vip", "backup"]
        return text.split { !($0.isLetter || $0.isNumber || $0 == "+") }
            .map(String.init)
            .filter { !noise.contains($0) }
            .joined()
    }
}
