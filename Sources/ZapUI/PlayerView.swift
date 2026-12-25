#if canImport(SwiftUI)
import SwiftUI
import ZapCore

struct PlayerView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var controller = PlayerController()
    @State private var showControls = true
    @State private var showChannels = false
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubbing: Double?
    let item: PlayItem

    var body: some View {
        ZStack {
            VideoSurface(controller: controller).ignoresSafeArea()
            Color.clear.contentShape(Rectangle())
                .onTapGesture(count: 2) { doubleTap() }
                .onTapGesture { showControls ? hide() : reveal() }
                .gesture(DragGesture(minimumDistance: 50).onEnded { drag in
                    guard item.isLive, abs(drag.translation.height) > abs(drag.translation.width) else { return }
                    zap(drag.translation.height < 0 ? 1 : -1)
                })
            if showControls { controls.transition(.opacity) }
            if showChannels { channelPanel.transition(.move(edge: .leading)) }
            shortcuts
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .onAppear {
            controller.onProgress = { [model] in model.record($0, position: $1, duration: $2) }
            controller.open(item)
            keepAwake(true)
            reveal()
        }
        .onChange(of: item) { new in
            controller.open(new)
            reveal()
        }
        .onChange(of: controller.notice) { notice in
            guard notice != nil else { return }
            Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                controller.notice = nil
            }
        }
        .onDisappear {
            hideTask?.cancel()
            controller.close()
            keepAwake(false)
        }
        .overlay(alignment: .top) {
            if let notice = controller.notice {
                Text(notice).font(.subheadline).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.black.opacity(0.75), in: Capsule()).padding(.top, 60)
            }
        }
        #if os(iOS)
        .statusBarHidden(!showControls)
        .persistentSystemOverlays(showControls ? .automatic : .hidden)
        #endif
    }

    // MARK: - Commandes

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                button("xmark", "Fermer") { model.playing = nil }
                VStack(alignment: .leading) {
                    Text(item.title).font(.headline).lineLimit(1)
                    if let subtitle = item.subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1) }
                }
                Spacer()
                if item.isLive { FavoriteButton(id: item.id) }
                button("pip.enter", "Image dans l'image") { controller.togglePictureInPicture() }
            }
            .padding(12)
            .background(LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                if item.isLive { liveInfo } else { scrubber }
                HStack(spacing: 4) {
                    if item.isLive {
                        button("list.bullet", "Liste des chaînes") { withAnimation { showChannels = true } }
                        button("chevron.up", "Chaîne suivante") { zap(1) }
                        button("chevron.down", "Chaîne précédente") { zap(-1) }
                        button("arrow.uturn.backward", "Dernière chaîne regardée") { previousChannel() }
                    } else {
                        button("gobackward.10", "Reculer de 10 secondes") { controller.skip(-10) }
                    }
                    button(controller.phase == .playing ? "pause.fill" : "play.fill", "Lecture ou pause") { controller.togglePlay() }
                    if !item.isLive { button("goforward.30", "Avancer de 30 secondes") { controller.skip(30) } }
                    Spacer()
                    if item.isLive {
                        button(controller.isRecording ? "stop.circle.fill" : "record.circle", controller.isRecording ? "Arrêter l'enregistrement" : "Enregistrer") {
                            controller.toggleRecording()
                        }
                        .foregroundStyle(controller.isRecording ? .red : .white)
                    }
                    button(controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", "Couper le son") { controller.isMuted.toggle() }
                    tracksMenu
                }
            }
            .padding(14)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        }
    }

    @ViewBuilder private var liveInfo: some View {
        if let channel = item.channel {
            let now = Date()
            let airing = model.guide.nowAndNext(for: channel, at: now)
            HStack(alignment: .top, spacing: 14) {
                ChannelLogo(channel: channel, size: 50)
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(channel.number)  \(channel.name)").font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    Text(airing.now?.title ?? "Direct").font(.title3.bold()).lineLimit(1)
                    if let programme = airing.now {
                        HStack(spacing: 8) {
                            Text(programme.start.clock)
                            ThinProgress(value: programme.progress(at: now)).frame(maxWidth: 320)
                            Text(programme.end.clock)
                        }
                        .font(.caption.monospacedDigit())
                        if StreamResolver.canReplay(programme, on: channel, now: now) {
                            Button { model.replay(programme, on: channel) } label: { Label("Depuis le début", systemImage: "backward.end.fill") }
                                .buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                    if let next = airing.next {
                        Text("Ensuite, \(next.start.clock) : \(next.title)").font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var scrubber: some View {
        HStack(spacing: 10) {
            Text((scrubbing ?? controller.position).timecode)
            Slider(value: Binding(get: { min(scrubbing ?? controller.position, max(1, controller.duration)) }, set: { scrubbing = $0 }),
                   in: 0...max(1, controller.duration)) { editing in
                if editing { hideTask?.cancel() } else {
                    if let target = scrubbing { controller.seek(to: target) }
                    scrubbing = nil
                    reveal()
                }
            }
            .disabled(controller.duration <= 0)
            .accessibilityLabel("Position")
            Text(controller.duration.timecode)
        }
        .font(.caption.monospacedDigit())
    }

    private var tracksMenu: some View {
        Menu {
            if let engine = controller.engine {
                let audio = engine.audioTracks
                if audio.count > 1 {
                    Menu("Audio") {
                        ForEach(audio) { track in
                            Button { engine.selectedAudio = track.id } label: { trackLabel(track.name, engine.selectedAudio == track.id) }
                        }
                    }
                }
                let subtitles = engine.subtitleTracks
                if !subtitles.isEmpty {
                    Menu("Sous-titres") {
                        Button { engine.selectedSubtitle = nil } label: { trackLabel("Désactivés", engine.selectedSubtitle == nil) }
                        ForEach(subtitles) { track in
                            Button { engine.selectedSubtitle = track.id } label: { trackLabel(track.name, engine.selectedSubtitle == track.id) }
                        }
                    }
                }
            }
            Picker("Image", selection: $controller.fit) {
                ForEach(VideoFit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
        }
        .menuIndicator(.hidden)
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .frame(width: 44)
        #endif
        .accessibilityLabel("Audio, sous-titres et image")
    }

    @ViewBuilder private func trackLabel(_ name: String, _ selected: Bool) -> some View {
        if selected { Label(name, systemImage: "checkmark") } else { Text(name) }
    }

    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button {
            action()
            reveal()
        } label: {
            Image(systemName: icon).font(.title3).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    // MARK: - Liste des chaînes par-dessus la vidéo

    private var channelPanel: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(zapList) { channel in
                            ChannelRow(channel: channel, now: Date()) { model.play(channel, in: zapList) }
                                .background(channel.id == item.id ? Theme.accent.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .id(channel.id)
                        }
                    }
                    .padding(8)
                }
                .onAppear { proxy.scrollTo(item.id, anchor: .center) }
            }
            .frame(maxWidth: 380)
            .background(Theme.background.opacity(0.94).ignoresSafeArea())
            Color.black.opacity(0.001).onTapGesture { withAnimation { showChannels = false } }
        }
    }

    // MARK: - Zapping

    private var zapList: [Channel] { item.zapList.isEmpty ? model.channels(in: AppModel.allGroup) : item.zapList }

    private func zap(_ step: Int) {
        let list = zapList
        guard item.isLive, !list.isEmpty else { return }
        let index = list.firstIndex { $0.id == item.id } ?? 0
        model.play(list[(index + step + list.count) % list.count], in: list)
    }

    private func previousChannel() {
        guard let id = model.library.recentChannels.first(where: { $0 != item.id }), let channel = model.channel(id) else { return }
        model.play(channel, in: zapList)
    }

    /// Raccourcis clavier du Mac et des claviers d'iPad.
    private var shortcuts: some View {
        Group {
            Button("") { controller.togglePlay(); reveal() }.keyboardShortcut(.space, modifiers: [])
            Button("") { zap(1) }.keyboardShortcut(.upArrow, modifiers: [])
            Button("") { zap(-1) }.keyboardShortcut(.downArrow, modifiers: [])
            Button("") { item.isLive ? withAnimation { showChannels.toggle() } : controller.skip(-10) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { item.isLive ? previousChannel() : controller.skip(30) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { controller.isMuted.toggle() }.keyboardShortcut("m", modifiers: [])
            Button("") { toggleFullScreen() }.keyboardShortcut("f", modifiers: [])
            Button("") { if showChannels { showChannels = false } else { model.playing = nil } }.keyboardShortcut(.escape, modifiers: [])
        }
        .buttonStyle(.plain)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func doubleTap() {
        #if os(macOS)
        toggleFullScreen()
        #else
        controller.fit = controller.fit == .fit ? .fill : .fit
        #endif
    }

    private func toggleFullScreen() {
        #if os(macOS)
        NSApp.keyWindow?.toggleFullScreen(nil)
        #endif
    }

    private func reveal() {
        withAnimation(.easeOut(duration: 0.15)) { showControls = true }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            // On garde les commandes tant que rien ne joue.
            if !Task.isCancelled, controller.phase == .playing { hide() }
        }
    }

    private func hide() {
        hideTask?.cancel()
        withAnimation(.easeIn(duration: 0.2)) { showControls = false }
    }

    private func keepAwake(_ active: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = active
        #else
        SleepGuard.shared.set(active)
        #endif
    }
}

#if os(macOS)
@MainActor
private final class SleepGuard {
    static let shared = SleepGuard()
    private var activity: NSObjectProtocol?

    func set(_ active: Bool) {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = active ? ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Lecture vidéo") : nil
    }
}
#endif

/// Jusqu'à quatre chaînes en même temps ; on touche une image pour entendre son son.
struct MosaicView: View {
    @EnvironmentObject private var model: AppModel
    @State private var tiles: [Channel] = []
    @State private var active: String?
    @State private var picking = false

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
            ForEach(tiles) { channel in
                MosaicTile(channel: channel, isActive: active == channel.id) {
                    tiles.removeAll { $0.id == channel.id }
                    if active == channel.id { active = tiles.first?.id }
                }
                .onTapGesture { active = channel.id }
            }
            if tiles.count < 4 {
                Button { picking = true } label: {
                    Label("Ajouter une chaîne", systemImage: "plus").frame(maxWidth: .infinity).aspectRatio(16 / 9, contentMode: .fit)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) {
            Text("Chaque image utilise une connexion de ton abonnement.").font(.caption).foregroundStyle(Theme.secondary).padding(8)
        }
        .sheet(isPresented: $picking) {
            ChannelPicker { channel in
                if !tiles.contains(where: { $0.id == channel.id }) { tiles.append(channel) }
                active = channel.id
            }
            .environmentObject(model)
        }
    }
}

private struct MosaicTile: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var controller = PlayerController()
    let channel: Channel
    let isActive: Bool
    let remove: () -> Void

    var body: some View {
        VideoSurface(controller: controller)
            .aspectRatio(16 / 9, contentMode: .fit)
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                Button(action: remove) { Image(systemName: "xmark.circle.fill").font(.title2).frame(width: 40, height: 40) }
                    .buttonStyle(.plain).accessibilityLabel("Retirer \(channel.name)")
            }
            .overlay(alignment: .bottomLeading) {
                Label(channel.name, systemImage: isActive ? "speaker.wave.2.fill" : "speaker.slash").font(.caption.bold())
                    .padding(6).background(.black.opacity(0.6), in: Capsule()).padding(6)
            }
            .overlay { RoundedRectangle(cornerRadius: 8).stroke(isActive ? Theme.accent : .clear, lineWidth: 3) }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .onAppear {
                controller.isMuted = !isActive
                if let item = model.item(for: channel) { controller.open(item) }
            }
            .onChange(of: isActive) { controller.isMuted = !$0 }
            .onDisappear { controller.close() }
    }
}

private struct ChannelPicker: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    let choose: (Channel) -> Void

    var body: some View {
        let key = query.searchKey
        NavigationStack {
            List(model.channels(in: AppModel.allGroup).filter { key.isEmpty || $0.name.searchKey.contains(key) }) { channel in
                Button(channel.name) {
                    choose(channel)
                    dismiss()
                }
                .buttonStyle(.plain)
            }
            .searchable(text: $query)
            .navigationTitle("Choisir une chaîne")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } } }
        }
        .frame(minWidth: 380, minHeight: 440)
    }
}
#endif
