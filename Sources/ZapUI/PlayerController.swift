#if canImport(SwiftUI)
import AVFoundation
import SwiftUI
import ZapCore

/// Position de lecture, à part : elle change chaque seconde, et redessiner tout le lecteur
/// à ce rythme remettait les menus ouverts en haut de leur liste.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published fileprivate(set) var position: Double = 0
    @Published fileprivate(set) var duration: Double = 0
}

/// Pistes proposées par le flux et pistes choisies.
struct TrackState: Equatable {
    var audio: [MediaTrack] = []
    var subtitles: [MediaTrack] = []
    var selectedAudio: Int?
    var selectedSubtitle: Int?
}

/// Pilote un moteur, passe à l'autre si la lecture échoue, et suit la position.
@MainActor
final class PlayerController: ObservableObject {
    enum Phase: Equatable { case loading, playing, paused, ended, failed(String) }

    @Published private(set) var item: PlayItem?
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var engine: PlaybackEngine?
    /// Vrai si la dernière lecture est allée jusqu'au bout : un flux coupé en route s'annonce aussi comme « terminé ».
    private(set) var reachedEnd = false
    let clock = PlaybackClock()
    @Published private(set) var tracks = TrackState()
    @Published private(set) var isRecording = false
    @Published var notice: String?
    @Published var fit: VideoFit = .fit { didSet { engine?.fit = fit } }
    @Published var isMuted = false { didSet { engine?.isMuted = isMuted } }
    /// Gardée d'une lecture à l'autre.
    @Published var subtitleSize = SubtitleSize(rawValue: UserDefaults.standard.integer(forKey: "tailleSousTitres")) ?? .medium {
        didSet {
            guard subtitleSize != oldValue else { return }
            UserDefaults.standard.set(subtitleSize.rawValue, forKey: "tailleSousTitres")
            if let engine = engine as? AppleEngine { engine.subtitleSize = subtitleSize } else { restart() }
        }
    }
    /// De 0 à 1, gardé d'une lecture à l'autre.
    @Published var volume = UserDefaults.standard.object(forKey: "volume") as? Double ?? 1 {
        didSet {
            UserDefaults.standard.set(volume, forKey: "volume")
            engine?.volume = volume
            if isMuted, volume > 0 { isMuted = false }
        }
    }

    /// Appelé régulièrement pour les films et épisodes : identifiant, position, durée.
    var onProgress: ((String, Double, Double) -> Void)?

    private struct Attempt { let url: URL; let useVLC: Bool }
    private var attempts: [Attempt] = []
    private var current: Attempt?
    /// Pistes à remettre après un redémarrage du moteur.
    private var wantedTracks: TrackState?
    private var restartedAt = Date()
    private var ticker: Task<Void, Never>?
    private var loadingSince = Date()
    private var retries = 0
    private var pauseWanted = false
    /// Replay : endroit de l'émission où commence le flux en cours, et déplacement demandé.
    private var origin = 0.0
    private var jump: Task<Void, Never>?
    private var jumpedAt = Date.distantPast
    #if os(iOS)
    /// Réservée à Premium. Réglage « Continuer en petite fenêtre », actif au départ.
    static let windowKey = "petiteFenetre"
    private static var opensWindow: Bool {
        Premium.shared.isActive && (UserDefaults.standard.object(forKey: windowKey) == nil || UserDefaults.standard.bool(forKey: windowKey))
    }
    private var wentOut = false
    private var observers: [NSObjectProtocol] = []
    /// Gardé d'une vidéo à l'autre, pour que la petite fenêtre reste ouverte.
    private lazy var screen = makeScreen()
    #endif

    static var recordingsFolder: URL {
        #if os(macOS)
        let base = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        #else
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #endif
        return base.appendingPathComponent("Zapline")
    }

    func open(_ item: PlayItem) {
        saveProgress()
        stopRecording()
        // Un lecteur VLC arrivé au bout ne repart pas toujours : on en prend un neuf.
        // Celui d'Apple repart : on le garde, et la petite fenêtre avec.
        if phase == .ended, engine is VLCEngine { shutEngine() }
        self.item = item
        retries = 0
        origin = 0
        cancelJump()
        clock.duration = 0
        tracks = TrackState()
        wantedTracks = nil
        attempts = Self.plan(item.urls)
        #if os(iOS)
        watchExits()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        next()
        startTicker()
    }

