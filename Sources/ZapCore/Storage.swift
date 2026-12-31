import Foundation

public struct WatchProgress: Codable, Hashable, Sendable {
    public var position: Double
    public var duration: Double
    public var updatedAt: Date

    public init(position: Double, duration: Double, updatedAt: Date = Date()) {
        self.position = position
        self.duration = duration
        self.updatedAt = updatedAt
    }

    public var fraction: Double { duration > 0 ? min(1, position / duration) : 0 }
    /// Le générique de fin compte comme vu.
    public var isFinished: Bool { fraction > 0.94 }
    /// Épisode proposé à la suite d'un autre, pas encore commencé.
    public var isUpNext: Bool { duration == 0 }
}

/// Un épisode commencé, avec de quoi le relancer depuis l'accueil.
public struct StartedEpisode: Codable, Hashable, Sendable {
    public var episode: Episode
    public var seriesID: String

    public init(episode: Episode, seriesID: String) {
        self.episode = episode
        self.seriesID = seriesID
    }
}

/// Tout ce que l'utilisateur a personnalisé.
public struct UserLibrary: Codable, Sendable {
    public var favorites: [String] = []
    public var recentChannels: [String] = []
    public var progress: [String: WatchProgress] = [:]
    public var hiddenGroups: Set<String> = []
    public var startedEpisodes: [String: StartedEpisode] = [:]
    /// Liste de lecture affichée. Rien : toutes les listes ensemble.
    public var activeSource: UUID?

    public init() {}

    /// Chaque champ est facultatif : un fichier écrit par une version plus ancienne doit rester lisible.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        favorites = try values.decodeIfPresent([String].self, forKey: .favorites) ?? []
        recentChannels = try values.decodeIfPresent([String].self, forKey: .recentChannels) ?? []
        progress = try values.decodeIfPresent([String: WatchProgress].self, forKey: .progress) ?? [:]
        hiddenGroups = try values.decodeIfPresent(Set<String>.self, forKey: .hiddenGroups) ?? []
        startedEpisodes = try values.decodeIfPresent([String: StartedEpisode].self, forKey: .startedEpisodes) ?? [:]
        activeSource = try values.decodeIfPresent(UUID.self, forKey: .activeSource)
    }

    public mutating func toggleFavorite(_ id: String) {
        if let index = favorites.firstIndex(of: id) { favorites.remove(at: index) } else { favorites.append(id) }
    }

    public mutating func markWatched(channel id: String) {
        recentChannels.removeAll { $0 == id }
        recentChannels.insert(id, at: 0)
        recentChannels = Array(recentChannels.prefix(30))
    }

    public mutating func record(_ id: String, position: Double, duration: Double, now: Date = Date()) {
        guard duration > 60, position > 15 else { return }
        let saved = WatchProgress(position: position, duration: duration, updatedAt: now)
        progress[id] = saved
        // On regarde un autre épisode de la série : celui qui attendait son tour laisse la place.
        if !saved.isFinished, let series = startedEpisodes[id]?.seriesID { dropUpNext(of: series, except: id) }
    }

    /// Met dans « Reprendre » l'épisode qui suit celui qu'on vient de finir. Déjà commencé, il repasse devant ; déjà vu, il
    /// garde sa coche.
    public mutating func queueNext(_ episode: Episode, seriesID: String, now: Date = Date()) {
        dropUpNext(of: seriesID, except: episode.id)
        if let saved = progress[episode.id] {
            if !saved.isFinished { progress[episode.id]?.updatedAt = now }
            return
        }
        startedEpisodes[episode.id] = StartedEpisode(episode: episode, seriesID: seriesID)
        progress[episode.id] = WatchProgress(position: 0, duration: 0, updatedAt: now)
    }

    private mutating func dropUpNext(of series: String, except kept: String) {
        for (id, started) in startedEpisodes where started.seriesID == series && id != kept && progress[id]?.isUpNext == true {
            progress[id] = nil
            startedEpisodes[id] = nil
        }
    }

    /// Où reprendre : rien si presque terminé.
    public func resumePosition(_ id: String) -> Double? {
        guard let saved = progress[id], !saved.isFinished, !saved.isUpNext else { return nil }
        return saved.position
    }

    /// Éléments commencés mais pas finis, du plus récent au plus ancien.
    public var continueWatching: [String] {
        progress.filter { !$0.value.isFinished }.sorted { $0.value.updatedAt > $1.value.updatedAt }.map(\.key)
    }

    /// Retire un titre de « Reprendre ». Pour une série, tous ses épisodes en cours partent, sinon le précédent prendrait
    /// sa place ; les épisodes terminés restent cochés.
    public mutating func stopResuming(_ id: String) {
        var ids: Set<String> = [id]
        if let series = startedEpisodes[id]?.seriesID {
            ids.formUnion(startedEpisodes.filter { $0.value.seriesID == series }.keys)
        }
        for id in ids where progress[id]?.isFinished != true {
            progress[id] = nil
            startedEpisodes[id] = nil
        }
    }

    public mutating func forget(source id: UUID) {
        if activeSource == id { activeSource = nil }
        let prefix = id.uuidString + "/"
        favorites.removeAll { $0.hasPrefix(prefix) }
        recentChannels.removeAll { $0.hasPrefix(prefix) }
        progress = progress.filter { !$0.key.hasPrefix(prefix) }
        startedEpisodes = startedEpisodes.filter { !$0.key.hasPrefix(prefix) }
    }
}

/// Fichiers JSON dans le dossier de l'app.
public struct DiskStore: Sendable {
    public let folder: URL

    public init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    public func save<Value: Encodable>(_ value: Value, as name: String) throws {
        try JSONEncoder().encode(value).write(to: url(name), options: .atomic)
    }

    public func load<Value: Decodable>(_ type: Value.Type, from name: String) -> Value? {
        (try? Data(contentsOf: url(name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    public func remove(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }

    public func url(_ name: String) -> URL { folder.appendingPathComponent(name) }
}
