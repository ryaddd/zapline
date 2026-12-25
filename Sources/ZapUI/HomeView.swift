#if canImport(SwiftUI)
import SwiftUI
import ZapCore

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var downloads: DownloadManager
    let open: (Section) -> Void
    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(spacing: 12) {
                    LazyVGrid(columns: Self.columns, spacing: 12) {
                        tile(.live, count: model.channels.count, unit: "chaînes")
                        tile(.movies, count: model.movies.count, unit: "films")
                        tile(.series, count: model.series.count, unit: "séries")
                    }
                    LazyVGrid(columns: Self.columns, spacing: 12) {
                        shortcut(.guide)
                        shortcut(.downloads)
                        shortcut(.search)
                    }
                }
                .padding(.horizontal)
                resume
                channels
                if !model.recentMovies.isEmpty {
                    shelf("Films ajoutés récemment", all: .movies) { ForEach(model.recentMovies) { MovieCard(movie: $0).frame(width: 120) } }
                }
                if !model.recentSeries.isEmpty {
                    shelf("Séries mises à jour", all: .series) { ForEach(model.recentSeries) { SeriesCard(series: $0).frame(width: 120) } }
                }
            }
            .padding(.vertical)
        }
        .refreshable { await model.refreshAll() }
    }

    private func tile(_ section: Section, count: Int, unit: String) -> some View {
        Button { open(section) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: section.icon).font(.title2.weight(.semibold))
                Spacer(minLength: 14)
                Text(section.rawValue).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.7)
                Text("\(count.formatted()) \(unit)").font(.caption).opacity(0.75).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(section == .live ? Color.black : Color.white)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 124, alignment: .leading)
            .background(section == .live ? Theme.accent : Theme.raised, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private func shortcut(_ section: Section) -> some View {
        Button { open(section) } label: {
            Label(section == .downloads ? "Hors ligne" : section.rawValue, systemImage: section.icon)
                .font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var resume: some View {
        let started = model.startedItems
        if !started.isEmpty {
            shelf("Reprendre") {
                ForEach(started) { item in
                    Button(action: item.play) {
                        VStack(alignment: .leading, spacing: 6) {
                            Poster(title: item.title, url: item.poster)
                            ThinProgress(value: item.fraction)
                            Text(item.title).font(.caption.weight(.medium)).lineLimit(1)
                            if let detail = item.detail { Text(detail).font(.caption2).foregroundStyle(Theme.secondary).lineLimit(1) }
                        }
                    }
                    .buttonStyle(.plain)
                    .frame(width: 120)
                }
            }
        }
    }

    @ViewBuilder private var channels: some View {
        let favorites = model.channels(in: AppModel.favoritesGroup)
        let list = favorites.isEmpty ? model.channels(in: AppModel.recentGroup) : favorites
        if !list.isEmpty {
            let now = Date()
            shelf(favorites.isEmpty ? "Regardées récemment" : "Tes chaînes favorites", all: .live) {
                ForEach(list.prefix(30)) { channel in
                    Button { model.play(channel, in: list) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            ChannelLogo(channel: channel, size: 52)
                            Text(channel.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            let programme = model.guide.nowAndNext(for: channel, at: now).now
                            Text(programme?.title ?? "En direct").font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                            ThinProgress(value: programme?.progress(at: now) ?? 0)
                        }
                        .padding(12)
                        .frame(width: 164, alignment: .leading)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func shelf<Content: View>(_ title: String, all: Section? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.title3.bold())
                Spacer()
                if let all { Button("Tout voir") { open(all) }.buttonStyle(.plain).font(.subheadline).foregroundStyle(Theme.accent) }
            }
            .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) { content() }.padding(.horizontal)
            }
        }
    }
}
#endif
