import SwiftUI
import ZapUI

@main
struct ZaplineApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                #if os(macOS)
                .frame(minWidth: 900, minHeight: 560)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1240, height: 780)
        #else
        // iOS relance l'app quand un téléchargement se termine en arrière-plan.
        .backgroundTask(.urlSession(DownloadManager.sessionID)) { await MainActor.run { _ = DownloadManager.shared } }
        #endif
    }
}
