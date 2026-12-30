#if canImport(SwiftUI)
import AVKit
import CoreMedia
import SwiftUI
import VLCKitSPM
import ZapCore

struct PlayItem: Identifiable, Equatable {
    var id: String
    var title: String
    var subtitle: String?
    /// Adresses à essayer dans l'ordre.
    var urls: [URL]
    var channel: Channel?
    var isReplay: Bool { replay != nil }
    var replay: ReplayTrack?
    var zapList: [Channel] = []
    var startAt: Double?
    /// Pour un épisode : sa série, qui donne les épisodes voisins.
    var seriesID: String?
    var isEpisode = false

    var isLive: Bool { channel != nil && !isReplay }

    static func == (a: PlayItem, b: PlayItem) -> Bool { a.id == b.id && a.urls == b.urls }
}

/// Un replay : sa durée vient du guide, et on s'y déplace en redemandant le flux à partir d'un autre moment.
struct ReplayTrack {
    let length: Double
    /// Précision du serveur, en secondes.
    let step: Double
    /// Où aller, d'où l'on part ; rend l'adresse et l'endroit où elle commence vraiment.
    let address: (Double, Double) -> (url: URL, start: Double)?
}

struct MediaTrack: Identifiable, Hashable {
    let id: Int
    let name: String
}

enum VideoFit: String, CaseIterable {
    case fit = "Adapter"
    case fill = "Remplir"
}

/// Taille du texte des sous-titres, en pourcentage de celle du moteur, jugée trop grande.
enum SubtitleSize: Int, CaseIterable {
    case small = 50, medium = 65, large = 85, huge = 110

    var label: String {
        switch self {
        case .small: return "Petite"
        case .medium: return "Moyenne"
        case .large: return "Grande"
        case .huge: return "Très grande"
        }
    }
}

enum EngineEvent {
    case playing, paused, buffering, ended
    case failed(String)
}

/// Deux moteurs derrière la même façade : celui d'Apple et VLC.
@MainActor
protocol PlaybackEngine: AnyObject {
    var view: PlatformView { get }
    var onEvent: ((EngineEvent) -> Void)? { get set }
    var position: Double { get }
    /// 0 pour un direct.
    var duration: Double { get }
    var canSeek: Bool { get }
    var audioTracks: [MediaTrack] { get }
    var subtitleTracks: [MediaTrack] { get }
    var selectedAudio: Int? { get set }
    var selectedSubtitle: Int? { get set }
    var isMuted: Bool { get set }
    var volume: Double { get set }
    var fit: VideoFit { get set }
    var canRecord: Bool { get }

    func load(_ url: URL, userAgent: String, referrer: String?, startAt: Double?)
    func play()
    func pause()
    func stop()
    func seek(to seconds: Double)
    func startRecording(in folder: URL) -> Bool
    func stopRecording()
    /// Renvoie faux si l'image dans l'image n'est pas disponible.
    func togglePictureInPicture() -> Bool
}

// MARK: - Moteur Apple

final class PlayerLayerView: PlatformView {
    let playerLayer = AVPlayerLayer()

    init() {
        super.init(frame: .zero)
        #if os(macOS)
        wantsLayer = true
        layer?.addSublayer(playerLayer)
        #else
        layer.addSublayer(playerLayer)
        #endif
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:)") }

    #if os(macOS)
    override func layout() {
        super.layout()
        resize()
    }
    #else
    override func layoutSubviews() {
        super.layoutSubviews()
        resize()
    }
    #endif

    private func resize() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

@MainActor
final class AppleEngine: PlaybackEngine {
    #if os(iOS)
    private let relay = WindowRelay()
    /// La vidéo continue dans une petite fenêtre quand on sort de l'app.
    var opensWindow = false {
        didSet { pictureInPicture?.canStartPictureInPictureAutomaticallyFromInline = opensWindow }
    }
    /// Sans petite fenêtre, écran verrouillé par exemple, le son du direct continue, comme avec VLC.
    var keepsSound = false {
        didSet { player.audiovisualBackgroundPlaybackPolicy = keepsSound ? .continuesIfPossible : .automatic }
    }
    #endif
    private let surface = PlayerLayerView()
    private let player = AVPlayer()
    private var observers: [NSKeyValueObservation] = []
    private var tokens: [NSObjectProtocol] = []
    private var pictureInPicture: AVPictureInPictureController?
    private var audioGroup: AVMediaSelectionGroup?
    private var subtitleGroup: AVMediaSelectionGroup?

    var onEvent: ((EngineEvent) -> Void)?
    var view: PlatformView { surface }
    let canRecord = false

