import Foundation

/// Un film ou un épisode à regarder hors ligne. L'adresse n'est pas gardée : elle contient le mot de passe.
public struct DownloadItem: Identifiable, Codable, Hashable, Sendable {
    public enum State: String, Codable, Sendable { case waiting, running, paused, done, failed }

    public var id: String
    public var sourceID: UUID
    public var title: String
    public var poster: URL?
    /// Renseignés pour un épisode.
    public var seriesTitle: String?
    public var season: Int?
    public var number: Int?
    public var locator: StreamLocator
    public var fileName: String
    public var state: State = .waiting
    public var bytes: Int64 = 0
    public var failure: String?

    private init(id: String, sourceID: UUID, title: String, poster: URL?, seriesTitle: String?, season: Int?,
                 number: Int?, locator: StreamLocator) {
        self.id = id
        self.sourceID = sourceID
        self.title = title
        self.poster = poster
        self.seriesTitle = seriesTitle
        self.season = season
        self.number = number
        self.locator = locator
        fileName = "\(UUID().uuidString).\(locator.fileExtension ?? "mp4")"
    }

    public init(movie: Movie) {
        self.init(id: movie.id, sourceID: movie.sourceID, title: movie.title, poster: movie.poster,
                  seriesTitle: nil, season: nil, number: nil, locator: movie.locator)
    }

    public init(episode: Episode, of series: Series) {
        self.init(id: episode.id, sourceID: series.sourceID, title: episode.title, poster: series.poster,
                  seriesTitle: series.title, season: episode.season, number: episode.number, locator: episode.locator)
    }
}

extension StreamLocator {
    public var fileExtension: String? {
        switch self {
        case .direct(let url): return url.pathExtension.nonEmpty?.lowercased()
        case .xtreamLive: return nil
        case .xtreamMovie(_, let ext), .xtreamEpisode(_, let ext): return ext.lowercased()
        }
    }

    /// Un direct n'a pas de fin, et une liste HLS n'est pas un fichier.
    public var isDownloadable: Bool {
        if case .xtreamLive = self { return false }
        return !["m3u8", "m3u"].contains(fileExtension ?? "")
    }
}

/// File d'attente. Un seul téléchargement à la fois : beaucoup d'abonnements n'autorisent qu'une connexion.
public struct DownloadQueue: Codable, Sendable {
    public private(set) var items: [DownloadItem] = []

    public init() {}

    public subscript(id: String) -> DownloadItem? { items.first { $0.id == id } }

    public var running: DownloadItem? { items.first { $0.state == .running } }

    /// Le prochain à lancer, ou rien si un autre est déjà en cours.
    public var next: DownloadItem? { running == nil ? items.first { $0.state == .waiting } : nil }

    public var totalBytes: Int64 { items.filter { $0.state == .done }.reduce(0) { $0 + $1.bytes } }

    public mutating func add(_ item: DownloadItem) {
        guard item.locator.isDownloadable, self[item.id] == nil else { return }
        items.append(item)
    }

    public mutating func set(_ id: String, _ state: DownloadItem.State, bytes: Int64? = nil, failure: String? = nil) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].state = state
        items[index].failure = failure
        if let bytes { items[index].bytes = bytes }
    }

    public mutating func remove(_ id: String) { items.removeAll { $0.id == id } }

    /// L'épisode téléchargé juste avant (`-1`) ou juste après (`1`) dans la même série.
    public func episode(_ step: Int, from id: String) -> DownloadItem? {
        series.lazy.map { $0.episodes.filter { $0.state == .done } }.compactMap { $0.neighbour(step, of: id) }.first
    }

    public var movies: [DownloadItem] { items.filter { $0.seriesTitle == nil } }

    /// Épisodes regroupés par série, dans l'ordre de diffusion.
    public var series: [(title: String, episodes: [DownloadItem])] {
        let episodes = items.filter { $0.seriesTitle != nil }
        return episodes.uniqued { $0.seriesTitle ?? "" }.map { title in
            (title, episodes.filter { $0.seriesTitle == title }
                .sorted { ($0.season ?? 0, $0.number ?? 0) < ($1.season ?? 0, $1.number ?? 0) })
        }
    }
}
