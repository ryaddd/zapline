#if canImport(SwiftUI)
import SwiftUI
import UserNotifications
import ZapCore

/// État partagé de l'app : sources, catalogue, guide, favoris.
@MainActor
public final class AppModel: ObservableObject {
    static let allGroup = "Toutes"
    static let favoritesGroup = "★ Favoris"
    static let recentGroup = "Récentes"

    @Published private(set) var sources: [Source] = []
    @Published private(set) var channels: [Channel] = []
    @Published private(set) var movies: [Movie] = []
    @Published private(set) var series: [Series] = []
    @Published private(set) var guide = Guide()
    @Published private(set) var library = UserLibrary()
    @Published private(set) var busy: String?
    @Published var errorMessage: String?
    /// Émissions passées données par le serveur, par chaîne.
    @Published private(set) var archives: [String: [Programme]] = [:]
    /// Nombre de jours que l'on peut remonter ; zéro si aucune chaîne n'est enregistrée.
    private(set) var replayDays = 0
    /// Écran d'achat à montrer, pour cette raison.
    @Published var offer: PremiumView.Reason?
    /// Lecture plein cadre en cours.
    @Published var playing: PlayItem? { didSet { holdDownloads() } }

    /// Épisodes des séries déjà ouvertes, dans l'ordre de diffusion.
    @Published private var episodesBySeries: [String: [Episode]] = [:]

    let downloads = DownloadManager.shared
    let premium = Premium.shared
    private(set) var channelGroups: [String] = []
    // Calculés une fois par mise à jour : un abonnement peut compter plus de cent mille titres.
    private var channelsByGroup: [String: [Channel]] = [:]
    private var moviesByGroup: [String: [Movie]] = [:]
    private var seriesByGroup: [String: [Series]] = [:]
    private var moviesByID: [String: Movie] = [:]
    private var seriesByID: [String: Series] = [:]
    private var movieGroups: [String] = []
    private var seriesGroups: [String] = []
    private(set) var recentMovies: [Movie] = []
    private(set) var recentSeries: [Series] = []
    private var channelsByID: [String: Channel] = [:]
    private var catalogs: [UUID: Catalog] = [:]
    private var secrets: [UUID: SourceSecret] = [:]
    private let store: DiskStore
    private var started = false

