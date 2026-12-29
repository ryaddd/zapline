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

    private struct Attempt {
        let url: URL
        let useVLC: Bool
        /// Direct demandé en HLS pour pouvoir continuer dans la petite fenêtre.
        var isForWindow = false
    }
    private var attempts: [Attempt] = []
    private var current: Attempt?
    /// Pistes à remettre après un redémarrage du moteur.
    private var wantedTracks: TrackState?
    private var restartedAt = Date()
    private var ticker: Task<Void, Never>?
    private var loadingSince = Date()
    private var retries = 0
    private var pauseWanted = false
    #if os(iOS)
    /// Gardée d'une chaîne à l'autre, jusqu'à la fermeture de l'app.
    private static var history = LiveHistory()
    /// Réglage « Continuer en petite fenêtre », actif au départ.
    static let windowKey = "petiteFenetre"
    static var opensWindow: Bool { UserDefaults.standard.object(forKey: windowKey) == nil || UserDefaults.standard.bool(forKey: windowKey) }
    private var wentOut = false
    private var observers: [NSObjectProtocol] = []
    #endif
    /// Le HLS demandé pour la petite fenêtre a échoué sur cette chaîne.
    private var windowFailed = false
    /// Le flux en cours a montré une image.
    private var isProven = false
    private var secondsWithoutPicture = 0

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
        if phase == .ended { shutEngine() }
        self.item = item
        retries = 0
        clock.duration = 0
        tracks = TrackState()
        wantedTracks = nil
        windowFailed = false
        attempts = plan(item)
        #if os(iOS)
        watchExits()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        next()
        startTicker()
    }

    /// Le moteur Apple d'abord pour ce qu'il lit bien (HLS, MP4), VLC d'abord pour le reste. L'autre sert de secours.
    /// Sur iPhone et iPad, un direct commence par le HLS : c'est la condition de la petite fenêtre.
    private func plan(_ item: PlayItem) -> [Attempt] {
        let native: Set<String> = ["m3u8", "mp4", "m4v", "mov"]
        let usual = item.urls.flatMap { url in
            native.contains(url.pathExtension.lowercased())
                ? [Attempt(url: url, useVLC: false), Attempt(url: url, useVLC: true)]
                : [Attempt(url: url, useVLC: true)]
        }
        #if os(iOS)
        guard item.isLive, let channel = item.channel, Self.opensWindow, usual.first?.useVLC == true,
              Self.history.triesHLS(channel: channel.id, source: channel.sourceID),
              let hls = item.urls.lazy.compactMap(LiveFormat.hls).first else { return usual }
        return [Attempt(url: hls, useVLC: false, isForWindow: true)] + usual.filter { $0.useVLC || $0.url != hls }
        #else
        return usual
        #endif
    }

    #if os(iOS)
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
        if item?.isLive == true, phase == .paused, !pauseWanted { retry() }
    }
    #endif

    /// Vérifie que le HLS montre bien une image, sinon passe à VLC.
    private func checkPicture() {
        #if os(iOS)
        guard let current, current.isForWindow, !isProven, phase == .playing, let engine = engine as? AppleEngine,
              UIApplication.shared.applicationState == .active else { return }
        if engine.showsPicture {
            isProven = true
            if let channel = item?.channel { Self.history.worked(source: channel.sourceID) }
        } else {
            secondsWithoutPicture += 1
            if secondsWithoutPicture >= 5 { handle(.failed("Pas d'image")) }
        }
        #endif
    }

    private func next() {
        guard let item, !attempts.isEmpty else { return }
        start(attempts.removeFirst(), of: item, at: item.startAt)
    }

    /// Relance le flux en cours au même endroit, avec un moteur neuf.
    private func restart() {
        guard let item, let current else { return }
        stopRecording()
        let place = item.isLive ? nil : clock.position
        wantedTracks = tracks
        restartedAt = Date()
        shutEngine()
        start(current, of: item, at: place)
    }

    private func start(_ attempt: Attempt, of item: PlayItem, at place: Double?) {
        current = attempt
        clock.position = place ?? 0
        phase = .loading
        loadingSince = Date()
        isProven = false
        secondsWithoutPicture = 0
        if (engine is VLCEngine) != attempt.useVLC || engine == nil {
            shutEngine()
            engine = attempt.useVLC ? VLCEngine(subtitleSize: subtitleSize) : AppleEngine()
            (engine as? AppleEngine)?.subtitleSize = subtitleSize
        }
        #if os(iOS)
        (engine as? AppleEngine)?.opensWindow = Self.opensWindow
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
            #if os(iOS)
            if windowFailed, engine is VLCEngine, let channel = item?.channel {
                windowFailed = false
                Self.history.failed(channel: channel.id, source: channel.sourceID)
            }
            #endif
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
            // Un HLS qui marchait et qui coupe : on le relance avant d'essayer autre chose, pour garder la petite fenêtre.
            if attempts.isEmpty || (isProven && retries < 3) { return reconnect(message) }
            if current?.isForWindow == true, !isProven { windowFailed = true }
            next()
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
            self.attempts = self.plan(item)
            self.next()
        }
    }

    func retry() {
        guard let item else { return }
        if phase == .ended { shutEngine() }
        retries = 0
        attempts = plan(item)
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
                let before = self.clock.position
                let advance = engine.position - before
                if self.phase == .loading, advance > 0.2, advance < 3 { self.handle(.playing) }
                // Avant de jouer, un moteur neuf annonce zéro : on garde la position de départ.
                if engine.position > 0 || self.clock.position < 1 { self.clock.position = engine.position }
                self.refreshTracks(of: engine)
                self.checkPicture()
                guard self.engine === engine else { continue }
                // VLC ignore le volume tant que le son n'a pas démarré : on le lui redonne.
                if abs(engine.volume - self.volume) > 0.02 { engine.volume = self.volume }
                self.clock.duration = engine.duration
                // Ni toujours la fin (le moteur d'Apple, si) : une vidéo arrêtée sur ses dernières secondes est finie.
                stillness = self.clock.position == before ? stillness + 1 : 0
                if engine is VLCEngine, stillness >= 5, self.item?.isLive == false, self.phase == .playing || self.phase == .loading,
                   self.clock.duration > 10, self.clock.position >= self.clock.duration - 3 { self.handle(.ended) }
                seconds += 1
                if seconds % 60 == 0 { self.retries = 0 }
                if seconds % 10 == 0 { self.saveProgress() }
                // Un serveur muet ne renvoie pas d'erreur : on n'attend pas plus de 20 secondes, 10 si VLC peut prendre le relais.
                let patience: Double = self.current?.isForWindow == true && !self.isProven ? 10 : 20
                if self.phase == .loading, self.loadingSince.timeIntervalSinceNow < -patience {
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
        clock.position = target
        engine?.seek(to: target)
    }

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
                EngineSurface(engine: engine).id(ObjectIdentifier(engine)).allowsHitTesting(false)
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
