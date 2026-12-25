#if canImport(SwiftUI)
import SwiftUI
import ZapCore

enum Section: String, CaseIterable, Identifiable {
    case home = "Accueil", live = "Direct", guide = "Guide TV", movies = "Films", series = "Séries", search = "Recherche"
    case downloads = "Téléchargements", settings = "Réglages"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .home: return "house"
        case .live: return "tv"
        case .guide: return "calendar"
        case .movies: return "film"
        case .series: return "rectangle.stack"
        case .search: return "magnifyingglass"
        case .downloads: return "arrow.down.circle"
        case .settings: return "gearshape"
        }
    }
}

public struct RootView: View {
    @StateObject private var model = AppModel()
    @ObservedObject private var downloads = DownloadManager.shared
    @State private var section: Section? = .home
    /// Écrans ouverts par-dessus l'accueil sur iPhone, où la barre du bas n'a que cinq places.
    @State private var homePath: [Section] = []

    public init() {
        #if DEBUG
        // Les captures automatiques choisissent leur écran : `-ecran=Guide TV`.
        // En un seul mot : sur Mac, un argument sans tiret est pris pour un document à ouvrir.
        if let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("-ecran=") }) {
            let wanted = Section(rawValue: String(argument.dropFirst(7))) ?? .home
            #if os(iOS)
            if [.guide, .search, .settings].contains(wanted) { _homePath = State(initialValue: [wanted]) } else { _section = State(initialValue: wanted) }
            #else
            _section = State(initialValue: wanted)
            #endif
        }
        #endif
    }

    public var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if model.sources.isEmpty { WelcomeView() } else { navigation }
            #if os(macOS)
            // Sur Mac la vidéo occupe toute la fenêtre, sans feuille ni nouvelle fenêtre.
            if let item = model.playing { PlayerView(item: item).id("lecteur") }
            #endif
        }
        #if os(iOS)
        .fullScreenCover(item: Binding(get: { model.playing.map(PlayerSession.init) }, set: { if $0 == nil { model.playing = nil } })) { _ in
            if let item = model.playing { PlayerView(item: item).environmentObject(model) }
        }
        #endif
        .overlay(alignment: .bottom) { status }
        .environmentObject(model)
        .environmentObject(downloads)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .task { await model.start() }
        .alert("Oups", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ViewBuilder private var status: some View {
        if let busy = model.busy, model.playing == nil, !model.sources.isEmpty {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(busy).font(.caption)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Theme.raised, in: Capsule())
            .padding(.bottom, 64)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var navigation: some View {
        #if os(macOS)
        NavigationSplitView {
            List(Section.allCases, selection: $section) { Label($0.rawValue, systemImage: $0.icon).tag($0) }
                .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            NavigationStack { screen(section ?? .home) }.id(section)
        }
        .toolbar(model.playing == nil ? .automatic : .hidden, for: .windowToolbar)
        #else
        TabView(selection: Binding(get: { section ?? .home }, set: { section = $0 })) {
            NavigationStack(path: $homePath) {
                screen(.home).navigationDestination(for: Section.self) { screen($0) }
            }
            .tabItem { Label(Section.home.rawValue, systemImage: Section.home.icon) }
            .tag(Section.home)
            ForEach([Section.live, .movies, .series, .downloads]) { item in
                NavigationStack { screen(item) }
                    .tabItem { Label(item == .downloads ? "Hors ligne" : item.rawValue, systemImage: item.icon) }
                    .tag(item)
            }
        }
        #endif
    }

    private func open(_ target: Section) {
        #if os(iOS)
        if [.guide, .search, .settings].contains(target) { return homePath.append(target) }
        #endif
        section = target
    }

    @ViewBuilder private func screen(_ section: Section) -> some View {
        Group {
            switch section {
            case .home: HomeView(open: open)
            case .live: LiveView()
            case .guide: GuideView()
            case .movies: MoviesView()
            case .series: SeriesListView()
            case .search: SearchView()
            case .downloads: DownloadsView()
            case .settings: SettingsView()
            }
        }
        .navigationTitle(section == .home ? "Zapline" : section.rawValue)
        #if os(iOS)
        .navigationBarTitleDisplayMode(section == .home ? .large : .inline)
        #endif
        .background(Theme.background)
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if section == .home {
                    Button { homePath.append(.settings) } label: { Image(systemName: "gearshape") }.accessibilityLabel("Réglages")
                }
            }
        }
        #endif
    }
}

#if os(iOS)
/// Identité constante : zapper ne doit pas refermer puis rouvrir le lecteur.
private struct PlayerSession: Identifiable {
    let id = "lecteur"
    init(_ item: PlayItem) {}
}
#endif
#endif