    public init() {
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 400 << 20)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        do {
            store = try DiskStore(folder: base.appendingPathComponent("Zapline"))
        } catch {
            fatalError("Dossier de l'app inaccessible : \(error)")
        }
        library = store.load(UserLibrary.self, from: "library.json") ?? UserLibrary()
        sources = store.load([Source].self, from: "sources.json") ?? []
    }

    // MARK: - Démarrage et mises à jour

    func start() async {
        guard !started else { return }
        started = true
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demo") { return loadDemo() }
        #endif
        let store = self.store
        for source in sources {
            secrets[source.id] = Secrets.load(source.id)
            let name = Self.catalogFile(source.id)
            catalogs[source.id] = await Task.detached { store.load(Catalog.self, from: name) }.value
        }
        rebuild()
        await downloads.start { [weak self] item in self?.resolver(item.sourceID)?.urls(for: item.locator).first }
        // Hors connexion, on garde le catalogue connu sans déranger.
        for source in sources where isStale(source) { await refresh(source, quietly: catalogs[source.id] != nil) }
        await loadGuides(force: false)
    }

    private func isStale(_ source: Source) -> Bool {
        guard source.kind != .file else { return false }
        return catalogs[source.id].map { $0.fetchedAt.timeIntervalSinceNow < -12 * 3600 } ?? true
    }

    /// La version gratuite se limite à une liste. Celles déjà ajoutées restent toujours utilisables.
    var canAddSource: Bool { FreePlan.canAddSource(existing: sources.count, isPremium: premium.isActive) }

    func add(name: String, kind: Source.Kind, secret: SourceSecret, epgURL: URL?) async throws {
        guard canAddSource else { throw PremiumError.sourceLimit }
        var source = Source(name: name, kind: kind, epgURL: epgURL)
        busy = "Connexion à \(name)…"
        defer { busy = nil }
        let catalog = try await fetchCatalog(&source, secret)
        guard !catalog.isEmpty else { throw SourceError.unexpectedAnswer }
        try Secrets.save(secret, for: source.id)
        secrets[source.id] = secret
        catalogs[source.id] = catalog
        sources.append(source)
        // Une liste était choisie : on passe à celle qui vient d'être ajoutée, sinon elle resterait invisible.
        if library.activeSource != nil {
            library.activeSource = source.id
            saveLibrary()
        }
        persist(source)
        rebuild()
        Task { await loadGuides(force: false) }
    }

    func addFile(_ url: URL) async throws {
        guard canAddSource else { throw PremiumError.sourceLimit }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let source = Source(name: url.deletingPathExtension().lastPathComponent, kind: .file)
        let data = try Data(contentsOf: url)
        let id = source.id
        let catalog = try await Task.detached { try M3UParser.parse(Self.text(data), sourceID: id) }.value
        guard !catalog.isEmpty else { throw M3UParser.ParseError.notAPlaylist }
        catalogs[id] = catalog
        sources.append(source)
        // Une liste était choisie : on passe à celle qui vient d'être ajoutée, sinon elle resterait invisible.
        if library.activeSource != nil {
            library.activeSource = source.id
            saveLibrary()
        }
        persist(source)
        rebuild()
        Task { await loadGuides(force: false) }
    }

    func refreshAll() async {
        archives = [:]
        for source in sources where source.kind != .file { await refresh(source) }
        await loadGuides(force: true)
    }

    private func refresh(_ original: Source, quietly: Bool = false) async {
        guard let secret = secrets[original.id] else { return }
        busy = "Mise à jour de \(original.name)…"
        defer { busy = nil }
        do {
            var source = original
            let catalog = try await fetchCatalog(&source, secret)
            // Un serveur en panne renvoie parfois une liste vide : on garde alors l'ancienne.
            guard !catalog.isEmpty, let index = sources.firstIndex(where: { $0.id == source.id }) else { return }
            sources[index] = source
            catalogs[source.id] = catalog
            persist(source)
            rebuild()
        } catch {
            if !quietly { errorMessage = "\(original.name) : \(error.localizedDescription)" }
        }
    }

    private func fetchCatalog(_ source: inout Source, _ secret: SourceSecret) async throws -> Catalog {
        if source.kind == .xtream {
            guard let client = XtreamClient(secret: secret) else { throw SourceError.badCredentials }
            let account = try await client.account()
            source.expiresAt = account.expiresAt
            source.maxConnections = account.maxConnections
            source.serverTimeZone = account.timeZone
            return try await client.catalog(sourceID: source.id)
        }
        let data = try await HTTP.data(from: secret.url)
        let id = source.id
        return try await Task.detached { try M3UParser.parse(Self.text(data), sourceID: id) }.value
    }

    nonisolated private static func text(_ data: Data) -> String {
        String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }

    func remove(_ source: Source) {
        sources.removeAll { $0.id == source.id }
        catalogs[source.id] = nil
        secrets[source.id] = nil
        Secrets.delete(source.id)
        store.remove(Self.catalogFile(source.id))
        store.remove(Self.guideFile(source.id))
        library.forget(source: source.id)
        saveLibrary()
        save(sources, as: "sources.json")
        rebuild()
    }

    private func persist(_ source: Source) {
        save(sources, as: "sources.json")
        if let catalog = catalogs[source.id] { save(catalog, as: Self.catalogFile(source.id)) }
    }

    private func save<Value: Encodable & Sendable>(_ value: Value, as name: String) {
        do { try store.save(value, as: name) } catch { errorMessage = "Enregistrement impossible : \(error.localizedDescription)" }
    }

    private static func catalogFile(_ id: UUID) -> String { "catalog-\(id.uuidString).json" }
    private static func guideFile(_ id: UUID) -> String { "guide-\(id.uuidString)" }

    /// Les listes affichées : celle qui est choisie, ou toutes.
    var shownSources: [Source] {
        let chosen = sources.filter { $0.id == library.activeSource }
        return chosen.isEmpty ? sources : chosen
    }

    func show(_ source: Source?) {
        library.activeSource = source?.id
        saveLibrary()
        rebuild()
    }

    /// Ce que contient une liste, pour la page du compte.
    func counts(of source: Source) -> (channels: Int, movies: Int, series: Int) {
        let catalog = catalogs[source.id]
        return (catalog?.channels.count ?? 0, catalog?.movies.count ?? 0, catalog?.series.count ?? 0)
    }

    func account(of source: Source) -> (server: String?, username: String?) {
        (secrets[source.id]?.url.host, secrets[source.id]?.username)
    }

    private func rebuild() {
        let ordered = shownSources.compactMap { catalogs[$0.id] }
        let all = ordered.flatMap(\.channels)
        channelsByID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        channelGroups = all.uniqued(by: \.group)
        channelsByGroup = Dictionary(grouping: all, by: \.group)
        let (allMovies, allSeries) = (ordered.flatMap(\.movies), ordered.flatMap(\.series))
        movieGroups = allMovies.uniqued(by: \.group)
        seriesGroups = allSeries.uniqued(by: \.group)
        moviesByGroup = Dictionary(grouping: allMovies, by: \.group)
        seriesByGroup = Dictionary(grouping: allSeries, by: \.group)
        moviesByID = Dictionary(allMovies.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        seriesByID = Dictionary(allSeries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        recentMovies = Array(allMovies.filter { $0.addedAt != nil }.sorted { $0.addedAt! > $1.addedAt! }.prefix(24))
        recentSeries = Array(allSeries.filter { $0.updatedAt != nil }.sorted { $0.updatedAt! > $1.updatedAt! }.prefix(24))
        replayDays = min(14, all.compactMap { $0.catchup?.days }.max() ?? 0)
        channels = all
        movies = allMovies
        series = allSeries
    }

    // MARK: - Guide

    private func loadGuides(force: Bool) async {
        var merged = Guide()
        var failure: String?
        for source in sources {
            guard let catalog = catalogs[source.id], !catalog.channels.isEmpty else { continue }
            var addresses = source.epgURL.map { [$0] } ?? catalog.epgURLs
            if addresses.isEmpty, source.kind == .xtream, let client = secrets[source.id].flatMap({ XtreamClient(secret: $0) }) {
                addresses = [client.guideURL]
            }
            for (index, address) in addresses.enumerated() {
                busy = "Guide TV de \(source.name)…"
                let file = store.url(Self.guideFile(source.id) + (index == 0 ? "" : "-\(index)"))
                do {
                    let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                    if force || modified.map({ $0.timeIntervalSinceNow < -12 * 3600 }) ?? true {
                        do { try await HTTP.download(from: address, to: file) } catch {
                            // Hors connexion, le guide de la veille vaut mieux que rien.
                            guard modified != nil else { throw error }
                            failure = "Guide TV de \(source.name) : \(error.localizedDescription)"
                        }
                    }
                    let list = catalog.channels
                    let replayDays = min(7, max(1, list.compactMap { $0.catchup?.days }.max() ?? 1))
                    let loaded = try await Task.detached(priority: .utility) {
                        try GuideLoader.load(file: file, channels: list,
                                             from: Date().addingTimeInterval(-Double(replayDays) * 86_400),
                                             to: Date().addingTimeInterval(4 * 86_400))
                    }.value
                    merged.merge(loaded)
                } catch {
                    try? FileManager.default.removeItem(at: file)
                    failure = "Guide TV de \(source.name) : \(error.localizedDescription)"
                }
            }
        }
        busy = nil
        guide = merged
        if let failure, force { errorMessage = failure }
    }

    // MARK: - Bibliothèque

    func channel(_ id: String) -> Channel? { channelsByID[id] }
    func isFavorite(_ id: String) -> Bool { library.favorites.contains(id) }

    func toggleFavorite(_ id: String) {
        library.toggleFavorite(id)
        saveLibrary()
    }

    func setGroup(_ group: String, hidden: Bool) {
        if hidden { library.hiddenGroups.insert(group) } else { library.hiddenGroups.remove(group) }
        saveLibrary()
    }

    var channelCategories: [CategoryItem] {
        [Self.allGroup, Self.favoritesGroup, Self.recentGroup].map { CategoryItem(name: $0, count: channels(in: $0).count) }
            + channelGroups.filter { !library.hiddenGroups.contains($0) }.map { CategoryItem(name: $0, count: channelsByGroup[$0]?.count) }
    }

    var movieCategories: [CategoryItem] {
        [CategoryItem(name: Self.allGroup, count: movies.count, label: "Tous"), CategoryItem(name: Self.favoritesGroup, count: movies(in: Self.favoritesGroup).count)]
            + movieGroups.map { CategoryItem(name: $0, count: moviesByGroup[$0]?.count) }
    }

    var seriesCategories: [CategoryItem] {
        [CategoryItem(name: Self.allGroup, count: series.count), CategoryItem(name: Self.favoritesGroup, count: series(in: Self.favoritesGroup).count)]
            + seriesGroups.map { CategoryItem(name: $0, count: seriesByGroup[$0]?.count) }
    }

    func movies(in group: String) -> [Movie] {
        switch group {
        case Self.allGroup: return movies
        case Self.favoritesGroup: return library.favorites.compactMap { moviesByID[$0] }
        default: return moviesByGroup[group] ?? []
        }
    }

    func series(in group: String) -> [Series] {
        switch group {
        case Self.allGroup: return series
        case Self.favoritesGroup: return library.favorites.compactMap { seriesByID[$0] }
        default: return seriesByGroup[group] ?? []
        }
    }

    /// Un film ou un épisode commencé, prêt à être relancé depuis l'accueil.
    struct StartedItem: Identifiable {
        let id: String
        let title: String
        let detail: String?
        let poster: URL?
        let fraction: Double
        let play: () -> Void
    }

    var startedItems: [StartedItem] {
        var items: [StartedItem] = []
        for id in library.continueWatching where items.count < 20 {
            let fraction = library.progress[id]?.fraction ?? 0
            if let movie = moviesByID[id] {
                items.append(StartedItem(id: id, title: movie.title, detail: nil, poster: movie.poster, fraction: fraction) { [weak self] in
                    self?.play(movie)
                })
            } else if let started = library.startedEpisodes[id], let show = seriesByID[started.seriesID] {
                let episode = started.episode
                let place = "S\(episode.season) É\(episode.number)"
                let isUpNext = library.progress[id]?.isUpNext == true
                items.append(StartedItem(id: id, title: show.title, detail: isUpNext ? "À suivre · \(place)" : place, poster: show.poster,
                                         fraction: fraction) { [weak self] in self?.play(episode, of: show) })
            }
        }
        return items
    }

    func channels(in group: String) -> [Channel] {
        switch group {
        case Self.favoritesGroup: return library.favorites.compactMap { channelsByID[$0] }
        case Self.recentGroup: return library.recentChannels.compactMap { channelsByID[$0] }
        case Self.allGroup: return channels.filter { !library.hiddenGroups.contains($0.group) }
        default: return channelsByGroup[group] ?? []
        }
    }

    func record(_ id: String, position: Double, duration: Double) {
        #if DEBUG
        // La vidéo d'essai dure 30 secondes, trop peu pour être retenue.
        let scale: Double = ProcessInfo.processInfo.arguments.contains("-demoLongue") ? 100 : 1
        #else
        let scale: Double = 1
        #endif
        let wasFinished = library.progress[id]?.isFinished == true
        library.record(id, position: position * scale, duration: duration * scale)
        // Une seule fois par épisode fini : la suite retirée avec la croix ne revient pas.
        if !wasFinished, library.progress[id]?.isFinished == true { queueNext(after: id) }
        saveLibrary()
    }

    private func queueNext(after id: String) {
        guard let seriesID = library.startedEpisodes[id]?.seriesID, let show = seriesByID[seriesID] else { return }
        if let list = episodesBySeries[seriesID] {
            if let next = list.neighbour(1, of: id) { library.queueNext(next, seriesID: seriesID) }
            return
        }
        Task {
            guard let next = try? await episodes(of: show).neighbour(1, of: id), library.progress[id]?.isFinished == true else { return }
            library.queueNext(next, seriesID: seriesID)
            saveLibrary()
        }
    }

    func stopResuming(_ id: String) {
        library.stopResuming(id)
        saveLibrary()
    }

    private func saveLibrary() { save(library, as: "library.json") }

    // MARK: - Lecture

    private func resolver(_ sourceID: UUID) -> StreamResolver? {
        guard let source = sources.first(where: { $0.id == sourceID }) else { return nil }
        return StreamResolver(source: source, secret: secrets[sourceID] ?? SourceSecret(url: URL(string: "about:blank")!))
    }

    func item(for channel: Channel, in list: [Channel] = []) -> PlayItem? {
        guard let urls = resolver(channel.sourceID)?.urls(for: channel.locator), !urls.isEmpty else { return nil }
        return PlayItem(id: channel.id, title: channel.name, urls: urls, channel: channel, zapList: list)
    }

    func play(_ channel: Channel, in list: [Channel]) {
        guard let item = item(for: channel, in: list) else { return missingSecret() }
        library.markWatched(channel: channel.id)
        saveLibrary()
        playing = item
    }

    /// Revoir une émission fait partie de Premium, d'où qu'on le demande.
    func replay(_ programme: Programme, on channel: Channel) {
        guard premium.isActive else { return offer = .replay }
        guard let catchup = channel.catchup, let resolver = self.resolver(channel.sourceID), let url = resolver.replayURL(for: channel, programme: programme) else {
            errorMessage = "Cette chaîne ne propose pas le replay."
            return
        }
        playing = PlayItem(id: "\(channel.id)@\(programme.id)", title: programme.title, subtitle: channel.name, urls: [url],
                           channel: channel,
                           replay: ReplayTrack(length: programme.duration, step: StreamResolver.replayStep(of: catchup)) {
                               resolver.replay(of: programme, on: channel, at: $0, leaving: $1)
                           })
    }

    /// Demande au serveur ce qu'il a gardé d'une chaîne, une seule fois, quand le guide ne le dit pas.
    func loadArchive(of channel: Channel) async {
        guard archives[channel.id] == nil, case .xtreamLive(let id) = channel.locator,
              let client = secrets[channel.sourceID].flatMap({ XtreamClient(secret: $0) }) else { return }
        let found = try? await client.archive(streamID: id)
        guard !Task.isCancelled else { return }
        archives[channel.id] = found ?? []
    }

    func play(_ movie: Movie) {
        playFile(id: movie.id, title: movie.title, subtitle: nil, sourceID: movie.sourceID, locator: movie.locator)
    }

    func play(_ episode: Episode, of series: Series) {
        library.startedEpisodes[episode.id] = StartedEpisode(episode: episode, seriesID: series.id)
        saveLibrary()
        playFile(id: episode.id, title: episode.title, subtitle: "\(series.title) · S\(episode.season) É\(episode.number)",
                 sourceID: series.sourceID, locator: episode.locator, seriesID: series.id)
        // Lancé depuis l'accueil, l'épisode arrive sans ses voisins.
        if episodesBySeries[series.id] == nil { Task { _ = try? await episodes(of: series) } }
    }

    /// L'épisode d'avant (`-1`) ou d'après (`1`) et de quoi le lancer, ou rien au bout de la série.
    func neighbour(_ step: Int, of item: PlayItem) -> (title: String, open: () -> Void)? {
        if let id = item.seriesID, let show = seriesByID[id], let episode = episodesBySeries[id]?.neighbour(step, of: item.id) {
            return (episode.title, { [weak self] in self?.play(episode, of: show) })
        }
        if item.seriesID == nil, let download = downloads.queue.episode(step, from: item.id) {
            return (download.title, { [weak self] in self?.playDownload(download) })
        }
        return nil
    }

    private func playFile(id: String, title: String, subtitle: String?, sourceID: UUID, locator: StreamLocator, seriesID: String? = nil) {
        // Le fichier téléchargé passe avant la connexion.
        let local = downloads.file(for: id).map { [$0] }
        guard let urls = local ?? resolver(sourceID)?.urls(for: locator), !urls.isEmpty else { return missingSecret() }
        playing = PlayItem(id: id, title: title, subtitle: subtitle, urls: urls, startAt: library.resumePosition(id),
                           seriesID: seriesID, isEpisode: seriesID != nil)
    }

    func playDownload(_ item: DownloadItem) {
        guard let file = downloads.file(for: item.id) else {
            errorMessage = "Le fichier n'est plus là. Supprime ce téléchargement puis relance-le."
            return
        }
        let subtitle = item.seriesTitle.map { "\($0) · S\(item.season ?? 1) É\(item.number ?? 0)" }
        playing = PlayItem(id: item.id, title: item.title, subtitle: subtitle, urls: [file], startAt: library.resumePosition(item.id),
                           isEpisode: item.seriesTitle != nil)
    }

    /// Avec un abonnement à une seule connexion, un téléchargement en cours empêcherait la lecture.
    private func holdDownloads() {
        guard let playing, playing.urls.first?.isFileURL == false else { return downloads.hold(false) }
        let running = downloads.queue.running ?? downloads.queue.next
        let limit = running.flatMap { item in sources.first { $0.id == item.sourceID } }?.maxConnections
        if limit == 1 { downloads.hold(true) }
    }

    private func missingSecret() {
        errorMessage = "Les identifiants de cette source sont introuvables. Supprime-la puis ajoute-la à nouveau."
    }

    func episodes(of series: Series) async throws -> [Episode] {
        let episodes: [Episode]
        if let id = series.xtreamID {
            guard let client = secrets[series.sourceID].flatMap({ XtreamClient(secret: $0) }) else { throw SourceError.badCredentials }
            episodes = try await client.episodes(seriesID: id, sourceID: series.sourceID)
        } else {
            episodes = series.episodes.sorted { ($0.season, $0.number) < ($1.season, $1.number) }
        }
        episodesBySeries[series.id] = episodes
        return episodes
    }

    func details(of movie: Movie) async -> MovieDetails? {
        guard case .xtreamMovie(let id, _) = movie.locator,
              let client = secrets[movie.sourceID].flatMap({ XtreamClient(secret: $0) }) else { return nil }
        return try? await client.movieDetails(id: id)
    }

    // MARK: - Rappels

    func remind(_ programme: Programme, on channel: Channel) async {
        let center = UNUserNotificationCenter.current()
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                errorMessage = "Autorise les notifications de Zapelio dans les réglages pour recevoir les rappels."
                return
            }
            let content = UNMutableNotificationContent()
            content.title = programme.title
            content.body = "Ça commence sur \(channel.name)."
            content.sound = .default
            let delay = max(1, programme.start.timeIntervalSinceNow - 60)
            try await center.add(UNNotificationRequest(identifier: "\(channel.id)@\(programme.id)", content: content,
                                                       trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)))
        } catch {
            errorMessage = "Rappel impossible : \(error.localizedDescription)"
        }
    }

    #if DEBUG
    /// Données inventées, seulement pour les captures d'écran automatiques.
    private func loadDemo() {
        var source = Source(name: "Démo", kind: .m3u)
        // La fiche App Store dit « sans abonnement » : pas de date d'abonnement sur ses images.
        if !ProcessInfo.processInfo.arguments.contains("-vitrine") { source.expiresAt = Date().addingTimeInterval(200 * 86_400) }
        let names = ["Info Matin", "Côte Sud", "Ciné Nuit", "Sport Plus", "Monde Doc", "Kids Club", "Musique Live", "Nos régions", "Éco Matin", "Rétro TV", "Cuisine+", "Voyage"]
        let groups = ["Généralistes", "Généralistes", "Cinéma", "Sport", "Documentaires", "Enfants", "Musique", "Généralistes", "Info", "Cinéma", "Découverte", "Découverte"]
        let titles = ["Le journal", "Grand format", "Les routes du sud", "Match du soir", "Terres sauvages", "La grande soirée", "Enquête", "Dernière séance"]
        let about = [
            "Le journal": "L'actualité du jour et la météo.", "Grand format": "Deux reporters sur la piste d'un trésor oublié.",
            "Les routes du sud": "Du col au port, à vélo et sans se presser.", "Match du soir": "La finale, commentée du bord du terrain.",
            "Terres sauvages": "Une année avec les loups du grand plateau.", "La grande soirée": "Musique, invités et surprises en public.",
            "Enquête": "Un village, une disparition, dix suspects.", "Dernière séance": "Les plus belles scènes du cinéma muet.",
            "Les falaises": "Une famille se retrouve au bord de la mer.", "Les petits robots": "Bip et Bop partent sauver la lune.",
            "Concert au phare": "Un piano, une voix et l'océan.", "Nos villages": "Rencontres au marché du dimanche.",
            "Le grand débat": "Quatre invités refont la semaine.", "Le duel des chefs": "Deux cuisines, un seul panier.",
            "Escale à Lisbonne": "Collines, tramways et petites adresses.",
        ]
        // `-demoVLC` lit un flux MPEG-TS, que seul le moteur VLC prend en charge.
        // `-demoSousTitres` lit un MKV sous-titré, avec VLC aussi.
        let launch = ProcessInfo.processInfo.arguments
        let format = launch.contains("-demoHDR") ? "hdr.mkv" : launch.contains("-demoSousTitres") ? "mkv" : launch.contains("-demoVLC") ? "ts" : "mp4"
        let sample = Bundle.main.url(forResource: "demo", withExtension: format) ?? URL(string: "https://example.com/demo.m3u8")!
        var list = names.enumerated().map { index, name in
            Channel(id: "\(source.id.uuidString)/live/\(index)", sourceID: source.id, number: index + 1, name: name, group: groups[index],
                    epgID: "c\(index)", locator: .direct(sample), catchup: index % 2 == 0 || launch.contains("-vitrine") ? Catchup(mode: .shift, days: 7) : nil)
        }
        // `-demoBouquets` : assez de catégories pour devoir faire défiler.
        if launch.contains("-demoBouquets") {
            for number in 1...40 {
                list.append(Channel(id: "\(source.id.uuidString)/live/b\(number)", sourceID: source.id, number: 100 + number,
                                    name: String(format: "Chaîne %02d", number), group: String(format: "Bouquet %02d", number), locator: .direct(sample)))
            }
        }
        var xml = "<tv>"
        // Jamais avant minuit : sinon, la nuit, ce programme recouvrirait la soirée d'hier.
        let midnight = Calendar.current.startOfDay(for: Date())
        let base = max(Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 3600).rounded(.down) * 3600 - 4 * 3600), midnight)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHHmmss"
        for index in names.indices {
            var start = base == midnight ? base : base.addingTimeInterval(Double(index % 4) * 600)
            for slot in 0..<14 {
                let minutes: Int = 30 + (index * 7 + slot * 5) % 4 * 20
                let end = start.addingTimeInterval(TimeInterval(minutes * 60))
                xml += "<programme channel=\"c\(index)\" start=\"\(formatter.string(from: start))\" stop=\"\(formatter.string(from: end))\"><title>\(titles[(index + slot) % titles.count])</title><desc>\(about[titles[(index + slot) % titles.count]] ?? "")</desc></programme>"
                start = end
            }
        }
        // Les sept jours passés, pour le replay.
        let films = ["Le dernier phare", "Les vagabonds", "Orage", "Abysses", "Retour à Brume", "Contre-jour", "Dernier métro pour l'aube"]
        let evenings = ["La grande soirée", "Les falaises", "", "Match du soir", "Terres sauvages", "Les petits robots", "Concert au phare",
                        "Nos villages", "Le grand débat", "", "Le duel des chefs", "Escale à Lisbonne"]
        let hours = [7.0, 9, 12, 13, 15.5, 18, 19.5, 20.75, 22.75, 24]
        for back in 1...7 {
            guard let day = Calendar.current.date(byAdding: .day, value: -back, to: Calendar.current.startOfDay(for: Date())) else { continue }
            for index in names.indices {
                let shift = [5.0, -10, 0, 15][index % 4] * 60
                for slot in 0..<(hours.count - 1) {
                    let start = day.addingTimeInterval(hours[slot] * 3600 + shift)
                    let end = min(day.addingTimeInterval(hours[slot + 1] * 3600 + shift), base)
                    guard end > start else { continue }
                    let isFilm = slot == 7 && evenings[index].isEmpty
                    let title = isFilm ? films[(back + index) % films.count] : slot == 7 ? evenings[index] : titles[(index + slot + back) % titles.count]
                    let text = isFilm ? "Une nuit de tempête, un gardien et un secret que la mer gardait depuis trente ans." : about[title] ?? ""
                    xml += "<programme channel=\"c\(index)\" start=\"\(formatter.string(from: start))\" stop=\"\(formatter.string(from: end))\"><title>\(title)</title><desc>\(text)</desc></programme>"
                }
            }
        }
        let file = store.url("demo.xml")
        try? Data((xml + "</tv>").utf8).write(to: file)
        guide = (try? GuideLoader.load(file: file, channels: list, from: base.addingTimeInterval(-8 * 86_400), to: base.addingTimeInterval(86_400))) ?? Guide()
        sources = [source]
        let movieTitles = ["L'heure bleue", "Marée haute", "Le dernier phare", "Nord", "Les vagabonds", "Orage", ProcessInfo.processInfo.arguments.contains("-vitrine") ? "La nuit des longs rivages" : "La nuit des longs rivages (MULTI) FHD", "Abysses", "Sable", "Retour à Brume", "Zénith", "Contre-jour", "Le col", "Dernier métro pour l'aube"]
        let movieGroups = ["FILMS RÉCEMMENT AJOUTÉS", "ANIMATION | FAMILIAL | ENFANTS", "DRAME", "COMÉDIE"]
        let demoMovies: [Movie] = movieTitles.enumerated().map { index, title in
            let rating: Double = 5 + Double(index % 5) * 0.8
            return Movie(id: "\(source.id.uuidString)/movie/\(index)", sourceID: source.id, title: title, group: movieGroups[index % 4],
                         rating: rating, addedAt: Date(), locator: .direct(sample))
        }
        let demoEpisodes: (Int) -> [Episode] = { show in
            ["Pilote", "La traversée", "Retour"].enumerated().map { index, title in
                Episode(id: "e\(show)-\(index)", season: 1, number: index + 1, title: title, locator: .direct(sample))
            }
        }
        catalogs[source.id] = Catalog(
            channels: list,
            movies: demoMovies,
            series: ["Les îles", "Bureau 12", "Altitude"].enumerated().map {
                Series(id: "\(source.id.uuidString)/series/\($0.offset)", sourceID: source.id, title: $0.element, group: "Séries", rating: [8.1, 7.4, 0][$0.offset],
                       episodes: demoEpisodes($0.offset))
            })
        library = UserLibrary()
        for index in [0, 2, 3] { library.favorites.append(list[index].id) }
        rebuild()
        for (index, position) in [(1, 2400.0), (3, 900.0)] { library.record(movies[index].id, position: position, duration: 5400) }
        // Deux épisodes en cours de la même série.
        for episode in series[0].episodes.prefix(2) {
            library.startedEpisodes[episode.id] = StartedEpisode(episode: episode, seriesID: series[0].id)
            library.record(episode.id, position: 600, duration: 2400)
        }
        var queue = DownloadQueue()
        for number in 1...3 {
            queue.add(DownloadItem(episode: Episode(id: "d\(number)", season: 1, number: number, title: ["Pilote", "La traversée", "Retour"][number - 1],
                                                    locator: .xtreamEpisode(id: "\(number)", ext: "mp4")), of: series[0]))
        }
        queue.add(DownloadItem(movie: movies[0]))
        queue.set("d1", .done, bytes: 734_000_000)
        queue.set("d2", .running)
        let arguments = ProcessInfo.processInfo.arguments
        // `-essaiListe=http://…` ajoute une deuxième liste par le même chemin que le formulaire.
        if let address = arguments.first(where: { $0.hasPrefix("-essaiListe=") }).flatMap({ URL(string: String($0.dropFirst(12))) }) {
            Task {
                do {
                    try await add(name: "Deuxième", kind: .m3u, secret: SourceSecret(url: address), epgURL: nil)
                    NSLog("%@", "ESSAI LISTE ajoutée, \(sources.count) listes, \(channels.count) chaînes")
                } catch {
                    NSLog("%@", "ESSAI LISTE refusée, \(sources.count) listes : \(error.localizedDescription)")
                }
            }
        }
        // `-essaiTelechargement=http://…` télécharge pour de vrai, puis lit le fichier reçu.
        if let address = arguments.first(where: { $0.hasPrefix("-essaiTelechargement=") }).flatMap({ URL(string: String($0.dropFirst(21))) }) {
            let item = DownloadItem(movie: Movie(id: "essai", sourceID: source.id, title: "Essai", group: "", locator: .direct(address)))
            Task {
                downloads.remove(item.id)
                await downloads.start { _ in address }
                downloads.add([item])
                for _ in 0..<900 where downloads.file(for: item.id) == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                let state = downloads.queue[item.id]
                NSLog("%@", "ESSAI \(state?.state.rawValue ?? "absent") \(state?.bytes ?? 0) \(state?.failure ?? "")")
                if let state, state.state == .done { playDownload(state) }
            }
            return
        }
        // `-demoServeur=http://…` : liste vide, et chaque téléchargement demandé dans l'app reçoit vraiment ce fichier.
        if let address = arguments.first(where: { $0.hasPrefix("-demoServeur=") }).flatMap({ URL(string: String($0.dropFirst(13))) }) {
            for item in downloads.queue.items { downloads.remove(item.id) }
            Task { await downloads.start { _ in address } }
            return
        }
        downloads.loadDemo(queue)
        if arguments.contains("-demoEpisode") { play(series[0].episodes[1], of: series[0]) }
        // `-demoDirect=http://…` : une chaîne en direct à cette adresse.
        if let address = arguments.first(where: { $0.hasPrefix("-demoDirect=") }).flatMap({ URL(string: String($0.dropFirst(12))) }) {
            var channel = list[0]
            channel.locator = .direct(address)
            playing = PlayItem(id: channel.id, title: channel.name, urls: [address], channel: channel, zapList: list)
        }
        // `-demoReplayServeur=http://…` : un replay de deux heures sur un flux sans durée, à la minute près.
        if let address = arguments.first(where: { $0.hasPrefix("-demoReplayServeur=") }).flatMap({ URL(string: String($0.dropFirst(19))) }) {
            var channel = list[0]
            channel.locator = .direct(address)
            channel.catchup = Catchup(mode: .append, template: "?le={Y}{m}{d}{H}{M}", days: 7)
            let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 3600).rounded(.down) * 3600 - 5 * 3600)
            let programme = Programme(title: "Le journal", start: start, end: start.addingTimeInterval(7200))
            Task {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                replay(programme, on: channel)
            }
        }
        if arguments.contains("-demoPlayer") { playing = item(for: list[0], in: list) }
    }
    #endif
}
#endif