    init() {
        surface.playerLayer.player = player
        player.allowsExternalPlayback = true
        if AVPictureInPictureController.isPictureInPictureSupported() {
            pictureInPicture = AVPictureInPictureController(playerLayer: surface.playerLayer)
            #if os(iOS)
            pictureInPicture?.delegate = relay
            // Fenêtre fermée avec sa croix : le son ne doit pas continuer tout seul.
            relay.onDismiss = { [weak self] in self?.pause() }
            #endif
        }
        observers.append(player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in self?.reportStatus() }
        })
    }

    private func reportStatus() {
        guard player.currentItem != nil else { return }
        switch player.timeControlStatus {
        case .playing: onEvent?(.playing)
        case .paused: onEvent?(.paused)
        default: onEvent?(.buffering)
        }
    }

    func load(_ url: URL, userAgent: String, referrer: String?, startAt: Double?) {
        stop()
        var headers = ["User-Agent": userAgent]
        if let referrer { headers["Referer"] = referrer }
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers]))
        observers.append(item.observe(\.status) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, item === self.player.currentItem else { return }
                if item.status == .failed {
                    self.onEvent?(.failed(item.error?.localizedDescription ?? "Lecture impossible"))
                } else if item.status == .readyToPlay {
                    await self.loadTracks(of: item)
                }
            }
        })
        let center = NotificationCenter.default
        tokens = [
            center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.onEvent?(.ended) }
            },
            center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.onEvent?(.failed("Le flux s'est interrompu")) }
            },
        ]
        applySubtitleSize(to: item)
        player.replaceCurrentItem(with: item)
        if let startAt { seek(to: startAt) }
        player.play()
    }

    var subtitleSize: SubtitleSize = .medium {
        didSet { if let item = player.currentItem { applySubtitleSize(to: item) } }
    }

    private func applySubtitleSize(to item: AVPlayerItem) {
        let attributes = [kCMTextMarkupAttribute_RelativeFontSize as String: subtitleSize.rawValue]
        item.textStyleRules = AVTextStyleRule(textMarkupAttributes: attributes).map { [$0] }
    }

    private func loadTracks(of item: AVPlayerItem) async {
        audioGroup = try? await item.asset.loadMediaSelectionGroup(for: .audible)
        subtitleGroup = try? await item.asset.loadMediaSelectionGroup(for: .legible)
    }

    var position: Double { player.currentTime().seconds.isFinite ? player.currentTime().seconds : 0 }
    var duration: Double {
        guard let seconds = player.currentItem?.duration.seconds, seconds.isFinite else { return 0 }
        return seconds
    }
    var canSeek: Bool { duration > 0 }
    var isMuted: Bool { get { player.isMuted } set { player.isMuted = newValue } }
    var volume: Double { get { Double(player.volume) } set { player.volume = Float(newValue) } }
    var fit: VideoFit = .fit {
        didSet { surface.playerLayer.videoGravity = fit == .fill ? .resizeAspectFill : .resizeAspect }
    }

    var audioTracks: [MediaTrack] { tracks(audioGroup) }
    var subtitleTracks: [MediaTrack] { tracks(subtitleGroup) }
    var selectedAudio: Int? { get { selected(audioGroup) } set { select(newValue, in: audioGroup) } }
    var selectedSubtitle: Int? { get { selected(subtitleGroup) } set { select(newValue, in: subtitleGroup) } }

    private func tracks(_ group: AVMediaSelectionGroup?) -> [MediaTrack] {
        (group?.options ?? []).enumerated().map { MediaTrack(id: $0.offset, name: $0.element.displayName) }
    }

    private func selected(_ group: AVMediaSelectionGroup?) -> Int? {
        guard let group, let option = player.currentItem?.currentMediaSelection.selectedMediaOption(in: group) else { return nil }
        return group.options.firstIndex(of: option)
    }

    private func select(_ index: Int?, in group: AVMediaSelectionGroup?) {
        guard let group else { return }
        player.currentItem?.select(index.map { group.options[$0] }, in: group)
    }

    func closeWindow() {
        if pictureInPicture?.isPictureInPictureActive == true { pictureInPicture?.stopPictureInPicture() }
    }

    func play() { player.play() }
    func pause() { player.pause() }

    func stop() {
        tokens.forEach(NotificationCenter.default.removeObserver)
        tokens = []
        observers.removeSubrange(1...)
        audioGroup = nil
        subtitleGroup = nil
        player.replaceCurrentItem(with: nil)
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
    }

    func startRecording(in folder: URL) -> Bool { false }
    func stopRecording() {}

    func togglePictureInPicture() -> Bool {
        guard let pictureInPicture else { return false }
        if pictureInPicture.isPictureInPictureActive {
            pictureInPicture.stopPictureInPicture()
        } else {
            pictureInPicture.startPictureInPicture()
        }
        return true
    }
}

