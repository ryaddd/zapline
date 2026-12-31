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
            PosterBrowser(categories: model.movieCategories, group: $group, items: model.movies(in: group), all: model.movies, prompt: "Chercher un film", sortKey: "triFilms") { MovieCard(movie: $0) }
        }
    }
}

/// Catégories, recherche, tri et grille d'affiches, communs aux films et aux séries.
private struct PosterBrowser<Item: VODItem, Card: View>: View {
    let categories: [CategoryItem]
    @Binding var group: String
    let items: [Item]
    /// Toute la rubrique : la recherche ne s'arrête pas à la catégorie ouverte.
    let all: [Item]
    let prompt: String
    let card: (Item) -> Card
    @AppStorage private var sort: VODSort
    @State private var query = SearchBox.initialText
    @State private var prepared: (request: Request, items: [Item])?

    /// Ce qui oblige à chercher ou à trier de nouveau.
    private struct Request: Equatable {
        let group: String
        let search: SearchQuery
        let sort: VODSort
        let count: Int
        let first: String?
        let last: String?

        var needsWork: Bool { !search.isEmpty || sort != .standard }
    }

    init(categories: [CategoryItem], group: Binding<String>, items: [Item], all: [Item], prompt: String, sortKey: String,
         @ViewBuilder card: @escaping (Item) -> Card) {
        self.categories = categories
        _group = group
        self.items = items
        self.all = all
        self.prompt = prompt
        self.card = card
        _sort = AppStorage(wrappedValue: .standard, sortKey)
    }

    private var request: Request {
        // Le Mac n'a pas de menu de tri : il garde l'ordre de la liste.
        #if os(macOS)
        let order = VODSort.standard
        #else
        let order = sort
        #endif
        let search = SearchQuery(query)
        let source = search.isEmpty ? items : all
        return Request(group: group, search: search, sort: order, count: source.count, first: source.first?.id, last: source.last?.id)
    }

    /// Rien tant que le travail n'est pas fini, sauf pendant la frappe : les résultats précédents restent affichés.
    private func shown(for request: Request) -> [Item]? {
        guard request.needsWork else { return items }
        guard let prepared else { return nil }
        let isTyping = !request.search.isEmpty && !prepared.request.search.isEmpty
        return prepared.request == request || isTyping ? prepared.items : nil
    }

    var body: some View {
        let request = self.request
        let searching = !request.search.isEmpty
        CategoryLayout(categories: categories, selection: $group, sort: $sort, search: SearchBox(prompt: prompt, text: $query)) {
            if let shown = shown(for: request) {
                if shown.isEmpty {
                    empty(searching: searching)
                } else {
                    ScrollView {
                        if searching { SearchCount(count: shown.count).padding(.horizontal).padding(.top, 8) }
                        LazyVGrid(columns: posterColumns, spacing: 18) {
                            ForEach(shown) { card($0) }
                        }
                        .padding()
                    }
                    .scrollDismissesKeyboard(.immediately)
                    .id("\(searching ? "recherche" : group)/\(request.sort.rawValue)")
                }
            } else {
                ProgressView()
            }
        }
        // Des milliers de titres : la recherche et le tri se font hors de l'écran.
        .task(id: request) {
            guard request.needsWork else {
                prepared = nil
                return
            }
            // Laisse finir la frappe avant de parcourir tout le catalogue.
            if searching { try? await Task.sleep(nanoseconds: 200_000_000) }
            guard !Task.isCancelled else { return }
            let source = searching ? all : items
            let result = await Task.detached { request.sort.sorted(request.search.filter(source) { $0.title }) }.value
            if !Task.isCancelled { prepared = (request, result) }
        }
    }

    @ViewBuilder private func empty(searching: Bool) -> some View {
        if searching {
            EmptyState(icon: "magnifyingglass", title: "Aucun résultat", message: "Essaie avec un autre mot, ou une partie du titre.")
        } else {
            EmptyState(icon: "star", title: "Rien ici", message: group == AppModel.favoritesGroup
                       ? "Touche l'étoile d'une fiche pour la retrouver ici." : "Cette catégorie est vide.")
        }
    }
}

private extension Double {
    /// « 7,4 », ou rien si le titre n'a pas de note : beaucoup de serveurs mettent alors zéro.
    var note: String? { self > 0 ? formatted(.number.precision(.fractionLength(1))) : nil }
}

/// Affiche et titre, avec la note dans un coin.
private struct PosterCard: View {
    let title: String
    let url: URL?
    let rating: Double?
    var progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Poster(title: title, url: url)
                .overlay(alignment: .bottomLeading) {
                    if let note = rating?.note {
                        HStack(spacing: 3) {
                            Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Theme.accent)
                            Text(note).font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                        }
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 6))
                        .padding(6)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Note \(note)")
                    }
                }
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
        [details?.releaseDate, details?.duration, details?.genre ?? movie.group, movie.rating?.note.map { "★ \($0)" }]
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
            PosterBrowser(categories: model.seriesCategories, group: $group, items: model.series(in: group), all: model.series, prompt: "Chercher une série", sortKey: "triSeries") { SeriesCard(series: $0) }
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
                        Text([series.group, series.rating?.note.map { "★ \($0)" }].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Theme.secondary)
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
                    if let progress, !progress.isFinished, !progress.isUpNext { ThinProgress(value: progress.fraction) }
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
        let search = SearchQuery(query)
        guard query.count >= 2, !search.isEmpty else {
            (channels, movies, series) = ([], [], [])
            return
        }
        let (allChannels, allMovies, allSeries) = (model.channels, model.movies, model.series)
        let found = await Task.detached {
            (Array(search.filter(allChannels) { $0.name }.prefix(40)),
             Array(search.filter(allMovies) { $0.title }.prefix(60)),
             Array(search.filter(allSeries) { $0.title }.prefix(60)))
        }.value
        guard !Task.isCancelled else { return }
        (channels, movies, series) = found
    }
}
#endif
