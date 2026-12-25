#if canImport(SwiftUI)
import SwiftUI
import ZapCore

#if os(macOS)
private let posterColumns = [GridItem(.adaptive(minimum: 108, maximum: 170), spacing: 12, alignment: .top)]
#else
/// Trois affiches de front sur un iPhone tenu droit, quatre à côté de la colonne quand il est couché.
private let posterColumns = [GridItem(.adaptive(minimum: 100, maximum: 170), spacing: 12, alignment: .top)]
#endif

struct MoviesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var group = AppModel.allGroup

    var body: some View {
        if model.movies.isEmpty {
            EmptyState(icon: "film", title: "Pas de films", message: "Ta source ne propose pas de films à la demande.")
        } else {
            PosterBrowser(categories: model.movieCategories, group: $group, items: model.movies(in: group), sortKey: "triFilms") { MovieCard(movie: $0) }
        }
    }
}

/// Catégories, tri et grille d'affiches, communs aux films et aux séries.
private struct PosterBrowser<Item: VODItem, Card: View>: View {
    let categories: [CategoryItem]
    @Binding var group: String
    let items: [Item]
    let card: (Item) -> Card
    @AppStorage private var sort: VODSort
    @State private var sorted: (request: Request, items: [Item])?

    /// Ce qui oblige à trier de nouveau.
    private struct Request: Equatable {
        let group: String
        let sort: VODSort
        let count: Int
        let first: String?
        let last: String?
    }

    init(categories: [CategoryItem], group: Binding<String>, items: [Item], sortKey: String, @ViewBuilder card: @escaping (Item) -> Card) {
        self.categories = categories
        _group = group
        self.items = items
        self.card = card
        _sort = AppStorage(wrappedValue: .standard, sortKey)
    }

    var body: some View {
        // Le Mac n'a pas de menu de tri : il garde l'ordre de la liste.
        #if os(macOS)
        let request = Request(group: group, sort: .standard, count: items.count, first: items.first?.id, last: items.last?.id)
        #else
        let request = Request(group: group, sort: sort, count: items.count, first: items.first?.id, last: items.last?.id)
        #endif
        let shown = request.sort == .standard ? items : sorted.flatMap { $0.request == request ? $0.items : nil }
        CategoryLayout(categories: categories, selection: $group, sort: $sort) {
            if items.isEmpty {
                EmptyState(icon: "star", title: "Rien ici", message: group == AppModel.favoritesGroup
                           ? "Touche l'étoile d'une fiche pour la retrouver ici." : "Cette catégorie est vide.")
            } else if let shown {
                ScrollView {
                    LazyVGrid(columns: posterColumns, spacing: 18) {
                        ForEach(shown) { card($0) }
                    }
                    .padding()
                }
                .id("\(group)/\(request.sort.rawValue)")
            } else {
                ProgressView()
            }
        }
        // Des milliers de titres : le tri se fait hors de l'écran.
        .task(id: request) {
            guard request.sort != .standard else { return }
            let all = items
            let result = await Task.detached { request.sort.sorted(all) }.value
            if !Task.isCancelled { sorted = (request, result) }
        }
    }
}

/// Affiche et titre, avec la note sur iPhone.
private struct PosterCard: View {
    let title: String
    let url: URL?
    let rating: Double?
    var progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Poster(title: title, url: url)
                #if os(iOS)
                .overlay(alignment: .bottomLeading) {
                    if let rating, rating > 0 {
                        Text(rating.formatted(.number.precision(.fractionLength(1)))).font(.caption2.bold().monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 6))
                            .padding(6)
                            .accessibilityLabel("Note \(rating.formatted(.number.precision(.fractionLength(1))))")
                    }
                }
                #endif
            if let progress { ThinProgress(value: progress) }
            Text(title).font(.caption.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
        }
        .contentShape(Rectangle())
    }
}

struct MovieCard: View {
    @EnvironmentObject private var model: AppModel
    let movie: Movie

    var body: some View {
        let progress = model.library.progress[movie.id].flatMap { $0.isFinished ? nil : $0.fraction }
        NavigationLink { MovieDetailView(movie: movie) } label: {
            PosterCard(title: movie.title, url: movie.poster, rating: movie.rating, progress: progress)
        }
        .buttonStyle(.plain)
    }
}

