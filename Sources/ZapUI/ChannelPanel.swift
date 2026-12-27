#if canImport(SwiftUI)
import SwiftUI
import ZapCore

/// La liste posée sur la vidéo : les chaînes d'une catégorie, ou les catégories elles-mêmes.
struct ChannelPanel: View {
    @EnvironmentObject private var model: AppModel
    let current: Channel?
    let close: () -> Void
    /// Catégorie choisie ici ; sinon celle de la chaîne en cours.
    @State private var chosen: String?
    @State private var choosing = SearchBox.opensCategories

    var body: some View {
        let group = chosen ?? current?.group ?? AppModel.allGroup
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { choosing.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: choosing ? "chevron.left" : "list.bullet").foregroundStyle(Theme.accent)
                        Text(choosing ? "Catégories" : group).font(.headline).lineLimit(1)
                        if !choosing { Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary) }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(choosing ? "Revenir aux chaînes" : "Changer de catégorie, \(group)")
                Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Fermer la liste")
            }
            .padding(.leading, 16).padding(.trailing, 4)
            if choosing {
                CategoryList(categories: model.channelCategories, selection: Binding(get: { group }, set: {
                    chosen = $0
                    choosing = false
                }))
            } else {
                channels(of: group)
            }
        }
    }

    private func channels(of group: String) -> some View {
        let list = model.channels(in: group)
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(list) { channel in
                        ChannelRow(channel: channel, now: Date(), isCompact: true) { model.play(channel, in: list) }
                            .background(channel.id == current?.id ? Theme.accent.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .id(channel.id)
                    }
                }
                .padding(.horizontal, 8).padding(.bottom, 16)
            }
            .onAppear { if let id = current?.id { scroll.scrollTo(id, anchor: .center) } }
            .id(group)
        }
    }
}
#endif
