#if canImport(SwiftUI)
import SwiftUI
import ZapCore

struct PlayerView: View {
    /// Panneaux posés sur la vidéo ; les commandes sont masquées pendant qu'ils sont ouverts.
    private enum Panel { case channels, options }

    @EnvironmentObject private var model: AppModel
    @StateObject private var controller = PlayerController()
    @StateObject private var fullScreen = FullScreen()
    @State private var showControls = true
    #if os(macOS)
    @State private var lastPointer: CGPoint?
    #else
    @State private var showVolume = false
    @ObservedObject private var premium = Premium.shared
    @State private var offer: PremiumView.Reason?
    #endif
    @State private var panel: Panel?
    @State private var hideTask: Task<Void, Never>?
    /// Secondes avant de passer à l'épisode suivant, quand un épisode vient de se terminer.
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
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
                    guard let last = lastPointer, hypot(point.x - last.x, point.y - last.y) > 1, panel == nil else { return }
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
            if let panel { overlay(panel).transition(.opacity) }
            if let countdown, let next = model.neighbour(1, of: item) { nextCard(next.title, in: countdown, open: next.open).transition(.opacity) }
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
            if ProcessInfo.processInfo.arguments.contains("-demoListe") { toggle(.channels) }
            if ProcessInfo.processInfo.arguments.contains("-demoReglages") { toggle(.options) }
            // Change la taille des sous-titres en pleine lecture et note la position avant et après.
            if ProcessInfo.processInfo.arguments.contains("-essaiTaille") {
                Task {
                    try? await Task.sleep(nanoseconds: 9_000_000_000)
                    let before = controller.clock.position
                    controller.subtitleSize = controller.subtitleSize == .huge ? .medium : .huge
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    NSLog("%@", "ESSAI TAILLE \(Int(before)) \(Int(controller.clock.position)) \(controller.phase)")
                }
            }
            if ProcessInfo.processInfo.arguments.contains("-demoCommandes") { keepsControls = true }
            #if os(macOS)
            if ProcessInfo.processInfo.arguments.contains("-essaiReplay") { Task { await tryReplay() } }
            #endif
            if ProcessInfo.processInfo.arguments.contains("-demoPleinEcran") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { fullScreen.toggle() }
            }
            #endif
        }
        .onChange(of: item) { new in
            cancelCountdown()
            controller.open(new)
            #if DEBUG
            // Note l'épisode lancé tout seul et sa position un peu plus tard.
            if ProcessInfo.processInfo.arguments.contains("-essaiSuite") {
                Task {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    NSLog("%@", "ESSAI SUITE \(Int(controller.clock.position)) \(new.title) \(controller.phase)")
                }
            }
            #endif
            if panel == nil { reveal() }
        }
        .onChange(of: controller.phase) { phase in
            // Fin d'un film ou d'un épisode : on montre de quoi continuer.
            if phase == .ended, panel == nil { reveal() }
            if phase == .ended, controller.reachedEnd { startCountdown() } else { cancelCountdown() }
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
            cancelCountdown()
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
        .sheet(item: $offer) { PremiumView(reason: $0) }
        .onChange(of: premium.isActive) { _ in controller.refreshWindowAccess() }
        #endif
        #if DEBUG && os(iOS)
        .overlay(alignment: .center) {
            if ProcessInfo.processInfo.arguments.contains("-essaiFenetre") {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text("\(controller.engine is AppleEngine ? "Apple" : "VLC") \(controller.phase == .playing ? "joue" : "attend") \(WindowRelay.opened)")
                        .accessibilityIdentifier("fenetre")
                }
            }
        }
        #endif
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
                button("pip.enter", "Image dans l'image") {
                    #if os(iOS)
                    guard premium.isActive else { return offer = .window }
                    #endif
                    controller.togglePictureInPicture()
                }
                #if os(iOS)
                fullScreenButton
                #endif
            }
            .padding(12)
            .background(LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                if item.isLive { liveInfo } else {
                    Scrubber(clock: controller.clock, seek: controller.seek) { editing in
                        if editing { hideTask?.cancel() } else { reveal() }
                    }
                }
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
                        if item.isEpisode { episodeButton(-1) }
                        button("gobackward.\(Int(controller.steps.back))", "Reculer de \(Int(controller.steps.back)) secondes") { controller.skip(-controller.steps.back) }
                    }
                    button(controller.phase == .playing ? "pause.fill" : "play.fill", "Lecture ou pause") { controller.togglePlay() }
                    if !item.isLive { button("goforward.\(Int(controller.steps.forward))", "Avancer de \(Int(controller.steps.forward)) secondes") { controller.skip(controller.steps.forward) } }
                    if item.isEpisode { episodeButton(1) }
                    Spacer()
                    if item.isLive, showsRecordButton {
                        button(controller.isRecording ? "stop.circle.fill" : "record.circle", controller.isRecording ? "Arrêter l'enregistrement" : "Enregistrer") {
                            controller.toggleRecording()
                        }
                        .foregroundStyle(controller.isRecording ? .red : .white)
                    }
                    if item.channel != nil { channelsButton }
                    volumeControl
                    button("ellipsis.circle", "Audio, sous-titres et image", keepsVisible: false) { toggle(.options) }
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
                            Button {
                                #if os(iOS)
                                // Le lecteur couvre l'écran principal : l'offre s'ouvre ici.
                                guard premium.isActive else { return offer = .replay }
                                #endif
                                model.replay(programme, on: channel)
                            } label: { Label("Depuis le début", systemImage: "backward.end.fill") }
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

    private func episodeButton(_ step: Int) -> some View {
        let open = model.neighbour(step, of: item)
        return button(step > 0 ? "forward.end.fill" : "backward.end.fill", step > 0 ? "Épisode suivant" : "Épisode précédent") { open?.open() }
            .disabled(open == nil)
            .opacity(open == nil ? 0.35 : 1)
    }

    private func button(_ icon: String, _ label: String, keepsVisible: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button {
            action()
            if keepsVisible { reveal() }
        } label: {
            Image(systemName: icon).font(.title3).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    // MARK: - Épisode suivant

    private func startCountdown() {
        cancelCountdown()
        guard item.isEpisode, model.neighbour(1, of: item) != nil else { return }
        let finished = item
        withAnimation { countdown = 5 }
        countdownTask = Task {
            for left in (0..<5).reversed() {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                if left > 0 { countdown = left }
            }
            model.neighbour(1, of: finished)?.open()
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        if countdown != nil { withAnimation { countdown = nil } }
    }

    private func nextCard(_ title: String, in seconds: Int, open: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                Text("Épisode suivant dans \(seconds) s").font(.subheadline).foregroundStyle(.white.opacity(0.75)).monospacedDigit()
                Text(title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
            }
            HStack(spacing: 10) {
                Button { cancelCountdown() } label: { Text("Annuler").frame(minWidth: 90, minHeight: 32) }.buttonStyle(.bordered)
                Button { open() } label: { Text("Lire maintenant").frame(minWidth: 120, minHeight: 32).foregroundStyle(.black) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .background(Theme.background.opacity(0.94), in: RoundedRectangle(cornerRadius: 16))
        .padding(20)
    }

    // MARK: - Panneaux par-dessus la vidéo

    /// À droite en paysage, en bas en portrait : la vidéo reste visible pendant qu'on choisit.
    private func overlay(_ panel: Panel) -> some View {
        GeometryReader { proxy in
            let isTall = proxy.size.height > proxy.size.width
            Color.black.opacity(0.001).onTapGesture { toggle(panel) }
            Group {
                switch panel {
                case .channels: ChannelPanel(current: item.channel) { toggle(.channels) }
                case .options: OptionsPanel(controller: controller, isLive: item.isLive, previousChannel: previousChannel) { toggle(.options) }
                }
            }
            .frame(width: isTall ? proxy.size.width : min(380, proxy.size.width * 0.5),
                   height: isTall ? proxy.size.height * 0.36 : proxy.size.height)
            .background(Theme.background.opacity(0.94).ignoresSafeArea())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isTall ? .bottom : .trailing)
        }
    }

    private func toggle(_ wanted: Panel) {
        withAnimation(.easeOut(duration: 0.2)) { panel = panel == wanted ? nil : wanted }
        if panel == nil { reveal() } else { hide() }
    }

    private var channelsButton: some View {
        Button { toggle(.channels) } label: {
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
            Button("") { escape() }.keyboardShortcut(.escape, modifiers: [])
            // La liste a un champ de texte : les touches y servent à écrire.
            if panel == nil { playbackShortcuts }
        }
        .buttonStyle(.plain)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var playbackShortcuts: some View {
        Group {
            Button("") { controller.togglePlay(); reveal() }.keyboardShortcut(.space, modifiers: [])
            Button("") { zap(1) }.keyboardShortcut(.upArrow, modifiers: [])
            Button("") { zap(-1) }.keyboardShortcut(.downArrow, modifiers: [])
            Button("") { item.isLive ? toggle(.channels) : controller.skip(-controller.steps.back) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { item.isLive ? previousChannel() : controller.skip(controller.steps.forward) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { controller.isMuted.toggle() }.keyboardShortcut("m", modifiers: [])
            Button("") { fullScreen.toggle() }.keyboardShortcut("f", modifiers: [])
            Button("") { changeVolume(0.1) }.keyboardShortcut(.upArrow, modifiers: .command)
            Button("") { changeVolume(-0.1) }.keyboardShortcut(.downArrow, modifiers: .command)
        }
        if item.isEpisode {
            Button("") { model.neighbour(-1, of: item)?.open() }.keyboardShortcut(.leftArrow, modifiers: .command)
            Button("") { model.neighbour(1, of: item)?.open() }.keyboardShortcut(.rightArrow, modifiers: .command)
        }
    }

    private func doubleTap() {
        #if os(macOS)
        fullScreen.toggle()
        #else
        controller.fit = controller.fit == .fit ? .fill : .fit
        #endif
    }

    #if DEBUG && os(macOS)
    /// Essai automatique : se déplace dans un replay avec le vrai clavier et la vraie barre, et note où l'on arrive.
    private func tryReplay() async {
        func note(_ step: String) { NSLog("%@", "ESSAI REPLAY \(step) \(Int(controller.clock.position)) \(controller.phase)") }
        func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        func press(_ code: UInt16, _ scalar: Int) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey }) else { return note("sans fenêtre") }
            let text = String(UnicodeScalar(scalar)!)
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [.function, .numericPad], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                                                isARepeat: false, keyCode: code) { NSApp.postEvent(event, atStart: false) }
            }
        }
        func sliders(in view: NSView) -> [NSSlider] { ((view as? NSSlider).map { [$0] } ?? []) + view.subviews.flatMap(sliders) }

        NSApp.activate(ignoringOtherApps: true)
        for _ in 0..<40 where controller.clock.position < 2 || controller.phase != .playing { await wait(1) }
        note("départ")
        press(124, NSRightArrowFunctionKey)
        await wait(0.2)
        press(124, NSRightArrowFunctionKey)
        await wait(12)
        note("avancer")
        press(123, NSLeftArrowFunctionKey)
        await wait(12)
        note("reculer")
        guard let slider = NSApp.windows.compactMap(\.contentView).flatMap(sliders).max(by: { $0.bounds.width < $1.bounds.width }), let window = slider.window else { return note("sans barre") }
        let place = slider.convert(NSPoint(x: slider.bounds.width * 0.4, y: slider.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                              context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: false) }
        }
        await wait(12)
        note("barre")
    }
    #endif

    /// Échap ferme d'abord la liste, puis le plein écran, puis la vidéo.
    private func escape() {
        if let panel { return toggle(panel) }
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
        if panel == nil { NSCursor.setHiddenUntilMouseMoves(true) }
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

/// Barre de position. Seule à suivre l'horloge, pour que le reste du lecteur ne soit pas redessiné chaque seconde.
private struct Scrubber: View {
    @ObservedObject var clock: PlaybackClock
    let seek: (Double) -> Void
    let onEditing: (Bool) -> Void
    @State private var scrubbing: Double?

    var body: some View {
        let end = max(1, clock.duration)
        HStack(spacing: 10) {
            Text((scrubbing ?? clock.position).timecode).accessibilityIdentifier("position")
            Slider(value: Binding(get: { min(scrubbing ?? clock.position, end) }, set: { scrubbing = $0 }), in: 0...end) { editing in
                if !editing {
                    if let target = scrubbing { seek(target) }
                    scrubbing = nil
                }
                onEditing(editing)
            }
            .disabled(clock.duration <= 0)
            .accessibilityLabel("Position")
            Text(clock.duration.timecode)
        }
        .font(.caption.monospacedDigit())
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
