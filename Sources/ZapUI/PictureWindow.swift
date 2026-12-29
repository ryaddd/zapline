#if canImport(SwiftUI)
import AVKit
import CoreImage
import VLCImages
import VLCKitSPM

#if os(iOS)
/// Suit la petite fenêtre (« image dans l'image ») de l'iPhone et de l'iPad, pour les deux moteurs.
final class WindowRelay: NSObject, AVPictureInPictureControllerDelegate {
    /// Fenêtre fermée avec sa croix, sans revenir dans l'app.
    var onDismiss: (@MainActor () -> Void)?
    private var returning = false
    #if DEBUG
    static var opened = 0
    #endif

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        returning = false
        #if DEBUG
        Self.opened += 1
        #endif
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        returning = true
        completionHandler(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        let handler = onDismiss, back = returning
        returning = false
        Task { @MainActor in
            if !back, UIApplication.shared.applicationState == .background { handler?() }
        }
    }
}

/// Répond aux boutons de la petite fenêtre quand la vidéo vient de VLC. Appelé par iOS sur le fil principal.
private final class WindowButtons: NSObject, AVPictureInPictureSampleBufferPlaybackDelegate {
    var isPaused = false
    /// 0 pour un direct.
    var duration = 0.0
    var onPlay: (@MainActor (Bool) -> Void)?
    var onSkip: (@MainActor (Double) -> Void)?

    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        isPaused = !playing
        let handler = onPlay
        Task { @MainActor in handler?(playing) }
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        guard duration > 0 else { return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity) }
        return CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 600))
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { isPaused }

    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
                                    completion completionHandler: @escaping () -> Void) {
        let handler = onSkip, seconds = skipInterval.seconds
        Task { @MainActor in
            handler?(seconds)
            completionHandler()
        }
    }
}

/// L'écran des vidéos lues par VLC. VLC ne sait pas ouvrir la petite fenêtre d'iOS : on affiche nous-mêmes ses images
/// dans un calque d'Apple, qui le permet. Un seul écran par lecteur : la fenêtre reste ouverte d'un épisode à l'autre.
@MainActor
final class VLCScreen {
    private final class LayerView: UIView {
        override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    }

    let view: UIView = LayerView()
    private let buttons = WindowButtons()
    private let relay = WindowRelay()
    private var window: AVPictureInPictureController?
    private var timebase: CMTimebase?

    var layer: AVSampleBufferDisplayLayer { view.layer as! AVSampleBufferDisplayLayer }
    var onPlay: ((Bool) -> Void)?
    var onSkip: ((Double) -> Void)?
    /// Sans ce réglage, pas de contrôleur du tout : avec ce type de calque, iOS ouvre la fenêtre même quand on le refuse.
    var opensWindow = false {
        didSet {
            if opensWindow { prepareWindow() } else if window?.isPictureInPictureActive != true { window = nil }
        }
    }

    init() {
        view.backgroundColor = .black
        layer.videoGravity = .resizeAspect
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        #if DEBUG
        if !ProcessInfo.processInfo.arguments.contains("-varianteHorloge") { layer.controlTimebase = timebase }
        #else
        layer.controlTimebase = timebase
        #endif
        buttons.onPlay = { [weak self] in self?.onPlay?($0) }
        buttons.onSkip = { [weak self] in self?.onSkip?($0) }
        relay.onDismiss = { [weak self] in self?.onPlay?(false) }
    }

    private func prepareWindow() {
        guard window == nil, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        window = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: layer, playbackDelegate: buttons))
        window?.delegate = relay
        window?.canStartPictureInPictureAutomaticallyFromInline = opensWindow
    }

    /// Tient la petite fenêtre au courant de l'avancement.
    func update(position: Double, duration: Double, isPlaying: Bool) {
        if let timebase {
            if abs(CMTimebaseGetTime(timebase).seconds - position) > 1 {
                CMTimebaseSetTime(timebase, time: CMTime(seconds: position, preferredTimescale: 600))
            }
            let rate: Double = isPlaying ? 1 : 0
            if CMTimebaseGetRate(timebase) != rate { CMTimebaseSetRate(timebase, rate: rate) }
        }
        guard buttons.isPaused == isPlaying || abs(buttons.duration - duration) > 1 else { return }
        buttons.isPaused = !isPlaying
        buttons.duration = duration
        window?.invalidatePlaybackState()
    }

    /// Efface la dernière image avant une autre vidéo, sauf dans la petite fenêtre, qui clignoterait.
    func clear() {
        if window?.isPictureInPictureActive != true { layer.flushAndRemoveImage() }
    }

    func toggle() -> Bool {
        let isNew = window == nil
        prepareWindow()
        guard let window else { return false }
        if window.isPictureInPictureActive { window.stopPictureInPicture() } else {
            // Une fenêtre toute neuve demande un instant avant de pouvoir s'ouvrir.
            DispatchQueue.main.asyncAfter(deadline: .now() + (isNew ? 0.5 : 0)) { window.startPictureInPicture() }
        }
        return true
    }

    func closeWindow() {
        if window?.isPictureInPictureActive == true { window?.stopPictureInPicture() }
    }
}

