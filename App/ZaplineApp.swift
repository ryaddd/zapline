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
        #endif
    }
}