// MARK: - Moteur VLC (MPEG-TS, MKV, AVI, codecs que le moteur Apple ne lit pas)

/// VLC prévient depuis ses propres fils : ce relais ramène tout sur le fil principal.
private final class VLCRelay: NSObject, VLCMediaPlayerDelegate {
    var onStateChange: (@MainActor (VLCMediaPlayerState) -> Void)?

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        // L'état se lit tout de suite : à la fin d'une vidéo, VLC passe aussitôt de « terminé » à « arrêté ».
        guard let state = (aNotification.object as? VLCMediaPlayer)?.state else { return }
        let handler = onStateChange
        Task { @MainActor in handler?(state) }
    }
}

#if os(macOS)
/// Pendant la lecture, VLCKit signale sans cesse à macOS que quelqu'un utilise le Mac, ce qui rallume le clavier.
/// L'écran reste allumé grâce à `SleepGuard` : on remplace ce signal par rien.
private final class QuietPlayer: VLCMediaPlayer {
    #if DEBUG
    private var blocked = 0
    #endif

    @objc(delaySleep) func delaySleep() {
        #if DEBUG
        blocked += 1
        if blocked == 5 { NSLog("%@", "ESSAI CLAVIER signal de VLC retenu") }
        #endif
    }
}
#endif

@MainActor
final class VLCEngine: PlaybackEngine {
    #if os(macOS)
    private let surface = VLCVideoView()
    #else
    private let screen: VLCScreen
    private let images: VLCImageSink
    private let showsOwnImages: Bool
    private var surface: UIView { screen.view }
    /// Un direct n'a ni début ni fin dans la petite fenêtre.
    var isLive = false
    #endif
    private let player: VLCMediaPlayer
    private let relay = VLCRelay()
    private var loaded = false

    var onEvent: ((EngineEvent) -> Void)?
    var view: PlatformView { surface }
    let canRecord = true

    /// VLC lit la taille des sous-titres à son démarrage : en changer demande un nouveau moteur.
    #if os(macOS)
    convenience init(subtitleSize: SubtitleSize) { self.init(size: subtitleSize) }
    #else
    init(subtitleSize: SubtitleSize, screen: VLCScreen) {
        let player = VLCMediaPlayer(options: Self.options(subtitleSize))
        let images = VLCImageSink(layer: screen.layer)
        self.screen = screen
        self.images = images
        self.player = player
        showsOwnImages = images.attach(to: player)
        if !showsOwnImages { player.drawable = screen.view }
        prepare()
    }
    #endif

    private static func options(_ subtitleSize: SubtitleSize) -> [String] {
        // Sur Mac, VLCKit demande une pause à la fin des vidéos : on ne saurait jamais qu'elles sont finies.
        ["--no-play-and-pause", "--sub-text-scale=\(subtitleSize.rawValue)"]
    }