    /// Le moteur Apple d'abord pour ce qu'il lit bien (HLS, MP4), VLC d'abord pour le reste. L'autre sert de secours.
    private static func plan(_ urls: [URL]) -> [Attempt] {
        let native: Set<String> = ["m3u8", "mp4", "m4v", "mov"]
        return urls.flatMap { url in
            native.contains(url.pathExtension.lowercased())
                ? [Attempt(url: url, useVLC: false), Attempt(url: url, useVLC: true)]
                : [Attempt(url: url, useVLC: true)]
        }
    }

    private func makeVLC() -> VLCEngine {
        #if os(iOS)
        VLCEngine(subtitleSize: subtitleSize, screen: screen)
        #else
        VLCEngine(subtitleSize: subtitleSize)
        #endif
    }

    #if os(iOS)
    private func makeScreen() -> VLCScreen {
        let screen = VLCScreen()
        screen.onPlay = { [weak self] playing in
            guard let self else { return }
            // Un direct mis en pause dehors repart au présent en revenant dans l'app.
            if playing { self.engine?.play() } else {
                self.pauseWanted = self.item?.isLive == false
                self.engine?.pause()
            }
        }
        screen.onSkip = { [weak self] in self?.skip($0) }
        return screen
    }

    /// Au départ d'une vidéo, et quand Premium est acheté ou remboursé pendant la lecture.
    func refreshWindowAccess() {
        (engine as? AppleEngine)?.opensWindow = Self.opensWindow
        (engine as? VLCEngine)?.opensWindow = Self.opensWindow
    }

