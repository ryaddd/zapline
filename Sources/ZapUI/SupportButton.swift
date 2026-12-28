#if canImport(SwiftUI)
import SwiftUI
import ZapCore

/// Ouvre un mail déjà adressé. Sans app de mail sur l'appareil, propose de copier l'adresse.
struct SupportButton: View {
    @Environment(\.openURL) private var openURL
    @State private var noMail = false

    var body: some View {
        Button("Signaler un problème") {
            guard let url = SupportMail.url(version: Self.version, system: Self.system, device: Self.device) else { return noMail = true }
            openURL(url) { accepted in if !accepted { noMail = true } }
        }
        .alert("Écris-nous", isPresented: $noMail) {
            Button("Copier l'adresse") { Self.copy(SupportMail.address) }
            Button("Fermer", role: .cancel) {}
        } message: {
            Text("Aucune app de mail n'est prête sur cet appareil. Notre adresse : \(SupportMail.address)")
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?"))"
    }

    private static var system: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if os(macOS)
        let name = "macOS"
        #else
        let name = UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
        #endif
        return "\(name) \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// Le modèle, comme « iPhone17,1 » : jamais le nom donné par la personne.
    private static var device: String {
        #if os(macOS)
        let key = "hw.model"
        #else
        let key = "hw.machine"
        #endif
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else { return "" }
        return String(cString: bytes)
    }

    private static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
#endif
