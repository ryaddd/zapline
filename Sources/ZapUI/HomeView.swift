#if canImport(SwiftUI)
import SwiftUI
import ZapCore

/// Écran d'entrée : de grandes tuiles, puis ce qu'on regardait en faisant défiler.
struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @State private var choosing = false
    /// Le titre que l'on s'apprête à retirer de « Reprendre ».
    @State private var removing: AppModel.StartedItem?
    let open: (Section) -> Void

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let isWide = size.width > size.height && size.width > 640
            ScrollView {
                VStack(spacing: 28) {
                    VStack(spacing: isWide ? 20 : 16) {
                        header
                        Spacer(minLength: 0)
                        logo(compact: size.height < 480)
                        if isWide { wideMenu(height: min(430, max(210, size.height * 0.54))) } else { tallMenu }
                        Spacer(minLength: 0)
                        Text("v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                            .font(.caption).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(.horizontal, isWide ? 32 : 16)
                    .padding(.top, 12)
                    // Laisse dépasser le titre suivant, pour montrer qu'on peut faire défiler.
                    .frame(minHeight: max(0, size.height - 64))
                    resume
                    channels
                    if !model.recentMovies.isEmpty {
                        shelf("Films ajoutés récemment", all: .movies) { ForEach(model.recentMovies) { MovieCard(movie: $0).frame(width: 120) } }
                    }
                    if !model.recentSeries.isEmpty {
                        shelf("Séries mises à jour", all: .series) { ForEach(model.recentSeries) { SeriesCard(series: $0).frame(width: 120) } }
                    }
                }
                .padding(.bottom, 32)
            }
        }
        .background { HomeBackground() }
        .sheet(isPresented: $choosing) { SourcePicker() }
    }

    // MARK: - Haut de page

    private var header: some View {
        HStack {
            // L'iPhone affiche déjà l'heure juste au-dessus.
            #if os(macOS)
            TimelineView(.everyMinute) { Text($0.date.clock).monospacedDigit() }
            #endif
            Spacer()
            if let date = model.shownSources.compactMap(\.expiresAt).min() {
                Text("Abonnement jusqu'au \(date.formatted(date: .numeric, time: .omitted))")
            }
        }
        .font(.headline)
    }

    private func logo(compact: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "play.tv.fill").font(.system(size: compact ? 30 : 46)).foregroundStyle(Theme.accent)
            Text("Zapelio").font(.system(size: compact ? 30 : 44, weight: .heavy, design: .rounded))
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Tuiles

    private func wideMenu(height: CGFloat) -> some View {
        HStack(spacing: 14) {
            liveTile.frame(maxWidth: .infinity)
            VStack(spacing: 14) { tileRows }.frame(maxWidth: .infinity).layoutPriority(1).frame(minWidth: 320)
            VStack(spacing: 12) { actions }.frame(width: 200)
        }
        .frame(height: height)
        .frame(maxWidth: 1080)
    }

    private var tallMenu: some View {
        VStack(spacing: 12) {
            liveTile.frame(height: 136)
            VStack(spacing: 12) { tileRows }.frame(height: 312)
            VStack(spacing: 10) { actions }.frame(height: 164)
        }
    }

    private var liveTile: some View {
        tile("En direct", "play.tv", count: model.channels.count, isMain: true) { open(.live) }
    }

    @ViewBuilder private var tileRows: some View {
        HStack(spacing: 12) {
            tile("Films", Section.movies.icon, count: model.movies.count) { open(.movies) }
            tile("Séries", Section.series.icon, count: model.series.count) { open(.series) }
        }
        HStack(spacing: 12) {
            tile("Téléchargements", Section.downloads.icon) { open(.downloads) }
            tile(Section.guide.rawValue, Section.guide.icon, detail: "Revois ce que tu as raté") { open(.guide) }
        }
        HStack(spacing: 12) {
            tile("Compte", Section.account.icon) { open(.account) }
            tile("Changer de liste", "arrow.left.arrow.right") { choosing = true }
        }
    }

    @ViewBuilder private var actions: some View {
        action("Recherche", Section.search.icon) { open(.search) }
        action("Réglages", Section.settings.icon) { open(.settings) }
        action(model.busy == nil ? "Recharger" : "Mise à jour…", "arrow.clockwise") { Task { await model.refreshAll() } }
            .disabled(model.busy != nil)
        #if os(macOS)
        action("Quitter", "power") { NSApp.terminate(nil) }
        #endif
    }

    private func tile(_ title: String, _ icon: String, count: Int? = nil, detail: String? = nil, isMain: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: isMain ? 12 : 7) {
                Image(systemName: icon).font(.system(size: isMain ? 52 : 26, weight: .medium))
                Text(title).font(isMain ? .title.bold() : .headline).lineLimit(1).minimumScaleFactor(0.7)
                if let count { Text(count.formatted()).font(.caption.monospacedDigit()).opacity(0.7) }
                if let detail { Text(detail).font(.caption).foregroundStyle(Theme.accent).lineLimit(1).minimumScaleFactor(0.7) }
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(isMain ? Color.black : Color.white)
            .background(isMain ? Theme.accent : Theme.raised.opacity(0.9), in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func action(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 24)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.headline)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.22), lineWidth: 1.5) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Plus bas

    private var isRemoving: Binding<Bool> { Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }) }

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
                    .overlay(alignment: .topTrailing) {
                        Button { removing = item } label: {
                            Image(systemName: "xmark")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .frame(width: 26, height: 26)
                                .background(.black.opacity(0.65), in: Circle())
                                .padding(6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Retirer \(item.title) de Reprendre")
                    }
                }
            }
            .confirmationDialog("Retirer « \(removing?.title ?? "") » de Reprendre ?", isPresented: isRemoving, titleVisibility: .visible, presenting: removing) { item in
                Button("Retirer", role: .destructive) { model.stopResuming(item.id) }
                Button("Annuler", role: .cancel) {}
            } message: { _ in
                Text("Si tu le relances un jour, il reprendra du début.")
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

private struct HomeBackground: View {
    var body: some View {
        ZStack {
            Theme.background
            RadialGradient(colors: [Theme.accent.opacity(0.24), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 720)
            RadialGradient(colors: [Color(red: 0.16, green: 0.25, blue: 0.55).opacity(0.5), .clear], center: .topLeading, startRadius: 0, endRadius: 760)
        }
        .ignoresSafeArea()
    }
}

/// Choisit la liste de lecture affichée.
private struct SourcePicker: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false

    var body: some View {
        NavigationStack {
            List {
                if model.sources.count > 1 { row("Toutes les listes", isOn: model.library.activeSource == nil) { model.show(nil) } }
                ForEach(model.sources) { source in
                    row(source.name, isOn: model.shownSources == [source]) { model.show(source) }
                }
                Button { adding = true } label: { Label("Ajouter une liste", systemImage: "plus") }
            }
            .navigationTitle("Changer de liste")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }
        .frame(minWidth: 320, idealWidth: 420, minHeight: 320)
        .sheet(isPresented: $adding) { AddSourceGate() }
    }

    private func row(_ title: String, isOn: Bool, choose: @escaping () -> Void) -> some View {
        Button {
            choose()
            dismiss()
        } label: {
            HStack {
                Text(title)
                Spacer()
                if isOn { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct AccountView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            ForEach(model.sources) { source in
                let account = model.account(of: source)
                let counts = model.counts(of: source)
                SwiftUI.Section(source.name) {
                    if let server = account.server { LabeledContent("Serveur", value: server) }
                    if let username = account.username { LabeledContent("Identifiant", value: username) }
                    if let date = source.expiresAt { LabeledContent("Expire le", value: date.formatted(date: .long, time: .omitted)) }
                    if let count = source.maxConnections { LabeledContent("Écrans en même temps", value: count.formatted()) }
                    LabeledContent("Chaînes", value: counts.channels.formatted())
                    LabeledContent("Films", value: counts.movies.formatted())
                    LabeledContent("Séries", value: counts.series.formatted())
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
#endif