struct MovieDetailView: View {
    @EnvironmentObject private var model: AppModel
    let movie: Movie
    @State private var details: MovieDetails?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .bottom, spacing: 18) {
                    Poster(title: movie.title, url: movie.poster).frame(width: 150)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(movie.title).font(.title2.bold())
                        Text(facts).font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                }
                HStack {
                    Button { model.play(movie) } label: {
                        Label(model.library.resumePosition(movie.id).map { "Reprendre à \($0.timecode)" } ?? "Regarder", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    FavoriteButton(id: movie.id)
                    DownloadButton(items: [DownloadItem(movie: movie)])
                }
                if let plot = details?.plot { Text(plot) }
                if let director = details?.director { Text("Réalisation : \(director)").foregroundStyle(Theme.secondary) }
                if let cast = details?.cast { Text("Avec \(cast)").foregroundStyle(Theme.secondary) }
            }
            .padding()
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .navigationTitle(movie.title)
        .task { details = await model.details(of: movie) }
    }

    private var facts: String {
        [details?.releaseDate, details?.duration, details?.genre ?? movie.group, movie.rating.map { String(format: "★ %.1f", $0) }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

struct SeriesListView: View {
    @EnvironmentObject private var model: AppModel
    @State private var group = AppModel.allGroup

    var body: some View {
        if model.series.isEmpty {
            EmptyState(icon: "rectangle.stack", title: "Pas de séries", message: "Ta source ne propose pas de séries.")
        } else {
            PosterBrowser(categories: model.seriesCategories, group: $group, items: model.series(in: group), sortKey: "triSeries") { SeriesCard(series: $0) }
        }
    }
}

struct SeriesCard: View {
    let series: Series

    var body: some View {
        NavigationLink { SeriesDetailView(series: series) } label: {
            PosterCard(title: series.title, url: series.poster, rating: series.rating)
        }
        .buttonStyle(.plain)
    }
}

struct SeriesDetailView: View {
    @EnvironmentObject private var model: AppModel
    let series: Series
    @State private var episodes: [Episode] = []
    @State private var season = 1
    @State private var failure: String?
    @State private var loading = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .bottom, spacing: 18) {
                    Poster(title: series.title, url: series.poster).frame(width: 130)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(series.title).font(.title2.bold())
                        Text(series.group).font(.subheadline).foregroundStyle(Theme.secondary)
                        FavoriteButton(id: series.id)
                    }
                }
                if let plot = series.plot { Text(plot).foregroundStyle(Theme.secondary) }
                if loading { ProgressView().frame(maxWidth: .infinity) }
                if let failure { Text(failure).foregroundStyle(Theme.accent) }
                let seasons = episodes.uniqued(by: \.season)
                if seasons.count > 1 {
                    Picker("Saison", selection: $season) {
                        ForEach(seasons, id: \.self) { Text("Saison \($0)").tag($0) }
                    }
                    .pickerStyle(.menu)
                }
                let shown = episodes.filter { $0.season == season }
                DownloadButton(items: shown.map { DownloadItem(episode: $0, of: series) },
                               label: seasons.count > 1 ? "Télécharger la saison \(season)" : "Tout télécharger")
                LazyVStack(spacing: 4) {
                    ForEach(shown) { row($0) }
                }
            }
            .padding()
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .navigationTitle(series.title)
        .task {
            defer { loading = false }
            do {
                episodes = try await model.episodes(of: series)
                season = episodes.first?.season ?? 1
                if episodes.isEmpty { failure = "Aucun épisode disponible." }
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func row(_ episode: Episode) -> some View {
        let progress = model.library.progress[episode.id]
        return HStack(spacing: 4) {
            Button { model.play(episode, of: series) } label: {
            HStack(spacing: 12) {
                Text("\(episode.number)").font(.title3.monospacedDigit()).foregroundStyle(Theme.secondary).frame(width: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(episode.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    if let plot = episode.plot {
                        Text(plot).font(.caption).foregroundStyle(Theme.secondary).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    if let progress, !progress.isFinished { ThinProgress(value: progress.fraction) }
                }
                Spacer(minLength: 0)
                Image(systemName: progress?.isFinished == true ? "checkmark.circle.fill" : "play.circle").font(.title2).foregroundStyle(Theme.accent)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            DownloadButton(items: [DownloadItem(episode: episode, of: series)])
        }
        .padding(10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct SearchView: View {
    @EnvironmentObject private var model: AppModel
    @State private var query = ""
    @State private var channels: [Channel] = []
    @State private var movies: [Movie] = []
    @State private var series: [Series] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if !channels.isEmpty {
                    Text("Chaînes").font(.title3.bold())
                    ForEach(channels) { channel in
                        ChannelRow(channel: channel, now: Date()) { model.play(channel, in: channels) }
                    }
                }
                if !movies.isEmpty {
                    Text("Films").font(.title3.bold())
                    LazyVGrid(columns: posterColumns, spacing: 18) { ForEach(movies) { MovieCard(movie: $0) } }
                }
                if !series.isEmpty {
                    Text("Séries").font(.title3.bold())
                    LazyVGrid(columns: posterColumns, spacing: 18) { ForEach(series) { SeriesCard(series: $0) } }
                }
            }
            .padding()
        }
        .overlay {
            if channels.isEmpty && movies.isEmpty && series.isEmpty {
                EmptyState(icon: "magnifyingglass", title: query.count < 2 ? "Que veux-tu regarder ?" : "Aucun résultat",
                           message: query.count < 2 ? "Cherche une chaîne, un film ou une série." : "Essaie avec un autre mot.")
            }
        }
        .searchable(text: $query, prompt: "Chaîne, film, série")
        .task(id: query) { await search() }
    }

    private func search() async {
        // Laisse finir la frappe avant de parcourir tout le catalogue.
        try? await Task.sleep(nanoseconds: 250_000_000)
        guard !Task.isCancelled else { return }
        let key = query.searchKey.trimmingCharacters(in: .whitespaces)
        guard key.count >= 2 else {
            (channels, movies, series) = ([], [], [])
            return
        }
        let (allChannels, allMovies, allSeries) = (model.channels, model.movies, model.series)
        let found = await Task.detached {
            (Array(allChannels.lazy.filter { $0.name.searchKey.contains(key) }.prefix(40)),
             Array(allMovies.lazy.filter { $0.title.searchKey.contains(key) }.prefix(60)),
             Array(allSeries.lazy.filter { $0.title.searchKey.contains(key) }.prefix(60)))
        }.value
        guard !Task.isCancelled else { return }
        (channels, movies, series) = found
    }
}
#endif
