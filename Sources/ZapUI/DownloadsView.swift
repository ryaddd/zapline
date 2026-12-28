#if canImport(SwiftUI)
import SwiftUI
import ZapCore

struct DownloadsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var downloads: DownloadManager
    @State private var removing: DownloadItem?
    @ObservedObject private var premium = Premium.shared
    @State private var showsPremium = false

    var body: some View {
        let queue = downloads.queue
        Group {
            if queue.items.isEmpty, !premium.isActive {
                VStack(spacing: 0) {
                    EmptyState(icon: "arrow.down.circle", title: "Regarde sans connexion",
                               message: "Avec Zapelio Premium, télécharge tes films et tes épisodes pour les voir partout.")
                        .frame(maxHeight: 240)
                    Button("Découvrir Premium") { showsPremium = true }.buttonStyle(.borderedProminent).controlSize(.large)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if queue.items.isEmpty {
                EmptyState(icon: "arrow.down.circle", title: "Rien à regarder hors ligne",
                           message: "Ouvre un film ou une série, puis touche la flèche de téléchargement.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if downloads.isHeld {
                            Label("En pause pendant la lecture : ton abonnement n'autorise qu'une connexion.", systemImage: "pause.circle")
                                .font(.subheadline).foregroundStyle(Theme.secondary)
                        }
                        if queue.totalBytes > 0 {
                            Text("\(queue.totalBytes.fileSize) utilisés").font(.subheadline).foregroundStyle(Theme.secondary)
                        }
                        ForEach(queue.series, id: \.title) { group in
                            Text(group.title).font(.title3.bold()).padding(.top, 12)
                            ForEach(group.episodes) { row($0) }
                        }
                        if !queue.movies.isEmpty {
                            Text("Films").font(.title3.bold()).padding(.top, 12)
                            ForEach(queue.movies) { row($0) }
                        }
                        #if os(macOS)
                        Text("Laisse Zapelio ouverte pendant un téléchargement.").font(.footnote).foregroundStyle(Theme.secondary).padding(.top, 12)
                        #endif
                    }
                    .padding()
                    .frame(maxWidth: 860)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .sheet(isPresented: $showsPremium) { PremiumView(reason: .downloads) }
        .confirmationDialog("Supprimer ce téléchargement ?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { item in
            Button("Supprimer \(item.title)", role: .destructive) { downloads.remove(item.id) }
        }
    }

    private func row(_ item: DownloadItem) -> some View {
        HStack(spacing: 12) {
            Button { model.playDownload(item) } label: {
                HStack(spacing: 12) {
                    Poster(title: "", url: item.poster).frame(width: 44)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title(item)).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                        Text(status(item)).font(.caption).foregroundStyle(item.state == .failed ? Theme.accent : Theme.secondary)
                            .multilineTextAlignment(.leading)
                        if item.state == .running { ThinProgress(value: downloads.progress?.fraction ?? 0) }
                    }
                    Spacer(minLength: 0)
                    if item.state == .done { Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Theme.accent) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(item.state != .done)
            if item.state != .done { DownloadButton(items: [item]) }
            Button { removing = item } label: { Image(systemName: "trash").frame(width: 40, height: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(Theme.secondary).accessibilityLabel("Supprimer \(item.title)")
        }
        .padding(10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    private func title(_ item: DownloadItem) -> String {
        guard let season = item.season, let number = item.number else { return item.title }
        return "S\(season) É\(number) · \(item.title)"
    }

    private func status(_ item: DownloadItem) -> String {
        switch item.state {
        case .waiting: return "En attente"
        case .paused: return "En pause"
        case .failed: return item.failure ?? "Échec"
        case .done: return item.bytes.fileSize
        case .running:
            guard let progress = downloads.progress else { return "Connexion…" }
            guard progress.total > 0 else {
                // Le serveur n'annonce pas la taille : pas de temps restant possible, on montre la vitesse.
                return progress.received.fileSize + (progress.bytesPerSecond.map { " · \(Int64($0).fileSize)/s" } ?? "")
            }
            return "\(progress.received.fileSize) sur \(progress.total.fileSize)" + (progress.remaining.map { " · " + TransferRate.label($0) } ?? "")
        }
    }
}

/// Lance, met en pause ou relance. Avec plusieurs éléments, ajoute ceux qui manquent.
struct DownloadButton: View {
    @EnvironmentObject private var downloads: DownloadManager
    @ObservedObject private var premium = Premium.shared
    @State private var showsPremium = false
    let items: [DownloadItem]
    var label: String?

    var body: some View {
        content.sheet(isPresented: $showsPremium) { PremiumView(reason: .downloads) }
    }

    /// Seuls les nouveaux téléchargements demandent Premium : ceux déjà lancés ou reçus restent à leur propriétaire.
    private func add(_ items: [DownloadItem]) {
        if premium.isActive { downloads.add(items) } else { showsPremium = true }
    }

    @ViewBuilder private var content: some View {
        let wanted = items.filter(\.locator.isDownloadable)
        if let label {
            let missing = wanted.filter { downloads.queue[$0.id] == nil }
            if !missing.isEmpty {
                Button { add(missing) } label: { Label(label, systemImage: "arrow.down.circle") }.buttonStyle(.bordered)
            }
        } else if let item = wanted.first {
            let state = downloads.queue[item.id]?.state
            Button { act(item, state) } label: { icon(state).font(.title2).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .disabled(state == .done)
                .accessibilityLabel(name(state))
                .help(name(state))
        }
    }

    private func act(_ item: DownloadItem, _ state: DownloadItem.State?) {
        switch state {
        case nil: add([item])
        case .running, .waiting: downloads.pause(item.id)
        case .paused, .failed: downloads.resume(item.id)
        case .done: break
        }
    }

    @ViewBuilder private func icon(_ state: DownloadItem.State?) -> some View {
        switch state {
        case nil: Image(systemName: "arrow.down.circle").foregroundStyle(Theme.secondary)
        case .waiting: Image(systemName: "clock").foregroundStyle(Theme.secondary)
        case .running:
            ZStack {
                Circle().stroke(Theme.raised, lineWidth: 3)
                Circle().trim(from: 0, to: downloads.progress?.fraction ?? 0.05).stroke(Theme.accent, lineWidth: 3).rotationEffect(.degrees(-90))
                Image(systemName: "pause.fill").font(.system(size: 9))
            }
            .frame(width: 24, height: 24)
        case .paused: Image(systemName: "play.circle").foregroundStyle(Theme.accent)
        case .failed: Image(systemName: "arrow.clockwise.circle").foregroundStyle(Theme.accent)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
        }
    }

    private func name(_ state: DownloadItem.State?) -> String {
        switch state {
        case nil: return "Télécharger"
        case .waiting, .running: return "Mettre en pause"
        case .paused: return "Reprendre le téléchargement"
        case .failed: return "Réessayer"
        case .done: return "Téléchargé"
        }
    }
}
#endif
