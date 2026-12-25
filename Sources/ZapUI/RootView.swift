#if canImport(SwiftUI)
import SwiftUI
import ZapCore

enum Section: String, CaseIterable, Identifiable {
    case live = "Direct", guide = "Guide TV", movies = "Films", series = "Séries", search = "Recherche"
    case mosaic = "Mosaïque", settings = "Réglages"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .live: return "tv"
        case .guide: return "calendar"
        case .movies: return "film"
        case .series: return "rectangle.stack"
        case .search: return "magnifyingglass"
        case .mosaic: return "rectangle.split.2x2"
        case .settings: return "gearshape"
        }
    }
}

public struct RootView: View {
    @StateObject private var model = AppModel()
    @State private var section: Section? = .live

    public init() {
        #if DEBUG
        // Les captures automatiques choisissent leur écran : `-ecran=Guide TV`.
        // En un seul mot : sur Mac, un argument sans tiret est pris pour un document à ouvrir.
        if let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("-ecran=") }) {
            _section = State(initialValue: Section(rawValue: String(argument.dropFirst(7))) ?? .live)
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
            NavigationStack { screen(section ?? .live) }.id(section)
        }
        .toolbar(model.playing == nil ? .automatic : .hidden, for: .windowToolbar)
        #else
        TabView(selection: Binding(get: { section ?? .live }, set: { section = $0 })) {
            ForEach([Section.live, .guide, .movies, .series, .search]) { item in
                NavigationStack { screen(item) }
                    .tabItem { Label(item.rawValue, systemImage: item.icon) }
                    .tag(item)
            }
        }
        #endif
    }

    @ViewBuilder private func screen(_ section: Section) -> some View {
        Group {
            switch section {
            case .live: LiveView()
            case .guide: GuideView()
            case .movies: MoviesView()
            case .series: SeriesListView()
            case .search: SearchView()
            case .mosaic: MosaicView()
            case .settings: SettingsView()
            }
        }
        .navigationTitle(section.rawValue)
        .background(Theme.background)
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if section == .live {
                    NavigationLink { SettingsView().navigationTitle("Réglages") } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Réglages")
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