#endif

/// Reçoit les images de VLC, sur les fils de VLC, et les donne au calque.
/// Sur Mac, seulement pour les essais : les machines de GitHub y ont la puce vidéo, que le simulateur n'a pas.
final class VLCImageSink: @unchecked Sendable {
    /// Ce que VLC annonce de la vidéo (`video_format_t` de libvlc 3.0.21, à partir de la largeur).
    /// VLCKit est fixé à la 3.6.0 dans `Package.swift` : à revérifier si on en change.
    private struct Format {
        let width, height: Int
        /// Taille réelle côté VLC, bords cachés compris.
        var area = 0
        var primaries = 0, transfer = 0, space = 0
        var isFullRange = false

        init(_ values: UnsafeMutablePointer<UInt32>) {
            let full = (Int(values[0]), Int(values[1]))
            let visible = (Int(values[4]), Int(values[5]))
            let isSane = visible.0 > 0 && visible.1 > 0 && visible.0 <= full.0 && visible.1 <= full.1
            width = max(2, (isSane ? visible.0 : full.0) & ~1)
            height = max(2, (isSane ? visible.1 : full.1) & ~1)
            guard isSane else { return }
            area = full.0 * full.1
            primaries = Int(values[24])
            transfer = Int(values[25])
            space = Int(values[26])
            isFullRange = values[27] & 0xff == 1
        }
    }

    private let lock = NSLock()
    private weak var layer: AVSampleBufferDisplayLayer?
    private var isActive = true
    private var pool: CVPixelBufferPool?
    private var current: CVPixelBuffer?
    private var spare: UnsafeMutableRawPointer?
    private var planeOffset = 0
    private var attachments: [CFString: Any] = [:]
    private var isPacked = false
    private var strides = (0, 0)
    private var stretch = (1, 1)
    private var pixelRatio = (1, 1)
    private var frames = 0
    private var media: VLCMedia?

    /// La vidéo en cours : ses pistes disent s'il y a des sous-titres, et la forme de ses pixels.
    func setMedia(_ media: VLCMedia) {
        lock.lock()
        self.media = media
        pixelRatio = (1, 1)
        frames = 0
        lock.unlock()
    }

    private var tracks: [[String: Any]] { media?.tracksInformation as? [[String: Any]] ?? [] }

    /// Les chaînes de la TNT ont souvent des pixels plus larges que hauts, et VLC l'apprend parfois en route.
    private func readPixelRatio() {
        frames += 1
        guard frames < 50 || frames % 50 == 0,
              let video = tracks.first(where: { $0[VLCMediaTracksInformationType] as? String == VLCMediaTracksInformationTypeVideo }),
              let across = (video[VLCMediaTracksInformationSourceAspectRatio] as? NSNumber)?.intValue,
              let down = (video[VLCMediaTracksInformationSourceAspectRatioDenominator] as? NSNumber)?.intValue,
              across > 0, down > 0, (0.2...5).contains(Double(across) / Double(down)) else { return }
        #if DEBUG
        if pixelRatio != (across, down) { NSLog("%@", "ESSAI PIXELS \(across):\(down) image \(frames)") }
        #endif
        pixelRatio = (across, down)
    }

    init(layer: AVSampleBufferDisplayLayer) { self.layer = layer }

    /// Branche ce récepteur sur un lecteur. Faux si la bibliothèque a changé : on garde alors l'affichage de VLC.
    func attach(to player: VLCMediaPlayer) -> Bool {
        typealias Getter = @convention(c) (AnyObject, Selector) -> UnsafeMutableRawPointer?
        let selector = NSSelectorFromString("libVLCMediaPlayer")
        guard let method = class_getInstanceMethod(type(of: player), selector),
              let pointer = unsafeBitCast(method_getImplementation(method), to: Getter.self)(player, selector) else { return false }
        // VLC s'arrête sur ses propres fils, parfois après nous : ce petit objet n'est donc jamais libéré.
        let opaque = Unmanaged.passRetained(self).toOpaque()
        libvlc_video_set_callbacks(pointer, { opaque, planes in
            VLCImageSink.from(opaque)?.begin(planes)
            return nil
        }, { opaque, _, _ in
            VLCImageSink.from(opaque)?.end()
        }, { opaque, _ in
            VLCImageSink.from(opaque)?.show()
        }, opaque)
        libvlc_video_set_format_callbacks(pointer, { opaque, chroma, width, height, pitches, lines in
            guard let opaque, let chroma, let width, let height, let pitches, let lines else { return 0 }
            return VLCImageSink.from(opaque.pointee)?.setup(chroma, width, height, pitches, lines) ?? 0
        }, { opaque in
            VLCImageSink.from(opaque)?.cleanup()
        })
        return true
    }

