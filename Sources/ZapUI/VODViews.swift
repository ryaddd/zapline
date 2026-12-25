#if canImport(SwiftUI)
import SwiftUI
import ZapCore

private let posterColumns = [GridItem(.adaptive(minimum: 108, maximum: 170), spacing: 12, alignment: .top)]

struct MoviesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var group = AppModel.allGroup

    var body: some View {
        if model.movies.isEmpty {
            EmptyState(icon: "film", title: "Pas de films", message: "Ta source ne propose pas de films à la demande.")
        } else {
            let movies = group == AppModel.allGroup ? model.movies
                : group == AppModel.favoritesGroup ? model.movies.filter { model.isFavorite($0.id) }
                : model.movies.filter { $0.group == group }
            VStack(spacing: 0) {
                GroupChips(groups: [AppModel.allGroup, AppModel.favoritesGroup] + model.movies.uniqued(by: \.group), selection: $group)
                    .padding(.vertical, 6)
                ScrollView {
                    if group == AppModel.allGroup { ContinueRow() }
                    LazyVGrid(columns: posterColumns, spacing: 18) {
                        ForEach(movies) { MovieCard(movie: $0) }
                    }
                    .padding()
                }
                .id(group)
            }
        }
    }
}

private struct ContinueRow: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let started = Set(model.library.continueWatching)
        let byID = Dictionary(model.movies.filter { started.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let movies = model.library.continueWatching.compactMap { byID[$0] }.prefix(12)
        if !movies.isEmpty {
            VStack(alignment: .leading) {
                Text("Reprendre").font(.title3.bold()).padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(movies) { MovieCard(movie: $0).frame(width: 120) }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.top, 8)
        }
    }
}

struct MovieCard: View {
    @EnvironmentObject private var model: AppModel
    let movie: Movie

    var body: some View {
        NavigationLink { MovieDetailView(movie: movie) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Poster(title: movie.title, url: movie.poster)
                if let progress = model.library.progress[movie.id], !progress.isFinished { ThinProgress(value: progress.fraction) }
                Text(movie.title).font(.caption.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
            }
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
            let series = group == AppModel.allGroup ? model.series
                : group == AppModel.favoritesGroup ? model.series.filter { model.isFavorite($0.id) }
                : model.series.filter { $0.group == group }
            VStack(spacing: 0) {
                GroupChips(groups: [AppModel.allGroup, AppModel.favoritesGroup] + model.series.uniqued(by: \.group), selection: $group)
                    .padding(.vertical, 6)
                ScrollView {
                    LazyVGrid(columns: posterColumns, spacing: 18) {
                        ForEach(series) { SeriesCard(series: $0) }
                    }
                    .padding()
                }
                .id(group)
            }
        }
    }
}

struct SeriesCard: View {
    let series: Series

    var body: some View {
        NavigationLink { SeriesDetailView(series: series) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Poster(title: series.title, url: series.poster)
                Text(series.title).font(.caption.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
            }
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
                LazyVStack(spacing: 4) {
                    ForEach(episodes.filter { $0.season == season }) { row($0) }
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
        return Button { model.play(episode, of: series) } label: {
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
            .padding(10)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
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
