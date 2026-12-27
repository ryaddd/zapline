#if canImport(SwiftUI)
import SwiftUI
import ZapCore

/// Réglages de lecture posés sur la vidéo. Un menu disparaîtrait avec les commandes ; ce panneau reste jusqu'à ce qu'on le ferme.
struct OptionsPanel: View {
    @ObservedObject var controller: PlayerController
    let isLive: Bool
    let previousChannel: () -> Void
    let close: () -> Void

    var body: some View {
        let tracks = controller.tracks
        VStack(spacing: 0) {
            HStack {
                Text("Réglages de lecture").font(.headline)
                Spacer()
                Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Fermer les réglages")
            }
            .padding(.leading, 16).padding(.trailing, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !tracks.subtitles.isEmpty {
                        group("Taille des sous-titres") {
                            HStack(spacing: 6) {
                                ForEach(SubtitleSize.allCases, id: \.self) { size in
                                    choice(size.label, controller.subtitleSize == size) { controller.subtitleSize = size }
                                }
                            }
                        }
                        group("Sous-titres") {
                            row("Désactivés", tracks.selectedSubtitle == nil) { controller.select(subtitle: nil) }
                            ForEach(tracks.subtitles) { track in
                                row(track.name, tracks.selectedSubtitle == track.id) { controller.select(subtitle: track.id) }
                            }
                        }
                    }
                    if tracks.audio.count > 1 {
                        group("Audio") {
                            ForEach(tracks.audio) { track in
                                row(track.name, tracks.selectedAudio == track.id) { controller.select(audio: track.id) }
                            }
                        }
                    }
                    group("Image") {
                        HStack(spacing: 6) {
                            ForEach(VideoFit.allCases, id: \.self) { fit in
                                choice(fit.rawValue, controller.fit == fit) { controller.fit = fit }
                            }
                        }
                    }
                    #if os(iOS)
                    // Pas la place pour ces boutons dans la barre de l'iPhone.
                    if isLive {
                        group("Chaîne") {
                            row("Dernière chaîne regardée", false) { previousChannel(); close() }
                            if !controller.isRecording { row("Enregistrer", false) { controller.toggleRecording(); close() } }
                        }
                    }
                    #endif
                }
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 24)
            }
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(Theme.secondary)
            content()
        }
    }

    private func choice(_ label: String, _ selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? Theme.accent : Theme.raised, in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(selected ? Color.black : Color.white)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func row(_ label: String, _ selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).lineLimit(1)
                Spacer(minLength: 8)
                if selected { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Theme.raised.opacity(selected ? 1 : 0.5), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
#endif