    private static func from(_ opaque: UnsafeMutableRawPointer?) -> VLCImageSink? {
        opaque.map { Unmanaged<VLCImageSink>.fromOpaque($0).takeUnretainedValue() }
    }

    /// Une vidéo quittée peut encore envoyer une image : elle ne doit pas passer sur la suivante.
    func setActive(_ active: Bool) {
        lock.lock()
        isActive = active
        if !active { current = nil }
        lock.unlock()
    }

    private func setup(_ chroma: UnsafeMutablePointer<CChar>, _ width: UnsafeMutablePointer<UInt32>, _ height: UnsafeMutablePointer<UInt32>,
                       _ pitches: UnsafeMutablePointer<UInt32>, _ lines: UnsafeMutablePointer<UInt32>) -> UInt32 {
        lock.lock()
        defer { lock.unlock() }
        let format = Format(width)
        // Les vidéos en 10 bits (HDR) gardent toutes leurs couleurs ; le reste passe en 8 bits.
        let name = String(bytes: (0..<4).map { UInt8(bitPattern: chroma[$0]) }, encoding: .ascii) ?? ""
        let isDeep = ["CVPP", "P010", "I0AL"].contains(name)
        let kind = isDeep
            ? (format.isFullRange ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
            : (format.isFullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        // VLC ne sait pas dessiner les sous-titres sur une image restée dans la puce vidéo. Il ne les dessine après
        // l'en avoir sortie que si nous demandons une image plus grande : deux lignes de plus suffisent.
        // Il ne sait pas non plus dessiner sur du P010 : le 10 bits arrive alors en trois plans, réunis dans `end`.
        let isLate = name.hasPrefix("CVP") && tracks.contains { $0[VLCMediaTracksInformationType] as? String == VLCMediaTracksInformationTypeText }
        let rows = isLate ? max(format.height, (format.area / format.width + 1) & ~1) + 2 : format.height
        isPacked = isLate && isDeep
        stretch = (rows, format.height)
        let wanted: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kind,
            kCVPixelBufferWidthKey: format.width,
            kCVPixelBufferHeightKey: rows,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
        ]
        pool = nil
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, wanted as CFDictionary, &pool)
        guard let sample = newBuffer(), CVPixelBufferGetPlaneCount(sample) == 2 else { return 0 }
        let code = Array((isPacked ? "I0AL" : isDeep ? "P010" : "NV12").utf8)
        for index in 0..<4 { chroma[index] = CChar(bitPattern: code[index]) }
        width.pointee = UInt32(format.width)
        height.pointee = UInt32(rows)
        for plane in 0..<2 {
            pitches[plane] = UInt32(CVPixelBufferGetBytesPerRowOfPlane(sample, plane))
            lines[plane] = UInt32(CVPixelBufferGetHeightOfPlane(sample, plane))
        }
        if isPacked {
            strides = ((format.width * 2 + 63) & ~63, (format.width + 63) & ~63)
            for plane in 0..<3 {
                pitches[plane] = UInt32(plane == 0 ? strides.0 : strides.1)
                lines[plane] = UInt32(plane == 0 ? rows : rows / 2)
            }
        }
        spare?.deallocate()
        planeOffset = Int(pitches[0] * lines[0])
        spare = .allocate(byteCount: planeOffset + 2 * Int(pitches[1] * lines[1]) + 64, alignment: 64)
        attachments = Self.attachments(for: format)
        #if DEBUG
        NSLog("%@", "ESSAI VALEURS \((0..<28).map { width[$0] })")
        NSLog("%@", "ESSAI IMAGES \(name) \(format) lignes \(rows)")
        #endif
        return 1
    }

    private static func attachments(for format: Format) -> [CFString: Any] {
        let isHD = format.height > 576
        let isWide = format.space == 3 || format.primaries == 4
        return [
            kCVImageBufferYCbCrMatrixKey: isWide ? kCVImageBufferYCbCrMatrix_ITU_R_2020
                : format.space == 1 || (format.space == 0 && !isHD) ? kCVImageBufferYCbCrMatrix_ITU_R_601_4 : kCVImageBufferYCbCrMatrix_ITU_R_709_2,
            kCVImageBufferColorPrimariesKey: isWide ? kCVImageBufferColorPrimaries_ITU_R_2020 : kCVImageBufferColorPrimaries_ITU_R_709_2,
            kCVImageBufferTransferFunctionKey: format.transfer == 6 ? kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ
                : format.transfer == 8 ? kCVImageBufferTransferFunction_ITU_R_2100_HLG : kCVImageBufferTransferFunction_ITU_R_709_2,
        ]
    }