    #if os(macOS)
    private init(size: SubtitleSize) {
        let options = Self.options(size)
        #if DEBUG
        // Témoin de l'essai automatique : le lecteur d'origine, qui réveille le clavier.
        player = ProcessInfo.processInfo.arguments.contains("-essaiClavierTemoin") ? VLCMediaPlayer(options: options) : QuietPlayer(options: options)
        #else
        player = QuietPlayer(options: options)
        #endif
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-essaiImage=") }) {
            let layer = AVSampleBufferDisplayLayer()
            let sink = VLCImageSink(layer: layer)
            testLayer = layer
            testSink = sink
            if sink.attach(to: player) {
                prepare()
                return
            }
        }
        #endif
        player.drawable = surface
        prepare()
    }
    #if DEBUG
    private var testLayer: AVSampleBufferDisplayLayer?
    private var testSink: VLCImageSink?
    #endif
    #endif

    private func prepare() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-journalVLC") {
            let logger = VLCConsoleLogger()
            logger.level = .debug
            player.libraryInstance.loggers = [logger]
        }
        #endif
        player.delegate = relay
        relay.onStateChange = { [weak self] in self?.stateChanged($0) }
    }

    private func stateChanged(_ state: VLCMediaPlayerState) {
        guard loaded else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-essaiSuite") {
            NSLog("%@", "ESSAI ETAT \(state.rawValue) \(player.state.rawValue) \(Int(position)) \(Int(duration))")
        }
        #endif
        switch state {
        case .playing:
            onEvent?(.playing)
        case .paused: onEvent?(.paused)
        // VLC annonce aussi « buffering » pendant une lecture normale.
        case .opening, .buffering: onEvent?(player.isPlaying && player.hasVideoOut ? .playing : .buffering)
        case .ended: onEvent?(.ended)
        case .error: onEvent?(.failed("VLC n'arrive pas à lire ce flux"))
        default: break
        }
        #if os(iOS)
        refreshWindow()
        #endif
    }

    #if os(iOS)
    var opensWindow: Bool {
        get { screen.opensWindow }
        set { screen.opensWindow = newValue }
    }

    func refreshWindow() {
        guard loaded else { return }
        screen.update(position: position, duration: isLive ? 0 : duration, isPlaying: player.state != .paused)
    }

    /// De retour dans l'app.
    func closeWindow() {
        screen.closeWindow()
        images.redraw()
    }
    #endif

    func load(_ url: URL, userAgent: String, referrer: String?, startAt: Double?) {
        #if os(iOS)
        screen.clear()
        images.setActive(true)
        #endif
        let media = VLCMedia(url: url)
        media.addOption(":network-caching=1500")
        media.addOption(":http-reconnect")
        #if os(iOS)
        images.setMedia(media)
        #elseif DEBUG
        testSink?.setMedia(media)
        #endif
        media.addOption(":http-user-agent=\(userAgent)")
        if let referrer { media.addOption(":http-referrer=\(referrer)") }
        // Se déplacer une fois la lecture lancée ne marchait pas toujours : VLC part directement du bon endroit.
        if let startAt, startAt > 0 { media.addOption(":start-time=\(Int(startAt))") }
        player.media = media
        loaded = true
        player.play()
    }

    var position: Double { Double(player.time.intValue) / 1000 }
    var duration: Double { Double(player.media?.length.intValue ?? 0) / 1000 }
    var canSeek: Bool { player.isSeekable && duration > 0 }
    var isMuted: Bool { get { player.audio?.isMuted ?? false } set { player.audio?.isMuted = newValue } }
    var volume: Double {
        get { Double(player.audio?.volume ?? 100) / 100 }
        set { player.audio?.volume = Int32(newValue * 100) }
    }

    var fit: VideoFit = .fit {
        didSet { applyFit() }
    }

    private func applyFit() {
        #if os(iOS)
        if showsOwnImages {
            screen.layer.videoGravity = fit == .fill ? .resizeAspectFill : .resizeAspect
            return
        }
        #endif
        let size = surface.bounds.size
        guard fit == .fill, size.width > 0, size.height > 0 else {
            player.videoCropGeometry = nil
            return
        }
        // libvlc recopie le texte, on peut donc le libérer juste après.
        let ratio = strdup("\(Int(size.width)):\(Int(size.height))")
        player.videoCropGeometry = ratio
        free(ratio)
    }

    var audioTracks: [MediaTrack] { tracks(player.audioTrackIndexes, player.audioTrackNames) }
    var subtitleTracks: [MediaTrack] { tracks(player.videoSubTitlesIndexes, player.videoSubTitlesNames) }
    var selectedAudio: Int? {
        get { player.currentAudioTrackIndex >= 0 ? Int(player.currentAudioTrackIndex) : nil }
        set { player.currentAudioTrackIndex = Int32(newValue ?? -1) }
    }
    var selectedSubtitle: Int? {
        get { player.currentVideoSubTitleIndex >= 0 ? Int(player.currentVideoSubTitleIndex) : nil }
        set { player.currentVideoSubTitleIndex = Int32(newValue ?? -1) }
    }

    private func tracks(_ indexes: [Any], _ names: [Any]) -> [MediaTrack] {
        zip(indexes, names).compactMap { index, name in
            // L'index -1 est l'entrée « Désactiver » de VLC, déjà proposée par notre menu.
            guard let id = (index as? NSNumber)?.intValue, id >= 0 else { return nil }
            return MediaTrack(id: id, name: name as? String ?? "Piste \(id)")
        }
    }

    func play() { player.play() }
    func pause() { player.pause() }

    func stop() {
        loaded = false
        #if os(iOS)
        images.setActive(false)
        #endif
        player.stop()
    }

    func seek(to seconds: Double) { player.time = VLCTime(int: Int32(min(seconds * 1000, Double(Int32.max)))) }
    func startRecording(in folder: URL) -> Bool { player.startRecording(atPath: folder.path) }
    func stopRecording() { _ = player.stopRecording() }
    func togglePictureInPicture() -> Bool {
        #if os(iOS)
        showsOwnImages && screen.toggle()
        #else
        false
        #endif
    }
}
#endif