    private func watchExits() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.wentOut = true }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.comeBack() }
            },
        ]
    }

    /// De retour dans l'app : la vidéo reprend sa place, et un direct arrêté dehors repart au présent.
    private func comeBack() {
        guard wentOut else { return }
        wentOut = false
        (engine as? AppleEngine)?.closeWindow()
        (engine as? VLCEngine)?.closeWindow()
        if item?.isLive == true, phase == .paused, !pauseWanted { retry() }
    }
    #endif

    private func next() {
        guard let item, !attempts.isEmpty else { return }
        start(attempts.removeFirst(), of: item, at: item.startAt)
    }

    /// Relance le flux en cours au même endroit, avec un moteur neuf.
    private func restart() {
        guard let item, let current else { return }
        if item.isReplay { return go(to: clock.position, delay: 0) }
        stopRecording()
        let place = item.isLive ? nil : clock.position
        wantedTracks = tracks
        restartedAt = Date()
        shutEngine()
        start(current, of: item, at: place)
    }

    private func start(_ attempt: Attempt, of item: PlayItem, at place: Double?) {
        current = attempt
        clock.position = origin + (place ?? 0)
        phase = .loading
        loadingSince = Date()
        if (engine is VLCEngine) != attempt.useVLC || engine == nil {
            shutEngine()
            engine = attempt.useVLC ? makeVLC() : AppleEngine()
            (engine as? AppleEngine)?.subtitleSize = subtitleSize
        }
        #if os(iOS)
        refreshWindowAccess()
        (engine as? VLCEngine)?.isLive = item.isLive
        (engine as? AppleEngine)?.keepsSound = item.isLive
        #endif
        engine?.onEvent = { [weak self] in self?.handle($0) }
        engine?.load(attempt.url, userAgent: item.channel?.userAgent ?? HTTP.userAgent,
                     referrer: item.channel?.referrer, startAt: place)
        engine?.fit = fit
        engine?.isMuted = isMuted
        engine?.volume = volume
    }

    private func handle(_ event: EngineEvent) {
        switch event {
        case .playing:
            // VLC répète cet état en pleine lecture : inutile de tout redessiner à chaque fois.
            pauseWanted = false
            if phase != .playing { phase = .playing }
            engine?.isMuted = isMuted
        case .paused:
            // Une pause que personne n'a demandée, sur les dernières secondes : la vidéo est finie.
            if engine is VLCEngine, !pauseWanted, item?.isLive == false, clock.duration > 10, clock.position >= clock.duration - 3 { return handle(.ended) }
            if phase == .playing { phase = .paused }
        case .buffering:
            guard phase != .loading, phase != .ended else { return }
            loadingSince = Date()
            phase = .loading
        case .ended:
            // Un direct ne se termine pas : c'est une coupure, on se reconnecte.
            if item?.isLive == true { reconnect("Le flux s'est interrompu") } else {
                reachedEnd = clock.duration > 0 ? clock.position >= clock.duration * 0.95 - 3 : clock.position > 60
                phase = .ended
                saveProgress()
            }
        case .failed(let message):
            if attempts.isEmpty { reconnect(message) } else { next() }
        }
    }

    private func reconnect(_ message: String) {
        guard let item, item.isLive, retries < 3 else {
            phase = .failed(message)
            return
        }
        retries += 1
        phase = .loading
        let delay = UInt64(retries) * 1_000_000_000
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, self.item == item, self.phase == .loading else { return }
            self.attempts = Self.plan(item.urls)
            self.next()
        }
    }

    func retry() {
        guard let item else { return }
        if item.isReplay { return go(to: phase == .ended && reachedEnd ? 0 : clock.position, delay: 0) }
        if phase == .ended { shutEngine() }
        retries = 0
        attempts = Self.plan(item.urls)
        next()
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            var seconds = 0
            var stillness = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, let engine = self.engine else { return }
                // VLC ne signale pas toujours la fin du chargement : si la position avance, c'est que ça joue.
                // Un déplacement est en route : l'horloge montre déjà l'arrivée.
                guard self.jump == nil else { continue }
                let before = self.clock.position
                // Juste après un déplacement, le moteur peut encore donner la position du flux précédent.
                let place = self.jumpedAt.timeIntervalSinceNow > -3 ? 0 : engine.position
                let advance = self.origin + place - before
                if self.phase == .loading, advance > 0.2, advance < 3 { self.handle(.playing) }
                // Avant de jouer, un moteur neuf annonce zéro : on garde la position de départ.
                if place > 0 || self.clock.position < 1 { self.clock.position = self.origin + place }
                self.refreshTracks(of: engine)
                #if os(iOS)
                (engine as? VLCEngine)?.refreshWindow()
                #endif
                // VLC ignore le volume tant que le son n'a pas démarré : on le lui redonne.
                if abs(engine.volume - self.volume) > 0.02 { engine.volume = self.volume }
                self.clock.duration = self.item?.replay?.length ?? engine.duration
                // Ni toujours la fin (le moteur d'Apple, si) : une vidéo arrêtée sur ses dernières secondes est finie.
                stillness = self.clock.position == before ? stillness + 1 : 0
                if engine is VLCEngine, stillness >= 5, self.item?.isLive == false, self.phase == .playing || self.phase == .loading,
                   self.clock.duration > 10, self.clock.position >= self.clock.duration - 3 { self.handle(.ended) }
                seconds += 1
                if seconds % 60 == 0 { self.retries = 0 }
                if seconds % 10 == 0 { self.saveProgress() }
                // Un serveur muet ne renvoie pas d'erreur : on n'attend pas plus de 20 secondes.
                if self.phase == .loading, self.loadingSince.timeIntervalSinceNow < -20 {
                    self.handle(.failed("Le serveur ne répond pas"))
                    self.loadingSince = Date()
                }
            }
        }
    }

    private func refreshTracks(of engine: PlaybackEngine) {
        let found = TrackState(audio: engine.audioTracks, subtitles: engine.subtitleTracks,
                               selectedAudio: engine.selectedAudio, selectedSubtitle: engine.selectedSubtitle)
        if let wanted = wantedTracks {
            // Les pistes reviennent peu après le redémarrage ; passé dix secondes, on prend ce que le flux propose.
            let isReady = phase == .playing && !found.audio.isEmpty && found.subtitles.count >= wanted.subtitles.count
            guard isReady || restartedAt.timeIntervalSinceNow < -10 else { return }
            wantedTracks = nil
            if wanted.selectedAudio != found.selectedAudio, let audio = wanted.selectedAudio { engine.selectedAudio = audio }
            if wanted.selectedSubtitle != found.selectedSubtitle { engine.selectedSubtitle = wanted.selectedSubtitle }
            return
        }
        if found != tracks { tracks = found }
    }

    func select(audio id: Int) {
        engine?.selectedAudio = id
        if let engine { refreshTracks(of: engine) }
    }

    func select(subtitle id: Int?) {
        engine?.selectedSubtitle = id
        if let engine { refreshTracks(of: engine) }
    }

    private func saveProgress() {
        guard let item, item.channel == nil, clock.duration > 0 else { return }
        onProgress?(item.id, clock.position, clock.duration)
    }

    func togglePlay() {
        switch phase {
        case .playing:
            pauseWanted = true
            engine?.pause()
        case .ended, .failed: retry()
        default: engine?.play()
        }
    }

    func seek(to seconds: Double) {
        let target = min(max(0, seconds), max(0, clock.duration - 1))
        if let replay = item?.replay {
            // Un vrai fichier se parcourt normalement ; sinon, on redemande le flux au serveur.
            let place = target - origin
            guard jump == nil, replay.step < 60, let engine, engine.canSeek, place >= 0, place < engine.duration - 1 else { return go(to: target) }
        }
        clock.position = target
        engine?.seek(to: target - origin)
    }

    /// Rouvre le replay à un autre moment. Plusieurs appuis de suite ne font qu'une demande au serveur.
    private func go(to target: Double, delay: Double = 0.5) {
        guard let item, let replay = item.replay else { return }
        let leaving = jump == nil ? clock.position : origin
        if jump == nil { origin = leaving }
        jump?.cancel()
        clock.position = target
        phase = .loading
        loadingSince = Date()
        jump = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled, let self, self.item == item else { return }
            self.jump = nil
            guard let found = replay.address(target, leaving) else { return self.phase = .failed("Impossible d'aller à cet endroit") }
            self.stopRecording()
            self.wantedTracks = self.tracks
            self.restartedAt = Date()
            // Un moteur neuf : celui d'avant garde parfois un reste du flux précédent.
            self.shutEngine()
            self.origin = found.start
            self.jumpedAt = Date()
            self.attempts = Self.plan([found.url])
            self.next()
        }
    }

    private func cancelJump() {
        jump?.cancel()
        jump = nil
        jumpedAt = .distantPast
    }

    /// Pas des boutons reculer et avancer.
    var steps: (back: Double, forward: Double) { (item?.replay?.step ?? 1) >= 60 ? (60, 60) : (10, 30) }

    func skip(_ seconds: Double) {
        guard clock.duration > 0 else { return }
        seek(to: clock.position + seconds)
    }

    func toggleRecording() {
        if isRecording {
            stopRecording()
            notice = "Enregistrement gardé dans \(Self.recordingsFolder.lastPathComponent)"
            return
        }
        guard let engine, engine.canRecord, phase == .playing else {
            notice = "L'enregistrement n'est pas disponible pour ce flux"
            return
        }
        do {
            try FileManager.default.createDirectory(at: Self.recordingsFolder, withIntermediateDirectories: true)
            isRecording = engine.startRecording(in: Self.recordingsFolder)
            notice = isRecording ? "Enregistrement en cours" : "Impossible de lancer l'enregistrement"
        } catch {
            notice = error.localizedDescription
        }
    }

    private func stopRecording() {
        guard isRecording else { return }
        engine?.stopRecording()
        isRecording = false
    }

    func togglePictureInPicture() {
        if engine?.togglePictureInPicture() != true { notice = "Image dans l'image indisponible pour ce flux" }
    }

    func close() {
        saveProgress()
        stopRecording()
        ticker?.cancel()
        cancelJump()
        #if os(iOS)
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        #endif
        shutEngine()
        item = nil
    }

    private func shutEngine() {
        engine?.onEvent = nil
        engine?.stop()
        engine = nil
    }
}

struct EngineSurface {
    let engine: PlaybackEngine
}

#if os(macOS)
extension EngineSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { engine.view }
    func updateNSView(_ view: NSView, context: Context) {}
}
#else
extension EngineSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { engine.view }
    func updateUIView(_ view: UIView, context: Context) {}
}
#endif

/// L'image seule, avec l'attente et les erreurs.
struct VideoSurface: View {
    @ObservedObject var controller: PlayerController

    var body: some View {
        ZStack {
            Color.black
            if let engine = controller.engine {
                EngineSurface(engine: engine).id(ObjectIdentifier(engine.view)).allowsHitTesting(false)
            }
            switch controller.phase {
            case .loading:
                ProgressView().controlSize(.large).tint(.white)
            case .failed(let message):
                VStack(spacing: 12) {
                    Image(systemName: "wifi.exclamationmark").font(.largeTitle)
                    Text(message).multilineTextAlignment(.center)
                    Button("Réessayer") { controller.retry() }.buttonStyle(.borderedProminent)
                }
                .padding()
            default:
                EmptyView()
            }
        }
    }
}
#endif