    private func newBuffer() -> CVPixelBuffer? {
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        return buffer
    }

    /// VLC demande où écrire l'image suivante.
    private func begin(_ planes: UnsafeMutablePointer<UnsafeMutableRawPointer?>?) {
        lock.lock()
        defer { lock.unlock() }
        guard let planes else { return }
        current = newBuffer()
        if isPacked, let spare, planeOffset > 0 {
            planes[0] = spare
            planes[1] = spare + planeOffset
            planes[2] = spare + planeOffset + strides.1 * stretch.0 / 2
        } else if let current, CVPixelBufferLockBaseAddress(current, []) == kCVReturnSuccess {
            planes[0] = CVPixelBufferGetBaseAddressOfPlane(current, 0)
            planes[1] = CVPixelBufferGetBaseAddressOfPlane(current, 1)
            writing = current
        } else {
            // Plus de mémoire : VLC écrit dans un brouillon, et cette image est sautée.
            current = nil
            planes[0] = spare
            planes[1] = spare.map { $0 + planeOffset }
        }
    }

    private var writing: CVPixelBuffer?

    private func end() {
        lock.lock()
        defer { lock.unlock() }
        if isPacked, let spare, let current, CVPixelBufferLockBaseAddress(current, []) == kCVReturnSuccess {
            if let light = CVPixelBufferGetBaseAddressOfPlane(current, 0), let color = CVPixelBufferGetBaseAddressOfPlane(current, 1) {
                let blue = spare + planeOffset
                zap_pack10(spare, blue, blue + strides.1 * stretch.0 / 2, strides.0, strides.1,
                           light, CVPixelBufferGetBytesPerRowOfPlane(current, 0), color, CVPixelBufferGetBytesPerRowOfPlane(current, 1),
                           CVPixelBufferGetWidth(current), CVPixelBufferGetHeight(current))
            }
            CVPixelBufferUnlockBaseAddress(current, [])
        }
        if let writing { CVPixelBufferUnlockBaseAddress(writing, []) }
        writing = nil
    }

    private func show() {
        lock.lock()
        defer { lock.unlock() }
        guard isActive, let current else { return }
        readPixelRatio()
        var attachments = attachments
        let across = pixelRatio.0 * stretch.0, down = pixelRatio.1 * stretch.1
        if across != down {
            attachments[kCVImageBufferPixelAspectRatioKey] = [
                kCVImageBufferPixelAspectRatioHorizontalSpacingKey: across,
                kCVImageBufferPixelAspectRatioVerticalSpacingKey: down,
            ] as [CFString: Any]
        }
        CVBufferSetAttachments(current, attachments as CFDictionary, .shouldPropagate)
        enqueue(current)
        #if DEBUG
        shown += 1
        if shown % 50 == 0 {
            NSLog("%@", "ESSAI CALQUE \(shown) état \(layer?.status.rawValue ?? -1) interrompu \(layer?.requiresFlushToResumeDecoding ?? false) prêt \(layer?.isReadyForMoreMediaData ?? false) \(layer?.error?.localizedDescription ?? "")")
        }
        if shown == 150, let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("-essaiImage=") }) {
            let file = URL(fileURLWithPath: String(argument.dropFirst(12)))
            try? CIContext().writeJPEGRepresentation(of: CIImage(cvPixelBuffer: current), to: file, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            NSLog("%@", "ESSAI IMAGE écrite")
        }
        #endif
    }

    #if DEBUG
    private var shown = 0
    #endif

    /// Remet la dernière image, effacée par iOS pendant l'absence si la vidéo était en pause.
    func redraw() {
        lock.lock()
        defer { lock.unlock() }
        if isActive, let current, writing == nil { enqueue(current) }
    }

    private func enqueue(_ buffer: CVPixelBuffer) {
        guard let layer else { return }
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format)
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return }
        // VLC appelle au bon moment : l'image s'affiche tout de suite.
        #if DEBUG
        let isImmediate = !ProcessInfo.processInfo.arguments.contains("-varianteHeure")
        #else
        let isImmediate = true
        #endif
        if isImmediate, let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(list) > 0 {
            CFDictionarySetValue(unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self),
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        // iOS interrompt le calque au passage hors de l'app : sans cette relance, la petite fenêtre reste noire.
        if layer.status == .failed || layer.requiresFlushToResumeDecoding { layer.flush() }
        layer.enqueue(sample)
    }

    private func cleanup() {
        lock.lock()
        defer { lock.unlock() }
        pool = nil
        spare?.deallocate()
        spare = nil
    }
}
#endif
