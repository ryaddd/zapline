#if canImport(SwiftUI)
import AVFoundation
import SwiftUI
import ZapCore

/// Pilote un moteur, passe à l'autre si la lecture échoue, et suit la position.
@MainActor
final class PlayerController: ObservableObject {
    enum Phase: Equatable { case loading, playing, paused, ended, failed(String) }

    @Published private(set) var item: PlayItem?
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var engine: PlaybackEngine?
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isRecording = false
    @Published var notice: String?
    @Published var fit: VideoFit = .fit { didSet { engine?.fit = fit } }
    @Published var isMuted = false { didSet { engine?.isMuted = isMuted } }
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
    private var ticker: Task<Void, Never>?
    private var loadingSince = Date()
    private var retries = 0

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
        self.item = item
        retries = 0
        position = 0
        duration = 0
        attempts = Self.plan(item.urls)
        #if os(iOS)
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

    private func next() {
        guard let item, !attempts.isEmpty else { return }
        let attempt = attempts.removeFirst()
        position = 0
        phase = .loading
        loadingSince = Date()
        if (engine is VLCEngine) != attempt.useVLC || engine == nil {
            shutEngine()
            engine = attempt.useVLC ? VLCEngine() : AppleEngine()
        }
        engine?.onEvent = { [weak self] in self?.handle($0) }
        engine?.load(attempt.url, userAgent: item.channel?.userAgent ?? HTTP.userAgent,
                     referrer: item.channel?.referrer, startAt: item.startAt)
        engine?.fit = fit
        engine?.isMuted = isMuted
        engine?.volume = volume
    }

    private func handle(_ event: EngineEvent) {
        switch event {
        case .playing:
            phase = .playing
            engine?.isMuted = isMuted
        case .paused:
            if phase == .playing { phase = .paused }
        case .buffering:
            if phase != .loading { loadingSince = Date() }
            phase = .loading
        case .ended:
            // Un direct ne se termine pas : c'est une coupure, on se reconnecte.
            if item?.isLive == true { reconnect("Le flux s'est interrompu") } else { phase = .ended; saveProgress() }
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
        retries = 0
        attempts = Self.plan(item.urls)
        next()
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            var seconds = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, let engine = self.engine else { return }
                // VLC ne signale pas toujours la fin du chargement : si la position avance, c'est que ça joue.
                let advance = engine.position - self.position
                if self.phase == .loading, advance > 0.2, advance < 3 { self.handle(.playing) }
                self.position = engine.position
                // VLC ignore le volume tant que le son n'a pas démarré : on le lui redonne.
                if abs(engine.volume - self.volume) > 0.02 { engine.volume = self.volume }
                self.duration = engine.duration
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

    private func saveProgress() {
        guard let item, item.channel == nil, duration > 0 else { return }
        onProgress?(item.id, position, duration)
    }

    func togglePlay() {
        switch phase {
        case .playing: engine?.pause()
        case .ended, .failed: retry()
        default: engine?.play()
        }
    }

    func seek(to seconds: Double) {
        let target = min(max(0, seconds), max(0, duration - 1))
        position = target
        engine?.seek(to: target)
    }

    func skip(_ seconds: Double) {
        guard duration > 0 else { return }
        seek(to: position + seconds)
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
