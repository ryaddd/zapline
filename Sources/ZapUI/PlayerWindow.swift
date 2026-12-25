#if canImport(SwiftUI)
import MediaPlayer
import SwiftUI

/// Plein écran sur Mac, paysage forcé sur iPhone.
@MainActor
final class FullScreen: ObservableObject {
    @Published private(set) var isActive = false

    #if os(macOS)
    private var tokens: [NSObjectProtocol] = []

    init() {
        isActive = window?.styleMask.contains(.fullScreen) ?? false
        for (name, active) in [(NSWindow.didEnterFullScreenNotification, true), (NSWindow.didExitFullScreenNotification, false)] {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isActive = active }
            })
        }
    }

    deinit { tokens.forEach(NotificationCenter.default.removeObserver) }

    private var window: NSWindow? { NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain } }

    func toggle() { window?.toggleFullScreen(nil) }
    func leave() { if isActive { toggle() } }
    #else
    func toggle() { rotate(landscape: !isActive) }
    func leave() { if isActive { rotate(landscape: false) } }

    private func rotate(landscape: Bool) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: landscape ? .landscapeRight : .portrait))
        isActive = landscape
    }
    #endif
}

#if os(iOS)
/// Le vrai volume de l'iPhone, le même que celui des boutons sur le côté.
struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView()
        view.tintColor = UIColor(Theme.accent)
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {}
}
#endif
#endif
