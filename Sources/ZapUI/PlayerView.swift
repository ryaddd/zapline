#if canImport(SwiftUI)
import SwiftUI
import ZapCore

struct PlayerView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var controller = PlayerController()
    @StateObject private var fullScreen = FullScreen()
    @State private var showControls = true
    #if os(macOS)
    @State private var lastPointer: CGPoint?
    #else
    @State private var showVolume = false
    #endif
    @State private var showChannels = false
    /// Catégorie choisie dans la liste ; sinon celle de la chaîne en cours.
    @State private var panelGroup: String?
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubbing: Double?
    /// Pour les captures automatiques.
    @State private var keepsControls = false
    let item: PlayItem

    var body: some View {
        ZStack {
            VideoSurface(controller: controller).ignoresSafeArea()
            Color.clear.contentShape(Rectangle())
                #if os(macOS)
                .onContinuousHover { phase in
                    guard case .active(let point) = phase else { return }
                    // Un simple changement d'affichage déclenche aussi cet appel, sans que la souris ait bougé.
                    defer { lastPointer = point }
                    guard let last = lastPointer, hypot(point.x - last.x, point.y - last.y) > 1, !showChannels else { return }
                    reveal()
                }
                #endif
                .onTapGesture(count: 2) { doubleTap() }
                .onTapGesture { showControls ? hide() : reveal() }
                .gesture(DragGesture(minimumDistance: 50).onEnded { drag in
                    guard item.isLive, abs(drag.translation.height) > abs(drag.translation.width) else { return }
                    zap(drag.translation.height < 0 ? 1 : -1)
                })
            if showControls { controls.transition(.opacity) }
            if showChannels { channelPanel.transition(.opacity) }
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
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-demoListe") { togglePanel() }
            if ProcessInfo.processInfo.arguments.contains("-demoCommandes") { keepsControls = true }
            if ProcessInfo.processInfo.arguments.contains("-demoPleinEcran") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { fullScreen.toggle() }
            }
            #endif
        }
        .onChange(of: item) { new in
            controller.open(new)
            if !showChannels { reveal() }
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
            #if os(iOS)
            fullScreen.leave()
            #endif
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
                #if os(iOS)
                fullScreenButton
                #endif
            }
            .padding(12)
            .background(LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                if item.isLive { liveInfo } else { scrubber }
                #if os(iOS)
                if showVolume {
                    HStack(spacing: 12) {
                        Image(systemName: "speaker.fill")
                        SystemVolumeSlider().frame(height: 32)
                        Image(systemName: "speaker.wave.3.fill")
                    }
                    .font(.subheadline)
                }
                #endif
                HStack(spacing: 4) {
                    if item.isLive {
                        button("chevron.up", "Chaîne suivante") { zap(1) }
                        button("chevron.down", "Chaîne précédente") { zap(-1) }
                        #if os(macOS)
                        button("arrow.uturn.backward", "Dernière chaîne regardée") { previousChannel() }
                        #endif
                    } else {
                        button("gobackward.10", "Reculer de 10 secondes") { controller.skip(-10) }
                    }
                    button(controller.phase == .playing ? "pause.fill" : "play.fill", "Lecture ou pause") { controller.togglePlay() }
                    if !item.isLive { button("goforward.30", "Avancer de 30 secondes") { controller.skip(30) } }
                    Spacer()
                    if item.isLive, showsRecordButton {
                        button(controller.isRecording ? "stop.circle.fill" : "record.circle", controller.isRecording ? "Arrêter l'enregistrement" : "Enregistrer") {
                            controller.toggleRecording()
                        }
                        .foregroundStyle(controller.isRecording ? .red : .white)
                    }
                    if item.channel != nil { channelsButton }
                    volumeControl
                    tracksMenu
                    #if os(macOS)
                    fullScreenButton
                    #endif
                }
            }
            .padding(14)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        }
    }

    private var volumeIcon: String {
        if controller.isMuted || controller.volume == 0 { return "speaker.slash.fill" }
        return controller.volume < 0.35 ? "speaker.wave.1.fill" : controller.volume < 0.7 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    @ViewBuilder private var volumeControl: some View {
        #if os(macOS)
        button(volumeIcon, controller.isMuted ? "Remettre le son" : "Couper le son") { controller.isMuted.toggle() }
        Slider(value: Binding(get: { controller.isMuted ? 0 : controller.volume }, set: { controller.volume = $0 }), in: 0...1) { editing in
            if editing { hideTask?.cancel() } else { reveal() }
        }
        .controlSize(.small)
        .frame(width: 120)
        .accessibilityLabel("Volume")
        #else
        button("speaker.wave.2.fill", "Volume") { withAnimation { showVolume.toggle() } }
        #endif
    }

    private var fullScreenButton: some View {
        button(fullScreen.isActive ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
               fullScreen.isActive ? "Quitter le plein écran" : "Plein écran") { fullScreen.toggle() }
    }

    private func changeVolume(_ step: Double) {
        controller.volume = min(1, max(0, (controller.isMuted ? 0 : controller.volume) + step))
        reveal()
    }

    private var showsRecordButton: Bool {
        #if os(macOS)
        true
        #else
        controller.isRecording
        #endif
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
            #if os(iOS)
            // Pas la place pour ces boutons dans la barre de l'iPhone.
            if item.isLive {
                Button("Dernière chaîne regardée") { previousChannel() }
                if !controller.isRecording { Button("Enregistrer") { controller.toggleRecording() } }
            }
            #endif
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

    /// À droite en paysage, en bas en portrait : la vidéo reste visible pendant qu'on choisit.
    private var channelPanel: some View {
        GeometryReader { proxy in
            let isTall = proxy.size.height > proxy.size.width
            Color.black.opacity(0.001).onTapGesture { togglePanel() }
            channelList
                .frame(width: isTall ? proxy.size.width : min(380, proxy.size.width * 0.5),
                       height: isTall ? proxy.size.height * 0.36 : proxy.size.height)
                .background(Theme.background.opacity(0.94).ignoresSafeArea())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isTall ? .bottom : .trailing)
        }
    }

    private var channelList: some View {
        let group = panelGroup ?? item.channel?.group ?? AppModel.allGroup
        let list = model.channels(in: group)
        return VStack(spacing: 0) {
            HStack {
                Menu {
                    ForEach(model.channelCategories) { category in
                        Button { panelGroup = category.name } label: { trackLabel(category.name, category.name == group) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(group).font(.headline).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption)
                    }
                }
                .menuIndicator(.hidden)
                #if os(macOS)
                .menuStyle(.borderlessButton)
                #endif
                .accessibilityLabel("Catégorie : \(group)")
                Spacer()
                Button { togglePanel() } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Fermer la liste")
            }
            .padding(.leading, 16).padding(.trailing, 4)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(list) { channel in
                            ChannelRow(channel: channel, now: Date(), isCompact: true) { model.play(channel, in: list) }
                                .background(channel.id == item.channel?.id ? Theme.accent.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .id(channel.id)
                        }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 16)
                }
                .onAppear { if let id = item.channel?.id { scroll.scrollTo(id, anchor: .center) } }
                .id(group)
            }
        }
    }

    private func togglePanel() {
        panelGroup = nil
        withAnimation(.easeOut(duration: 0.2)) { showChannels.toggle() }
        if showChannels { hide() } else { reveal() }
    }

    private var channelsButton: some View {
        Button { togglePanel() } label: {
            ViewThatFits(in: .horizontal) {
                Label("Chaînes", systemImage: "list.bullet").fixedSize().padding(.horizontal, 14)
                Image(systemName: "list.bullet").frame(width: 44)
            }
            .font(.headline)
            .frame(height: 40)
            .background(.white.opacity(0.18), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Chaînes de la catégorie")
        .help("Chaînes de la catégorie")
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
            Button("") { item.channel != nil ? togglePanel() : controller.skip(-10) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { item.isLive ? previousChannel() : controller.skip(30) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { controller.isMuted.toggle() }.keyboardShortcut("m", modifiers: [])
            Button("") { fullScreen.toggle() }.keyboardShortcut("f", modifiers: [])
            Button("") { changeVolume(0.1) }.keyboardShortcut(.upArrow, modifiers: .command)
            Button("") { changeVolume(-0.1) }.keyboardShortcut(.downArrow, modifiers: .command)
            Button("") { escape() }.keyboardShortcut(.escape, modifiers: [])
        }
        .buttonStyle(.plain)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func doubleTap() {
        #if os(macOS)
        fullScreen.toggle()
        #else
        controller.fit = controller.fit == .fit ? .fill : .fit
        #endif
    }

    /// Échap ferme d'abord la liste, puis le plein écran, puis la vidéo.
    private func escape() {
        if showChannels { return togglePanel() }
        #if os(macOS)
        if fullScreen.isActive { return fullScreen.toggle() }
        #endif
        model.playing = nil
    }

    private func reveal() {
        withAnimation(.easeOut(duration: 0.15)) { showControls = true }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            // On garde les commandes tant que rien ne joue.
            if !Task.isCancelled, controller.phase == .playing, !keepsControls { hide() }
        }
    }

    private func hide() {
        hideTask?.cancel()
        withAnimation(.easeIn(duration: 0.2)) { showControls = false }
        #if os(macOS)
        // La souris revient toute seule dès qu'on la bouge. Dans la liste des chaînes, on en a besoin.
        if !showChannels { NSCursor.setHiddenUntilMouseMoves(true) }
        #endif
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
#endif
