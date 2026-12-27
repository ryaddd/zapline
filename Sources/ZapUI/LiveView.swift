#if canImport(SwiftUI)
import SwiftUI
import ZapCore

struct LiveView: View {
    @EnvironmentObject private var model: AppModel
    @State private var group = AppModel.allGroup

    @State private var query = SearchBox.initialText
    /// Chaînes trouvées ; `nil` tant qu'aucune recherche n'a abouti.
    @State private var found: [Channel]?

    var body: some View {
        let search = SearchQuery(query)
        CategoryLayout(categories: model.channelCategories, selection: $group, search: SearchBox(prompt: "Chercher une chaîne", text: $query)) {
            if search.isEmpty {
                let list = model.channels(in: group)
                if list.isEmpty {
                    EmptyState(icon: "tv.slash", title: "Aucune chaîne ici", message: emptyMessage)
                } else {
                    rows(list, isSearch: false).id(group)
                }
            } else if let list = found {
                if list.isEmpty {
                    EmptyState(icon: "magnifyingglass", title: "Aucun résultat", message: "Essaie avec un autre mot, ou une partie du nom.")
                } else {
                    rows(list, isSearch: true)
                }
            } else {
                ProgressView()
            }
        }
        // Relancée aussi quand la liste des chaînes change.
        .task(id: "\(query)/\(model.channels.count)") {
            guard !search.isEmpty else {
                found = nil
                return
            }
            // Laisse finir la frappe avant de parcourir toutes les chaînes.
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            let all = model.channels
            let result = await Task.detached { search.filter(all) { $0.name } }.value
            if !Task.isCancelled { found = result }
        }
    }

    private func rows(_ list: [Channel], isSearch: Bool) -> some View {
        // Une minute suffit pour faire avancer les barres de progression.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            ScrollView {
                if isSearch { SearchCount(count: list.count).padding(.horizontal, 16).padding(.top, 8) }
                LazyVStack(spacing: 2) {
                    ForEach(list) { channel in
                        ChannelRow(channel: channel, now: context.date) { model.play(channel, in: list) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
            // Sur les chaînes seulement : posé plus haut, ce geste gagnerait aussi la colonne des catégories.
            .refreshable { await model.refreshAll() }
        }
    }

    private var emptyMessage: String {
        switch group {
        case AppModel.favoritesGroup: return "Touche l'étoile d'une chaîne pour la retrouver ici."
        case AppModel.recentGroup: return "Les chaînes que tu regardes apparaîtront ici."
        default: return "Cette catégorie est vide."
        }
    }
}

struct ChannelRow: View {
    @EnvironmentObject private var model: AppModel
    let channel: Channel
    let now: Date
    /// Dans la liste posée sur la vidéo, il n'y a pas la place pour la suite du programme ni l'étoile.
    var isCompact = false
    let play: () -> Void

    var body: some View {
        let airing = model.guide.nowAndNext(for: channel, at: now)
        HStack(spacing: 12) {
            Button(action: play) {
                HStack(spacing: 12) {
                    ChannelLogo(channel: channel)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("\(channel.number)").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
                            Text(channel.name).font(.headline).lineLimit(1)
                            if channel.catchup != nil {
                                Image(systemName: "clock.arrow.circlepath").font(.caption2).foregroundStyle(Theme.secondary)
                                    .accessibilityLabel("Replay disponible")
                            }
                        }
                        if let programme = airing.now {
                            Text(programme.title).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1)
                            ThinProgress(value: programme.progress(at: now)).frame(maxWidth: 260)
                        } else if let next = airing.next {
                            Text("\(next.start.clock)  \(next.title)").font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    #if os(macOS)
                    if !isCompact, let next = airing.next, airing.now != nil {
                        Text("\(next.start.clock)  \(next.title)").font(.subheadline).foregroundStyle(Theme.secondary)
                            .lineLimit(1).frame(width: 240, alignment: .leading)
                    }
                    #endif
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !isCompact { FavoriteButton(id: channel.id) }
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
    }
}

struct FavoriteButton: View {
    @EnvironmentObject private var model: AppModel
    let id: String

    var body: some View {
        let active = model.isFavorite(id)
        Button { model.toggleFavorite(id) } label: {
            Image(systemName: active ? "star.fill" : "star")
                .foregroundStyle(active ? Theme.accent : Theme.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(active ? "Retirer des favoris" : "Ajouter aux favoris")
    }
}
#endif
